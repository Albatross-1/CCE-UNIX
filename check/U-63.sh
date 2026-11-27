#!/usr/bin/env bash
# KISA U-63 sudo 명령어 접근 관리
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

readonly cce_title='sudo 명령어 접근 관리'

cce_check() {
    local path=/etc/sudoers expected='일반 파일, UID 0, 권한 0640 이하' metadata uid mode result=fail
    if [[ -L $path ]]; then
        cce_record sudoers.permissions "$path" "$expected" '심볼릭 링크' fail
        return
    fi
    if [[ ! -e $path ]]; then
        if command -v sudo >/dev/null 2>&1 || [[ -e /usr/bin/sudo ]]; then
            cce_record sudoers.permissions "$path" "$expected" 'sudoers 파일 없음' fail
        else
            cce_record sudoers.permissions "$path" "$expected" 'sudo 미설치' pass
        fi
        return
    fi
    if [[ ! -f $path ]]; then
        cce_record sudoers.permissions "$path" "$expected" '일반 파일 아님' fail
        return
    fi
    if ! metadata=$(cce_cmd stat -c '%u %a' -- "$path"); then
        cce_manual sudoers.permissions "$path" '파일 속성을 조회하지 못했습니다.'
        return
    fi
    read -r uid mode <<< "$metadata"
    if cce_mode_ok "$uid" "$mode" 640; then result=pass; fi
    cce_record sudoers.permissions "$path" "$expected" "uid=$uid, 권한=$mode" "$result"
}

cce_run_check "$@"
