#!/usr/bin/env bash
# /fix/U-02-fix.sh
# U-02 조치: 비밀번호 정책과 배포판별 PAM 설정
#
# [순서] (1) 규칙 설정 -> (2) 기존 계정 사용 기간 적용과 비밀번호 변경 -> (3) 재점검
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-02-fix.sh --dry-run       (바꿀 내용만 보기)
#        sudo bash fix/U-02-fix.sh --apply          (정책 적용)
#        sudo bash fix/U-02-fix.sh --apply --config-only
#        sudo bash fix/U-02-fix.sh --apply --update-accounts --defer

CODE=U-02
TITLE='비밀번호 관리정책 설정'
GOAL='비밀번호 복잡성·이력·사용 기간 적용'
FIX_METADATA='{
  "mode": "auto",
  "description": "PAM과 신규 계정의 비밀번호 관리 정책을 적용합니다.",
  "impact": "새 비밀번호에 복잡성·이력 제한이 적용됩니다. 기존 계정 사용 기간 및 비밀번호 변경은 운영자 옵션이 필요합니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "config-only", "format": "flag", "description": "PAM과 신규 계정 기본값만 적용", "example": "--config-only", "required": false},
    {"name": "update-accounts", "format": "flag", "description": "기존 계정 정책을 대화형으로 변경", "example": "--update-accounts", "required": false},
    {"name": "defer", "format": "flag", "description": "기존 계정의 다음 로그인 때 변경 요청", "example": "--defer", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

source "$FIX_DIR/fix_pam.sh" || exit 3

QUALITY=$ETC/security/pwquality.conf     # 복잡성 규칙
HISTORY=$ETC/security/pwhistory.conf     # 지난 비밀번호 기억
LOGIN=$ETC/login.defs                    # 새 계정의 사용 기간
TARGET="$QUALITY, $HISTORY, $LOGIN, authselect"
APPLY_ACCOUNTS=0
DEFER=0
FEATURE_ADDED=0
PLAN=()          # "파일|키|새줄"

fix_option() {
    case "$1" in
        --config-only) APPLY_ACCOUNTS=0 ;;
        --update-accounts) APPLY_ACCOUNTS=1 ;;
        --defer) DEFER=1; APPLY_ACCOUNTS=1 ;;
        *) die "알 수 없는 옵션: $1" ;;
    esac
}

