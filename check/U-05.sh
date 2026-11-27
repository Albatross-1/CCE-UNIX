#!/usr/bin/env bash
# /U-05.sh
# U-05 root 이외의 UID가 '0' 금지 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 양호: root 계정과 동일한 UID(0)를 갖는 계정이 없음
# 취약: root 계정과 동일한 UID(0)를 갖는 계정이 있음
# 점검 대상: /etc/passwd 3번째 필드, getent 로 조회되는 계정(NIS/LDAP 등)
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-05.sh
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

# 계정 목록에 이름 추가: add 변수명 계정
add() { printf -v "$1" '%s' "${!1:+${!1},}$2"; }

# UID 문자열이 0 인지 확인 (00, +0, 앞쪽 공백도 0 으로 해석될 수 있음)
is_uid_zero() { [[ $1 =~ ^[[:space:]]*\+?0+$ ]]; }

check_passwd() {
    local src="$ETC/passwd" line user pw uid rest total=0 root_lines=0
    local extra="" bad="" nis="" root_uid=""
    local expected="UID 0 계정은 root 하나"
    if [ ! -f "$src" ] || [ ! -r "$src" ]; then
        record passwd.file "$src" "읽기 가능" "파일 없음 또는 읽을 수 없음" manual
        return
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line#"${line%%[![:space:]]*}"}          # 앞쪽 공백 제거
        case "$line" in ""|\#*) continue ;; esac
        IFS=: read -r user pw uid rest <<<"$line"
        case "$user" in +*|-*) add nis "$user"; continue ;; esac
        total=$((total + 1))
        if [ "$user" = root ]; then root_lines=$((root_lines + 1)); root_uid=$uid; fi
        if is_uid_zero "$uid"; then
            [ "$user" = root ] || add extra "${user:-(이름 없음)}"
        elif [[ ! $uid =~ ^[0-9]+$ ]]; then
            add bad "${user:-(이름 없음)}"
        fi
    done <"$src"

    if [ "$total" -eq 0 ]; then
        record passwd.accounts "$src" "$expected" "계정 없음" manual
        return
    fi
    [ -z "$extra" ] || record passwd.extra_uid_zero "$src" "$expected" "root 외 UID 0 계정: $extra" fail
    [ -z "$bad" ] || record passwd.invalid_uid "$src" "숫자 UID" "UID 형식 오류 계정: $bad" manual
    [ -z "$nis" ] || record passwd.nis_entry "$src" "로컬 계정" "NIS 항목: $nis" manual
    if [ "$root_lines" -ne 1 ] || ! is_uid_zero "$root_uid"; then
        record passwd.root_account "$src" "root 계정 1개, UID 0" \
            "root 항목 ${root_lines}개, UID: ${root_uid:-없음}" manual
    elif [ -z "$extra$bad" ]; then
        record passwd.uid_zero "$src" "$expected" "계정 ${total}개 중 UID 0 은 root 뿐" pass
    fi
}

# 파일에 없는 계정(NIS, LDAP, SSSD 등)의 UID 0 확인. 실제 /etc 점검 때만 실행
# 계정 전체 조회를 막아 둔 환경(SSSD 기본값 등)의 원격 계정은 조회되지 않을 수 있음
check_nss() {
    [ "$ETC" = /etc ] && command -v getent >/dev/null 2>&1 || return 0
    local out user pw uid rest extra=""
    if ! out=$(getent passwd 2>/dev/null) || [ -z "$out" ]; then
        record nss.query "getent passwd" "조회 성공" "계정 조회 실패" manual
        return
    fi
    while IFS=: read -r user pw uid rest; do
        case "$user" in ""|root|+*|-*) continue ;; esac
        is_uid_zero "$uid" || continue
        # /etc/passwd 에서 이미 보고한 계정은 제외
        awk -F: -v u="$user" '$1 == u && $3 ~ /^[ \t]*[+]?0+$/ {f=1} END {exit !f}' \
            "$ETC/passwd" 2>/dev/null && continue
        case ",$extra," in *",$user,"*) ;; *) add extra "$user" ;; esac
    done <<<"$out"
    if [ -n "$extra" ]; then
        record nss.extra_uid_zero "getent passwd" "UID 0 계정은 root 하나" \
            "passwd 파일 외 UID 0 계정: $extra" fail
    else
        record nss.uid_zero "getent passwd" "추가 UID 0 계정 없음" "추가 계정 없음(조회 가능 범위)" pass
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
    Linux|SunOS|AIX|HP-UX) check_passwd; check_nss ;;
    *) record os.type "uname -s" "Linux, SunOS, AIX, HP-UX" "$OS" manual ;;
esac

# ---------- 결과 출력 (취약 > 수동확인 > 양호) ----------
if [ -n "$VULN" ]; then
    status=fail reason=EXTRA_UID_ZERO_ACCOUNT code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=NO_EXTRA_UID_ZERO code=0
    summary="root 외에 UID 0 인 계정이 없음"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"