#!/usr/bin/env bash
# /fix/U-11-fix.sh
# U-11 조치: 로그인이 필요 없는 계정의 shell 을 nologin 으로 바꾸기
#
# [대상] daemon, bin, sys, adm 같은 목록의 계정 중 로그인 shell 이 있는 계정
#        업무상 로그인이 필요하면 --skip 계정 으로 빼야함.
# [실행] sudo bash fix/U-11-fix.sh --dry-run
#        sudo bash fix/U-11-fix.sh

CODE=U-11
TITLE='로그인 불필요 계정의 shell 제한'
GOAL='대상 계정의 shell 을 nologin 으로 변경'
FIX_METADATA='{
  "mode": "manual",
  "description": "대상 시스템 계정의 로그인 셸을 nologin 등으로 변경합니다.",
  "impact": "서비스 계정의 로그인이나 기존 셸에 의존하는 작업이 중단될 수 있습니다. 필요한 계정을 검토하고 제외하세요.",
  "consent_flag": null,
  "inputs": [
    {"name": "skip", "format": "account-name", "description": "로그인 셸을 유지할 계정", "example": "svc_app", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/passwd
TARGETS=' daemon bin sys adm listen nobody nobody4 noaccess diag operator games gopher '
SKIP=' '
USERS=()
NOLOGIN=

fix_option() {
    [[ $1 == --skip && $# -ge 2 ]] || die '사용법: [--dry-run] [--skip 계정]...'
    SKIP="$SKIP$2 "; OPTION_USED=2
}

field() { U="$1" awk -F: -v n="$2" '$1 == ENVIRON["U"] { print $n; exit }' "$ETC/passwd"; }

fix_plan() {
    local user pw uid gid gecos home shell path
    [[ -f $ETC/passwd ]] || die "$ETC/passwd 없음"
    for path in ${NOLOGIN_PATHS:-/sbin/nologin /usr/sbin/nologin /bin/false /usr/bin/false}; do
        [[ ! -x $path ]] || { NOLOGIN=$path; break; }
    done
    while IFS=: read -r user pw uid gid gecos home shell || [[ -n $user ]]; do
        [[ -n $user && $TARGETS == *" $user "* && $SKIP != *" $user "* ]] || continue
        case "$shell" in /bin/false|/usr/bin/false|/sbin/nologin|/usr/sbin/nologin) continue ;; esac
        [[ $uid != 0 ]] || die "$user 의 UID 가 0: U-05 를 먼저 조치"
        USERS+=("$user")
        CHANGES+=("$user: shell ${shell:-빈 값} -> ${NOLOGIN:-nologin}")
    done < "$ETC/passwd"
    (( ${#USERS[@]} )) || return 0
    [[ -n $NOLOGIN ]] || die 'nologin 또는 false 실행 파일 없음'
    command -v usermod >/dev/null 2>&1 || die 'usermod 명령 없음'
}

fix_apply() {
    local user
    backup_file "$ETC/passwd"
    [[ ! -f $ETC/shadow ]] || backup_file "$ETC/shadow"
    APPLIED=1
    for user in "${USERS[@]}"; do
        usermod -s "$NOLOGIN" "$user" >&2 || die "usermod 실패: $user"
        [[ $(field "$user" 7) == "$NOLOGIN" ]] || die "변경 확인 실패: $user"
    done
}

fix_main "$@"
