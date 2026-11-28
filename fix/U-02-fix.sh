#!/usr/bin/env bash
# /fix/U-02-fix.sh
# U-02 조치: 비밀번호 규칙 설정 (Rocky/RHEL 8 이상, authselect 사용)
#
# [순서] (1) 규칙 설정 -> (2) 기존 계정 사용 기간 적용과 비밀번호 변경 -> (3) 재점검
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-02-fix.sh --dry-run       (바꿀 내용만 보기)
#        sudo bash fix/U-02-fix.sh                 (전체 적용)
#        sudo bash fix/U-02-fix.sh --config-only   (규칙만 설정, 계정은 그대로)
#        sudo bash fix/U-02-fix.sh --defer         (비밀번호는 다음 로그인 때 바꾸게 하기)

CODE=U-02
TITLE='비밀번호 관리정책 설정'
GOAL='비밀번호 복잡성·이력·사용 기간 적용'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

QUALITY=$ETC/security/pwquality.conf     # 복잡성 규칙
HISTORY=$ETC/security/pwhistory.conf     # 지난 비밀번호 기억
LOGIN=$ETC/login.defs                    # 새 계정의 사용 기간
TARGET="$QUALITY, $HISTORY, $LOGIN, authselect"
APPLY_ACCOUNTS=1
DEFER=0
FEATURE_ADDED=0
PLAN=()          # "파일|키|새줄"

fix_option() {
    case "$1" in
        --config-only) APPLY_ACCOUNTS=0 ;;
        --defer) DEFER=1 ;;
        *) die "알 수 없는 옵션: $1" ;;
    esac
}

# 파일 복구 말고 되돌릴 작업: 켰던 기능 다시 끄기
fix_undo() { (( ! FEATURE_ADDED )) || authselect disable-feature with-pwhistory >&2; }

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
    local profile features key users
    [[ -f $QUALITY ]] || die "$QUALITY 없음"
    [[ -f $LOGIN ]] || die "$LOGIN 없음"
    [[ -f $HISTORY ]] || die "$HISTORY 없음: pam 이 설정 파일을 지원하는지 확인하세요"
    command -v authselect >/dev/null 2>&1 || die 'authselect 없음: Rocky/RHEL 8 이상 전용이에요'
    rpm -ql pam | grep -x '/etc/security/pwhistory.conf' >/dev/null || die 'pam 패키지가 pwhistory.conf 를 지원하지 않음'
    authselect check >&2 || die 'authselect 설정이 유효하지 않음'
    read -r profile features <<< "$(authselect current --raw)"
    [[ -n $profile ]] || die 'authselect 프로필 확인 실패'

    need_range "$QUALITY" minlen 8 999 'minlen = 8'
    for key in dcredit ucredit lcredit ocredit; do need_range "$QUALITY" "$key" -999 -1 "$key = -1"; done
    need_flag "$QUALITY" enforce_for_root
    need_range "$HISTORY" remember 4 999 'remember = 4'
    need_flag "$HISTORY" enforce_for_root
    need_range "$LOGIN" PASS_MAX_DAYS 1 90 'PASS_MAX_DAYS 90'
    need_range "$LOGIN" PASS_MIN_DAYS 1 90 'PASS_MIN_DAYS 1'

    ENABLE_FEATURE=0
    if [[ " $features " != *' with-pwhistory '* ]]; then
        authselect list-features "$profile" | grep -x 'with-pwhistory' >/dev/null ||
            die "$profile 프로필에 with-pwhistory 기능 없음: 커스텀 프로필 필요"
        ENABLE_FEATURE=1; CHANGES+=('authselect: with-pwhistory 켜기')
    fi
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
    local item file key line name
    for file in "$QUALITY" "$HISTORY" "$LOGIN"; do backup_file "$file"; done
    cp -p "$ETC/shadow" "$BACKUP/shadow.reference"     # 참고용 (자동 복구 안 함)
    APPLIED=1
    for item in "${PLAN[@]}"; do
        IFS='|' read -r file key line <<< "$item"
        set_line "$file" "$key" "$line"
    done
    if (( ENABLE_FEATURE )); then
        authselect enable-feature with-pwhistory >&2 || die '기능 켜기 실패'
        FEATURE_ADDED=1
    fi
    authselect check >&2 || die '적용 후 authselect 검사 실패'
    for name in system-auth password-auth; do
        pwhistory_ordered "$ETC/pam.d/$name" || die "$name 에 pam_pwhistory 적용 확인 실패"
    done
    # 여기까지 확인한 규칙 설정은 확정. 이후 계정 작업에서 문제가 생겨도 되돌리지 않아요.
    APPLIED=0 COMMITTED=1
    (( ! APPLY_ACCOUNTS )) || apply_accounts
}

fix_main "$@"
