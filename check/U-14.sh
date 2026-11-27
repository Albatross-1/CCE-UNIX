#!/usr/bin/env bash
# U-14: root 홈, PATH 디렉터리 권한 및 PATH 설정 점검
# 읽기 전용 점검 스크립트

set -u

STATUS="PASS"
REASON_CODE="U14_OK"
SUMMARY="점검 기준을 확인함"
cce_facts=()

cce_fact() {
    (( $# == 5 )) || return 2
    cce_facts+=("$@")
}

cce_finish() {
    local filename=${0##*/}
    python3 - "${filename%.sh}" "$1" "$2" "$3" "${cce_facts[@]}" <<'PY'
import json
import sys

code, status, reason, summary, *values = sys.argv[1:]
fields = ("key", "source", "expected", "observed", "result")
width = len(fields)

if len(values) % width:
    raise SystemExit("잘못된 fact 데이터")

items = [
    dict(zip(fields, values[i:i + width]))
    for i in range(0, len(values), width)
]

print(json.dumps({
    "schema_version": 1,
    "code": code,
    "status": status,
    "reason_code": reason,
    "evidence": summary,
    "evidence_items": items,
}, ensure_ascii=False))
PY
}

mark_fail() {
    STATUS="FAIL"
    REASON_CODE="U14_VULNERABLE"
    SUMMARY="취약 기준에 해당하는 항목을 확인함"
}

mark_review() {
    if [[ "$STATUS" == "PASS" ]]; then
        STATUS="REVIEW"
        REASON_CODE="U14_REVIEW_REQUIRED"
        SUMMARY="자동 판정할 수 없어 수동 확인이 필요한 항목이 있음"
    fi
}

finish() {
    cce_finish "$STATUS" "$REASON_CODE" "$SUMMARY"

    case "$STATUS" in
        PASS) exit 0 ;;
        FAIL) exit 1 ;;
        REVIEW) exit 2 ;;
    esac
}

if [[ "$EUID" -ne 0 ]]; then
    cce_fact \
        "execution_privilege" \
        "EUID" \
        "root 권한으로 실행" \
        "현재 EUID=$EUID" \
        "REVIEW"
    STATUS="REVIEW"
    REASON_CODE="U14_REQUIRES_ROOT"
    SUMMARY="root 권한으로 다시 실행해야 함"
    finish
fi

