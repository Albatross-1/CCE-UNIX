#!/usr/bin/env bash
# KISA U-67 로그 디렉터리 소유자 및 권한 설정
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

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
