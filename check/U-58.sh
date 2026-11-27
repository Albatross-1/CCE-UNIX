#!/usr/bin/env bash
# KISA U-58 불필요한 SNMP 서비스 구동 점검
set -uo pipefail

# BEGIN CCE LIBS: result linux net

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

# END CCE LIBS

readonly cce_title='불필요한 SNMP 서비스 구동 점검'

cce_check() {
    cce_network boot && cce_service 'snmpd|snmptrapd|snmp|net-snmpd?|snmpdx' 'tcp|udp' '161|162' || return
    local result=pass
    if cce_service_present; then result=fail; fi
    cce_record snmp.service 'systemctl, ss' 'SNMP 서비스 비활성' \
        "활성 유닛 ${#service_active[@]}개, 활성화된 유닛 ${#service_enabled[@]}개, 리스너 ${#service_sockets[@]}개" "$result"
}

cce_run_check "$@"
