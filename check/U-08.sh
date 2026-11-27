#!/usr/bin/env bash
# /U-08.sh
# U-08 관리자 그룹에 최소한의 계정 포함 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 취약: GID 0 그룹에 root, OS 기본 계정, U-08.conf 의 "allow 계정" 외의 계정이 있음
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-08.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}
CONF=${U08_CONF:-"$(cd "$(dirname "$0")" && pwd)/U-08.conf"}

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
    local grp="$ETC/group" pwf="$ETC/passwd" allow user shell extra="" base="" ok=""
    need "$grp" && need "$pwf" || return
    allow=$(conf allow)
    if ! awk -F: '$3 == "0" { f=1 } END { exit !f }' "$grp"; then
        record group.admin "$grp" "GID 0 그룹 존재" "GID 0 그룹 없음" manual
        return
    fi
    while IFS= read -r user; do
        [ -n "$user" ] && [ "$user" != root ] || continue
        if in_list "$user" "$allow"; then add ok "$user"; continue; fi
        shell=$(U="$user" awk -F: '$1 == ENVIRON["U"] { print $7; exit }' "$pwf")
        case "$user" in
            sync|shutdown|halt|operator)
                if no_login "$shell"; then add base "$user"; continue; fi ;;
        esac
        add extra "$user"
    done < <({ awk -F: '$3 == "0" { n=split($4, m, ","); for (i=1;i<=n;i++) { gsub(/[[:space:]]/, "", m[i]); print m[i] } }' "$grp"
               awk -F: '$1 !~ /^[+#-]/ && $4 == "0" { print $1 }' "$pwf"; } | awk 'NF && !s[$0]++')
    if grep '^[+-]' "$grp" >/dev/null 2>&1; then record group.nis "$grp" "로컬 그룹" "NIS 항목 있음" manual; fi
    if [ -n "$extra" ]; then
        record group.admin_members "$grp, $pwf" "root 와 허용 계정만" "불필요한 계정: $extra" fail
    else
        record group.admin_members "$grp, $pwf" "root 와 허용 계정만" "추가 계정 없음 (OS 기본: ${base:-없음}, 허용: ${ok:-없음})" pass
    fi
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
    status=fail reason=UNNEEDED_ADMIN_MEMBER code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=ADMIN_GROUP_MINIMAL code=0
    summary="관리자 그룹(GID 0)에 불필요한 계정이 없음"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"
