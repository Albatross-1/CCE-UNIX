#!/usr/bin/env bash
# /fix/U-05-fix.sh
# U-05 조치: root 가 아닌데 0번(UID 0)을 쓰는 계정에 새 번호 주기
#
# [바꾸는 것] /etc/passwd 의 번호 칸만. 계정 삭제나 파일 주인 변경은 하지 않음.
#             (usermod -u 는 홈 폴더 파일의 주인까지 바꿀 수 있어서 쓰지 않음)
# [실행] sudo bash fix/U-05-fix.sh --dry-run    (바꿀 내용만 보기)
#        sudo bash fix/U-05-fix.sh --apply --account 계정:새UID

CODE=U-05
TITLE='root 이외의 UID 0 금지'
GOAL='root 외 UID 0 계정의 번호 변경'
FIX_METADATA='{
  "mode": "manual",
  "description": "선택한 root 외 UID 0 계정의 UID를 변경합니다.",
  "impact": "기존 UID로 소유된 파일은 그대로이므로 계정 접근과 파일 소유권을 검토하세요.",
  "consent_flag": null,
  "inputs": [
    {"name": "account", "format": "name:uid", "description": "변경할 계정과 할당할 새 UID", "example": "operator:2001", "required": true},
    {"name": "auto-uid", "format": "flag", "description": "새 UID 자동 배정", "example": "--auto-uid", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

source "$FIX_DIR/fix_uid_options.sh" || exit 3
fix_option() { uid_option "$@"; }

PASSWD=$ETC/passwd
TARGET=$PASSWD
NAMES=()
NEWIDS=()
MAP=            # "계정=새번호" 목록

# 이미 누가 쓰는 번호인지 (명단, 이번에 정한 번호, 외부 계정)
uid_used() {
    local id
    awk -F: -v u="$1" '$3 + 0 == u + 0 { f=1 } END { exit !f }' "$PASSWD" && return 0
    for id in "${NEWIDS[@]}"; do [[ $id != "$1" ]] || return 0; done
    [[ $ETC == /etc ]] && cce_nss_records passwd "$1" >/dev/null
}

fix_plan() {
    local name next min max chosen sessions list
    [[ -f $PASSWD ]] || die "$PASSWD 없음"
    awk -F: 'NF!=7 || $1=="" || $1 ~ /^[+#-]/ || $1 ~ /[[:space:]=]/ || $3 !~ /^[+]?[0-9]+$/ || seen[$1]++ { bad=1 }
             $1=="root" && $3=="0" { root=1 }
             END { exit (bad || !root) }' "$PASSWD" ||
        die "$PASSWD 에 형식 오류, 중복 계정, NIS 항목, 주석이 있거나 root(UID 0)가 없음: 직접 확인"

    list=$(awk -F: '$1 != "root" && $3 + 0 == 0 { print $1 }' "$PASSWD")
    if [[ -z $list ]]; then
        (( ! ${#REQUESTED_UIDS[@]} )) || die 'UID 0인 비root 대상이 없습니다.'
        return 0
    fi
    uid_mode
    sessions=$(who 2>/dev/null | awk '{ print $1 }') || sessions=
    min=$(cce_login_defs_number "$ETC/login.defs" UID_MIN 1000)
    next=$min
    max=$(cce_login_defs_number "$ETC/login.defs" UID_MAX 60000)
    while IFS= read -r name; do
        # 지금 사용 중인 계정의 번호를 바꾸면 위험.
        [[ $name != "${SUDO_USER:-}" ]] || die "$name 계정으로 sudo 실행 중: 다른 관리자 계정으로 실행하세요"
        ! grep -Fxq -- "$name" <<< "$sessions" || die "$name 계정이 로그인 중: 로그아웃 후 다시 실행하세요"
        if (( ${#REQUESTED_UIDS[@]} )); then
            chosen=${REQUESTED_UIDS[$name]:-}
            [[ -n $chosen ]] || die "$name 계정의 새 UID를 지정하세요."
            (( chosen >= min && chosen <= max )) && ! uid_used "$chosen" || die "사용할 수 없는 UID: $chosen"
        else
            while uid_used "$next"; do next=$((next + 1)); done
            (( next <= max )) || die '사용할 수 있는 번호가 없음'
            chosen=$next
        fi
        NAMES+=("$name"); NEWIDS+=("$chosen"); MAP="$MAP $name=$chosen"
        CHANGES+=("$name: UID 0 -> $chosen")
        log "[확인] $name: 홈 폴더와 파일의 주인, 기본 그룹은 직접 검토"
    done <<< "$list"
    (( ! ${#REQUESTED_UIDS[@]} || ${#REQUESTED_UIDS[@]} == ${#NAMES[@]} )) ||
        die 'UID 0 대상이 아닌 계정이 지정됐습니다.'
}

# 새 파일 만들기: 대상 계정의 3번째 칸만 바꿈
change_ids() {
    MAP="$MAP" awk -F: -v OFS=: '
        BEGIN { n=split(ENVIRON["MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); new[p[1]]=p[2] } }
        $1 in new { $3=new[$1] }
        { print }' "$1"
}
# 검사: 줄 수가 같고, 번호 칸 말고는 달라진 것이 없는지
verify() {
    MAP="$MAP" awk -F: '
        BEGIN { n=split(ENVIRON["MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); new[p[1]]=p[2] } }
        NR==FNR { line[FNR]=$0; n1=FNR; next }
        { n2=FNR
          if ($1 in new) { split(line[FNR], o, ":")
              if ($1!=o[1] || $2!=o[2] || $3!=new[$1] || $4!=o[4] || $5!=o[5] || $6!=o[6] || $7!=o[7]) bad=1 }
          else if (($0 "") != (line[FNR] "")) bad=1
          if ($1!="root" && $3+0==0) bad=1 }
        END { exit (bad || n1!=n2) }' "$1" "$PASSWD"
}

fix_apply() {
    local old
    lock_accounts passwd
    backup_file "$PASSWD"
    old=$BACKUP/0_passwd
    make_temp "$ETC/.passwd.u05.XXXXXX"
    local tmp=$REPLY
    cp --preserve=all "$PASSWD" "$tmp"            # 권한·주인을 똑같이 맞춘 빈 틀
    change_ids "$old" > "$tmp" || die '새 파일 작성 실패'
    fix_same "$PASSWD" "$old" || die '작업 중에 passwd 가 바뀜: 다시 실행하세요'
    replace_file "$tmp" "$PASSWD"
    verify "$old" || die '적용 후 검증 실패'
    ! command -v nscd >/dev/null 2>&1 || nscd -i passwd >/dev/null 2>&1 || true   # 기억해 둔 옛 명단 지우기
    log '[안내] 대상 계정의 기존 프로세스는 아직 0번이므로 종료 또는 재부팅 필요'
}

fix_main "$@"
