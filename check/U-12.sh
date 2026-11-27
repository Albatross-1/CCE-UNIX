#!/usr/bin/env bash
# /U-12.sh
# U-12 세션 종료 시간 설정 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 양호: sh/ksh/bash 는 TMOUT 1~600(export 포함), csh 가 설치돼 있으면 autologout 1~10(분)
# 수동확인: 값이 서로 다르거나 해석할 수 없음, export 없음, 사용자 파일에서 더 큰 값으로 변경
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-12.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}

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

CSH_LIST=${CSH_PATHS:-"/bin/csh /usr/bin/csh /bin/tcsh /usr/bin/tcsh"}

# 파일의 TMOUT 대입 값 출력 (주석 제외)
tmout_values() {
    awk '{ sub(/(^|[[:space:]])#.*/, "") }
        { s=$0; while (match(s, /(^|[;&|[:space:]])TMOUT=[^;&|[:space:]]*/)) {
              v=substr(s, RSTART, RLENGTH); sub(/.*TMOUT=/, "", v); gsub(/["\047]/, "", v)
              print (v=="" ? "empty" : v); s=substr(s, RSTART+RLENGTH) } }' "$1"
}
csh_values() {
    awk '{ sub(/#.*/, "") }
        match($0, /(^|[;[:space:]])set[[:space:]]+(-r[[:space:]]+)?autologout[[:space:]]*=[[:space:]]*\(?[[:space:]]*[^[:space:];)]*/) {
            v=substr($0, RSTART, RLENGTH); sub(/.*=[[:space:]]*\(?[[:space:]]*/, "", v); gsub(/["\047]/, "", v)
            print (v=="" ? "empty" : v) }' "$1"
}
valid() { [[ $1 =~ ^[0-9]{1,6}$ ]] && [ "$((10#$1))" -ge 1 ] && [ "$((10#$1))" -le "$2" ]; }

# judge key 상한 "파일:값 ..." 목록 -> good/over/odd 분류
judge() {
    local key=$1 max=$2 expected=$3 item v good="" over="" odd=""
    shift 3
    for item in "$@"; do
        v=${item##*=}
        if valid "$v" "$max"; then add good "$item"
        elif [[ $v =~ ^[0-9]+$ ]]; then add over "$item"
        else add odd "$item"; fi
    done
    JUDGE=pass
    if [ $# -eq 0 ]; then JUDGE=fail; record "$key" "$ETC" "$expected" "설정 없음" fail
    elif [ -z "$good" ] && [ -z "$odd" ]; then JUDGE=fail; record "$key" "$ETC" "$expected" "기준 초과 또는 0: $over" fail
    elif [ -n "$over$odd" ]; then JUDGE=manual; record "$key" "$ETC" "$expected" "적용 값 확인 필요: $good${good:+,}$over${over:+,}$odd" manual
    else record "$key" "$ETC" "$expected" "$good" pass; fi
}

run_check() {
    local f v home shell items=() exported=0 csh=0 user_bad=""
    need "$ETC/profile" || return
    for f in "$ETC/profile" "$ETC"/profile.d/*.sh "$ETC/bashrc" "$ETC/bash.bashrc"; do
        [ -f "$f" ] || continue
        while IFS= read -r v; do [ -z "$v" ] || items+=("${f#"$ETC"/}=$v"); done < <(tmout_values "$f")
        if awk '{ sub(/(^|[[:space:]])#.*/, "") }
                /(^|[;[:space:]])(export|(declare|typeset)[[:space:]]+-[a-zA-Z]*x[a-zA-Z]*)[[:space:]]([^;]*[[:space:]])?TMOUT([=;[:space:]]|$)/ { f=1 }
                END { exit !f }' "$f"; then exported=1; fi
    done
    judge session.tmout 600 "TMOUT 1~600" ${items[@]+"${items[@]}"}
    if [ "$JUDGE" = pass ] && [ "$exported" -eq 0 ]; then
        record session.export "$ETC/profile" "export TMOUT" "export 없음" manual
    fi

    for f in $CSH_LIST; do [ ! -x "$f" ] || csh=1; done
    if [ "$csh" -eq 1 ]; then
        items=()
        for f in "$ETC/csh.cshrc" "$ETC/csh.login" "$ETC"/profile.d/*.csh; do
            [ -f "$f" ] || continue
            while IFS= read -r v; do [ -z "$v" ] || items+=("${f#"$ETC"/}=$v"); done < <(csh_values "$f")
        done
        judge session.autologout 10 "autologout 1~10(분)" ${items[@]+"${items[@]}"}
    else
        record session.autologout "csh/tcsh" "설치 시 autologout 1~10" "csh 미설치로 해당 없음" pass
    fi

    # 사용자 개인 설정에서 덮어쓰는지 확인
    [ -r "$ETC/passwd" ] || return 0
    while IFS=: read -r _ _ _ _ _ home shell; do
        [ -n "$home" ] && [ "$home" != / ] && ! no_login "$shell" || continue
        for f in "$home/.profile" "$home/.bash_profile" "$home/.bash_login" "$home/.bashrc" "$home/.kshrc"; do
            [ -f "$f" ] || continue
            while IFS= read -r v; do
                [ -z "$v" ] || valid "$v" 600 || add user_bad "$f=$v"
            done < <(tmout_values "$f")
        done
    done <"$ETC/passwd"
    [ -z "$user_bad" ] || record session.user_override "사용자 설정 파일" "TMOUT 을 늘리지 않음" "$user_bad" manual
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
    status=fail reason=SESSION_TIMEOUT_NOT_SET code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=SESSION_TIMEOUT_SET code=0
    summary="세션 종료 시간이 10분 이하로 설정됨"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"
