#!/usr/bin/env bash
# KISA U-55 FTP 계정 Shell 제한
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux || exit 2

readonly cce_title='FTP 계정 Shell 제한'

cce_check() {
    local entry rc shell result=fail
    entry=$(cce_cmd getent passwd ftp)
    rc=$?
    if (( rc == 2 )); then
        cce_record ftp.shell 'getent passwd ftp' 'ftp 계정 없음 또는 로그인 불가 셸' 'ftp 계정 없음' pass
        return
    fi
    if (( rc != 0 )) || [[ $entry == *$'\n'* || ! $entry =~ ^ftp(:[^:]*){6}$ ]]; then
        cce_manual ftp.shell 'getent passwd ftp' 'ftp 계정의 로그인 셸을 확인하지 못했습니다.'
        return
    fi
    shell=${entry##*:}
    case $shell in
        /bin/false|/usr/bin/false|/sbin/nologin|/usr/sbin/nologin|/bin/nologin|/usr/bin/nologin) result=pass ;;
    esac
    cce_record ftp.shell 'getent passwd ftp' 'false 또는 nologin' "${shell:-기본 로그인 셸}" "$result"
}

cce_run_check "$@"
