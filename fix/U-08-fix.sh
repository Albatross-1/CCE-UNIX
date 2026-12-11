#!/usr/bin/env bash
# /fix/U-08-fix.sh
# U-08 조치: 관리자 그룹(root 그룹)에서 지정한 계정 빼기
#
# [안전장치] 누구를 뺄지 --user 로 알려 주지 않으면 아무것도 바꾸지 않기.
#            기본 그룹이 0번인 계정은 자동으로 바꾸지 않기. (usermod -g 로 직접 검토)
# [실행] sudo bash fix/U-08-fix.sh --dry-run --user 계정
#        sudo bash fix/U-08-fix.sh --user 계정

CODE=U-08
TITLE='관리자 그룹 최소 계정'
GOAL='지정한 계정을 관리자 그룹에서 제거'
FIX_METADATA='{
  "mode": "manual",
  "description": "선택한 계정을 GID 0 그룹의 추가 구성원에서 제거합니다.",
  "impact": "대상 계정이 해당 그룹을 통해 얻던 권한을 잃습니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "user", "format": "account-name", "description": "GID 0 그룹에서 제외할 계정", "example": "operator", "required": true}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/group
CONF=${U08_CONF:-"$CHECK_DIR/U-08.conf"}
USERS=()

fix_option() {
    [[ $1 == --user && $# -ge 2 ]] || die '사용법: [--dry-run] [--user 계정]...'
    USERS+=("$2"); OPTION_USED=2
}

# 계정이 GID 0 그룹의 "추가 구성원"인지
is_member() {
    U="$1" awk -F: '$3 == "0" { n=split($4, m, ","); for (i=1;i<=n;i++) if (m[i] == ENVIRON["U"]) f=1 } END { exit !f }' "$ETC/group"
}

fix_plan() {
    local user allow
    [[ -f $ETC/group ]] || die "$ETC/group 없음"
    GROUP=$(awk -F: '$3 == "0" { print $1; exit }' "$ETC/group")
    [[ -n $GROUP ]] || die 'GID 0 그룹 없음'
    allow=$(cce_config_word_values "$CONF" allow)
    for user in "${USERS[@]}"; do
        [[ $user != root ]] || die 'root 는 빼지 않아요'
        ! grep -Fxq -- "$user" <<< "$allow" || die "$user 는 설정 파일의 허용 계정"
        is_member "$user" || die "$user 는 $GROUP 의 추가 구성원이 아님 (기본 그룹이면 직접 검토)"
        CHANGES+=("$GROUP 그룹에서 제거: $user")
    done
    (( ! ${#CHANGES[@]} )) || command -v gpasswd >/dev/null 2>&1 || die 'gpasswd 명령 없음'
}

fix_apply() {
    local user
    backup_file "$ETC/group"
    [[ ! -f $ETC/gshadow ]] || backup_file "$ETC/gshadow"
    APPLIED=1
    for user in "${USERS[@]}"; do
        is_member "$user" || continue
        gpasswd -d "$user" "$GROUP" >&2 || die "제거 실패: $user"
        ! is_member "$user" || die "제거 확인 실패: $user"
    done
}

fix_main "$@"