record_directory_chain() {
    local key_prefix="$1"
    local dir="$2"
    local missing_result="$3"
    local canonical current part owner group mode perm
    local -a parts

    if [[ ! -d "$dir" ]]; then
        cce_fact \
            "${key_prefix}_directory" \
            "$dir" \
            "존재하며 소유자와 권한을 확인할 수 있음" \
            "디렉터리가 없거나 확인할 수 없음" \
            "$missing_result"

        if [[ "$missing_result" == "FAIL" ]]; then
            mark_fail
        else
            mark_review
        fi
        return
    fi

    canonical=$(readlink -m -- "$dir" 2>/dev/null) || {
        cce_fact \
            "${key_prefix}_canonical_path" \
            "$dir" \
            "경로를 정규화할 수 있음" \
            "경로 정규화 실패" \
            "REVIEW"
        mark_review
        return
    }

    current="/"
    IFS='/' read -r -a parts <<< "${canonical#/}"

    for part in "${parts[@]}"; do
        [[ -z "$part" ]] && continue
        current="${current%/}/$part"

        owner=$(stat -L -c '%U' -- "$current" 2>/dev/null || true)
        group=$(stat -L -c '%G' -- "$current" 2>/dev/null || true)
        mode=$(stat -L -c '%a' -- "$current" 2>/dev/null || true)

        if [[ -z "$mode" ]]; then
            cce_fact \
                "${key_prefix}_directory_${current}" \
                "$current" \
                "소유자와 권한을 확인할 수 있음" \
                "stat 확인 실패" \
                "REVIEW"
            mark_review
            continue
        fi

        perm=$((8#$mode))
        local_result="PASS"
        expected="root 소유이며 그룹·일반 사용자 쓰기 권한이 없어야 함"
        observed="owner=$owner group=$group mode=$mode"

        if [[ "$owner" != "root" ]]; then
            local_result="FAIL"
            mark_fail
        elif (( perm & 0002 )); then
            local_result="FAIL"
            mark_fail
        elif (( perm & 0020 )); then
            local_result="REVIEW"
            mark_review
        fi

        cce_fact \
            "${key_prefix}_directory_${current}" \
            "$current" \
            "$expected" \
            "$observed" \
            "$local_result"
    done
}

check_path() {
    local label="$1"
    local path="$2"
    local entry
    local index=0
    local last_index
    local -a entries

    if [[ -z "$path" ]]; then
        cce_fact \
            "${label}_path" \
            "$label" \
            "비어 있지 않은 PATH" \
            "PATH 값을 확인하지 못함" \
            "FAIL"
        mark_fail
        return
    fi

    cce_fact \
        "${label}_path" \
        "$label" \
        "절대 경로로 구성되고 현재 디렉터리가 앞이나 중간에 없어야 함" \
        "$path" \
        "PASS"

    if [[ "$path" == :* || "$path" == *: || "$path" == *::* ]]; then
        cce_fact \
            "${label}_empty_path_element" \
            "$label" \
            "빈 PATH 항목이 없어야 함" \
            "빈 PATH 항목이 있음" \
            "FAIL"
        mark_fail
    fi

    IFS=':' read -r -a entries <<< "$path"
    last_index=$((${#entries[@]} - 1))

    for entry in "${entries[@]}"; do
        if [[ -z "$entry" ]]; then
            ((index += 1))
            continue
        fi

        if [[ "$entry" == "." ]]; then
            if (( index == last_index )); then
                cce_fact \
                    "${label}_dot_position" \
                    "$label" \
                    "현재 디렉터리(.)는 PATH 맨 앞이나 중간에 없어야 함" \
                    "현재 디렉터리가 PATH 맨 끝에 있음" \
                    "PASS"
            else
                cce_fact \
                    "${label}_dot_position" \
                    "$label" \
                    "현재 디렉터리(.)는 PATH 맨 앞이나 중간에 없어야 함" \
                    "현재 디렉터리가 PATH 맨 앞이나 중간에 있음" \
                    "FAIL"
                mark_fail
            fi
            ((index += 1))
            continue
        fi

        if [[ "$entry" != /* ]]; then
            cce_fact \
                "${label}_relative_path_${index}" \
                "$label" \
                "절대 경로 사용" \
                "상대 경로: $entry" \
                "FAIL"
            mark_fail
            ((index += 1))
            continue
        fi

        record_directory_chain "${label}_entry_${index}" "$entry" "REVIEW"
        ((index += 1))
    done
}

# 시스템 식별 정보
cce_fact \
    "hostname" \
    "hostname" \
    "점검 대상 호스트 식별" \
    "$(hostname 2>/dev/null || printf '확인 실패')" \
    "PASS"

cce_fact \
    "checked_at" \
    "date -Is" \
    "점검 시각 기록" \
    "$(date -Is 2>/dev/null || date)" \
    "PASS"

# root 계정의 홈 디렉터리
root_entry=$(getent passwd root 2>/dev/null || true)
root_home=$(printf '%s\n' "$root_entry" | cut -d: -f6)

if [[ -z "$root_home" ]]; then
    cce_fact \
        "root_home" \
        "getent passwd root" \
        "root 홈 디렉터리가 설정되어 있어야 함" \
        "root 계정 정보를 확인하지 못함" \
        "FAIL"
    mark_fail
else
    record_directory_chain "root_home" "$root_home" "FAIL"
fi

# root 로그인 PATH
root_path=$(su - root -s /bin/bash -c 'printf "%s" "${PATH-}"' 2>/dev/null || true)

if [[ -z "$root_path" ]]; then
    cce_fact \
        "root_path" \
        "su - root 환경" \
        "root PATH 값을 확인할 수 있어야 함" \
        "root PATH 확인 실패" \
        "REVIEW"
    mark_review
else
    check_path "root" "$root_path"
fi

# sudo secure_path가 설정되어 확인 가능한 경우 추가 점검
sudo_path=$(sudo -n printenv PATH 2>/dev/null || true)

if [[ -n "$sudo_path" ]]; then
    check_path "sudo" "$sudo_path"
else
    cce_fact \
        "sudo_path" \
        "sudo -n printenv PATH" \
        "설정된 경우 경로를 확인" \
        "sudo PATH를 가져오지 못함" \
        "REVIEW"
    mark_review
fi

finish