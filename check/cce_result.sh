cce_facts=()
cce_targets=() cce_sources=() cce_expected=() cce_current=() cce_verdicts=()
cce_lines=()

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
    local target=${1:-$2}
    [[ $2 != /* ]] || target=$2
    cce_targets+=("$target")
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
    local names= shown=0 criterion= message total mixed=false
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
    if [[ $verdict == fail && ${#cce_lines[@]} != 0 && ${cce_verdicts[*]} != *manual* ]]; then
        printf -v snippet '{"language":"shell","title":"파일 소유자 및 권한 설정","lines":[%s]}' "${cce_lines[*]}"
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
        cce_clip "${cce_sources[i]}" note
        decisive=false
        if (( ${#rows[@]} < total )); then
            decisive=true
            if (( shown )) && [[ $criterion != "$expected" ]]; then mixed=true; fi
            if (( shown == 0 )); then
                names=$target shown=1 criterion=$expected
            elif (( shown < 3 && shown == ${#rows[@]} && ${#names} + ${#target} + 2 <= 200 )); then
                names+=", $target"
                shown=$((shown + 1))
            fi
        fi
        cce_json_quote "$target" target
        cce_json_quote "$current" current
        cce_json_quote "$expected" expected
        cce_json_quote "$note" note
        printf -v row '{"target":%s,"current":%s,"expected":%s,"ok":%s,"decisive":%s,"note":%s}' \
            "$target" "$current" "$expected" "$ok" "$decisive" "$note"
        rows+=("$row")
    done
    if (( total > shown )); then names+=" 외 $((total - shown))개"; fi
    if [[ $1 == pass ]]; then
        message="${names:-점검 대상}이(가) 기준(${criterion:-점검 조건})을 충족해 양호입니다."
    elif [[ $verdict == fail ]]; then
        if [[ $mixed == true ]]; then
            message="${names}이(가) 각 항목의 기준을 어겨 취약입니다."
        else
            message="${names}이(가) 기준($criterion)을 어겨 취약입니다."
        fi
    else
        if [[ $criterion == '점검 근거 확인' || -z $criterion ]]; then
            cce_clip "$2" criterion
            if (( total )); then cce_clip "${cce_current[primary[0]]}" criterion; fi
        fi
        message="${names:-점검 대상}의 상태를 직접 확인하세요(${criterion%.})."
    fi
    cce_json_quote "${message:0:600}" explanation
}
