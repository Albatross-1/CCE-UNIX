#!/usr/bin/env bash
# KISA U-61 SNMP Access Control 설정
set -uo pipefail

# BEGIN CCE LIBS: result linux config net ip snmp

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

# ip
cce_ipv4() {
    local part
    local -a parts
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -ra parts <<< "$1"
    for part in "${parts[@]}"; do
        [[ $part == 0 || $part != 0* ]] && (( 10#$part <= 255 )) || return 1
    done
}

cce_ip_key() {
    local value=${1%%%*} left right cell result= missing
    local -a a=() b=() ipv4
    if cce_ipv4 "$value"; then
        IFS=. read -ra ipv4 <<< "$value"
        printf '%d.%d.%d.%d\n' "$((10#${ipv4[0]}))" "$((10#${ipv4[1]}))" "$((10#${ipv4[2]}))" "$((10#${ipv4[3]}))"
        return
    fi
    if [[ $value == *:*.* ]]; then
        cell=${value##*:}
        cce_ipv4 "$cell" || return 1
        IFS=. read -ra ipv4 <<< "$cell"
        printf -v cell '%x:%x' "$((10#${ipv4[0]} * 256 + 10#${ipv4[1]}))" "$((10#${ipv4[2]} * 256 + 10#${ipv4[3]}))"
        value=${value%:*}:$cell
    fi
    [[ $value == *:* && $value =~ ^[[:xdigit:]:]+$ && $value != *:::* ]] || return 1
    if [[ $value == *::* ]]; then
        left=${value%%::*}
        right=${value#*::}
        [[ $right != *::* ]] || return 1
        [[ -z $left ]] || IFS=: read -ra a <<< "$left"
        [[ -z $right ]] || IFS=: read -ra b <<< "$right"
        missing=$((8 - ${#a[@]} - ${#b[@]}))
        (( missing > 0 )) || return 1
        while (( missing-- > 0 )); do a+=(0); done
        a+=("${b[@]}")
    else
        [[ $value != :* && $value != *: ]] || return 1
        IFS=: read -ra a <<< "$value"
        (( ${#a[@]} == 8 )) || return 1
    fi
    for cell in "${a[@]}"; do
        [[ $cell =~ ^[[:xdigit:]]{1,4}$ ]] || return 1
        printf -v result '%s%04x' "$result" "$((16#$cell))"
    done
    printf '%s\n' "$result"
}

cce_loopback() {
    case "${1,,}" in
        127.*|::1|0:0:0:0:0:0:0:1|::ffff:127.*) return 0 ;;
        *) return 1 ;;
    esac
}

cce_restricted_source() {
    local host=${1%/*} prefix= key inverted
    local -a mask
    [[ $1 != */* ]] || prefix=${1##*/}
    if key=$(cce_ip_key "$host"); then
        [[ $key != 0.0.0.0 && $key != 00000000000000000000000000000000 ]] || return 1
        [[ $1 != */* ]] && return 0
        if [[ $key == *.* ]]; then
            if cce_ipv4 "$prefix"; then
                IFS=. read -ra mask <<< "$prefix"
                inverted=$((0xffffffff ^ (mask[0] << 24 | mask[1] << 16 | mask[2] << 8 | mask[3])))
                (( inverted != 0xffffffff && (inverted & (inverted+1)) == 0 ))
            else
                [[ $prefix =~ ^[0-9]{1,2}$ ]] && (( 10#$prefix > 0 && 10#$prefix <= 32 ))
            fi
        else
            [[ $prefix =~ ^[0-9]{1,3}$ ]] && (( 10#$prefix > 0 && 10#$prefix <= 128 ))
        fi
    else
        [[ $1 == localhost || $1 =~ ^([a-zA-Z0-9][a-zA-Z0-9-]*\.)+[a-zA-Z0-9-]*[a-zA-Z][a-zA-Z0-9-]*\.?$ ]]
    fi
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

readonly cce_title='SNMP Access Control 설정'

check_snmp_access() {
    local index result observed
    for index in "${!snmp_hosts[@]}"; do
        result=fail
        observed='출발지 제한 미확인'
        if cce_restricted_source "${snmp_hosts[index]}"; then
            result=pass
            observed='출발지 제한'
        fi
        cce_record snmp.source "${snmp_community_sources[index]}" '특정 호스트 또는 네트워크에서만 접근' "$observed" "$result"
    done
    for index in "${!snmp_users[@]}"; do
        result=fail
        [[ ${snmp_levels[index]} != auth && ${snmp_levels[index]} != priv ]] || result=pass
        cce_record snmp.vacm "${snmp_user_sources[index]}" '인증된 v3 사용자별 접근 정책' "요구 보안 수준=${snmp_levels[index]}" "$result"
    done
    if (( ${#snmp_hosts[@]} == 0 && (${#snmp_users[@]} == 0 || ${#snmp_legacy[@]} > 0) )); then
        cce_manual snmp.access snmpd.conf '접근 정책과 출발지 매핑을 확인해야 합니다.'
    fi
}

cce_check() {
    snmp_each check_snmp_access
}

cce_run_check "$@"
