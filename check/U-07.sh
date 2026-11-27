#!/usr/bin/env bash
# /U-07.sh
# U-07 불필요한 계정 제거 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 취약: U-07.conf 에 "remove 계정" 으로 지정한 계정이 존재
# 수동확인: 로그인 가능한데 최근 90일 접속 기록이 없는 계정 (필요하면 conf 에 "allow 계정")
# 퇴직·휴직 여부는 자동으로 알 수 없으므로 관리자가 conf 로 지정
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-07.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}
CONF=${U07_CONF:-"$(cd "$(dirname "$0")" && pwd)/U-07.conf"}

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

# 최근 접속한 계정 목록
recent_users() {
    command -v lastlog >/dev/null 2>&1 && lastlog -t "$DAYS" 2>/dev/null | awk 'NR > 1 { print $1 }'
    if [ "$OS" = Linux ]; then
        command -v last >/dev/null 2>&1 && last -w -s "-${DAYS}days" 2>/dev/null | awk 'NF > 3 { print $1 }'
    else
        last 2>/dev/null | awk 'NF > 3 { print $1 }'   # 보관 중인 로그 전체
    fi
}

run_check() {
    local src="$ETC/passwd" user pw uid gid gecos home shell
    local allow remove recent listed="" idle="" base="" nis="" ok=""
    DAYS=${U07_DAYS:-90}
    need "$src" || return
    allow=$(conf allow); remove=$(conf remove); recent=$(recent_users)
    while IFS=: read -r user pw uid gid gecos home shell || [ -n "$user" ]; do
        case "$user" in ""|\#*) continue ;; +*|-*) add nis "$user"; continue ;; esac
        if in_list "$user" "$remove"; then add listed "$user"; continue; fi
        [ "$user" != root ] || continue
        no_login "$shell" && continue
        in_list "$user" "$allow" && { add ok "$user"; continue; }
        case "$user" in
            lp|uucp|nuucp) add base "$user" ;;
            *) if in_list "$user" "$recent"; then add ok "$user"; else add idle "$user"; fi ;;
        esac
    done <"$src"
    [ -z "$listed" ] || record account.remove_listed "$CONF" "삭제 지정 계정 없음" "남아 있는 삭제 지정 계정: $listed" fail
    [ -z "$base" ] || record account.default_login "$src" "기본 계정은 로그인 불가" "로그인 가능한 기본 계정: $base" manual
    [ -z "$idle" ] || record account.unused "lastlog/last (${DAYS}일)" "장기 미사용 계정 없음" "접속 기록이 없는 로그인 계정: $idle" manual
    [ -z "$nis" ] || record account.nis "$src" "로컬 계정" "NIS 항목: $nis" manual
    [ -n "$listed$base$idle$nis" ] ||
        record account.review "$src" "불필요한 계정 없음" "사용 중 또는 허용 계정: ${ok:-없음(root 외 로그인 계정 없음)}" pass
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
    status=fail reason=UNNEEDED_ACCOUNT_EXISTS code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=NO_UNNEEDED_ACCOUNT code=0
    summary="삭제 지정 계정과 장기 미사용 로그인 계정이 없음"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"
