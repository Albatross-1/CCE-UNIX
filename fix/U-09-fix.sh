#!/usr/bin/env bash
# /fix/U-09-fix.sh
# U-09 조치: 지정한 빈 그룹 삭제 (groupdel)
#
# [삭제 대상] --group 으로 알려 준 그룹 + U-09.conf 의 "remove 그룹". 없으면 아무것도 안함.
# [삭제하지 않는 것] 시스템 그룹, 사람이 있는 그룹, 이 그룹이 주인인 파일이 있는 그룹
# [실행] sudo bash fix/U-09-fix.sh --dry-run --group 그룹
#        sudo bash fix/U-09-fix.sh --group 그룹

CODE=U-09
TITLE='계정 없는 그룹 제거'
GOAL='지정한 불필요 그룹 삭제'
FIX_METADATA='{
  "mode": "manual",
  "description": "선택한 미사용 그룹을 삭제합니다.",
  "impact": "해당 그룹을 참조하는 설정이나 서비스에 영향이 있을 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "group", "format": "group-name", "description": "삭제할 그룹", "example": "unused", "required": true}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/group
CONF=${U09_CONF:-"$CHECK_DIR/U-09.conf"}
GROUPS_=()           # GROUPS 는 bash 가 이미 쓰는 이름이라 _ 를 붙여서 예외처리

fix_option() {
    [[ $1 == --group && $# -ge 2 ]] || die '사용법: [--dry-run] [--group 그룹]...'
    GROUPS_+=("$2"); OPTION_USED=2
}

field() { U="$1" awk -F: -v n="$2" '$1 == ENVIRON["U"] { print $n; exit }' "$ETC/passwd"; }
gfield() { G="$1" awk -F: -v n="$2" '$1 == ENVIRON["G"] { print $n; exit }' "$ETC/group"; }

# 이 그룹이 주인인 파일을 하나 찾기 (이 컴퓨터의 디스크만)
owned_file() {
    local roots root
    roots=${FIND_ROOTS:-$(awk '$3 ~ /^(ext[234]|xfs|btrfs|tmpfs|zfs|f2fs|jfs|reiserfs|overlay|vfat)$/ { print $2 }' /proc/mounts | sort -u)}
    [[ -n $roots ]] || return 1
    for root in $roots; do
        find "$root" -xdev -gid "$1" -print -quit 2>/dev/null || true
    done | head -n 1
}

fix_plan() {
    local group gid min allow list member members file
    [[ -f $ETC/group && -f $ETC/passwd ]] || die 'group 또는 passwd 파일 없음'
    allow=$(cce_config_word_values "$CONF" allow)
    min=$(cce_login_defs_number "$ETC/login.defs" GID_MIN 1000)
    list=$( { printf '%s\n' "${GROUPS_[@]}"
              cce_config_word_values "$CONF" remove | while IFS= read -r group; do
                  [[ -z $(gfield "$group" 1) ]] || echo "$group"
              done; } | awk 'NF && !seen[$0]++')
    GROUPS_=()
    while IFS= read -r group; do
        [[ -n $group ]] || continue
        [[ $group =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]] || die "그룹 이름 형식 오류: $group"
        [[ $(gfield "$group" 1) == "$group" ]] || die "없는 그룹: $group"
        gid=$(gfield "$group" 3)
        (( gid >= min && gid != 65534 )) || die "시스템 그룹은 삭제하지 않음: $group($gid)"
        ! grep -Fxq -- "$group" <<< "$allow" || die "$group 는 설정 파일의 허용 그룹"
        awk -F: -v g="$gid" '$4 == g { f=1 } END { exit f }' "$ETC/passwd" || die "$group 를 기본 그룹으로 쓰는 계정 있음"
        members=$(gfield "$group" 4)
        for member in ${members//,/ }; do
            [[ -z $(field "$member" 1) ]] || die "$group 에 계정이 있음: $member"
        done
        file=$(owned_file "$gid")
        [[ -z $file ]] || die "$group 이 주인인 파일 있음(예: $file): 파일 그룹을 바꾼 뒤 실행"
        GROUPS_+=("$group")
        CHANGES+=("그룹 삭제: $group (GID $gid)")
    done <<< "$list"
    (( ! ${#CHANGES[@]} )) || command -v groupdel >/dev/null 2>&1 || die 'groupdel 명령 없음'
}

fix_apply() {
    local group
    backup_file "$ETC/group"
    [[ ! -f $ETC/gshadow ]] || backup_file "$ETC/gshadow"
    APPLIED=1
    for group in "${GROUPS_[@]}"; do
        groupdel "$group" >&2 || die "groupdel 실패: $group"
        [[ -z $(gfield "$group" 1) ]] || die "삭제 확인 실패: $group"
    done
}

fix_main "$@"
