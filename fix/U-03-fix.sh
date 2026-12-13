#!/usr/bin/env bash
# /fix/U-03-fix.sh
# U-03 조치: 비밀번호를 10번 틀리면 계정 잠그기 (Debian·Ubuntu는 pam-auth-update, RPM 계열은 authselect 또는 PAM 파일)
#
# [바꾸는 것] faillock.conf 의 deny, unlock_time, silent + PAM 잠금 설정
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-03-fix.sh --dry-run    (바꿀 내용만 보기)
#        sudo bash fix/U-03-fix.sh --apply --accept-access-impact
# [잠긴 계정 풀기] sudo faillock --user 계정 --reset

CODE=U-03
TITLE='계정 잠금 임계값 설정'
GOAL='로그인 실패 10회 이하에서 계정 잠금'
FIX_METADATA='{
  "mode": "auto",
  "description": "PAM의 faillock 임계값을 설정합니다.",
  "impact": "인증 실패가 누적되면 계정 로그인이 잠길 수 있습니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

source "$FIX_DIR/fix_pam.sh" || exit 3

CONF=$ETC/security/faillock.conf
TARGET="$CONF, authselect"
DENY=10              # 틀릴 수 있는 횟수 (KISA 기준 10회 이하)
UNLOCK_TIME=120      # 몇 초 뒤 자동으로 풀지 (설정이 없을 때만)
PLAN=()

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

DIRECT_STACKS=()

# sufficient 인증 성공 시 authfail을 건너뛰고 account에서 실패 기록을 초기화한다.
render_direct_stack() {
    awk '
        $1 == "auth" && !pre++ { print "auth required pam_faillock.so preauth silent" }
        $1 == "auth" && $2 == "sufficient" && $3 == "pam_unix.so" { unix_ok = 1 }
        $1 == "auth" && $2 == "required" && $3 == "pam_deny.so" && unix_ok {
            print "auth [default=die] pam_faillock.so authfail"
            fail++
        }
        $1 == "account" && !acct++ { print "account required pam_faillock.so" }
        { print }
        END { if (fail != 1 || !acct) exit 1 }
    ' "$1"
}

fix_plan() {
    local profile features value path
    local -a stacks
    [[ -f $CONF ]] || die "$CONF 없음"
    pam_require_module pam_faillock
    ENABLE_FEATURE=0
    if pam_is_debian; then
        command -v pam-auth-update >/dev/null || die 'pam-auth-update가 필요합니다.'
        PAM_BACKEND=debian
        stacks=("$ETC/pam.d/common-auth")
    elif command -v authselect >/dev/null; then
        PAM_BACKEND=authselect
        authselect check >&2 || die 'authselect 설정이 유효하지 않습니다.'
        read -r profile features <<< "$(authselect current --raw)"
        [[ -n $profile ]] || die 'authselect 프로필 확인 실패'
        stacks=("$ETC/pam.d/system-auth" "$ETC/pam.d/password-auth")
    elif (source /etc/os-release && [[ " $ID ${ID_LIKE:-} " =~ " "(rhel|fedora|amzn|centos)" " ]]); then
        PAM_BACKEND=direct
        stacks=("$ETC/pam.d/system-auth" "$ETC/pam.d/password-auth")
        TARGET="$CONF, ${stacks[*]}"
    else
        die '지원하지 않는 PAM 환경입니다.'
    fi
    for path in "${stacks[@]}"; do [[ -f $path ]] || die "PAM 스택이 없습니다: $path"; done
    if grep -qsE '^[^#]*pam_tally2?\.so' "${stacks[@]}"; then
        die '옛날 잠금 설정(pam_tally)이 남아 있어요: 겹치므로 직접 확인하세요'
    fi

    value=$(conf_get deny "$CONF")
    [[ $value =~ ^[0-9]+$ ]] && (( value >= 1 && value <= DENY )) || add_plan deny "deny = $DENY"
    [[ $(conf_get unlock_time "$CONF") =~ ^([0-9]+|never)$ ]] || add_plan unlock_time "unlock_time = $UNLOCK_TIME"
    [[ -n $(conf_get silent "$CONF") ]] || add_plan silent 'silent'

    if [[ $PAM_BACKEND == debian ]]; then
        if ! grep -Eq '^[[:space:]]*auth.*pam_faillock\.so' "${stacks[0]}"; then
            pam_profile cce-faillock-preauth 1024 Primary Auth 'requisite pam_faillock.so preauth silent'
            pam_profile cce-faillock-authfail 0 Primary Auth '[default=die] pam_faillock.so authfail'
            pam_profile cce-faillock-authsucc 0 Additional Auth 'required pam_faillock.so authsucc'
        fi
    elif [[ $PAM_BACKEND == direct ]]; then
        for path in "${stacks[@]}"; do
            [[ ! -L $path ]] || die "PAM 링크는 직접 수정할 수 없습니다: $path"
            pam_ok "$path" && continue
            if grep -Eq '^[^#]*pam_faillock[.]so' "$path"; then
                die "기존 pam_faillock 설정을 확인하세요: $path"
            fi
            render_direct_stack "$path" >/dev/null || die "지원하지 않는 PAM 구성: $path"
            DIRECT_STACKS+=("$path")
            CHANGES+=("$path: pam_faillock 추가")
        done
    elif [[ " $features " != *' with-faillock '* ]]; then
        authselect list-features "$profile" | grep -Fxq with-faillock ||
            die "$profile 프로필이 with-faillock 기능을 지원해야 합니다."
        ENABLE_FEATURE=1; CHANGES+=('authselect: with-faillock 켜기')
    fi
}

fix_apply() {
    local item key line name path
    backup_file "$CONF"
    for path in "${DIRECT_STACKS[@]}"; do backup_file "$path"; done
    if [[ $PAM_BACKEND == debian ]]; then pam_backup_debian; fi
    APPLIED=1
    for item in "${PLAN[@]}"; do
        IFS='|' read -r key line <<< "$item"
        sed -i --follow-symlinks -E "/^[[:space:]]*$key([[:space:]=]|$)/d" "$CONF"
        sed -i --follow-symlinks -e '$a\' "$CONF"
        echo "$line" >> "$CONF"
    done
    if [[ $PAM_BACKEND == debian ]]; then
        pam_apply_debian
        return
    fi
    if [[ $PAM_BACKEND == direct ]]; then
        for path in "${DIRECT_STACKS[@]}"; do
            make_temp "$path.XXXXXXXX"
            cp -p -- "$path" "$REPLY"
            render_direct_stack "$path" > "$REPLY"
            pam_ok "$REPLY" || die "PAM 설정 검증 실패: $path"
            replace_file "$REPLY" "$path"
        done
        return
    fi
    if (( ENABLE_FEATURE )); then
        authselect enable-feature with-faillock >&2 || die '기능 켜기 실패'
    fi
    authselect check >&2 || die '적용 후 authselect 검사 실패'
    for name in system-auth password-auth; do
        pam_ok "$ETC/pam.d/$name" || die "$name 의 pam_faillock 적용 또는 deny 값 확인 실패"
    done
}

fix_main "$@"
