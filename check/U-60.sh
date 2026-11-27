#!/usr/bin/env bash
# KISA U-60 SNMP Community String 복잡성 설정
set -uo pipefail

# BEGIN CCE LIBS: result linux config net snmp

# result
cce_facts=()

cce_normalize_result() {
    case "${1,,}" in
        pass|met) printf '%s\n' pass ;;
        *) printf '%s\n' fail ;;
    esac
}

cce_fact() {
    (( $# == 5 )) || return 2
    local result=fail
    case "${5,,}" in pass|met) result=pass ;; esac
    cce_facts+=("$1" "$2" "$3" "$4" "$result")
}

cce_json_quote() {
    local value=$1 number byte escape
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    for ((number=1; number<32; number++)); do
        printf -v byte '\\x%02x' "$number"
        printf -v byte '%b' "$byte"
        if [[ $value == *"$byte"* ]]; then
            printf -v escape '\\u%04x' "$number"
            value=${value//"$byte"/$escape}
        fi
    done
    REPLY=\"$value\"
}

cce_finish() {
    local filename=${0##*/} status reason summary key source expected observed result
    local REPLY index separator=
    status=$(cce_normalize_result "$1")
    cce_json_quote "${filename%.sh}"; filename=$REPLY
    cce_json_quote "$2"; reason=$REPLY
    cce_json_quote "$3"; summary=$REPLY
    printf '{"schema_version":1,"code":%s,"status":"%s","reason_code":%s,"evidence":%s,"evidence_items":[' \
        "$filename" "$status" "$reason" "$summary"
    for ((index=0; index<${#cce_facts[@]}; index+=5)); do
        cce_json_quote "${cce_facts[index]}"; key=$REPLY
        cce_json_quote "${cce_facts[index+1]}"; source=$REPLY
        cce_json_quote "${cce_facts[index+2]}"; expected=$REPLY
        cce_json_quote "${cce_facts[index+3]}"; observed=$REPLY
        result=${cce_facts[index+4]}
        printf '%s{"key":%s,"source":%s,"expected":%s,"observed":%s,"result":"%s"}' \
            "$separator" "$key" "$source" "$expected" "$observed" "$result"
        separator=,
    done
    printf ']}\n'
}

# linux
export PATH="$PATH:/usr/sbin:/sbin"

cce_failed=false
cce_review_reason=

cce_record() {
    case "$5" in
        fail) cce_failed=true ;;
        manual) cce_review_reason=${cce_review_reason:-manual_review_required} ;;
    esac
    cce_fact "$@"
}

cce_manual() {
    cce_review_reason=${cce_review_reason:-${4:-manual_review_required}}
    cce_fact "$1" "$2" '점검 근거 확인' "$3" fail
}

cce_root() {
    if (( EUID != 0 )); then
        cce_manual privilege.root EUID 'root 권한으로 실행해야 합니다.' permission_required
        return 1
    fi
}

cce_cmd() {
    LC_ALL=C SYSTEMD_COLORS=0 timeout 8 "$@" </dev/null 2>/dev/null
}

cce_check_file() {
    [[ -f "$1" && -r "$1" ]]
}

cce_config_path() {
    local explicit=$1 candidate resolved selected= target=
    shift
    if [[ -n $explicit ]]; then
        [[ $explicit == /* ]] && cce_check_file "$explicit" || return 1
        printf '%s\n' "$explicit"
        return
    fi
    for candidate in "$@"; do
        [[ -e $candidate || -L $candidate ]] || continue
        cce_check_file "$candidate" && resolved=$(readlink -f -- "$candidate") || return 1
        [[ -z $target || $target == "$resolved" ]] || return 1
        target=$resolved
        selected=$candidate
    done
    [[ -n $selected ]] || return 1
    printf '%s\n' "$selected"
}

cce_run_check() {
    if [[ ${1-} == --help || ${1-} == -h ]]; then
        printf '사용법: %s%s\n%s\n' "${0##*/}" "${cce_usage:+ $cce_usage}" "$cce_title"
        exit 0
    fi
    if [[ $(uname -s) != Linux ]]; then
        cce_manual check OS 'Linux 환경이 필요합니다.' unsupported_os
    elif (( $# )) && [[ -z ${cce_usage-} ]]; then
        cce_manual check arguments '지원하지 않는 인수입니다.' invalid_arguments
    else
        cce_check "$@"
    fi
    if [[ $cce_failed == true ]]; then
        cce_finish fail criteria_not_met "$cce_title 점검 기준 미충족"
        exit 1
    fi
    if [[ -n $cce_review_reason || ${#cce_facts[@]} == 0 ]]; then
        cce_finish fail "${cce_review_reason:-manual_review_required}" "$cce_title 판정에 필요한 근거를 확인하지 못했습니다."
        exit 2
    fi
    cce_finish pass criteria_met "$cce_title 점검 기준 충족"
    exit 0
}

# config
# Split a configuration line without evaluating it as shell code.
cce_words() {
    local rest=$1 token value
    local double='^"(([^"\\]|\\.)*)"' single="^'(([^'\\\\]|\\\\.)*)'" bare='^([^[:space:]\\]|\\.)+'
    cce_tokens=()
    while :; do
        rest=${rest#"${rest%%[![:space:]]*}"}
        [[ -n $rest && $rest != \#* ]] || break
        if [[ $rest =~ $double || $rest =~ $single ]]; then
            token=${BASH_REMATCH[0]}
            value=${BASH_REMATCH[1]}
        elif [[ $rest != [\"\']* && $rest =~ $bare ]]; then
            token=${BASH_REMATCH[0]}
            value=$token
        else
            return 1
        fi
        rest=${rest#"$token"}
        token=
        while [[ $value == *\\* ]]; do
            token+=${value%%\\*}
            value=${value#*\\}
            token+=${value:0:1}
            value=${value:1}
        done
        cce_tokens+=("$token$value")
    done
}

cce_glob() {
    local pattern=$1 path
    [[ $pattern == /* && $pattern != *$'\n'* ]] || return 1
    cce_paths=()
    while IFS= read -r path; do
        [[ -n $path ]] && cce_paths+=("$path")
    done < <(LC_ALL=C compgen -G "$pattern" | LC_ALL=C sort)
}

cce_proc_args() {
    local file=/proc/$1/cmdline
    [[ -r $file ]] && mapfile -d '' -t cce_args < "$file" && (( ${#cce_args[@]} ))
}

cce_proc_env() {
    local file=/proc/$1/environ entry
    [[ -r $file ]] || return 1
    while IFS= read -r -d '' entry; do
        if [[ $entry == "$2="* ]]; then
            printf '%s\n' "${entry#*=}"
            return
        fi
    done < "$file"
    return 0
}

cce_options() {
    local flag=$1
    shift
    cce_values=()
    while (( $# )); do
        case "$1" in
            "$flag") (( $# >= 2 )) || return 1; cce_values+=("$2"); shift ;;
            "$flag"*) cce_values+=("${1#"$flag"}") ;;
        esac
        shift
    done
}

# net
cce_network() {
    cce_root || return 1
    local sockets active boot=
    if ! sockets=$(cce_cmd ss -H -lnutp); then
        cce_manual service.listeners ss '로컬 리스너를 조회하지 못했습니다.' command_failed
        return 1
    fi
    if ! active=$(cce_cmd systemctl list-units --type=service,socket --all --plain --no-legend --no-pager --full); then
        cce_manual service.active systemctl '활성 유닛을 조회하지 못했습니다.' command_failed
        return 1
    fi
    if [[ ${1-} == boot ]] &&
        ! boot=$(cce_cmd systemctl list-unit-files --type=service,socket --no-legend --no-pager --full); then
        cce_manual service.enabled systemctl '설치된 유닛을 조회하지 못했습니다.' command_failed
        return 1
    fi
    network_sockets=$sockets
    network_active=$active
    network_boot=$boot
}

cce_socket() {
    local socket_state rx tx local_address peer
    read -r socket_protocol socket_state rx tx local_address peer socket_processes <<< "$1"
    if [[ $local_address != *:* ]]; then
        return 1
    fi
    socket_port=${local_address##*:}
    socket_address=${local_address%:*}
    socket_address=${socket_address#\[}
    socket_address=${socket_address%\]}
    [[ $socket_port =~ ^[0-9]+$ ]]
}

cce_service() {
    local names=$1 protocols=$2 ports=$3 unit load state rest line base
    service_active=()
    service_enabled=()
    service_sockets=()
    while read -r unit load state rest; do
        base=${unit%.*}
        [[ ${base%%@*} =~ ^($names)$ && $state != inactive && $state != failed ]] && service_active+=("$unit")
    done <<< "$network_active"
    while read -r unit state rest; do
        base=${unit%.*}
        if [[ ${base%%@*} =~ ^($names)$ && ! $state =~ ^(disabled|masked|masked-runtime|static|alias|indirect)$ ]]; then
            service_enabled+=("$unit")
        fi
    done <<< "$network_boot"
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        if ! cce_socket "$line"; then
            cce_manual service.listeners ss '리스너 출력 형식을 해석할 수 없습니다.'
            return 1
        fi
        if [[ $socket_protocol =~ ^($protocols)$ && ( $socket_port =~ ^($ports)$ || $socket_processes =~ \"($names)\",pid= ) ]]; then
            service_sockets+=("$line")
        fi
    done <<< "$network_sockets"
}

cce_socket_pids() {
    local names=$1 match='[(]"([^"]+)",pid=([0-9]+),' entry=$socket_processes
    local process pid prefix
    cce_pids=()
    while [[ $entry =~ $match ]]; do
        prefix=${BASH_REMATCH[0]}
        process=${BASH_REMATCH[1]}
        pid=${BASH_REMATCH[2]}
        [[ $process =~ ^($names)$ ]] && cce_pids+=("$process:$pid")
        entry=${entry#*"$prefix"}
    done
}

cce_service_present() {
    (( ${#service_active[@]} + ${#service_enabled[@]} + ${#service_sockets[@]} > 0 ))
}

# snmp
snmp_level() {
    case "${1,,}" in
        auth|authnopriv) REPLY=auth ;;
        priv|authpriv) REPLY=priv ;;
        noauth|noauthnopriv) REPLY=noauth ;;
        *) return 1 ;;
    esac
}

snmp_user() {
    local source=$1 model
    shift
    model=${2-}
    if [[ ${1-} == -s && ${model,,} == usm ]]; then shift 2; fi
    [[ -n ${1-} && $1 != -* ]] || return 1
    snmp_level "${2-}" || REPLY=auth
    snmp_users+=("$1")
    snmp_levels+=("$REPLY")
    snmp_user_sources+=("$source")
}

snmp_access_rules() {
    local index group model level item
    for index in "${!snmp_access_group[@]}"; do
        group=${snmp_access_group[index]}
        model=${snmp_access_model[index],,}
        level=${snmp_access_level[index],,}
        case $model in
            v1|v2c) snmp_legacy+=("${snmp_access_source[index]}") ;;
        esac
        for item in "${!snmp_group_name[@]}"; do
            [[ $group == "${snmp_group_name[item]}" ]] || continue
            [[ $model == any || $model == "${snmp_group_model[item]}" ]] || continue
            case "${snmp_group_model[item]}" in
                v1|v2c) ;;
                usm)
                    snmp_level "$level" || return 1
                    snmp_users+=("${snmp_group_user[item]}")
                    snmp_levels+=("$REPLY")
                    snmp_user_sources+=("${snmp_access_source[index]}")
                    ;;
                *) return 1 ;;
            esac
        done
    done
}

snmp_read_file() {
    local file=$1 depth=$2 line number=0 directive source pattern child field auth privacy keys user
    local -a args children
    (( depth < 32 )) && cce_check_file "$file" || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        number=$((number+1))
        cce_words "$line" || return 1
        (( ${#cce_tokens[@]} )) || continue
        directive=${cce_tokens[0],,}
        source=$file:$number
        args=("${cce_tokens[@]:1}")
        case $directive in
            includefile|includedir)
                (( ${#args[@]} == 1 )) || return 1
                pattern=${args[0]}
                [[ $directive != includedir ]] || pattern+=/*.conf
                cce_glob "$pattern" || return 1
                children=("${cce_paths[@]}")
                if [[ $directive == includefile ]] && (( ${#children[@]} == 0 )); then return 1; fi
                for child in "${children[@]}"; do
                    snmp_read_file "$child" "$((depth+1))" || return 1
                done
                ;;
            include*|\[*) return 1 ;;
            persistentdir)
                [[ ${args[0]-} == /* && ${#args[@]} == 1 ]] || return 1
                snmp_persistent+=("${args[0]}")
                ;;
            rocommunity|rwcommunity|rocommunity6|rwcommunity6|authcommunity)
                if [[ $directive == authcommunity ]]; then args=("${args[@]:1}"); fi
                [[ -n ${args[0]-} ]] || return 1
                snmp_secrets+=("${args[0]}")
                snmp_hosts+=("${args[1]:-default}")
                snmp_community_sources+=("$source")
                ;;
            com2sec|com2sec6)
                if [[ ${args[0]-} == -Cn ]]; then args=("${args[@]:2}"); fi
                (( ${#args[@]} == 3 )) || return 1
                snmp_secrets+=("${args[2]}")
                snmp_hosts+=("${args[1]}")
                snmp_community_sources+=("$source")
                ;;
            rouser|rwuser|authuser)
                if [[ $directive == authuser ]]; then args=("${args[@]:1}"); fi
                snmp_user "$source" "${args[@]}" || return 1
                ;;
            group)
                (( ${#args[@]} == 3 )) || return 1
                case "${args[1],,}" in v1|v2c) snmp_legacy+=("$source") ;; esac
                snmp_group_name+=("${args[0]}")
                snmp_group_model+=("${args[1],,}")
                snmp_group_user+=("${args[2]}")
                ;;
            access)
                (( ${#args[@]} == 8 )) || return 1
                [[ ${args[*]:5} != 'none none none' ]] || continue
                snmp_access_group+=("${args[0]}")
                snmp_access_model+=("${args[2]}")
                snmp_access_level+=("${args[3]}")
                snmp_access_source+=("$source")
                ;;
            createuser)
                if [[ ${args[0]-} == -e ]]; then args=("${args[@]:2}"); fi
                (( ${#args[@]} >= 3 )) || return 1
                user=${args[0]}
                auth=${args[2]}
                privacy=${args[4]-$auth}
                keys=false
                for field in "${args[@]:1}"; do
                    case $field in -l|-m) keys=true ;; esac
                done
                snmp_creators+=("$user")
                snmp_auth+=("$auth")
                snmp_priv+=("$privacy")
                snmp_has_priv+=("${args[3]-}")
                snmp_keys+=("$keys")
                snmp_creation_sources+=("$source")
                ;;
            authgroup|authaccess|setaccess|vacmgroup|vacmaccess) return 1 ;;
        esac
    done < "$file"
}

snmp_config() {
    local pid=$1 arg path directory home locations persistent_file persistent_dir value no_default=false
    local -a directories=() files=() explicit=() names=(snmp.conf snmp.local.conf snmpd.conf snmpd.local.conf)
    local -A seen=()
    cce_proc_args "$pid" || return 1
    for arg in "${cce_args[@]:1}"; do
        case $arg in
            -C) no_default=true ;;
            --*|-n*) return 1 ;;
        esac
    done
    cce_options -c "${cce_args[@]:1}" || return 1
    for value in "${cce_values[@]}"; do
        IFS=, read -ra files <<< "$value"
        explicit+=("${files[@]}")
    done
    for path in "${explicit[@]}"; do
        [[ $path == /* ]] && snmp_read_file "$path" 0 || return 1
        seen[$path]=1
    done
    if [[ $no_default == true ]]; then
        (( ${#explicit[@]} )) && snmp_access_rules
        return
    fi

    locations=$(cce_proc_env "$pid" SNMPCONFPATH) || return 1
    home=$(cce_proc_env "$pid" HOME) || return 1
    persistent_dir=$(cce_proc_env "$pid" SNMP_PERSISTENT_DIR) || return 1
    persistent_file=$(cce_proc_env "$pid" SNMP_PERSISTENT_FILE) || return 1
    if [[ -n $locations ]]; then
        IFS=: read -ra directories <<< "$locations"
    else
        directories=(/etc/snmp /usr/share/snmp /usr/lib/snmp /usr/lib64/snmp /usr/local/share/snmp)
        [[ -z $home ]] || directories+=("$home/.snmp")
    fi
    if [[ -n $persistent_dir ]]; then
        snmp_persistent+=("$persistent_dir")
    else
        snmp_persistent+=(/var/lib/net-snmp /var/lib/snmp /var/net-snmp)
    fi
    for directory in "${directories[@]}"; do
        [[ $directory == /* ]] || return 1
        for arg in "${names[@]}"; do
            path=$directory/$arg
            [[ -e $path || -L $path ]] || continue
            [[ ! ${seen[$path]+set} ]] || continue
            snmp_read_file "$path" 0 || return 1
            seen[$path]=1
        done
    done
    files=()
    for directory in "${snmp_persistent[@]}"; do
        files+=("$directory/snmpd.conf")
    done
    [[ -z $persistent_file ]] || files+=("$persistent_file")
    for path in "${files[@]}"; do
        [[ $path == /* ]] || return 1
        [[ -e $path || -L $path ]] || continue
        [[ ! ${seen[$path]+set} ]] || continue
        snmp_read_file "$path" 0 || return 1
        seen[$path]=1
    done
    (( ${#seen[@]} )) && snmp_access_rules
}

snmp_each() {
    local callback=$1 line entry root_pid=0 REPLY
    local -A checked=()
    cce_network boot && cce_service 'snmpd|snmptrapd|snmp|net-snmpd?|snmpdx' 'tcp|udp' '161|162' || return
    if ! cce_service_present; then
        cce_record snmp.service 'systemctl, ss' 'SNMP 미사용 또는 기준에 맞는 설정' 'SNMP 비활성' pass
        return
    fi
    for line in "${service_sockets[@]}"; do
        cce_socket "$line" || continue
        cce_socket_pids 'snmpd|snmptrapd'
        if (( ${#cce_pids[@]} == 0 )); then
            cce_manual snmp.listener ss "포트 $socket_port 리스너의 SNMP 정책을 확인해야 합니다."
        fi
        for entry in "${cce_pids[@]}"; do
            if [[ $entry == snmptrapd:* ]]; then
                cce_manual snmp.listener ss "포트 $socket_port SNMP 트랩 리스너는 수동 확인이 필요합니다."
                continue
            fi
            [[ ! ${checked[$entry]+set} ]] || continue
            checked[$entry]=1
            root_pid=${entry#*:}
            local -a snmp_community_sources=() snmp_secrets=() snmp_hosts=() snmp_legacy=()
            local -a snmp_users=() snmp_levels=() snmp_user_sources=() snmp_persistent=()
            local -a snmp_group_name=() snmp_group_model=() snmp_group_user=()
            local -a snmp_access_group=() snmp_access_model=() snmp_access_level=() snmp_access_source=()
            local -a snmp_creators=() snmp_auth=() snmp_priv=() snmp_has_priv=() snmp_keys=() snmp_creation_sources=()
            if snmp_config "$root_pid"; then
                "$callback"
            else
                cce_manual snmp.configuration snmpd '실행 중인 Net-SNMP 설정을 읽거나 해석하지 못했습니다.'
            fi
        done
    done
    if (( root_pid == 0 )); then
        cce_manual snmp.service 'systemctl, ss' '실행 중인 에이전트를 확인하지 못했습니다.'
    fi
}

# END CCE LIBS

readonly cce_title='SNMP Community String 복잡성 설정'

snmp_secret_strength() {
    local key=$1 source=$2 value=$3 result=fail observed='복잡도 미충족'
    local LC_ALL=C len=0 index byte
    # UTF-8 continuation bytes belong to the preceding character.
    for ((index=0; index<${#value}; index++)); do
        byte=${value:index:1}
        if [[ $byte < $'\x80' || $byte > $'\xbf' ]]; then len=$((len+1)); fi
    done
    if [[ ${value,,} != public && ${value,,} != private && $value == *[a-zA-Z]* && $value == *[0-9]* ]] &&
        { (( len >= 10 )) || { (( len >= 8 )) && [[ $value == *[[:punct:]]* ]]; }; }; then
        result=pass
        observed='복잡도 충족'
    fi
    cce_record "$key" "$source" '영문·숫자 10자 이상 또는 영문·숫자·특수문자 8자 이상, 기본값 금지' "$observed" "$result"
}

check_snmp_complexity() {
    local index matching count item source
    for index in "${!snmp_secrets[@]}"; do
        snmp_secret_strength snmp.community "${snmp_community_sources[index]}" "${snmp_secrets[index]}"
    done
    if (( ${#snmp_secrets[@]} + ${#snmp_users[@]} == 0 )); then
        cce_manual snmp.credentials snmpd.conf '사용 중인 인증 설정을 확인하지 못했습니다.'
    fi
    for index in "${!snmp_users[@]}"; do
        source=${snmp_user_sources[index]}
        if [[ ${snmp_levels[index]} == noauth ]]; then
            cce_record snmp.passphrase "$source" 'SNMPv3 인증 적용' '인증 없는 접근 허용' fail
            continue
        fi
        count=0
        matching=0
        for item in "${!snmp_creators[@]}"; do
            if [[ ${snmp_creators[item]} == "${snmp_users[index]}" ]]; then
                count=$((count+1))
                matching=$item
            fi
        done
        if (( count != 1 )) || [[ ${snmp_keys[matching]} == true ]]; then
            cce_manual snmp.passphrase "$source" 'SNMPv3 원본 인증 암호의 복잡도는 등록 근거에서 수동 확인해야 합니다.'
            continue
        fi
        source=${snmp_creation_sources[matching]}
        snmp_secret_strength snmp.passphrase "$source" "${snmp_auth[matching]}"
        if [[ -n ${snmp_has_priv[matching]} ]]; then
            snmp_secret_strength snmp.privacy_passphrase "$source" "${snmp_priv[matching]}"
        elif [[ ${snmp_levels[index]} == priv ]]; then
            cce_record snmp.privacy_passphrase "$source" 'SNMPv3 암호화 자격 설정' '암호화 설정 없음' fail
        fi
    done
}

cce_check() {
    snmp_each check_snmp_complexity
}

cce_run_check "$@"
