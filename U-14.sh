#!/usr/bin/env bash
# U-14: root 홈, PATH 디렉터리 권한 및 PATH 설정 점검
# 읽기 전용 점검 스크립트

STATUS="PASS"

fail() {
    echo "[FAIL] $1"
    STATUS="FAIL"
}

review() {
    echo "[REVIEW] $1"
    [[ "$STATUS" == "PASS" ]] && STATUS="REVIEW"
}

check_dir_chain() {
    local label="$1"
    local dir="$2"
    local canonical current part owner group mode
    local -a parts

    echo "  경로 권한 확인: $label ($dir)"

    if [[ ! -d "$dir" ]]; then
        review "디렉터리가 없거나 확인할 수 없음: $dir"
        return
    fi

    canonical=$(readlink -m -- "$dir")
    current="/"
    IFS='/' read -r -a parts <<< "${canonical#/}"

    for part in "${parts[@]}"; do
        [[ -z "$part" ]] && continue
        current="${current%/}/$part"

        owner=$(stat -c '%U' -- "$current" 2>/dev/null)
        group=$(stat -c '%G' -- "$current" 2>/dev/null)
        mode=$(stat -c '%a' -- "$current" 2>/dev/null)

        if [[ -z "$mode" ]]; then
            review "권한 확인 실패: $current"
            continue
        fi

        printf "    %s owner=%s group=%s mode=%s\n" \
            "$current" "$owner" "$group" "$mode"

        if [[ "$owner" != "root" ]]; then
            fail "root 소유가 아닌 디렉터리: $current"
        fi

        if (( (8#$mode & 0002) != 0 )); then
            fail "모든 사용자 쓰기 권한이 있음: $current"
        elif (( (8#$mode & 0020) != 0 )); then
            review "그룹 쓰기 권한이 있음. 해당 그룹이 관리자 전용인지 확인: $current ($group)"
        fi
    done
}

check_path() {
    local label="$1"
    local path="$2"
    local entry
    local -a entries

    echo "  $label: $path"

    if [[ -z "$path" ]]; then
        fail "$label 값을 가져오지 못함"
        return
    fi

    if [[ "$path" == :* || "$path" == *: || "$path" == *::* ]]; then
        fail "$label 에 빈 경로 요소가 있음"
    fi

    IFS=':' read -r -a entries <<< "$path"

    for entry in "${entries[@]}"; do
        if [[ -z "$entry" ]]; then
            continue
        fi

        if [[ "$entry" == "." || "$entry" != /* ]]; then
            fail "$label 에 현재 디렉터리 또는 상대 경로가 있음: $entry"
            continue
        fi

        check_dir_chain "$label 항목" "$entry"
    done
}

if [[ "$EUID" -ne 0 ]]; then
    echo "root 권한으로 실행해야 합니다: sudo bash U-14.sh"
    exit 2
fi

echo "=== U-14 점검 시작 ==="
date
hostname

root_home=$(getent passwd root | cut -d: -f6)
root_path=$(su - root -s /bin/bash -c 'printf "%s" "$PATH"' 2>/dev/null)
sudo_path=$(sudo -n printenv PATH 2>/dev/null)

echo "=== root 홈 디렉터리 ==="
check_dir_chain "root 홈" "$root_home"

echo "=== root 로그인 PATH ==="
check_path "root PATH" "$root_path"

echo "=== sudo 실행 PATH ==="
if [[ -n "$sudo_path" ]]; then
    check_path "sudo PATH" "$sudo_path"
else
    review "sudo PATH를 가져오지 못함"
fi

echo "=== 최종 판정: $STATUS ==="
[[ "$STATUS" == "FAIL" ]] && exit 1
[[ "$STATUS" == "REVIEW" ]] && exit 2
exit 0