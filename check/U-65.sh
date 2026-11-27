#!/usr/bin/env bash
# KISA U-65 NTP 및 시각 동기화 설정
set -uo pipefail

# BEGIN CCE LIBS: result linux ip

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

# END CCE LIBS

readonly cce_title='NTP 및 시각 동기화 설정'

readonly cce_usage='[--approved-source SOURCE ...]'

ntp_source() {
    local daemon=$1 data track
    ntp_address= ntp_name=
    case $daemon in
        chrony)
            data=$(cce_cmd chronyc -n sources) && track=$(cce_cmd chronyc -n tracking) || return 1
            if grep -Eq '^Leap status[[:space:]]*:[[:space:]]*(Normal|Insert second|Delete second)[[:space:]]*$' <<< "$track"; then
                ntp_address=$(awk '$1 == "^*" || $1 == "=*" {print $2; exit}' <<< "$data")
            fi
            ;;
        ntpd)
            data=$(cce_cmd ntpq -pn) || return 1
            ntp_address=$(awk '
                /^\*/ && NF >= 7 && $3 ~ /^[0-9]+$/ && $3 > 0 && $3 < 16 &&
                $4 ~ /^[usbBM]$/ && $7 ~ /^[0-7]+$/ && $7+0 > 0 {print substr($1,2); exit}
            ' <<< "$data")
            ;;
        timesyncd)
            data=$(cce_cmd timedatectl show --property=NTPSynchronized --value) || return 1
            [[ $data == yes ]] || return 0
            data=$(cce_cmd timedatectl show-timesync --property=ServerName --property=ServerAddress) || return 1
            ntp_address=$(awk -F= '$1=="ServerAddress" {print $2; exit}' <<< "$data")
            ntp_name=$(awk -F= '$1=="ServerName" {print $2; exit}' <<< "$data")
            ;;
    esac
}

ntp_approved() {
    local requested key
    for requested in "${approved[@]}"; do
        if key=$(cce_ip_key "$requested"); then
            [[ $key != "$peer_key" ]] || return 0
        elif [[ -n $ntp_name && ${ntp_name,,} == "${requested,,}" ]]; then
            return 0
        elif [[ -n $ntp_name ]]; then
            local name=${ntp_name%.}
            requested=${requested%.}
            [[ ${name,,} != "${requested,,}" ]] || return 0
        fi
    done
    return 1
}

cce_check() {
    local -a approved=()
    local output unit service candidate ntp_address ntp_name peer_key first
    local -A services=()
    while (( $# )); do
        case $1 in
            --approved-source)
                if (( $# < 2 )); then
                    cce_manual check arguments '사용법: --approved-source SOURCE' invalid_arguments
                    return
                fi
                approved+=("$2")
                shift
                ;;
            --approved-source=*) approved+=("${1#*=}") ;;
            *) cce_manual check arguments '사용법: --approved-source SOURCE' invalid_arguments; return ;;
        esac
        shift
    done
    if ! output=$(cce_cmd systemctl list-units --type=service --state=active --plain --no-legend --no-pager --full); then
        cce_manual ntp.service systemctl '활성 시각 동기화 서비스를 조회하지 못했습니다.' command_failed
        return
    fi
    while read -r unit _; do
        case $unit in
            chronyd.service|chrony.service) services[chrony]=1 ;;
            ntpd.service|ntp.service|ntpsec.service) services[ntpd]=1 ;;
            systemd-timesyncd.service) services[timesyncd]=1 ;;
        esac
    done <<< "$output"
    if (( ${#services[@]} != 1 )); then
        cce_record ntp.service systemctl '활성 시각 동기화 서비스 1개' "활성 서비스 ${#services[@]}개" fail
        return
    fi
    for service in "${!services[@]}"; do
        if ! ntp_source "$service"; then
            cce_manual ntp.source "$service" '동기화 상태를 조회하지 못했습니다.' command_failed
            return
        fi
    done
    if ! peer_key=$(cce_ip_key "$ntp_address") || cce_loopback "$ntp_address" ||
        [[ $peer_key == 0.0.0.0 || $peer_key == 00000000000000000000000000000000 || $peer_key == ff* ]]; then
        cce_record ntp.source "$service" '실제 동기화 중인 NTP 서버 또는 피어' '동기화된 네트워크 피어 없음' fail
        return
    fi
    if [[ $peer_key == *.* ]]; then
        first=${peer_key%%.*}
        if (( first >= 224 && first <= 239 )); then
            cce_record ntp.source "$service" '실제 동기화 중인 NTP 서버 또는 피어' '유효한 NTP 피어 없음' fail
            return
        fi
    fi
    cce_record ntp.source "$service" '실제 동기화 중인 NTP 서버 또는 피어' "$ntp_address" pass
    if (( ${#approved[@]} == 0 )); then
        cce_manual ntp.approval '--approved-source' '승인된 NTP 서버 목록이 필요합니다.' ntp_approval_required
        return
    fi
    if [[ $service == chrony ]] && ! ntp_approved; then
        ntp_name=$(cce_cmd chronyc -n sourcename "$ntp_address") || ntp_name=
    fi
    if ntp_approved; then
        cce_record ntp.approval '--approved-source' '승인 목록에 등록된 NTP 피어' '승인 목록 일치' pass
    else
        cce_record ntp.approval '--approved-source' '승인 목록에 등록된 NTP 피어' '승인 목록에서 확인 불가' fail
    fi
}

cce_run_check "$@"
