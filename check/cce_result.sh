cce_facts=()
cce_targets=() cce_sources=() cce_expected=() cce_current=() cce_verdicts=()
cce_lines=() cce_omitted=0 cce_keys=() cce_notes=()

# 판정은 보고서와 개별 근거에서 모두 pass 또는 fail로 기록한다.
cce_set_result() {
    case "${1,,}" in
        pass|met) printf -v "$2" '%s' pass ;;
        *) printf -v "$2" '%s' fail ;;
    esac
}

cce_json_quote() {
    local LC_ALL=C value=$1 prefix byte escape control=$'[\x01-\x1f]'
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    # 남아 있는 제어 문자를 찾아 같은 바이트를 한 번에 이스케이프한다.
    while [[ $value == *$control* ]]; do
        prefix=${value%%$control*}
        byte=${value#"$prefix"}
        byte=${byte:0:1}
        printf -v escape '\\u%04x' "'$byte"
        value=${value//"$byte"/"$escape"}
    done
    printf -v "$2" '"%s"' "$value"
}

# 근거 이름, 조회한 곳, 기준, 실제 확인한 값, 판정 순서로 받는다.
cce_fact() {
    (( $# == 5 )) || return 2
    local key source expected observed result fact
    cce_json_quote "$1" key
    cce_json_quote "$2" source
    cce_json_quote "$3" expected
    cce_json_quote "$4" observed
    cce_set_result "$5" result
    printf -v fact '{"key":%s,"source":%s,"expected":%s,"observed":%s,"result":"%s"}' \
        "$key" "$source" "$expected" "$observed" "$result"
    cce_facts+=("$fact")
    local target note
    cce_label "$1" "$2" "$3"
    cce_keys+=("$1")
    cce_targets+=("$target")
    cce_notes+=("$note")
    cce_sources+=("$2")
    cce_expected+=("$3")
    cce_current+=("$4")
    case ${5,,} in
        manual) cce_verdicts+=(manual) ;;
        *) cce_verdicts+=("$result") ;;
    esac
}

cce_finish() {
    local code=${0##*/} title status reason summary IFS=,
    code=${cce_code:-${code%.sh}}
    cce_json_quote "${cce_title:-$code}" title
    cce_json_quote "$code" code
    cce_set_result "$1" status
    cce_json_quote "$2" reason
    cce_json_quote "$3" summary
    local -a rows=()
    local explanation snippet=null
    cce_details "$status" "$3"
    printf '{"schema_version":1,"code":%s,"scope":"Linux","title":%s,"status":"%s","reason_code":%s,"evidence":%s,"evidence_items":[%s],"observations":[%s],"verdict_reason":%s,"fix_snippet":%s}\n' \
        "$code" "$title" "$status" "$reason" "$summary" "${cce_facts[*]}" "${rows[*]}" "$explanation" "$snippet"
}

cce_clip() {
    local text=${1//[[:space:]]/ }
    if (( ${#text} > 200 )); then text=${text:0:199}…; fi
    printf -v "$2" '%s' "$text"
}

# 기존 result 변환과 별개로 원래 판정에 따라 표시 순서만 정한다.
cce_details() {
    local LC_ALL=C.UTF-8 i ok decisive target current expected note row
    local total snippet_title
    local -a primary=() failed=() rest=()
    local verdict=manual
    if [[ $1 == pass ]]; then
        verdict=pass
    elif [[ $1 == fail && ${cce_verdicts[*]} == *fail* ]]; then
        verdict=fail
    fi
    for i in "${!cce_verdicts[@]}"; do
        if [[ ${cce_verdicts[i]} == "$verdict" && ( $verdict != pass || ${#primary[@]} == 0 ) ]]; then
            primary+=("$i")
        elif [[ ${cce_verdicts[i]} == fail ]]; then
            failed+=("$i")
        else
            rest+=("$i")
        fi
    done
    total=${#primary[@]}
    cce_reason "$verdict" "$2" "${primary[@]}"
    if [[ $verdict == fail ]] && declare -F cce_policy_snippet >/dev/null; then
        cce_policy_snippet "${primary[@]}"
    fi
    if [[ $verdict == fail && ${#cce_lines[@]} != 0 && ${cce_verdicts[*]} != *manual* ]]; then
        cce_json_quote "${cce_fix_title:-파일 소유자 및 권한 설정}" snippet_title
        printf -v snippet '{"language":"shell","title":%s,"lines":[%s]}' "$snippet_title" "${cce_lines[*]}"
    fi
    for i in "${primary[@]}" "${failed[@]}" "${rest[@]}"; do
        if (( ${#rows[@]} == 29 && ${#cce_verdicts[@]} > 30 )); then
            printf -v row '{"target":"(생략)","current":"%d개 더 있음","expected":null,"ok":null,"decisive":false,"note":"최대 30개까지 표시합니다."}' \
                "$((${#cce_verdicts[@]} - 29))"
            rows+=("$row")
            break
        fi
        case ${cce_verdicts[i]} in
            pass|met) ok=true ;;
            manual) ok=null ;;
            *) ok=false ;;
        esac
        cce_clip "${cce_targets[i]}" target
        cce_clip "${cce_current[i]}" current
        cce_clip "${cce_expected[i]}" expected
        cce_clip "${cce_notes[i]}" note
        decisive=false
        if (( ${#rows[@]} < total )); then decisive=true; fi
        cce_json_quote "$target" target
        cce_json_quote "$current" current
        cce_json_quote "$expected" expected
        cce_json_quote "$note" note
        printf -v row '{"target":%s,"current":%s,"expected":%s,"ok":%s,"decisive":%s,"note":%s}' \
            "$target" "$current" "$expected" "$ok" "$decisive" "$note"
        rows+=("$row")
    done
}

# 표시용 문자열만 저장한다. 명령을 중간에서 자르지 않는다.
cce_snippet_line() {
    local LC_ALL=C.UTF-8 line=$1 quoted
    if (( ${#cce_lines[@]} >= 20 )); then
        cce_omitted=$((cce_omitted + 1))
        cce_lines[19]="\"# … 외 $((cce_omitted + 1))줄은 현재 상태 표를 참고해 같은 방식으로 고치세요.\""
        return
    fi
    if (( ${#line} > 200 )) || [[ $line == *[[:cntrl:]]* ]]; then
        line='# 주의! 경로를 안전하게 표시할 수 없어 직접 확인이 필요합니다.'
    fi
    cce_json_quote "$line" quoted
    cce_lines+=("$quoted")
}

# 보고서의 대상과 메모는 원래 근거 키와 별도로 구성한다.
cce_label() {
    local key=$1 src=$2 option=${1##*.} meaning=${cce_criterion:-점검 항목}
    target=${src:-점검 대상}
    note=${meaning% 기준}
    case $key in
        privilege.root) target='점검 실행 권한'; note='관리자 권한으로 실행 여부' ;;
        check) target='점검 환경'; note='운영체제와 실행 인수' ;;
        service.listeners) target='수신 대기 포트'; note='서비스가 연결을 기다리는 포트' ;;
        service.active) target='실행 중인 서비스' ;;
        service.enabled) target='자동 시작 서비스' ;;
        ssh.permit_root_login) target='SSH root 로그인'; note='PermitRootLogin 적용값' ;;
        ssh.match_block) target='SSH 접속 예외'; note='Match 조건별 root 로그인 허용 여부' ;;
        ssh.service) target='SSH 서비스' ;;
        telnet.*) target='Telnet 서비스'; note="root 접속 제한 · $3" ;;
        *.pwquality.*|*.pwhistory.*)
            case $option in
                minlen) target='최소 비밀번호 길이' ;;
                dcredit) target='숫자 최소 개수' ;;
                ucredit) target='대문자 최소 개수' ;;
                lcredit) target='소문자 최소 개수' ;;
                ocredit) target='특수문자 최소 개수' ;;
                remember) target='비밀번호 재사용 제한' ;;
                enforce_for_root) target='root 계정 정책 적용' ;;
                control) target='PAM 필수 검사' ;;
                order) target='PAM 검사 순서' ;;
                *) target='PAM 비밀번호 모듈' ;;
            esac
            if [[ $key == *.pwquality.* ]]; then
                note="${key%%.*} · 비밀번호 복잡도(pam_pwquality) · $option"
            else
                note="${key%%.*} · 비밀번호 이력(pam_pwhistory) · $option"
            fi
            ;;
        login_defs.PASS_MAX_DAYS) target='비밀번호 최대 사용기간'; note='신규 계정 PASS_MAX_DAYS(일)' ;;
        login_defs.PASS_MIN_DAYS) target='비밀번호 최소 사용기간'; note='신규 계정 PASS_MIN_DAYS(일)' ;;
        shadow.*.aging) target=${key#shadow.}; target=${target%.aging}; note='기존 계정 비밀번호 변경 주기' ;;
        *.lock_module|*.faillock_authfail|*:deny)
            target="${key%%.*} 로그인 정책"
            note='연속 인증 실패 허용 횟수(deny)'
            [[ $key == *:deny ]] || note="계정 잠금 모듈 · $3" ;;
        metadata.file) note="$src 소유자·권한" ;;
        *.service|*.listener|*.listeners|*.unit|dos.*|ftp.*)
            target=${cce_title:-$src}; note="$src · $3" ;;
        *) [[ $3 == '점검 근거 확인' ]] || note="$note · $3" ;;
    esac
}

