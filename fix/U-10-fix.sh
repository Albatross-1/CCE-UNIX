#!/usr/bin/env bash
# /fix/U-10-fix.sh
# U-10 조치: 같은 번호(UID)를 쓰는 계정 중 지정한 계정에 새 번호 주기
#
# [안전장치] 어느 계정을 바꿀지는 관리자가 --user 로 정함. 번호를 계속 쓸 계정은 하나 남겨야함.
# [바꾸는 것] /etc/passwd 의 번호 칸만. 파일의 주인은 자동으로 안바뀜.
# [실행] sudo bash fix/U-10-fix.sh --dry-run --user 계정
#        sudo bash fix/U-10-fix.sh --apply --account 계정:새UID

CODE=U-10
TITLE='동일한 UID 금지'
GOAL='지정한 중복 계정의 UID 변경'
FIX_METADATA='{
  "mode": "manual",
  "description": "선택한 중복 UID 계정의 UID를 변경합니다.",
  "impact": "파일 소유권은 그대로입니다. 기존 UID를 유지할 계정과 파일 소유권을 검토하세요.",
  "consent_flag": null,
  "inputs": [
    {"name": "account", "format": "name:uid", "description": "변경할 계정과 할당할 새 UID", "example": "operator:2001", "required": true},
    {"name": "user", "format": "account-name", "description": "자동 UID 배정 시 변경할 계정", "example": "operator", "required": false},
    {"name": "auto-uid", "format": "flag", "description": "새 UID 자동 배정", "example": "--auto-uid", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

source "$FIX_DIR/fix_uid_options.sh" || exit 3
TARGET=$ETC/passwd
USERS=()
IDS=()
MAP=            # "계정=새번호" 목록

fix_option() {
    if [[ $1 == --user ]]; then
        (( $# >= 2 )) || die '--user 계정을 지정하세요.'
        USERS+=("$2"); OPTION_USED=2
    else
        uid_option "$@"
    fi
}

field() { U="$1" awk -F: -v n="$2" '$1 == ENVIRON["U"] { print $n; exit }' "$ETC/passwd"; }
# 이미 누가 쓰는 번호인지 체크
used() {
    local id
    awk -F: -v u="$1" '$3 + 0 == u + 0 { f=1 } END { exit !f }' "$ETC/passwd" && return 0
    for id in "${IDS[@]}"; do [[ $id != "$1" ]] || return 0; done
    [[ $ETC == /etc ]] && cce_nss_records passwd "$1" >/dev/null
}

fix_plan() {
    local user uid next min max chosen same name keep selected me
    [[ -f $ETC/passwd ]] || die "$ETC/passwd 없음"
    awk -F: 'NF!=7 || $1=="" || $1 ~ /^[+#-]/ || $1 ~ /[[:space:]=]/ || $3 !~ /^[0-9]+$/ || s[$1]++ { b=1 } END { exit b }' "$ETC/passwd" ||
        die 'passwd 에 형식 오류, 중복 계정 이름, NIS 항목 또는 주석이 있음'
    if (( ${#REQUESTED_UIDS[@]} )); then
        (( ! ${#USERS[@]} )) || die '--user와 --account를 함께 쓸 수 없습니다.'
        mapfile -t USERS < <(printf '%s\n' "${!REQUESTED_UIDS[@]}" | LC_ALL=C sort)
    fi
    (( ${#USERS[@]} )) || return 0
    uid_mode
    selected=$(printf '%s\n' "${USERS[@]}")
    [[ -z $(sort <<< "$selected" | uniq -d) ]] || die '같은 계정을 두 번 지정'
    min=$(cce_login_defs_number "$ETC/login.defs" UID_MIN 1000)
    next=$min
    max=$(cce_login_defs_number "$ETC/login.defs" UID_MAX 60000)
    for user in "${USERS[@]}"; do
        [[ $(field "$user" 1) == "$user" ]] || die "없는 계정: $user"
        uid=$(field "$user" 3)
        [[ $user != root ]] || die 'root 는 변경하지 않음'
        same=$(awk -F: -v id="$uid" '$3 + 0 == id + 0 { print $1 }' "$ETC/passwd")
        (( $(wc -l <<< "$same") > 1 )) || die "$user 의 UID $uid 는 중복이 아님"
        # 원래 번호를 계속 쓸 계정이 하나는 남아야함.
        keep=0
        while IFS= read -r name; do grep -Fxq -- "$name" <<< "$selected" || keep=1; done <<< "$same"
        (( keep )) || die "UID $uid 를 유지할 계정을 하나는 남겨야 함"
        # 사용 중인 계정은 안바꿈.
        for me in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
            [[ $user != "$me" ]] || die "$user 는 지금 작업 중인 계정: 다른 관리자 계정으로 실행"
        done
        ! grep -Fxq -- "$user" <<< "$(who 2>/dev/null | awk '{ print $1 }')" || die "$user 계정이 로그인 중: 로그아웃 후 실행"
        if (( ${#REQUESTED_UIDS[@]} )); then
            chosen=${REQUESTED_UIDS[$user]}
            (( chosen >= min && chosen <= max )) && ! used "$chosen" || die "사용할 수 없는 UID: $chosen"
        else
            while used "$next"; do next=$((next + 1)); done
            (( next <= max )) || die '사용할 수 있는 번호가 없음'
            chosen=$next
        fi
        IDS+=("$chosen"); MAP="$MAP $user=$chosen"
        CHANGES+=("$user: UID $uid -> $chosen")
        log "[확인] $user: 홈 $(field "$user" 6) 과 파일의 주인을 직접 검토 (이전 UID $uid)"
    done
}

fix_apply() {
    local old tmp
    lock_accounts passwd
    backup_file "$ETC/passwd"
    old=$BACKUP/0_passwd
    make_temp "$ETC/.passwd.u10.XXXXXX"; tmp=$REPLY
    cp --preserve=all "$ETC/passwd" "$tmp"
    MAP="$MAP" awk -F: -v OFS=: 'BEGIN { n=split(ENVIRON["MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); m[p[1]]=p[2] } }
        $1 in m { $3=m[$1] } { print }' "$old" > "$tmp" || die '새 파일 작성 실패'
    fix_same "$ETC/passwd" "$old" || die '작업 중에 passwd 가 바뀜'
    replace_file "$tmp" "$ETC/passwd"
    # 검사: 줄 수가 같고 지정한 계정의 번호만 바뀌었는지
    MAP="$MAP" awk -F: 'BEGIN { n=split(ENVIRON["MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); m[p[1]]=p[2] } }
        NR==FNR { l[FNR]=$0; c=FNR; next }
        { d=FNR
          if ($1 in m) { split(l[FNR], o, ":"); if ($1!=o[1] || $2!=o[2] || $3!=m[$1] || $4!=o[4] || $5!=o[5] || $6!=o[6] || $7!=o[7]) b=1 }
          else if (($0 "") != (l[FNR] "")) b=1 }
        END { exit (b || c!=d) }' "$old" "$ETC/passwd" || die '적용 후 검증 실패'
}

fix_main "$@"
