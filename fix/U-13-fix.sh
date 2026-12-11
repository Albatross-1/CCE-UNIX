#!/usr/bin/env bash
# /fix/U-13-fix.sh
# U-13 조치: 비밀번호를 안전한 방식(SHA-512)으로 저장하게 만들기
#
# [순서] (1) 설정 바꾸기 -> (2) 약한 암호문을 쓰는 계정의 비밀번호 다시 만들기 -> (3) 재점검
#        설정만 바꾸면 옛날 암호문은 그대로. 비밀번호를 새로 입력해야 바뀜.
# [바꾸는 것] login.defs 의 ENCRYPT_METHOD, PAM 의 pam_unix.so 방식 (약할 때만)
#             이미 안전한 값(SHA-256, SHA-512, yescrypt)은 그대로 둬요.
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-13-fix.sh --dry-run       (바꿀 내용만 보기)
#        sudo bash fix/U-13-fix.sh                 (설정 + 계정별로 y/N 질문)
#        sudo bash fix/U-13-fix.sh --config-only   (설정만, 계정은 그대로)

CODE=U-13
TITLE='안전한 비밀번호 암호화 알고리즘 사용'
GOAL='SHA-2 이상 암호화 알고리즘 적용'
FIX_METADATA='{
  "mode": "manual",
  "description": "비밀번호 해시 정책을 강화하고 약한 해시 계정의 재설정을 확인합니다.",
  "impact": "계정 비밀번호를 재설정하면 기존 자격 증명을 사용하는 로그인이나 서비스가 영향을 받을 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "config-only", "format": "flag", "description": "계정 비밀번호를 재설정하지 않고 설정만 변경", "example": "--config-only", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

LOGIN=$ETC/login.defs
SHADOW=$ETC/shadow
TARGET="$LOGIN, $ETC/pam.d"
APPLY_ACCOUNTS=1
FIX_LOGIN=0
PAM_FILES=()             # 고쳐야 하는 PAM 파일
WEAK=()                  # 약한 암호문을 쓰는 계정
CONFIG_CHANGES=()        # 설정 변경 목록

fix_option() {
    [[ $1 == --config-only ]] || die "알 수 없는 옵션: $1"
    APPLY_ACCOUNTS=0
}

# 안전한 암호문인지 ($5$=SHA-256, $6$=SHA-512, $y$=yescrypt)
safe_hash() { [[ $1 == '$5$'?* || $1 == '$6$'?* || $1 == '$y$'?* ]]; }
hash_of() { U="$1" awk -F: '$1 == ENVIRON["U"] { print $2; exit }' "$SHADOW"; }

# PAM 파일에 고칠 줄이 있는지: pam_unix password 줄에 안전한 방식이 없으면 True
pam_weak() {
    awk '{ sub(/#.*/, "") }
        ($1 == "password" || $1 == "-password") && /pam_unix\.so/ {
            m = ""
            for (i = 2; i <= NF; i++) if ($i ~ /^(md5|bigcrypt|sha256|sha512|blowfish|gost_yescrypt|yescrypt)$/) m = $i
            if (m !~ /^(sha256|sha512|yescrypt)$/) bad = 1
        }
        END { exit !bad }' "$1"
}

# 약한 방식 단어를 지우고 sha512 를 넣은 새 내용 출력 (다른 줄은 그대로)
pam_rewrite() {
    awk '{
        code = $0; note = ""; p = index($0, "#")
        if (p) { code = substr($0, 1, p - 1); note = substr($0, p) }      # 줄 끝 설명(주석)은 보존
        if (code ~ /^[[:space:]]*-?password[[:space:]].*pam_unix\.so/ &&
            code !~ /[[:space:]](sha256|sha512|yescrypt)([[:space:]]|$)/) {
            gsub(/[[:space:]]+(md5|bigcrypt|blowfish|gost_yescrypt)/, "", code)
            sub(/pam_unix\.so/, "& sha512", code)
        }
        print code note
    }' "$1"
}

