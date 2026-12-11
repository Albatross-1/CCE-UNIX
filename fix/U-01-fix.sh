#!/usr/bin/env bash
# /fix/U-01-fix.sh
# U-01 조치: SSH 로 root 가 바로 접속하지 못하게 막기 (PermitRootLogin no)
#
# [주의] 실행 전에 root 말고 접속할 수 있는 관리자 계정이 있는지 꼭 확인하세요.
# [실행] sudo bash fix/U-01-fix.sh --dry-run    (바꿀 내용만 보기)
#        sudo bash fix/U-01-fix.sh --apply --accept-access-impact
# Telnet 설정은 바꾸지 않아요. 남아 있으면 결과에 "남은 항목"으로 알려 줘요.

CODE=U-01
TITLE='root 계정 원격 접속 제한'
GOAL='PermitRootLogin no'
FIX_METADATA='{
  "mode": "auto",
  "description": "SSH 드롭인으로 root 원격 접속을 차단합니다.",
  "impact": "root로 새 SSH 세션을 열 수 없습니다. 비root 관리자의 SSH와 sudo 접근을 먼저 확인하세요.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

SSH_DIR=${SSH_DIR:-$ETC/ssh}
MAIN=$SSH_DIR/sshd_config
DROPIN=$SSH_DIR/sshd_config.d/00-cce-u01.conf
TARGET=$DROPIN

# 지금 실제로 적용되는 값
current_value() { sshd -T 2>/dev/null | awk '$1 == "permitrootlogin" { print $2 }'; }

# 1) 계획
fix_plan() {
    local file value
    [[ -f $MAIN ]] || die "$MAIN 없음"
    value=$(current_value) || value=
    sshd -t || die '지금 설정에 이미 문법 오류가 있어요'

    FILES=("$MAIN")
    for file in "$SSH_DIR"/sshd_config.d/*.conf; do
        [[ ! -f $file ]] || FILES+=("$file")
    done
    # Match 블록 안의 root 허용은 일부러 만든 예외일 수 있어 사람이 판단해야 해요.
    for file in "${FILES[@]}"; do
        awk 'tolower($1) == "match" { m=1 } m && tolower($1) ~ /^permitrootlogin/ { f=1 } END { exit f }' "$file" ||
            die "$file 의 Match 블록에 PermitRootLogin 이 있어요. 직접 확인하세요"
    done
    if [[ $value == no ]]; then log '[안내] SSH는 이미 root 접속이 차단돼 있습니다.'; return; fi
    [[ -d ${DROPIN%/*} && ! -e $DROPIN && ! -L $DROPIN ]] || die '기존 드롭인과 설정 디렉터리를 확인하세요.'
    if (( ! DRY )); then
        while IFS=: read -r user _ uid _ _ _ shell; do
            if [[ $uid != 0 && $shell != */nologin && $shell != */false ]] &&
                sudo -n -l -U "$user" -- /bin/sh >/dev/null 2>&1; then
                CHANGES+=("SSH 드롭인: PermitRootLogin ${value:-확인 불가} -> no")
                return
            fi
        done < "$ETC/passwd"
        die 'sudo로 관리자 셸을 실행할 수 있는 비root 로그인 계정이 필요합니다.'
    fi
    CHANGES+=("SSH 드롭인: PermitRootLogin ${value:-확인 불가} -> no")
}

# 2) 적용
fix_apply() {
    local value
    backup_file "$DROPIN"
    make_temp "$DROPIN.XXXXXX"
    chmod 0644 "$REPLY"
    printf 'PermitRootLogin no\n' > "$REPLY"
    replace_file "$REPLY" "$DROPIN"

    # 문법 검사 후 실제 적용값 확인
    sshd -t || die '바꾼 설정에 문법 오류가 있어요'
    value=$(current_value)
    [[ $value == no ]] || die "적용값이 '$value' 예요. 다른 설정 위치를 확인하세요"

    # 서비스에 새 설정 알려 주기 (reload 는 연결을 끊지 않아요)
    if systemctl is-active --quiet sshd; then systemctl reload sshd
    elif systemctl is-active --quiet ssh; then systemctl reload ssh
    else
        NOT_RELOADED=1
        log '[주의] 실행 중인 ssh 서비스를 찾지 못함 (소켓 방식이면 다음 접속부터 적용)'
    fi
}

fix_main "$@"
