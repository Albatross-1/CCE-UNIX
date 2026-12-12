#!/usr/bin/env bash
CODE=U-62
TITLE='로그인 시 경고 메시지 설정'
GOAL='로컬 및 SSH 로그인 경고 적용'
FIX_METADATA='{
  "mode": "auto",
  "description": "로컬 로그인과 SSH 경고 배너를 설정합니다.",
  "impact": "로그인 경고 문구가 표시되고 SSH 설정 변경 시 서비스가 다시 로드됩니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "policy-json", "format": "json-object", "description": "기관 로그인 경고 문구", "example": {"login_banner": "Authorized access only."}, "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3

TARGET=$ETC/issue
MOTD=$ETC/motd
ADD_MOTD=0
ISSUE_NET=$ETC/issue.net
DROPIN=$ETC/ssh/sshd_config.d/00-cce-u62.conf
export CCE_U62_LOCAL_ONLY=1

fix_plan() {
    local file
    if cce_managed_motd "$ETC"; then
        MOTD=$ETC/motd.d/00-cce-u62
    fi
    [[ ! -L $MOTD && ( ! -e $MOTD || -f $MOTD ) ]] || die 'motd 경로를 확인하세요.'
    if [[ ! -f $MOTD || $'\n'$(<"$MOTD")$'\n' != *$'\n'"$FIX_POLICY"$'\n'* ]]; then
        CHANGES+=("$MOTD: 기관 로그인 경고 문구 추가")
        ADD_MOTD=1
    fi
    for file in "$TARGET" "$ISSUE_NET"; do
        if [[ ! -f $file || $(<"$file") != "$FIX_POLICY" ]]; then
            CHANGES+=("$file: 기관 로그인 경고 문구 적용")
        fi
    done
    if command -v sshd >/dev/null; then
        sshd -t || die '기존 SSH 설정 검증 실패'
        [[ -d ${DROPIN%/*} && ! -L $DROPIN ]] || die 'SSH 드롭인 경로를 확인하세요.'
        local effective
        effective=$(sshd -T | awk '$1 == "banner" { print $2 }')
        if [[ $effective != "$ISSUE_NET" ]]; then
            [[ ! -e $DROPIN ]] || die '기존 관리 드롭인을 확인하세요.'
            CHANGES+=("$DROPIN: SSH Banner 지정")
        fi
    fi
}

fix_apply() {
    local file effective unit
    backup_file "$TARGET" issue.original link
    backup_file "$ISSUE_NET" issue-net.original link
    if command -v sshd >/dev/null; then backup_file "$DROPIN"; fi
    if (( ADD_MOTD )); then
        backup_file "$MOTD" motd.original
        make_temp "$MOTD.cce.XXXXXX"
        if [[ -f $MOTD ]]; then
            cp -a -- "$MOTD" "$REPLY"
            if [[ -s $REPLY && -n $(tail -c 1 "$REPLY") ]]; then printf '\n' >> "$REPLY"; fi
        else
            chmod 0644 "$REPLY"
        fi
        printf '%s\n' "$FIX_POLICY" >> "$REPLY"
        replace_file "$REPLY" "$MOTD"
    fi
    for file in "$TARGET" "$ISSUE_NET"; do
        make_temp "$file.cce.XXXXXX"
        printf '%s\n' "$FIX_POLICY" > "$REPLY"
        chmod 0644 "$REPLY"
        replace_file "$REPLY" "$file"
    done
    if command -v sshd >/dev/null; then
        effective=$(sshd -T | awk '$1 == "banner" { print $2 }')
        if [[ $effective != "$ISSUE_NET" ]]; then
            make_temp "$DROPIN.XXXXXX"
            printf 'Banner %s\n' "$ISSUE_NET" > "$REPLY"
            chmod 0644 "$REPLY"
            replace_file "$REPLY" "$DROPIN"
        fi
        sshd -t || die 'SSH 배너 문법 검사 실패'
        effective=$(sshd -T | awk '$1 == "banner" { print $2 }')
        [[ $effective == "$ISSUE_NET" ]] || die 'SSH 유효 Banner가 지정한 파일과 다릅니다.'
        if [[ -f $BACKUP/ssh-unit ]]; then
            read -r unit < "$BACKUP/ssh-unit"
            systemctl reload "$unit"
        fi
    fi
}

fix_main "$@"