# 설정 파일의 마지막 값 (값 없는 옵션은 yes)
conf_get() {
    awk -v key="$1" '
        { sub(/#.*/, ""); gsub(/=/, " ") }
        $1 == key { val = (NF > 1 ? $2 : "yes") }
        END { if (val != "") print val }' "$2"
}

# 값이 기준 범위를 벗어날 때만 계획에 추가 (더 강한 기존 값은 유지)
need_range() {   # 파일 키 최솟값 최댓값 새줄
    local value
    value=$(conf_get "$2" "$1")
    if [[ $value =~ ^-?[0-9]+$ ]] && (( value >= $3 && value <= $4 )); then return 0; fi
    PLAN+=("$1|$2|$5"); CHANGES+=("${1##*/}: $5")
}
need_flag() { [[ -n $(conf_get "$2" "$1") ]] || { PLAN+=("$1|$2|$2"); CHANGES+=("${1##*/}: $2"); }; }

# pwhistory 가 pam_unix 보다 위에 있는지
pwhistory_ordered() {
    awk '$1 == "password" && /pam_pwhistory\.so/ && !h { h=NR }
         $1 == "password" && /pam_unix\.so/ && !u { u=NR }
         END { exit !(h && u && h < u) }' "$1"
}

fix_plan() {
    local profile features key users path
    [[ -f $QUALITY && -f $LOGIN ]] || die 'pwquality.conf와 login.defs가 필요합니다.'
    export CCE_U02_CONFIG_ONLY=$((! APPLY_ACCOUNTS))
    pam_require_module pam_pwquality
    pam_require_module pam_pwhistory
    ENABLE_FEATURE=0
    if pam_is_debian; then
        command -v pam-auth-update >/dev/null || die 'pam-auth-update가 필요합니다.'
        PAM_BACKEND=debian
        path=$ETC/pam.d/common-password
        [[ -f $path ]] || die 'common-password가 필요합니다.'
        if ! grep -Eq '^[[:space:]]*password.*pam_pwquality\.so' "$path"; then
            pam_profile cce-pwquality 1024 Primary Password 'requisite pam_pwquality.so retry=3'
        fi
        if ! grep -Eq '^[[:space:]]*password.*pam_pwhistory\.so' "$path"; then
            pam_profile cce-pwhistory 900 Primary Password 'required pam_pwhistory.so use_authtok enforce_for_root remember=4'
        fi
    elif command -v authselect >/dev/null 2>&1; then
        authselect check >&2 || die 'authselect 설정이 유효하지 않습니다.'
        read -r profile features <<< "$(authselect current --raw)"
        [[ -n $profile ]] || die 'authselect 프로필 확인 실패'
        PAM_BACKEND=authselect
        if [[ " $features " != *' with-pwhistory '* ]]; then
            if authselect list-features "$profile" | grep -Fxq with-pwhistory; then
                ENABLE_FEATURE=1; CHANGES+=('authselect: with-pwhistory 켜기')
            else
                PAM_BACKEND=authselect-custom
                CHANGES+=('authselect: 현재 프로필을 복제해 pwhistory 규칙 추가')
            fi
        fi
    elif [[ ! -e $ETC/authselect/authselect.conf ]]; then
        PAM_BACKEND=standalone
        for path in "$ETC/pam.d/system-auth" "$ETC/pam.d/password-auth"; do
            [[ -f $path && ! -L $path ]] || die "일반 PAM 파일이 필요합니다: $path"
            if ! pwhistory_ordered "$path"; then CHANGES+=("$path: pwhistory 규칙 추가"); fi
        done
    else
        die 'authselect가 관리하는 설정에는 authselect가 필요합니다.'
    fi

    need_range "$QUALITY" minlen 8 999 'minlen = 8'
    for key in dcredit ucredit lcredit ocredit; do need_range "$QUALITY" "$key" -999 -1 "$key = -1"; done
    need_flag "$QUALITY" enforce_for_root
    if [[ $PAM_BACKEND == authselect || -f $HISTORY ]]; then
        [[ -f $HISTORY ]] || die 'pwhistory.conf가 필요합니다.'
        need_range "$HISTORY" remember 4 999 'remember = 4'
        need_flag "$HISTORY" enforce_for_root
    fi
    need_range "$LOGIN" PASS_MAX_DAYS 1 90 'PASS_MAX_DAYS 90'
    need_range "$LOGIN" PASS_MIN_DAYS 1 90 'PASS_MIN_DAYS 1'

    if (( APPLY_ACCOUNTS )); then
        users=$(awk -F: '$2 ~ /^\$/ { print $1 }' "$ETC/shadow" | paste -s -d ',' -)
        [[ -z $users ]] || CHANGES+=("기존 계정 사용 기간·비밀번호 확인: $users")
    fi
}

# 기존 줄을 지우고 새 줄을 파일 끝에 추가
set_line() {
    sed -i --follow-symlinks -E "/^[[:space:]]*$2([[:space:]=]|$)/d" "$1"
    sed -i --follow-symlinks -e '$a\' "$1"
    echo "$3" >> "$1"
}

# 기존 계정 처리. 계정 변경은 자동 복구하지 않아요.
apply_accounts() {
    local user hash x answer= today last ok
    local -a users=()
    while IFS=: read -r user hash x; do
        [[ $hash != \$* ]] || users+=("$user")
    done < "$ETC/shadow"
    (( ${#users[@]} )) || return 0
    if [[ ! -t 0 ]]; then log '[건너뜀] 대화형 터미널이 아니어서 계정을 변경하지 않음'; return; fi
    say "대상 계정: ${users[*]}"
    say '다른 터미널에 root 셸(sudo -i)을 열어 두었는지 확인하세요.'
    read -r -p '사용 기간 적용과 비밀번호 변경을 진행할까요? [y/N] ' answer || true
    [[ $answer =~ ^[Yy]$ ]] || { log '[건너뜀] 사용자가 계정 변경을 취소함'; return; }

    today=$(( $(date +%s) / 86400 ))     # 1970년부터 오늘까지 지난 날 수
    for user in "${users[@]}"; do
        # (가) 최소 1일, 최대 90일
        chage -m 1 -M 90 "$user" || { log "[실패] $user: 사용 기간 적용 실패"; continue; }
        # (나) 바꾼 지 90일이 지난 계정만 비밀번호 변경
        last=$(awk -F: -v u="$user" '$1 == u { print $3 }' "$ETC/shadow")
        if [[ -n $last ]] && (( last > 0 && today - last < 90 )); then
            log "[유지] $user: 비밀번호 변경일이 90일 이내"; continue
        fi
        if (( DEFER )); then
            if chage -d 0 "$user"; then log "[필요] $user: 다음 로그인 때 비밀번호를 바꿔야 함 (그 전까지 취약, cron 실패 가능)"
            else log "[실패] $user: 변경 강제 설정 실패"; fi
            continue
        fi
        say ""
        say "== $user 비밀번호 변경: 대/소문자, 숫자, 특수문자 포함 8자 이상 =="
        ok=0
        passwd "$user" >&2 && ok=1      # 비밀번호는 passwd 명령이 직접 입력받아요
        last=$(awk -F: -v u="$user" '$1 == u { print $3 }' "$ETC/shadow")
        if (( ok )) && [[ -n $last && $last != 0 ]]; then log "[완료] $user: 비밀번호 변경"
        else log "[필요] $user: 비밀번호 변경 미완료 (sudo passwd $user)"; fi
    done
}

fix_apply() {
    local item file key line name profile path
    local -a original
    for file in "$QUALITY" "$LOGIN"; do backup_file "$file"; done
    if [[ -f $HISTORY ]]; then backup_file "$HISTORY"; fi
    if [[ $PAM_BACKEND == debian ]]; then pam_backup_debian; fi
    if [[ $PAM_BACKEND == standalone ]]; then
        for name in system-auth password-auth; do
            path=$ETC/pam.d/$name
            if ! pwhistory_ordered "$path"; then backup_file "$path"; fi
        done
    fi
    APPLIED=1
    for item in "${PLAN[@]}"; do
        IFS='|' read -r file key line <<< "$item"
        set_line "$file" "$key" "$line"
    done
    case $PAM_BACKEND in
        debian) pam_apply_debian; pwhistory_ordered "$ETC/pam.d/common-password" || die 'PAM 이력 순서 확인 실패' ;;
        authselect|authselect-custom)
            if [[ $PAM_BACKEND == authselect-custom ]]; then
                profile=cce-u02-$BACKUP_ID
                read -r -a original < "$BACKUP/authselect-before"
                printf '%s\n' "$profile" > "$BACKUP/authselect-custom"
                authselect create-profile "$profile" --base-on "${original[0]}"
                path=/etc/authselect/custom/$profile
                printf '%s\n' "$BACKUP_ID" > "$path/.cce-backup-id"
                for name in system-auth password-auth; do pam_write_history "$path/$name"; done
                authselect select "custom/$profile" "${original[@]:1}"
            elif (( ENABLE_FEATURE )); then
                authselect enable-feature with-pwhistory >&2 || die '기능 켜기 실패'
            fi
            authselect check >&2 || die '적용 후 authselect 검사 실패' ;;
        standalone)
            for name in system-auth password-auth; do
                path=$ETC/pam.d/$name
                if ! pwhistory_ordered "$path"; then pam_write_history "$path"; fi
            done ;;
    esac
    (( ! APPLY_ACCOUNTS )) || apply_accounts
}

fix_main "$@"