# 한글 종성과 숫자의 발음을 기준으로 주격 조사를 고른다.
cce_subject() {
    local last=${1: -1} point
    printf -v point '%d' "'$last"
    if (( point >= 44032 && point <= 55203 )); then
        if (( (point - 44032) % 28 )); then particle=이; else particle=가; fi
    else
        case $last in
            [013678]) particle=이 ;;
            [2459]) particle=가 ;;
            *) particle='(이)가' ;;
        esac
    fi
}

cce_reason() {
    local verdict=$1 summary=$2 i label names= shown=0 count=0 position=0 particle message detail
    local criterion=${cce_criterion:-점검 기준}
    local -A seen=()
    shift 2
    for i; do
        position=$((position + 1))
        cce_clip "${cce_targets[i]}" label
        [[ -n $label && ! ${seen[$label]+set} ]] || continue
        seen[$label]=1
        count=$((count + 1))
        # 생략 행 뒤에 숨는 대상은 문장에 넣지 않는다.
        if (( shown < 3 && shown + 1 == count && (${#cce_verdicts[@]} <= 30 || position <= 29)
              && ${#names} + ${#label} + (shown ? 2 : 0) <= 200 )); then
            names+="${names:+, }$label"
            shown=$((shown + 1))
        fi
    done
    if (( count > shown )); then names+=" 외 $((count - shown))개"; fi
    names=${names:-점검 대상}
    cce_subject "$names"
    case $verdict in
        fail) message="$names$particle ${criterion}을 어겨 취약입니다." ;;
        pass) message="$names$particle ${criterion}을 만족해 양호입니다." ;;
        manual)
            detail=$summary
            if (( $# )); then
                detail=${cce_expected[$1]}
                if [[ $detail == '점검 근거 확인' ]]; then detail=${cce_current[$1]}; fi
            fi
            cce_clip "${detail%.}" detail
            case ${cce_keys[${1:-0}]:-} in
                privilege.root) message='관리자 권한으로 다시 실행해 점검 결과를 확인하세요.' ;;
                service.listeners) message='수신 대기 포트와 해당 포트를 사용하는 서비스를 직접 확인하세요.' ;;
                *) message="$names 항목에서 ${criterion} 충족 여부를 직접 확인하세요(${detail%%. *})." ;;
            esac
            ;;
    esac
    cce_json_quote "${message:0:600}" explanation
}
