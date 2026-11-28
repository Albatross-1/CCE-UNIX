#!/usr/bin/env bash
# /fix/U-03-fix.sh
# U-03 조치: 비밀번호를 10번 틀리면 계정 잠그기 (Rocky/RHEL 8 이상, authselect 사용)
#
# [바꾸는 것] faillock.conf 의 deny, unlock_time, silent + authselect 의 with-faillock
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-03-fix.sh --dry-run    (바꿀 내용만 보기)
#        sudo bash fix/U-03-fix.sh              (적용)
# [잠긴 계정 풀기] sudo faillock --user 계정 --reset

CODE=U-03
TITLE='계정 잠금 임계값 설정'
GOAL='로그인 실패 10회 이하에서 계정 잠금'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

CONF=$ETC/security/faillock.conf
TARGET="$CONF, authselect"
DENY=10              # 틀릴 수 있는 횟수 (KISA 기준 10회 이하)
UNLOCK_TIME=120      # 몇 초 뒤 자동으로 풀지 (설정이 없을 때만)
FEATURE_ADDED=0
PLAN=()

fix_undo() { (( ! FEATURE_ADDED )) || authselect disable-feature with-faillock >&2; }

conf_get() {
    awk -v key="$1" '
        { sub(/#.*/, ""); gsub(/=/, " ") }
        $1 == key { val = (NF > 1 ? $2 : "yes") }
        END { if (val != "") print val }' "$2"
}

# PAM 파일에 필요한 세 줄(preauth, authfail, account)이 있고 deny 값이 기준 안인지
pam_ok() {
    awk -v max="$DENY" '
        { sub(/#.*/, "") }
        !/pam_faillock\.so/ { next }
        $1 == "auth" && /preauth/  { p = 1 }
        $1 == "auth" && /authfail/ { f = 1 }
        $1 == "account"            { a = 1 }
        { for (i = 1; i <= NF; i++) if ($i ~ /^deny=/) {
              split($i, v, "="); if (v[2] !~ /^[0-9]+$/ || v[2] < 1 || v[2] > max + 0) bad = 1 } }
        END { exit !(p && f && a && !bad) }' "$1"
}

add_plan() { PLAN+=("$1|$2"); CHANGES+=("faillock.conf: $2"); }

fix_plan() {
    local profile features value
    command -v authselect >/dev/null 2>&1 || die 'authselect 없음: Rocky/RHEL 8 이상 전용이에요'
    [[ -f $CONF ]] || die "$CONF 없음"
    authselect check >&2 || die 'authselect 설정이 유효하지 않음 (PAM 파일을 직접 고쳤는지 확인)'
    read -r profile features <<< "$(authselect current --raw)"
    [[ -n $profile ]] || die 'authselect 프로필 확인 실패'
    if grep -qsE '^[^#]*pam_tally2?\.so' "$ETC/pam.d/system-auth" "$ETC/pam.d/password-auth"; then
        die '옛날 잠금 설정(pam_tally)이 남아 있어요: 겹치므로 직접 확인하세요'
    fi

    value=$(conf_get deny "$CONF")
    [[ $value =~ ^[0-9]+$ ]] && (( value >= 1 && value <= DENY )) || add_plan deny "deny = $DENY"
    [[ $(conf_get unlock_time "$CONF") =~ ^([0-9]+|never)$ ]] || add_plan unlock_time "unlock_time = $UNLOCK_TIME"
    [[ -n $(conf_get silent "$CONF") ]] || add_plan silent 'silent'

    ENABLE_FEATURE=0
    if [[ " $features " != *' with-faillock '* ]]; then
        authselect list-features "$profile" | grep -x 'with-faillock' >/dev/null ||
            die "$profile 프로필에 with-faillock 기능 없음: 커스텀 프로필 필요"
        ENABLE_FEATURE=1; CHANGES+=('authselect: with-faillock 켜기')
    fi
}

fix_apply() {
    local item key line name
    backup_file "$CONF"
    authselect current --raw > "$BACKUP/authselect.txt"
    APPLIED=1
    for item in "${PLAN[@]}"; do
        IFS='|' read -r key line <<< "$item"
        sed -i --follow-symlinks -E "/^[[:space:]]*$key([[:space:]=]|$)/d" "$CONF"
        sed -i --follow-symlinks -e '$a\' "$CONF"
        echo "$line" >> "$CONF"
    done
    if (( ENABLE_FEATURE )); then
        authselect enable-feature with-faillock >&2 || die '기능 켜기 실패'
        FEATURE_ADDED=1
    fi
    authselect check >&2 || die '적용 후 authselect 검사 실패'
    for name in system-auth password-auth; do
        pam_ok "$ETC/pam.d/$name" || die "$name 의 pam_faillock 적용 또는 deny 값 확인 실패"
    done
}

fix_main "$@"
