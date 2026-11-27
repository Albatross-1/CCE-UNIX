#!/usr/bin/env bash
# /U-09.sh
# U-09 계정이 존재하지 않는 GID 금지 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 취약: U-09.conf 에 "remove 그룹" 으로 지정한 그룹이 존재
# 수동확인: 일반 그룹 범위(GID_MIN 이상)에서 계정이 하나도 없는 그룹, 그룹이 없는 GID 를 쓰는 계정
#           (앞으로 쓸 그룹이면 conf 에 "allow 그룹")
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-09.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}
CONF=${U09_CONF:-"$(cd "$(dirname "$0")" && pwd)/U-09.conf"}

# ---------- 출력 함수 ----------
cce_facts=()

cce_normalize_result() {
    case "${1,,}" in
        pass|met) printf '%s\n' pass ;;
        *) printf '%s\n' fail ;;
    esac
}

cce_fact() {
    (( $# == 5 )) || return 2
    cce_facts+=("$1" "$2" "$3" "$4" "$(cce_normalize_result "$5")")
}

cce_finish() {
    local filename=${0##*/} utf8
    # 한글 출력에 사용할 UTF-8 로케일 (OS 마다 이름이 다름)
    utf8=$(locale -a 2>/dev/null | grep -iE '^(C|en_US|ko_KR)\.utf-?8$' | head -n 1)
    # -I: 현재 폴더의 json.py 등을 불러오지 않음
    LC_ALL=${utf8:-C.UTF-8} python3 -I - "${filename%.sh}" "$(cce_normalize_result "$1")" "$2" "$3" "${cce_facts[@]}" <<'PY'
import json
import sys

code, status, reason, summary, *values = sys.argv[1:]
fields = ("key", "source", "expected", "observed", "result")
width = len(fields)
items = [
    dict(zip(fields, values[i:i + width]))
    for i in range(0, len(values), width)
]

print(json.dumps({
    "schema_version": 1,
    "code": code,
    "status": status,
    "reason_code": reason,
    "evidence": summary,
    "evidence_items": items,
}, ensure_ascii=False))
PY
}

# ---------- 판정 기록 ----------
VULN=""
MANUAL=""

# record key source expected observed result(pass|fail|manual)
record() {
    cce_fact "$@"
    case "$5" in
        fail)   VULN="${VULN:+$VULN; }$1: $4" ;;
        manual) MANUAL="${MANUAL:+$MANUAL; }$1: $4" ;;
    esac
}

# 목록에 이름 추가: add 변수명 값
add() { printf -v "$1" '%s' "${!1:+${!1},}$2"; }
# 설정 파일(U-0X.conf)의 "키워드 이름" 줄에서 이름만 출력. 실행하지 않고 읽기만 함
conf() { [ ! -r "$CONF" ] || awk -v k="$1" '{ sub(/\r$/, ""); sub(/#.*/, "") } $1 == k && NF >= 2 { print $2 }' "$CONF"; }
in_list() { grep -Fxq -- "$1" <<<"$2"; }
# login.defs 값: defs 이름 기본값
defs() {
    local v=""
    [ ! -r "$ETC/login.defs" ] ||
        v=$(awk -v k="$1" '$1 == k { v=$2 } END { print v }' "$ETC/login.defs")
    [[ $v =~ ^[0-9]+$ ]] || v=$2
    echo "$v"
}
no_login() { case "$1" in */nologin|*/false|*/sync|*/shutdown|*/halt) return 0 ;; *) return 1 ;; esac; }
# 파일을 읽을 수 없으면 수동확인으로 기록
need() { [ -f "$1" ] && [ -r "$1" ] && return 0; record "file.${1##*/}" "$1" "읽기 가능" "파일 없음 또는 읽을 수 없음" manual; return 1; }

run_check() {
    local grp="$ETC/group" pwf="$ETC/passwd" min=1000 allow remove name gid kind listed="" empty="" orphan=""
    need "$grp" && need "$pwf" || return
    case "$OS" in SunOS|HP-UX) min=100 ;; AIX) min=200 ;; esac
    min=$(defs GID_MIN "$min")
    allow=$(conf allow); remove=$(conf remove)
    # 출력: 그룹 GID 종류(used|empty)
    while read -r name gid kind; do
        if in_list "$name" "$remove"; then add listed "$name($gid)"; continue; fi
        [ "$kind" = empty ] || continue
        case "$gid" in 60001|60002|65534|65535|4294967294) continue ;; esac
        [[ $gid =~ ^[0-9]+$ ]] && [ "$gid" -ge "$min" ] || continue
        in_list "$name" "$allow" || add empty "$name($gid)"
    done < <(awk -F: 'FNR==NR { if ($1 !~ /^[+#-]/) { u[$1]=1; p[$4]=1 }; next }
        $1 == "" || $1 ~ /^[+#-]/ { next }
        { k="empty"; if ($3 in p) k="used"; n=split($4, m, ","); for (i=1;i<=n;i++) if (m[i] in u) k="used"; print $1, $3, k }' "$pwf" "$grp")
    orphan=$(awk -F: 'FNR==NR { g[$3]=1; next } $1 !~ /^[+#-]/ && NF >= 7 && !($4 in g) { print $1 "(" $4 ")" }' "$grp" "$pwf" | paste -s -d ',' -)
    [ -z "$listed" ] || record group.remove_listed "$CONF" "삭제 지정 그룹 없음" "남아 있는 삭제 지정 그룹: $listed" fail
    [ -z "$empty" ] || record group.empty "$grp" "계정 없는 일반 그룹 없음" "계정 없는 그룹: $empty" manual
    [ -z "$orphan" ] || record group.missing_gid "$pwf" "모든 기본 GID 의 그룹 존재" "그룹이 없는 GID 사용 계정: $orphan" manual
    if grep '^[+-]' "$grp" >/dev/null 2>&1; then record group.nis "$grp" "로컬 그룹" "NIS 항목 있음" manual; empty=nis; fi
    [ -n "$listed$empty$orphan" ] ||
        record group.review "$grp (GID >= $min)" "불필요한 그룹 없음" "계정 없는 일반 그룹 없음" pass
}

command -v python3 >/dev/null 2>&1 || { echo "python3 필요" >&2; exit 2; }

if [ "$(id -u)" -ne 0 ]; then
    cce_fact privilege.root "id -u" "0" "$(id -u)" manual
    cce_finish manual NOT_ROOT "root 권한 필요: sudo bash $0"
    exit 2
fi

OS=$(uname -s)
case "$OS" in
    Linux|SunOS|AIX|HP-UX) run_check ;;
    *) record os.type "uname -s" "Linux, SunOS, AIX, HP-UX" "$OS" manual ;;
esac

# ---------- 결과 출력 (취약 > 수동확인 > 양호) ----------
if [ -n "$VULN" ]; then
    status=fail reason=UNNEEDED_GROUP_EXISTS code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=NO_UNNEEDED_GROUP code=0
    summary="삭제 지정 그룹과 계정 없는 일반 그룹이 없음"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"
