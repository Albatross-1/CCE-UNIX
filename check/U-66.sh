#!/usr/bin/env bash
# KISA U-66 정책에 따른 시스템 로깅 설정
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

readonly cce_title='정책에 따른 시스템 로깅 설정'

readonly cce_usage='[--policy FILE]'
readonly selector_pattern='^([a-zA-Z_0-9*,]+\.([!=]*[a-zA-Z_0-9]+|\*))([;][a-zA-Z_0-9*,]+\.([!=]*[a-zA-Z_0-9]+|\*))*$'

logging_text() {
    cce_check_file "$1" || return 1
    awk '
        {
            quoted=0
            for (i=1; i<=length($0); i++) {
                char=substr($0,i,1)
                if (quoted && char=="\\") { i++; continue }
                if (char=="\"") quoted=!quoted
                if (!quoted && char=="#") break
            }
            line=substr($0,1,i-1)
            sub(/^[[:space:]]+/, "", line); sub(/[[:space:]]+$/, "", line)
            if (length(line)) print line
        }
    ' "$1" 2>/dev/null
}

logging_route() {
    local line=$1 target_pattern='^(-?/[[:alnum:]_./-]+|@{1,2}[^[:space:];]+|\*|:omusrmsg:\*|[[:alnum:]_,-]+)$'
    read -r logging_selector logging_target <<< "$line"
    [[ $logging_selector =~ $selector_pattern ]] || return 1
    logging_selector=${logging_selector,,}
    logging_target=${logging_target%%;*}
    logging_target=${logging_target%"${logging_target##*[![:space:]]}"}
    [[ $logging_target =~ $target_pattern ]] || return 1
    case $logging_target in
        -/*) logging_target=${logging_target#-} ;;
        :omusrmsg:\*) logging_target='*' ;;
    esac
}

read_logging_policy() {
    local path=$1 contents line
    contents=$(logging_text "$path") || return 1
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        if [[ $line =~ ^journal[[:space:]]+persistent$ ]]; then
            journal=true
        else
            logging_route "$line" || return 1
            policy_rules["$logging_selector $logging_target"]=1
        fi
    done <<< "$contents"
    [[ $journal == true || ${#policy_rules[@]} -gt 0 ]]
}

logging_include() {
    local line=$1 file mode rest
    local include_pattern='^include[[:space:]]*\((.*)\)$'
    local attribute='^[[:space:]]*(file|mode)[[:space:]]*=[[:space:]]*"([^"\\]*)"'
    [[ $line =~ $include_pattern ]] || return 1
    rest=${BASH_REMATCH[1]}
    file= mode=required
    while [[ $rest == *[![:space:]]* ]]; do
        [[ $rest =~ $attribute ]] || return 1
        case "${BASH_REMATCH[1]}" in
            file) file=${BASH_REMATCH[2]} ;;
            mode) mode=${BASH_REMATCH[2]} ;;
        esac
        rest=${rest#"${BASH_REMATCH[0]}"}
    done
    [[ -n $file ]] && cce_glob "$file" || return 1
    [[ $mode == optional || ${#cce_paths[@]} -gt 0 ]]
}

read_rsyslog_rules() {
    local path=$1 depth=$2 contents line pending= lower pattern child
    local -a children
    (( depth < 32 )) && contents=$(logging_text "$path") || return 1
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        if [[ -n $pending ]]; then line="$pending $line"; fi
        pending=
        lower=${line,,}
        if [[ $lower =~ ^(include|global|module)[[:space:]]*\( && $line != *\) ]]; then
            pending=$line
            continue
        fi
        case $lower in
            \$includeconfig\ *)
                cce_words "$line" && (( ${#cce_tokens[@]} == 2 )) || return 1
                pattern=${cce_tokens[1]}
                cce_glob "$pattern" || return 1
                if (( ${#cce_paths[@]} == 0 )) && [[ $pattern != *[\*\?\[]* ]]; then return 1; fi
                ;;
            include*)
                logging_include "$line" || return 1
                ;;
            module*|global*)
                [[ $lower =~ ^(global|module)[[:space:]]*\( && ! $lower =~ ruleset[[:space:]]*= ]] || return 1
                continue
                ;;
            \$modload\ *|\$actionfiledefaulttemplate\ *|\$workdirectory\ *|\$fileowner\ *|\$filegroup\ *|\$filecreatemode\ *|\$dircreatemode\ *|\$umask\ *)
                continue
                ;;
            *)
                logging_route "$line" || return 1
                active_rules["$logging_selector $logging_target"]=1
                continue
                ;;
        esac
        children=("${cce_paths[@]}")
        for child in "${children[@]}"; do
            read_rsyslog_rules "$child" "$((depth+1))" || return 1
        done
    done <<< "$contents"
    [[ -z $pending ]]
}

inspect_journal() {
    local id path entries
    if ! cce_cmd systemctl is-active --quiet systemd-journald.service; then
        cce_manual logging.journal systemd-journald '활성 저널 서비스를 확인하지 못했습니다.'
        return
    fi
    if ! cce_check_file /etc/machine-id || ! read -r id < /etc/machine-id ||
        [[ ! $id =~ ^[a-f0-9]{32}$ ]]; then
        cce_manual logging.journal /etc/machine-id '영구 저널의 시스템 ID를 확인하지 못했습니다.'
        return
    fi
    path=/var/log/journal/$id
    if [[ -d $path ]] &&
        entries=$(cce_cmd journalctl "--directory=$path" --boot -n 1 --output=json --quiet --no-pager) &&
        [[ $entries == \{* ]]; then
        cce_record logging.journal /var/log/journal '현재 부팅의 영구 저널 기록' '기록 확인' pass
    else
        cce_record logging.journal /var/log/journal '현재 부팅의 영구 저널 기록' '기록 미확인' fail
    fi
}

inspect_rsyslog() {
    local properties pid state field value config elapsed started now rule target metadata size mtime durable=$journal
    local -A active_rules=()
    if ! properties=$(cce_cmd systemctl show rsyslog.service -p ActiveState -p MainPID); then
        cce_manual logging.service systemctl 'rsyslog 실행 상태를 조회하지 못했습니다.'
        return
    fi
    pid= state=
    while IFS== read -r field value; do
        case $field in ActiveState) state=$value ;; MainPID) pid=$value ;; esac
    done <<< "$properties"
    if [[ $state != active || ! $pid =~ ^[1-9][0-9]*$ ]]; then
        cce_record logging.service systemctl 'rsyslog 실행 중' '비활성' fail
        return
    fi
    cce_record logging.service systemctl 'rsyslog 실행 중' '실행 중' pass
    if ! cce_proc_args "$pid" || [[ ${cce_args[0]##*/} != rsyslogd ]] ||
        ! cce_options -f "${cce_args[@]:1}" || (( ${#cce_values[@]} > 1 )) ||
        ! config=$(cce_config_path "${cce_values[0]-}" /etc/rsyslog.conf) ||
        ! read_rsyslog_rules "$config" 0; then
        cce_manual logging.configuration rsyslog '실행 설정의 규칙이나 include를 해석하지 못했습니다.'
        return
    fi
    elapsed=$(cce_cmd ps -o etimes= -p "$pid")
    elapsed=${elapsed//[[:space:]]/}
    if [[ ! $elapsed =~ ^[0-9]+$ ]] || ! now=$(date +%s); then
        cce_manual logging.service ps 'rsyslog 실행 경과 시간을 확인하지 못했습니다.'
        return
    fi
    started=$((now - 10#$elapsed - 1))
    for rule in "${!policy_rules[@]}"; do
        if [[ ! ${active_rules[$rule]+set} ]]; then
            cce_record logging.rule "$config" "$rule" '정책 규칙 미확인' fail
            continue
        fi
        cce_record logging.rule "$config" "$rule" '정책 규칙과 일치' pass
        target=${rule#* }
        case $target in
            @*) cce_manual logging.delivery "$config" '원격 수집기의 실제 수신 기록을 수동 확인해야 합니다.' ;;
            /dev/*) ;;
            /*)
                durable=true
                metadata=
                if [[ -f $target ]]; then metadata=$(cce_cmd stat -Lc '%s %Y' -- "$target"); fi
                read -r size mtime <<< "$metadata"
                if [[ $size =~ ^[0-9]+$ && $mtime =~ ^-?[0-9]+$ ]] && (( size > 0 && mtime >= started )); then
                    cce_record logging.file "$target" 'rsyslog 시작 이후 기록된 로그 파일' '기록 확인' pass
                else
                    cce_manual logging.file "$target" 'rsyslog 시작 이후 기록을 확인하지 못했습니다.'
                fi
                ;;
        esac
    done
    if [[ $durable == false ]]; then
        cce_manual logging.delivery "$config" '콘솔 또는 원격 수신지의 실제 기록을 수동 확인해야 합니다.'
    fi
}

cce_check() {
    cce_root || return
    local policy= journal=false logging_selector logging_target
    local -A policy_rules=()
    case $#:${1-} in
        0:) ;;
        1:--policy=*) policy=${1#*=} ;;
        2:--policy) policy=$2 ;;
        *) cce_manual check arguments '사용법: --policy FILE' invalid_arguments; return ;;
    esac
    if [[ -z $policy ]]; then
        cce_manual logging.policy '--policy' '조직의 로깅 규칙과 저장 목적지를 입력해야 합니다.' logging_policy_review_required
        return
    fi
    if ! read_logging_policy "$policy"; then
        cce_manual logging.policy "$policy" '로깅 정책 파일의 규칙을 확인하지 못했습니다.' invalid_logging_policy
        return
    fi
    [[ $journal == false ]] || inspect_journal
    if (( ${#policy_rules[@]} )); then inspect_rsyslog; fi
}

cce_run_check "$@"
