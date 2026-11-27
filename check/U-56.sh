#!/usr/bin/env bash
# KISA U-56 FTP 서비스 접근 제어 설정
set -uo pipefail

# BEGIN CCE LIBS: result linux config net ip ftp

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

# ftp
ftp_names='ftp|ftpd|in\.ftpd|vsftpd|proftpd|pure-ftpd([-[:alnum:]_]+)?|wu-ftpd|gssftp|tnftpd|inetutils-ftpd'
declare -gA ftp_settings=()

ftp_legacy_entries() {
    local file line path
    local -a inetd=(/etc/inetd.conf) xinetd=(/etc/xinetd.conf) extra=()
    ftp_legacy=()
    cce_glob '/etc/inetd.d/*.conf'
    inetd+=("${cce_paths[@]}")
    for file in "${inetd[@]}"; do
        [[ -e $file || -L $file ]] || continue
        cce_check_file "$file" || return 1
        if awk -v names="$ftp_names" '
            { sub(/#.*/, ""); name=$1; sub(/.*:/, "", name) }
            NF>=6 {
                if (name ~ "^(" names ")$") found=1
                for (i=6; i<=NF; i++) {
                    name=$i; sub(/.*\//, "", name)
                    if (name ~ "^(" names ")$") found=1
                }
            }
            END { exit !found }
        ' "$file"; then
            ftp_legacy+=("$file")
        fi
    done
    file=/etc/xinetd.conf
    if [[ -e $file || -L $file ]]; then
        cce_check_file "$file" || return 1
        while IFS= read -r line || [[ -n $line ]]; do
            cce_words "$line" || return 1
            case "${cce_tokens[0]-}" in
                include|includedir)
                    (( ${#cce_tokens[@]} == 2 )) || return 1
                    path=${cce_tokens[1]}
                    [[ ${cce_tokens[0]} != includedir ]] || path+=/*
                    cce_glob "$path" || return 1
                    extra+=("${cce_paths[@]}")
                    ;;
            esac
        done < "$file"
    fi
    cce_glob '/etc/xinetd.d/*'
    xinetd+=("${cce_paths[@]}" "${extra[@]}")
    for file in "${xinetd[@]}"; do
        [[ -e $file || -L $file ]] || continue
        if [[ $file == /etc/xinetd.d/* && ${file##*/} == *.* ]]; then
            continue
        fi
        cce_check_file "$file" || return 1
        if awk -v names="$ftp_names" '
            function finish() { if (ftp && !disabled) found=1; ftp=0; disabled=0; section=0 }
            { sub(/#.*/, ""); line=tolower($0) }
            line ~ /^[[:space:]]*service[[:space:]]/ {
                if (section) finish()
                section=1; name=$2; sub(/\{.*/, "", name)
                ftp=(name ~ "^(" names ")$")
            }
            section && line ~ /^[[:space:]]*server[[:space:]]*=/ {
                name=line; sub(/.*\//, "", name); sub(/[[:space:]}].*/, "", name)
                if (name ~ "^(" names ")$") ftp=1
            }
            section && line ~ /(^|[[:space:]{])disable[[:space:]]*=[[:space:]]*yes([[:space:]}]|$)/ { disabled=1 }
            section && line ~ /}/ { finish() }
            END { if (section) finish(); exit !found }
        ' "$file"; then
            ftp_legacy+=("$file")
        fi
    done
}

ftp_prepare() {
    cce_network boot && cce_service "$ftp_names" tcp '21|990' || return 1
    if ! ftp_legacy_entries; then
        cce_manual ftp.legacy 'inetd, xinetd' '레거시 FTP 설정을 읽지 못했습니다.'
        return 1
    fi
    local file
    for file in "${ftp_legacy[@]}"; do
        cce_manual ftp.legacy "$file" '활성 레거시 FTP 항목의 정책을 수동 확인해야 합니다.'
    done
}

ftp_in_use() {
    if cce_service_present || (( ${#ftp_legacy[@]} )); then
        return 0
    fi
    cce_record ftp.service 'systemctl, ss, inetd, xinetd' 'FTP 미사용 또는 기준에 맞는 설정' 'FTP 비활성' pass
    return 1
}

ftp_vsftpd_line() {
    local line=$1 key
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -n $line && $line != \#* ]] || return 0
    key=${line%%=*}
    [[ $line == *=* && $key =~ ^[a-z][a-z0-9_]*$ ]] || return 1
    ftp_settings[$key]=${line#*=}
}

ftp_vsftpd_file() {
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        ftp_vsftpd_line "$line" || return 1
    done < "$ftp_config"
}

ftp_vsftpd_load() {
    local arg explicit=
    for arg in "$@"; do
        case $arg in
            -o?*) ;;
            -*) return 1 ;;
            *) [[ -z $explicit ]] || return 1; explicit=$arg ;;
        esac
    done
    ftp_config=$(cce_config_path "$explicit" /etc/vsftpd.conf /etc/vsftpd/vsftpd.conf) || return 1
    for arg in "$@"; do
        if [[ $arg == -o* ]]; then
            ftp_vsftpd_line "${arg:2}" || return 1
        else
            ftp_vsftpd_file || return 1
        fi
    done
    [[ -n $explicit ]] || ftp_vsftpd_file
}

ftp_proftpd_file() {
    local file=$1 depth=$2 line key tag scope section length child found=false
    local -a children
    (( depth < 32 )) && cce_check_file "$file" || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        cce_words "$line" || return 1
        (( ${#cce_tokens[@]} )) || continue
        key=${cce_tokens[0],,}
        if [[ $key == include ]]; then
            (( ${#cce_tokens[@]} == 2 )) && cce_glob "${cce_tokens[1]}" || return 1
            children=("${cce_paths[@]}")
            for child in "${children[@]}"; do
                ftp_proftpd_file "$child" "$((depth+1))" || return 1
            done
            continue
        fi

        line=${cce_tokens[*]}
        if [[ $line == \<*\> ]]; then
            tag=${line:1:${#line}-2}
            tag=${tag,,}
            length=${#ftp_sections[@]}
            if [[ $tag == /* ]]; then
                (( length )) && [[ ${ftp_sections[length-1]%% *} == "${tag#/}" ]] || return 1
                unset 'ftp_sections[length-1]'
                continue
            fi
            case "${tag%% *}" in virtualhost|anonymous) return 1 ;; esac
            if [[ $ftp_keys == login && " $tag " == ' limit '* && " $tag " == *' login '* ]]; then
                [[ $ftp_login_seen == false ]] || return 1
                (( length == 0 )) || { (( length == 1 )) && [[ ${ftp_sections[0]} == global ]]; } || return 1
                ftp_login_seen=true
                tag='limit login'
            fi
            ftp_sections+=("$tag")
            continue
        fi

        if [[ $key =~ ^($ftp_keys)$ ]]; then
            for section in "${ftp_sections[@]}"; do
                [[ $section == global || ( $section == 'ifmodule mod_tls.c' && $ftp_tls_module == true ) ]] || return 1
            done
            (( ${#cce_tokens[@]} >= 2 )) && [[ ! ${ftp_settings[$key]+set} ]] || return 1
            ftp_settings[$key]=${cce_tokens[*]:1}
        fi
        length=${#ftp_sections[@]}
        if [[ $ftp_keys == login && $length -gt 0 && ${ftp_sections[length-1]} == 'limit login' ]]; then
            ftp_login_rules+=("$line")
        fi
    done < "$file"
}

ftp_proftpd_load() {
    local pid=$1 arg
    shift
    local -a ftp_sections=()
    local ftp_login_seen=false ftp_tls_module=false
    cce_options -c "$@" && (( ${#cce_values[@]} <= 1 )) || return 1
    for arg in "$@"; do
        [[ $arg != -D* && $arg != -S* ]] || return 1
    done
    ftp_config=$(cce_config_path "${cce_values[0]-}" /etc/proftpd.conf /etc/proftpd/proftpd.conf) || return 1
    if [[ $ftp_keys == *tlsengine* ]] && grep -Eq '/mod_tls\.so([.[:space:]]|$)' "/proc/$pid/maps" 2>/dev/null; then
        ftp_tls_module=true
    fi
    ftp_proftpd_file "$ftp_config" 0 && (( ${#ftp_sections[@]} == 0 ))
}

ftp_daemon_args() {
    local name=$1 pid=$2 unit main command argv_pattern='argv\[\]=(.*)[[:space:]]+;[[:space:]]+ignore_errors='
    if cce_proc_args "$pid" && [[ ${cce_args[0]##*/} == "$name" ]]; then
        return 0
    fi
    for unit in "${service_active[@]}"; do
        main=$(cce_cmd systemctl show -p MainPID --value "$unit") || continue
        [[ $main == "$pid" ]] || continue
        command=$(cce_cmd systemctl show -p ExecStart --value "$unit") || continue
        if [[ $command =~ $argv_pattern && $command != *argv\[\]=*argv\[\]=* ]]; then
            command=${BASH_REMATCH[1]}
            [[ $command != *[\\\$%]* ]] && cce_words "$command" || continue
            cce_args=("${cce_tokens[@]}")
            [[ ${cce_args[0]-} == */"$name" ]] && return 0
        fi
    done
    return 1
}

ftp_each() {
    local ftp_keys=$1 callback=$2 line entry ftp_config ftp_name ftp_pid
    local -a ftp_login_rules
    local -A seen=()
    if (( ${#service_sockets[@]} == 0 )); then
        cce_manual ftp.service 'systemctl, ss' '실행 중인 FTP 리스너를 확인하지 못했습니다.'
        return
    fi
    for line in "${service_sockets[@]}"; do
        cce_socket "$line" || continue
        cce_socket_pids 'vsftpd|proftpd'
        if (( ${#cce_pids[@]} == 0 )); then
            cce_manual ftp.listener ss "TCP $socket_port 리스너의 FTP 설정을 확인해야 합니다."
        fi
        for entry in "${cce_pids[@]}"; do
            [[ ! ${seen[$entry]+set} ]] || continue
            seen[$entry]=1
            ftp_name=${entry%:*}
            ftp_pid=${entry#*:}
            ftp_settings=()
            ftp_login_rules=()
            if ! ftp_daemon_args "$ftp_name" "$ftp_pid" ||
                { [[ $ftp_name == vsftpd ]] && ! ftp_vsftpd_load "${cce_args[@]:1}"; } ||
                { [[ $ftp_name == proftpd ]] && ! ftp_proftpd_load "$ftp_pid" "${cce_args[@]:1}"; }; then
                cce_manual ftp.configuration "$ftp_name" '실행 중인 FTP 설정을 해석하지 못했습니다.'
                continue
            fi
            "$callback"
        done
    done
}

ftp_yes() {
    local value=${ftp_settings[$1]-${2:-NO}}
    [[ ${value^^} == YES ]]
}

# END CCE LIBS

readonly cce_title='FTP 서비스 접근 제어 설정'

proftpd_ip_limit() {
    local line order= deny_all=false address
    local -a words allowed=()
    for line in "${ftp_login_rules[@]}"; do
        read -ra words <<< "${line,,}"
        case "${words[0]}" in
            order) order=${words[*]:1}; order=${order//[[:space:]]/} ;;
            allow)
                [[ ${words[1]-} == from ]] || return 1
                line=${words[*]:2}
                read -ra words <<< "${line//,/ }"
                allowed+=("${words[@]}")
                ;;
            denyall) deny_all=true ;;
            deny) [[ ${words[*]:1} != 'from all' ]] || deny_all=true ;;
            denyuser|denygroup|denyclass) ;;
            *) return 1 ;;
        esac
    done
    (( ${#allowed[@]} )) && [[ $order == deny,allow || ( $order == allow,deny && $deny_all == true ) ]] || return 1
    for address in "${allowed[@]}"; do
        cce_restricted_source "$address" || return 1
    done
}

vsftpd_ip_limit() {
    ftp_yes tcp_wrappers && grep -Eq '/libwrap\.so([.[:space:]]|$)' "/proc/$ftp_pid/maps" 2>/dev/null || return 1
    local path raw line daemons sources name match address deny=false
    local -a names clients
    for path in /etc/hosts.allow /etc/hosts.deny; do
        [[ -e $path || -L $path ]] || continue
        cce_check_file "$path" || return 1
        while IFS= read -r raw || [[ -n $raw ]]; do
            line=${raw%%#*}
            [[ $line == *[![:space:]]* ]] || continue
            [[ $line == *:* ]] || return 1
            daemons=${line%%:*}
            sources=${line#*:}
            read -ra names <<< "${daemons//,/ }"
            match=false
            for name in "${names[@]}"; do
                case ${name,,} in
                    vsftpd|all) match=true ;;
                    */*|*@*|except) return 1 ;;
                esac
            done
            [[ $match == true ]] || continue
            [[ $sources != *:* ]] || return 1
            read -ra clients <<< "${sources//,/ }"
            for address in "${clients[@]}"; do
                [[ ${address,,} != except ]] || return 1
                if [[ $path == /etc/hosts.allow ]]; then
                    cce_restricted_source "$address" || return 1
                elif [[ ${address,,} == all ]]; then
                    deny=true
                fi
            done
        done < "$path"
    done
    [[ $deny == true ]]
}

check_ftp_source() {
    if { [[ $ftp_name == proftpd ]] && proftpd_ip_limit; } || { [[ $ftp_name == vsftpd ]] && vsftpd_ip_limit; }; then
        cce_record ftp.source "$ftp_config" '특정 IP 또는 호스트만 허용' '출발지 허용 목록 적용' pass
    else
        cce_manual ftp.source "$ftp_config" '데몬의 출발지 제한을 확인하지 못했습니다. 방화벽 등 적용 정책을 확인하세요.'
    fi
}

cce_check() {
    ftp_prepare && ftp_in_use || return
    local line loopback_only=true
    if (( ${#service_sockets[@]} > 0 && ${#ftp_legacy[@]} == 0 )); then
        for line in "${service_sockets[@]}"; do
            if ! cce_socket "$line" || ! cce_loopback "$socket_address"; then
                loopback_only=false
                break
            fi
        done
        if [[ $loopback_only == true ]]; then
            cce_record ftp.source ss '특정 출발지에서만 접속' '루프백 주소에만 바인딩' pass
            return
        fi
    fi
    ftp_each login check_ftp_source
}

cce_run_check "$@"
