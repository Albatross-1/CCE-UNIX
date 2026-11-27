#!/usr/bin/env bash
# KISA U-64 주기적 보안 패치 및 벤더 권고사항 적용
set -uo pipefail

# BEGIN CCE LIBS: result linux config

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

# END CCE LIBS

readonly cce_title='주기적 보안 패치 및 벤더 권고사항 적용'

readonly cce_usage='[--policy FILE]'

read_os_release() {
    local row key value
    os_path=/etc/os-release
    [[ -e $os_path || -L $os_path ]] || os_path=/usr/lib/os-release
    cce_check_file "$os_path" || return 1
    os_id= os_version=
    while IFS= read -r row || [[ -n $row ]]; do
        key=${row%%=*}
        case $key in ID|VERSION_ID) ;; *) continue ;; esac
        cce_words "${row#*=}" && (( ${#cce_tokens[@]} == 1 )) || return 1
        value=${cce_tokens[0]}
        if [[ $key == ID ]]; then os_id=$value; else os_version=$value; fi
    done < "$os_path"
    [[ -n $os_id && -n $os_version ]]
}

read_patch_policy() {
    cce_check_file "$1" || return 1
    jq -ers '
        if length == 1 then .[0] else error("policy") end |
        if type == "object"
            and ([.os_id, .os_version, .kernel_release, .policy_reference, .supported_until, .last_review]
                 | all(type == "string" and test("\\S") and (contains("\u001f") or contains("\u0000") | not)))
            and (.supported_until | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
            and (.last_review | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
            and (.review_interval_days | type == "number" and . >= 1 and . == floor)
            and (.vendor_advisories_applied | type == "boolean")
        then [.os_id, .os_version, .kernel_release, .supported_until, .last_review,
              .review_interval_days, .vendor_advisories_applied] | join("\u001f")
        else error("policy") end
    ' -- "$1" 2>/dev/null
}

cce_check() {
    local os_path os_id os_version kernel policy= row reference_id reference_version reference_kernel
    local support review interval applied today review_day age result
    case $#:${1-} in
        0:) ;;
        1:--policy=*) policy=${1#*=} ;;
        2:--policy) policy=$2 ;;
        *) cce_manual check arguments '사용법: --policy FILE' invalid_arguments; return ;;
    esac
    if ! read_os_release || ! kernel=$(uname -r); then
        cce_manual patch.os 'os-release, uname -r' '배포판과 커널을 확인하지 못했습니다.'
        return
    fi
    if [[ -z $policy ]]; then
        cce_record patch.os "$os_path" '배포판 ID와 버전 확인' "$os_id $os_version" pass
        cce_record patch.kernel 'uname -r' '실행 중인 커널 확인' "$kernel" pass
        cce_manual patch.policy '--policy' '패치 주기, 지원 종료일과 벤더 권고사항 검토·적용 기록이 필요합니다.' patch_policy_review_required
        return
    fi
    if ! command -v jq >/dev/null 2>&1; then
        cce_manual patch.policy jq '패치 기록 JSON을 읽으려면 jq가 필요합니다.' command_unavailable
        return
    fi
    if ! row=$(read_patch_policy "$policy"); then
        cce_manual patch.policy "$policy" '패치 검토 기록의 필수 값 또는 날짜 형식을 확인하지 못했습니다.' invalid_patch_policy
        return
    fi
    IFS=$'\x1f' read -r reference_id reference_version reference_kernel support review interval applied <<< "$row"
    today=$(date +%F)
    if [[ $(date -ud "$support" +%F 2>/dev/null) != "$support" || $(date -ud "$review" +%F 2>/dev/null) != "$review" ]] ||
        ! review_day=$(date -ud "$review" +%s 2>/dev/null); then
        cce_manual patch.policy "$policy" '지원 종료일 또는 검토일이 유효하지 않습니다.' invalid_patch_policy
        return
    fi
    age=$(( ($(date -ud "$today" +%s) - review_day) / 86400 ))
    result=fail; [[ "$os_id $os_version" != "$reference_id $reference_version" ]] || result=pass
    cce_record patch.os "$os_path" "$reference_id $reference_version" "$os_id $os_version" "$result"
    result=fail; [[ $kernel != "$reference_kernel" ]] || result=pass
    cce_record patch.kernel 'uname -r' "$reference_kernel" "$kernel" "$result"
    result=pass; [[ $today != "$support" && $today > "$support" ]] && result=fail
    cce_record patch.support "$policy" '벤더 지원 기간 내' "지원 종료일 $support" "$result"
    result=fail
    if awk -v age="$age" -v interval="$interval" 'BEGIN { exit !(age >= 0 && age <= interval) }'; then result=pass; fi
    cce_record patch.interval "$policy" "승인된 주기 ${interval}일 이내 검토" "최근 검토일 $review" "$result"
    if [[ $applied == true ]]; then
        cce_record patch.advisories "$policy" '벤더 보안 권고사항 적용' '적용 기록 확인' pass
    else
        cce_record patch.advisories "$policy" '벤더 보안 권고사항 적용' '미적용 기록' fail
    fi
}

cce_run_check "$@"
