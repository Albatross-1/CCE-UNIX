#!/usr/bin/env bash
# KISA 2026 U-53. Ubuntu/Rocky의 단일 vsftpd 서비스와 로컬 TCP 21번을 점검합니다.
set -euo pipefail

# 배너에 사용하기로 한 안내 문구가 다르면 이 값에 반영합니다.
readonly APPROVED_GREETING='220 Authorized access only.'

report() {
    printf 'U-53\t%s\n' "$1"
}

unverified() {
    printf 'U-53\t미확인\t%s\n' "$1" >&2
    exit 1
}

(( EUID == 0 )) || unverified 'sudo bash U-53.sh로 실행하세요.'

unit=$(systemctl show vsftpd.service -p LoadState -p ActiveState -p UnitFileState) ||
    unverified 'vsftpd 서비스 상태를 조회하지 못했습니다.'

listeners=$(ss -H -ltnp | awk '$4 ~ /:(21|990)$/ || /"(vsftpd|proftpd|pure-ftpd)(-[[:alnum:]_-]+)?"/') ||
    unverified 'TCP 리스너를 조회하지 못했습니다.'

if [[ -z "$listeners" ]] && grep -Fxq 'ActiveState=inactive' <<<"$unit" &&
    grep -Eqx 'LoadState=not-found|UnitFileState=(disabled|masked|masked-runtime)' <<<"$unit"; then
    report '양호'
    exit 0
fi

grep -Fxq 'ActiveState=active' <<<"$unit" ||
    unverified 'vsftpd의 가동 상태와 FTP 리스너를 직접 확인하세요.'
[[ "$listeners" != *$'\n'* && "$listeners" == *'"vsftpd"'* ]] ||
    unverified '단일 vsftpd 리스너를 찾지 못했습니다.'

read -r _ _ _ local_address _ <<<"$listeners"
case "$local_address" in
    127.0.0.1:21|0.0.0.0:21)
        loopback=127.0.0.1
        ;;
    '[::1]:21'|'[::]:21'|'*:21')
        loopback=::1
        ;;
    *)
        unverified '로컬에서 접근 가능한 TCP 21번에 vsftpd가 바인딩되어 있는지 확인하세요.'
        ;;
esac

# 로그인 전 첫 응답 한 줄을 읽습니다.
greeting=$(timeout 3 bash -c '
    IFS= read -r -n 513 line <"/dev/tcp/$1/21" && printf "%s" "$line"
' _ "$loopback") || unverified 'FTP 배너를 읽지 못했습니다.'
(( ${#greeting} < 513 )) || unverified 'FTP 배너가 조회 길이 제한을 넘었습니다.'
greeting=${greeting%$'\r'}
[[ "$greeting" == '220 '* ]] || unverified '한 줄짜리 FTP 220 응답을 확인하지 못했습니다.'

if [[ "${greeting,,}" == *vsftpd* ]]; then
    report '취약'
elif [[ "$greeting" == "$APPROVED_GREETING" ]]; then
    report '양호'
else
    unverified '승인 문구와 다른 배너입니다. 응답의 노출 정보를 직접 확인하세요.'
fi
