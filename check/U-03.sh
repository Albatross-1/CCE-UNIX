#!/usr/bin/env bash
# U-03 (상) 계정 잠금 임계값 설정 - 점검 전용 (설정 파일을 수정하지 않음)
# 양호: 임계값 1~10 / 취약: 미설정, 0, 10 초과
# 출력: JSON 한 줄(pass/fail) / 종료 코드: 0=양호, 1=취약, 2=수동확인 또는 실행 오류
# 수동확인은 JSON에서 fail, reason_code=MANUAL_CHECK_REQUIRED로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-03.sh

[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH   # Solaris용 POSIX 도구
export LC_ALL=C PYTHONIOENCODING=utf-8

# ===== 공통 출력 양식 =====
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
    local filename=${0##*/}
    python3 - "${filename%.sh}" "$(cce_normalize_result "$1")" "$2" "$3" "${cce_facts[@]}" <<'PY'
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
# ==========================

(( BASH_VERSINFO[0] >= 4 )) || { echo "U-03: bash 4 이상이 필요합니다." >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "U-03: python3가 필요합니다." >&2; exit 2; }

# 내부 판정값 (출력 시 pass 외에는 모두 fail로 정규화)
GOOD="pass"; VULN="fail"; CHECK="manual"

ROOT=""            # 설정 파일 경로 접두어 (평소에는 빈 값)
MAX=10
EXPECTED="1~${MAX}"
OS=`uname -s`
VER=`uname -r`
BAD=0              # 취약 발견 수
MANUAL=0           # 수동확인 발견 수
SUMMARY=""

# record key source expected observed result 설명
record() {
    cce_fact "$1" "$2" "$3" "$4" "$5"
    SUMMARY="${SUMMARY:+$SUMMARY; }$2 $1: $6"
    case "$5" in
        "$VULN")  BAD=$((BAD + 1)) ;;
        "$CHECK") MANUAL=$((MANUAL + 1)) ;;
    esac
}

# 파일 존재 및 읽기 권한 확인
need_file() {
    if [ ! -f "$1" ]; then record file "$1" "존재" "없음" "$VULN" "파일이 없어 임계값 미설정"; return 1; fi
    if [ ! -r "$1" ]; then record file "$1" "읽기 가능" "권한 없음" "$CHECK" "root 실행 필요"; return 1; fi
    return 0
}

# 임계값 판정: judge key source value
judge() {
    case "$3" in
        "")       record "$1" "$2" "$EXPECTED" "미설정" "$VULN" "설정 없음" ;;
        *[!0-9]*) record "$1" "$2" "$EXPECTED" "$3" "$CHECK" "숫자가 아닌 값($3)" ;;
        *)
            if [ "$3" -ge 1 ] && [ "$3" -le "$MAX" ]; then record "$1" "$2" "$EXPECTED" "$3" "$GOOD" "${3}회"
            else record "$1" "$2" "$EXPECTED" "$3" "$VULN" "$3 (기준 범위 아님)"; fi ;;
    esac
}

# KEY=VALUE 형식에서 마지막 유효 값 추출 (주석 제외)
get_kv() {
    awk -v k="$2" '{ sub(/#.*/, "") }
        index($0, "=") {
            n = substr($0, 1, index($0, "=") - 1); x = substr($0, index($0, "=") + 1)
            gsub(/[ \t\r]/, "", n); gsub(/[ \t\r]/, "", x)
            if (n == k) v = x
        } END { print v }' "$1"
}

check_solaris() {
    login="$ROOT/etc/default/login"
    minor=`echo "$VER" | awk -F. '{ print $2 }'`
    case "$minor" in ""|*[!0-9]*) record os_version uname "숫자 버전" "$VER" "$CHECK" "SunOS 버전 확인 불가"; return ;; esac

    if [ "$minor" -ge 9 ]; then
        policy="$ROOT/etc/security/policy.conf"
        if need_file "$policy"; then
            lock=`get_kv "$policy" LOCK_AFTER_RETRIES | tr '[a-z]' '[A-Z]'`
            if [ "$lock" = "YES" ]; then record LOCK_AFTER_RETRIES "$policy" YES "$lock" "$GOOD" "YES"
            else record LOCK_AFTER_RETRIES "$policy" YES "${lock:-미설정}" "$VULN" "${lock:-미설정}"; fi
        fi
    fi
    # 잠금 횟수는 RETRIES 값이 결정
    if need_file "$login"; then judge RETRIES "$login" "`get_kv "$login" RETRIES`"; fi
}

