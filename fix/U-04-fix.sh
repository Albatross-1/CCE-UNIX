#!/usr/bin/env bash
# /fix/U-04-fix.sh
# U-04 조치: 비밀번호를 명단(passwd)에서 금고(shadow)로 옮기기 (pwconv 명령)
#
# [하지 않는 것] 평문·빈 비밀번호는 자동으로 안바꿈. (재점검의 남은 항목으로 표시)
# [주의] 백업에는 비밀번호 정보가 있으니 확인이 끝나면 지워야함.
# [실행] sudo bash fix/U-04-fix.sh --dry-run    (바꿀지 여부만 보기)
#        sudo bash fix/U-04-fix.sh --apply

CODE=U-04
TITLE='비밀번호 파일 보호'
GOAL='쉐도우 비밀번호 적용'
FIX_METADATA='{
  "mode": "auto",
  "description": "pwconv로 비밀번호 해시를 shadow 파일로 옮깁니다.",
  "impact": "로컬 계정의 passwd와 shadow 파일이 변경됩니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

PASSWD=$ETC/passwd
SHADOW=$ETC/shadow
TARGET="$PASSWD, $SHADOW"

# 옮길 것이 있는 상태인지: shadow 없음, x 가 아닌 칸, shadow 에 없는 계정
needs_conversion() {
    [[ -f $SHADOW ]] || return 0
    awk -F: 'f==1 { s[$1]=1; next } $2 != "x" || !($1 in s) { n=1 } END { exit !n }' \
        f=1 "$SHADOW" f=2 "$PASSWD"
}

# 옮기기 전과 후 비교: 계정 정보는 그대로, 칸은 x, 비밀번호 값은 보존 (값은 출력 안 함)
verify() {   # 이전passwd 이전shadow
    awk -F: '
        function info() { return $3 FS $4 FS $5 FS $6 FS $7 }
        f==1 { old[$1]=info(); op[$1]=$2; n1++; next }
        f==2 { os[$1]=$2; next }
        f==3 { n3++; if ($2!="x" || !($1 in old) || old[$1]!=info()) bad=1; next }
        f==4 { ns[$1]=$2 }
        END {
            for (u in old) {
                if (!(u in ns)) bad=1
                else if (op[u]!="x") { if ((ns[u] "") != (op[u] "")) bad=1 }
                else if ((u in os) && (ns[u] "") != (os[u] "")) bad=1
            }
            exit (bad || n1!=n3)
        }' f=1 "$1" f=2 "$2" f=3 "$PASSWD" f=4 "$SHADOW"
}

fix_plan() {
    command -v pwconv >/dev/null 2>&1 || die 'pwconv 명령 없음'
    [[ -f $PASSWD ]] || die "$PASSWD 없음"
    # 명단에 이상한 줄이 있으면 건드리지 않기
    awk -F: 'NF!=7 || $1=="" || $1 ~ /^[+#-]/ || seen[$1]++ { bad=1 } END { exit (bad || NR==0) }' "$PASSWD" ||
        die "$PASSWD 에 형식 오류, 중복 계정, NIS 항목 또는 주석이 있음: 직접 확인"
    if [[ -f $SHADOW ]]; then
        awk -F: 'NF!=9 || $1=="" || $1 ~ /^[+#-]/ || seen[$1]++ { bad=1 } END { exit bad }' "$SHADOW" ||
            die "$SHADOW 에 형식 오류, 중복 계정 또는 NIS 항목이 있음: 직접 확인"
        # pwconv 는 명단에 없는 금고 항목을 지우므로 먼저 확인
        awk -F: 'f==1 { p[$1]=1; next } !($1 in p) { bad=1 } END { exit bad }' f=1 "$PASSWD" f=2 "$SHADOW" ||
            die 'passwd 에 없는 shadow 계정이 있음: 직접 확인'
    fi
    if needs_conversion; then CHANGES+=('pwconv 실행: 비밀번호를 shadow 로 이동')
    else log '[안내] 이미 쉐도우 비밀번호를 사용 중'; fi
}

fix_apply() {
    [[ $ETC == /etc ]] || die 'pwconv 적용은 실제 /etc에서만 지원합니다.'
    local old_shadow=/dev/null
    backup_file "$PASSWD"          # 백업 이름: 0_passwd
    backup_file "$SHADOW"          # 백업 이름: 1_shadow (원래 없었으면 복구할 때 삭제)
    backup_file "$PASSWD-" passwd.previous
    backup_file "$SHADOW-" shadow.previous
    APPLIED=1
    pwconv >&2 || die 'pwconv 실행 실패'
    [[ ! -f $BACKUP/1_shadow ]] || old_shadow=$BACKUP/1_shadow
    verify "$BACKUP/0_passwd" "$old_shadow" || die '적용 후 검증 실패'
}

fix_main "$@"
