#!/usr/bin/env bash
# KISA U-67 로그 디렉터리 소유자 및 권한 설정
set -uo pipefail

# BEGIN CCE LIBS: result linux modes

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

# modes
cce_mode_ok() {
    [[ $1 == 0 && $2 =~ ^[0-7]{1,4}$ ]] && (( (8#$2 & ~8#$3) == 0 ))
}

# END CCE LIBS

readonly cce_title='로그 디렉터리 소유자 및 권한 설정'

cce_check() {
    cce_root || return
    local directory=/var/log expected='UID 0, 권한 0644 이하' fd pid path kind uid mode resolved metadata result=pass
    local count=0 violations=0 unverified=0
    if [[ ! -d $directory ]]; then
        cce_manual log.permissions "$directory" '로컬 로그 디렉터리를 확인하지 못했습니다.'
        return
    fi
    directory=$(readlink -f -- "$directory") || {
        cce_manual log.permissions /var/log '로그 디렉터리 경로를 확인하지 못했습니다.'
        return
    }
    exec {fd}< <(find -P "$directory" \( -type f -o -type l \) -printf '%p\0%y\0%U\0%m\0' 2>/dev/null)
    pid=$!
    while IFS= read -r -d '' path <&"$fd" &&
          IFS= read -r -d '' kind <&"$fd" &&
          IFS= read -r -d '' uid <&"$fd" &&
          IFS= read -r -d '' mode <&"$fd"; do
        if [[ $kind == l ]]; then
            if [[ -d $path ]]; then
                resolved=$(readlink -f -- "$path")
                if [[ $resolved != "$directory" && $resolved != "$directory"/* ]]; then
                    unverified=$((unverified+1))
                fi
                continue
            elif [[ -f $path ]]; then
                if ! metadata=$(cce_cmd stat -Lc '%u %a' -- "$path"); then
                    unverified=$((unverified+1))
                    continue
                fi
                read -r uid mode <<< "$metadata"
            else
                [[ -e $path ]] || unverified=$((unverified+1))
                continue
            fi
        fi
        count=$((count+1))
        if ! cce_mode_ok "$uid" "$mode" 644; then
            violations=$((violations+1))
            if (( violations <= 20 )); then
                cce_record log.file "$path" "$expected" "uid=$uid, 권한=$mode" fail
            fi
        fi
    done
    exec {fd}<&-
    if ! wait "$pid"; then
        cce_manual log.access "$directory" '로그 파일을 모두 조회하지 못했습니다.'
    fi
    if (( unverified > 0 )); then
        cce_manual log.links "$directory" "링크 대상 ${unverified}개의 범위를 확인하지 못했습니다."
    fi
    (( violations == 0 )) || result=fail
    cce_record log.permissions "$directory" "$expected" "${count}개 점검, ${violations}개 기준 미충족" "$result"
}

cce_run_check "$@"