check_linux() {
    conf="$ROOT/etc/security/faillock.conf"
    found=0
    # RHEL: system-auth, password-auth(SSH) / Debian: common-auth
    for name in system-auth password-auth common-auth; do
        f="$ROOT/etc/pam.d/$name"
        [ -f "$f" ] || continue
        found=1
        if [ ! -r "$f" ]; then record file "$f" "읽기 가능" "권한 없음" "$CHECK" "읽기 권한 없음"; continue; fi

        # 주석을 제외한 auth 라인 중 잠금 모듈만 추출
        lines=`awk '{ sub(/#.*/, "") }
            ($1 == "auth" || $1 == "-auth") && /pam_(faillock|tally2?)\.so/' "$f"`
        if [ -z "$lines" ]; then
            record pam_lock_module "$f" "적용" "미적용" "$VULN" "pam_faillock/pam_tally 미적용"; continue
        fi

        # pam_faillock은 authfail 라인이 있어야 실패 횟수가 기록됨
        if echo "$lines" | grep 'pam_faillock' >/dev/null &&
           ! echo "$lines" | grep 'authfail' >/dev/null; then
            record pam_faillock_authfail "$f" "존재" "없음" "$CHECK" "실제 잠금 동작 확인 필요"
        fi

        # 라인별 판정. PAM 인자 deny=가 faillock.conf보다 우선
        while IFS= read -r line; do
            val=`echo "$line" | awk '{ for (i = 1; i <= NF; i++)
                if ($i ~ /^deny=/) { split($i, a, "="); v = a[2] } } END { print v }'`
            src="$f"
            case "$line" in
                *pam_faillock*)
                    if [ -z "$val" ]; then
                        c=`echo "$line" | awk '{ for (i = 1; i <= NF; i++)
                            if ($i ~ /^conf=/) { split($i, a, "="); print a[2] } }'`
                        if [ -n "$c" ]; then c="$ROOT$c"; else c="$conf"; fi
                        if [ -r "$c" ]; then val=`get_kv "$c" deny`; src="$f -> $c"; fi
                    fi ;;
            esac
            mod=`echo "$line" | awk '{ if (match($0, /pam_(faillock|tally2?)\.so/))
                print substr($0, RSTART, RLENGTH) }'`
            judge "$mod:deny" "$src" "$val"
        done <<LINES
$lines
LINES
    done
    [ "$found" -eq 1 ] || record pam_file "$ROOT/etc/pam.d" "존재" "없음" "$CHECK" "배포판 확인 필요"
}

check_aix() {
    f="$ROOT/etc/security/user"
    need_file "$f" || return
    # "스탠자 값" 목록 생성. default는 항상 출력, 나머지는 개별 설정만 출력
    list=`awk '/^[ \t]*\*/ { next }
        /^[^ \t].*:[ \t\r]*$/ { s = $0; sub(/:[ \t\r]*$/, "", s); next }
        /^[ \t]*loginretries[ \t]*=/ { v = $0; sub(/^[^=]*=/, "", v); gsub(/[ \t\r]/, "", v); r[s] = v }
        END { print "default", r["default"]
              for (u in r) if (u != "default") print u, r[u] }' "$f"`
    while read -r user val; do
        judge "$user:loginretries" "$f" "$val"
    done <<LIST
$list
LIST
}

check_hpux() {
    rel=`echo "$VER" | awk -F. '{ print $NF }'`      # 예: B.11.31 -> 31
    case "$rel" in ""|*[!0-9]*) record os_version uname "숫자 버전" "$VER" "$CHECK" "HP-UX 버전 확인 불가"; return ;; esac
    tcb="$ROOT/tcb/files/auth/system/default"

    if [ "$rel" -le 23 ] || [ -f "$tcb" ]; then       # 11.v2 이하 또는 Trusted Mode
        need_file "$tcb" || return
        val=`tr ':' '\n' < "$tcb" | awk '{ gsub(/[ \t\\\\]/, "") }
            /^u_maxtries#/ { sub(/^u_maxtries#/, ""); v = $0 } END { print v }'`
        judge u_maxtries "$tcb" "$val"
    else                                              # 11.v3 이상
        f="$ROOT/etc/default/security"
        if need_file "$f"; then judge AUTH_MAXTRIES "$f" "`get_kv "$f" AUTH_MAXTRIES`"; fi
    fi
}

case "$OS" in
    SunOS) check_solaris ;;
    Linux) check_linux ;;
    AIX)   VER="`uname -v`.$VER"; check_aix ;;
    HP-UX) check_hpux ;;
    *)     record os uname "SunOS/Linux/AIX/HP-UX" "$OS" "$CHECK" "지원하지 않는 OS" ;;
esac

# 취약이 하나라도 있으면 취약 > 수동확인 > 양호
if   [ "$BAD" -gt 0 ];    then STATUS=$VULN;  REASON="LOCK_THRESHOLD_VULNERABLE"; EXIT=1
elif [ "$MANUAL" -gt 0 ]; then STATUS=$CHECK; REASON="MANUAL_CHECK_REQUIRED";     EXIT=2
else                           STATUS=$GOOD;  REASON="LOCK_THRESHOLD_COMPLIANT";  EXIT=0
fi

# 설정 파일 파싱은 C 로케일, 한글 JSON 출력은 UTF-8 로케일 필요
# (Python 3.6은 C 로케일에서 한글 인자를 해석하지 못함)
UTF8=$(locale -a 2>/dev/null | grep -iE '^(C|en_US|ko_KR)\.utf-?8$' | head -n 1)
[ -n "$UTF8" ] || { echo "U-03: UTF-8 로케일이 없습니다. (locale -a 확인)" >&2; exit 2; }

LC_ALL=$UTF8 cce_finish "$STATUS" "$REASON" "$SUMMARY" || { echo "U-03: JSON 출력 실패" >&2; exit 2; }
exit $EXIT