fix_plan() {
    local value name file user hash rest
    [[ -f $LOGIN ]] || die "$LOGIN 없음"
    [[ -f $SHADOW ]] || die "$SHADOW 없음: U-04 를 먼저 조치하세요"

    value=$(awk '{ sub(/#.*/, "") } $1 == "ENCRYPT_METHOD" { v = $2 } END { print v }' "$LOGIN")
    case "$value" in
        SHA256|SHA512|YESCRYPT) ;;
        *) FIX_LOGIN=1; CHANGES+=("login.defs: ENCRYPT_METHOD ${value:-설정 없음} -> SHA512") ;;
    esac

    for name in system-auth password-auth common-password; do
        file=$ETC/pam.d/$name
        [[ -f $file ]] && pam_weak "$file" || continue
        # 링크 파일은 authselect 같은 도구가 관리해야함. 직접 고치면 설정이 깨질 수 있어서 조심.
        [[ ! -L $file ]] || die "$file 은 도구(authselect)가 관리하는 파일: 'authselect current' 확인 후 커스텀 프로필에서 sha512 설정"
        PAM_FILES+=("$file")
        CHANGES+=("$name: pam_unix.so 암호화 방식 -> sha512")
    done
    CONFIG_CHANGES=("${CHANGES[@]}")

    if (( APPLY_ACCOUNTS )); then
        while IFS=: read -r user hash rest || [[ -n $user ]]; do
            case "$user" in ''|\#*|+*|-*) continue ;; esac
            # 비밀번호가 없거나 잠긴 계정은 제외 (passwd 로 바꾸면 잠금이 풀릴 수 있음)
            case "$hash" in ''|'!'*|'*'*|x|LK|NP) continue ;; esac
            safe_hash "$hash" && continue
            WEAK+=("$user")
            CHANGES+=("$user: 비밀번호를 다시 설정 (직접 입력)")
        done < "$SHADOW"
    fi
}

# 약한 계정을 하나씩 물어보고 비밀번호를 새로 만듬. 계정 변경은 자동 복구안함.
apply_accounts() {
    local user answer i=0
    (( ${#WEAK[@]} )) || return 0
    if [[ ! -t 0 ]]; then
        log "[건너뜀] 대화형 터미널이 아니어서 계정을 변경하지 않음: ${WEAK[*]}"
        return
    fi
    say ''
    say "약한 방식의 계정 ${#WEAK[@]}개를 하나씩 확인합니다."
    say '다른 터미널에 root 셸(sudo -i)을 열어 두었는지 확인하세요.'
    for user in "${WEAK[@]}"; do
        i=$((i + 1))
        say ''
        say "[$i/${#WEAK[@]}] $user 계정"
        answer=
        read -r -p '  비밀번호를 지금 다시 설정할까요? [y/N]: ' answer || true
        if [[ ! $answer =~ ^[Yy]$ ]]; then
            log "[필요] $user: 건너뜀 (나중에 sudo passwd $user)"; continue
        fi
        # 비밀번호는 passwd 명령이 직접 입력받음. 스크립트는 저장안함.
        if passwd "$user" >&2 && safe_hash "$(hash_of "$user")"; then
            CHANGES+=("$user: 비밀번호를 안전한 방식으로 다시 저장")
            log "[완료] $user: 비밀번호 다시 설정"
        else
            log "[필요] $user: 안전한 방식으로 바뀌지 않음 (PAM 설정 확인 후 sudo passwd $user)"
        fi
    done
}

fix_apply() {
    local file tmp
    backup_file "$LOGIN"
    for file in "${PAM_FILES[@]}"; do backup_file "$file"; done
    cp -p "$SHADOW" "$BACKUP/shadow.reference"        # 참고용 (자동 복구 안 함)
    APPLIED=1

    # (1) login.defs: 기존 줄을 지우고 새 줄 추가
    if (( FIX_LOGIN )); then
        sed -i --follow-symlinks -E '/^[[:space:]]*ENCRYPT_METHOD([[:space:]]|$)/d' "$LOGIN"
        sed -i --follow-symlinks -e '$a\' "$LOGIN"
        echo 'ENCRYPT_METHOD SHA512' >> "$LOGIN"
        grep -qx 'ENCRYPT_METHOD SHA512' "$LOGIN" || die 'login.defs 적용 확인 실패'
    fi
    # (2) PAM: 임시 파일에 새 내용을 만든 뒤 바꿔 끼우기
    for file in "${PAM_FILES[@]}"; do
        make_temp "$file.u13.XXXXXX"; tmp=$REPLY
        cp --preserve=all "$file" "$tmp"
        pam_rewrite "$file" > "$tmp" || die "$file 새 내용 작성 실패"
        ! pam_weak "$tmp" || die "$file 적용 확인 실패"
        replace_file "$tmp" "$file"
    done

    # 설정은 여기서 확정. 이후 계정 작업에서 문제가 생겨도 안되돌림.
    APPLIED=0 COMMITTED=1
    CHANGES=("${CONFIG_CHANGES[@]}")                  # 실제로 바꾼 것만 결과에 남기기
    (( ! APPLY_ACCOUNTS )) || apply_accounts
}

fix_main "$@"