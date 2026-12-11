#!/usr/bin/env bash
# /fix/U-06-fix.sh
# U-06 조치: wheel 그룹 사람만 su 를 쓰게 하기 (pam.d/su 에 한 줄 추가)
#
# [안전장치] 지금 작업 중인 관리자가 wheel 에 없으면 아무것도 바꿈.
# [주의] 다른 터미널에 root 셸(sudo -i)을 열어 둔 상태에서 실행하세요.
# [실행] sudo bash fix/U-06-fix.sh --dry-run
#        sudo bash fix/U-06-fix.sh --apply --accept-access-impact
#        sudo bash fix/U-06-fix.sh --add-user 계정     (wheel 에 넣고 제한, 여러 번 가능)

CODE=U-06
TITLE='su 기능 제한'
GOAL='관리자 그룹만 su 사용'
FIX_METADATA='{
  "mode": "auto",
  "description": "관리자 그룹만 su를 사용할 수 있도록 설정합니다.",
  "impact": "Ubuntu·Debian에서는 sudo, RPM 계열에서는 wheel 그룹 외 사용자가 su를 사용할 수 없게 됩니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": [
    {"name": "add-user", "format": "account-name", "description": "관리자 그룹에 추가할 계정", "example": "operator", "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

PAMSU=$ETC/pam.d/su
PAMSUL=$ETC/pam.d/su-l
TARGET=$PAMSU
MODDIRS=${PAM_MODULE_DIRS:-"/usr/lib64/security /lib64/security /usr/lib/security /lib/security /usr/lib/*-linux-gnu*/security /lib/*-linux-gnu*/security"}
GROUP=wheel
LINE=
ADD=()

fix_option() {
    [[ $1 == --add-user && $# -ge 2 ]] || die '사용법: [--dry-run] [--add-user 계정]...'
    ADD+=("$2"); OPTION_USED=2
}

db() {
    cat "$ETC/$1" 2>/dev/null || true
    if [[ $ETC == /etc ]]; then echo; cce_nss_records "$1" || true; fi
}
user_exists() { db passwd | U="$1" awk -F: '$1 == ENVIRON["U"] { f=1 } END { exit !f }'; }
group_exists() { db group | awk -F: -v g="$GROUP" '$1 == g { f=1 } END { exit !f }'; }
# wheel 에 속한 계정 (한 줄에 하나)
members() {
    local line gid list x
    line=$(db group | awk -F: -v g="$GROUP" '$1 == g && !f { print; f=1 }')
    [[ -n $line ]] || return 0
    IFS=: read -r x x gid list <<< "$line"
    { tr ',' '\n' <<< "$list"; db passwd | awk -F: -v g="$gid" '$4 == g { print $1 }'; } | awk 'NF && !seen[$0]++'
}
is_member() { grep -Fxq -- "$1" <<< "$(members)"; }

fix_plan() {
    local dir user admin candidate found=0
    if [[ -r /etc/os-release ]] && grep -Eq '^ID=(ubuntu|debian)$' /etc/os-release; then
        candidate=sudo
    else
        candidate=wheel
    fi
    GROUP=$candidate
    # 이미 양호하면 안바뀜.
    run_check
    if [[ $CHECK_STATUS == pass ]]; then log '[안내] 이미 su 가 제한되어 있음'; return; fi
    if ! group_exists && (( ! ${#ADD[@]} )); then
        die "$GROUP 그룹이 없어요: 기존 관리자 그룹을 준비하세요"
    fi
    LINE="auth required pam_wheel.so use_uid group=$GROUP"
    TARGET=$PAMSU
    GOAL="$GROUP 그룹만 su 사용"


    [[ -f $PAMSU && ! -L $PAMSU ]] || die "$PAMSU 가 없거나 링크임: 직접 확인"
    for dir in $MODDIRS; do [[ ! -f $dir/pam_wheel.so ]] || found=1; done
    (( found )) || die 'pam_wheel.so 부품이 없음 (적용하면 su 가 모두 거부될 수 있음)'
    ! awk '{ sub(/#.*/, "") } ($1=="auth" || $1=="-auth") && /pam_wheel\.so/ && $2!="sufficient" { f=1 } END { exit !f }' "$PAMSU" ||
        die '기존 pam_wheel 설정이 있는데 양호가 아님: 직접 확인'
    # 새 줄은 pam_rootok 바로 뒤에 넣음. 그 앞에 건너뛰게 만드는 줄이 있으면 안 됨.
    awk '{ sub(/#.*/, "") }
         $1=="@include" { exit 1 }
         $1!="auth" && $1!="-auth" { next }
         $2=="sufficient" && /pam_rootok\.so/ { ok=1; exit }
         $2=="include" || ($2=="sufficient" && !/pam_wheel\.so/) || $2 ~ /^\[/ { exit 1 }
         END { exit !ok }' "$PAMSU" || die "'auth sufficient pam_rootok.so' 가 없거나 앞선 설정이 복잡함: 직접 확인"
    if [[ -f $PAMSUL ]]; then
        awk '{ sub(/#.*/, "") }
             ($1=="@include" && $2=="su") || (($1=="auth" || $1=="-auth") && ($2=="include" || $2=="substack") && $3=="su") { f=1 }
             END { exit !f }' "$PAMSUL" || die "$PAMSUL 가 su 설정을 포함하지 않음: su - 설정을 직접 확인"
    fi
    for user in "${ADD[@]}"; do
        [[ $user =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ && $user != root ]] || die "추가할 수 없는 계정 이름: $user"
        user_exists "$user" || die "없는 계정: $user"
    done

    # 바꾼 뒤 su 를 쓸 수 있는 사람 = 지금 wheel 사람 + 추가할 사람
    AFTER=$( { members; for user in "${ADD[@]}"; do echo "$user"; done; } | awk 'NF && $0 != "root" && !seen[$0]++')
    [[ -n $AFTER ]] || die "$GROUP 에 일반 관리자 계정이 없음: --add-user 계정 으로 지정"
    for admin in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
        [[ -n $admin && $admin != root ]] || continue
        grep -Fxq -- "$admin" <<< "$AFTER" || die "작업 중인 계정 $admin 이 $GROUP 에 없어 차단됨: --add-user $admin 추가"
    done
    log "[대상] 변경 후 su 허용 계정: $(paste -s -d ',' - <<< "$AFTER") (root 는 항상 가능)"
    CHANGES+=("pam.d/su에 $LINE 추가")
}

fix_apply() {
    local user tmp
    backup_file "$PAMSU"
    [[ ! -f $ETC/group ]] || cp -p "$ETC/group" "$BACKUP/group.reference"
    APPLIED=1
    # (1) 문을 잠그기 전에 열쇠(그룹과 관리자)부터 준비
    if ! group_exists; then
        groupadd "$GROUP" >&2 || die "$GROUP 그룹 생성 실패"
    fi
    for user in "${ADD[@]}"; do
        is_member "$user" && continue
        usermod -aG "$GROUP" "$user" >&2 || die "$user 를 $GROUP 에 추가하지 못함"   # -a: 기존 그룹 유지
    done
    while IFS= read -r user; do is_member "$user" || die "$user 의 $GROUP 구성원 확인 실패"; done <<< "$AFTER"

    # (2) 새 설정 파일 만들기
    make_temp "$ETC/pam.d/.su.u06.XXXXXX"; tmp=$REPLY
    cp --preserve=all "$PAMSU" "$tmp"
    NEW_LINE="$LINE" awk '
        { print }
        !done { s=$0; sub(/#.*/, "", s); split(s, f, " ")
                if ((f[1]=="auth" || f[1]=="-auth") && f[2]=="sufficient" && s ~ /pam_rootok\.so/) { print ENVIRON["NEW_LINE"]; done=1 } }
        END { exit !done }' "$BACKUP/0_su" > "$tmp" || die '새 설정 작성 실패'
    # 검사: 추가한 한 줄을 빼면 원본과 똑같아야함.
    NEW_LINE="$LINE" awk '$0==ENVIRON["NEW_LINE"] && !s { s=1; next } { print } END { exit !s }' "$tmp" |
        fix_same - <(awk '{ print }' "$BACKUP/0_su") || die '새 설정 검증 실패'
    fix_same "$PAMSU" "$BACKUP/0_su" || die "작업 중에 $PAMSU 가 바뀜: 다시 실행하세요"
    replace_file "$tmp" "$PAMSU"
}

fix_main "$@"
