#!/usr/bin/env bash
# /U-02.sh
# U-02 비밀번호 관리정책 설정 - 점검 전용(Linux). 설정은 바꾸지 않음
# 기준: 영문 대/소문자·숫자·특수문자 포함 8자 이상, 최소 1일, 최대 90일, 이전 비밀번호 4개 이상 기억
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail). code 는 파일 이름에서 가져오므로 U-02.sh 로 저장
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
set -u
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}

MIN_LEN=8
MIN_DAYS=1
MAX_DAYS=90
REMEMBER=4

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
    local filename=${0##*/}
    # -I: 현재 폴더의 json.py 등을 불러오지 않음 / C.UTF-8: 한글 출력 보장
    LC_ALL=C.UTF-8 python3 -I - "${filename%.sh}" "$(cce_normalize_result "$1")" "$2" "$3" "${cce_facts[@]}" <<'PY'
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
vuln=()
manual=()

# record key source expected observed result(pass|fail|manual)
# manual 은 출력 시 fail 이 되지만, 내부 집계에서는 따로 셈
record() {
    cce_fact "$@"
    case "$5" in
        fail)   vuln+=("$1=$4") ;;
        manual) manual+=("$1=$4") ;;
    esac
}

# ---------- 값 읽기 ----------
is_int() { [[ $1 =~ ^-?[0-9]+$ ]]; }

# 설정 파일의 마지막 값. "key = value", "key value", 값 없는 "key" 모두 처리
# 출력: 설정이 있으면 값(값 없는 옵션은 yes), 없으면 빈 문자열
conf_get() { # conf_get 키 파일...
    local key=$1 f files=()
    shift
    for f in "$@"; do [ -f "$f" ] && files+=("$f"); done
    [ "${#files[@]}" -gt 0 ] || return 0
    awk -v key="$key" '
        { sub(/#.*/, ""); gsub(/=/, " ") }
        $1 == key { val = (NF > 1 ? $2 : "yes") }
        END { if (val != "") print val }' "${files[@]}"
}

# PAM 파일의 password 스택에서 모듈의 첫 줄을 "줄번호 내용" 으로 출력
pam_line() { # pam_line 파일 모듈
    awk -v mod="$2" '
        { sub(/#.*/, "") }
        $1 == "password" || $1 == "-password" {
            for (i = 3; i <= NF; i++) {
                n = split($i, p, "/")
                if (p[n] == mod) { print NR, $0; exit }
            }
        }' "$1"
}

# PAM 줄에 적힌 옵션 값 (설정 파일보다 우선)
pam_arg() { # pam_arg "줄" 키
    local w val=""
    local -a words
    read -r -a words <<<"$1"
    for w in "${words[@]}"; do
        case "$w" in
            "$2"=*) val=${w#*=} ;;
            "$2")   val=yes ;;
        esac
    done
    echo "$val"
}

# 모듈이 있고, 실패를 막는 control 이며, pam_unix 보다 위인지 확인
check_module() { # check_module 키접두어 파일 모듈 "모듈줄" "unix줄"
    local key=$1 src=$2 mod=$3 line=$4 unix=$5 no type control rest
    if [ -z "$line" ]; then
        record "$key.module" "$src" "$mod 적용" "password 스택에 없음" fail
        return 1
    fi
    read -r no type control rest <<<"$line"
    case "$control" in
        required|requisite) record "$key.control" "$src" "required 또는 requisite" "$control" pass ;;
        \[*) record "$key.control" "$src" "required 또는 requisite" "대괄호 형식" manual ;;
        *)   record "$key.control" "$src" "required 또는 requisite" "$control" fail ;;
    esac
    if [ -z "$unix" ]; then
        record "$key.order" "$src" "pam_unix.so 위" "pam_unix.so 줄 없음" manual
    elif [ "$no" -lt "${unix%% *}" ]; then
        record "$key.order" "$src" "pam_unix.so 위" "위" pass
    else
        record "$key.order" "$src" "pam_unix.so 위" "아래" fail
    fi
}

# 숫자 값 비교: judge 키 출처 값 연산자 기준값 기대값설명
judge() {
    if [ -z "$3" ]; then
        record "$1" "$2" "$6" "설정 없음" fail
    elif ! is_int "$3"; then
        record "$1" "$2" "$6" "$3" manual
    elif [ "$3" "$4" "$5" ]; then
        record "$1" "$2" "$6" "$3" pass
    else
        record "$1" "$2" "$6" "$3" fail
    fi
}

# 값 없는 옵션(enforce_for_root) 확인: flag 키 출처 값
flag() {
    if [ -n "$3" ]; then record "$1" "$2" "설정" "설정" pass
    else record "$1" "$2" "설정" "설정 없음" fail; fi
}

command -v python3 >/dev/null 2>&1 || { echo "python3 필요" >&2; exit 2; }

if [ "$(id -u)" -ne 0 ]; then
    cce_fact privilege.root "id -u" "0" "$(id -u)" manual
    cce_finish manual NOT_ROOT "root 권한 필요: sudo bash $0"
    exit 2
fi

# ---------- 1. PAM: 복잡성, 이력 ----------
QUALITY_FILES=("$ETC"/security/pwquality.conf.d/*.conf "$ETC/security/pwquality.conf") # 뒤가 우선
HISTORY_CONF="$ETC/security/pwhistory.conf"

found_pam=0
for name in system-auth password-auth common-password; do
    pam="$ETC/pam.d/$name"
    [ -f "$pam" ] || continue
    found_pam=1
    unix=$(pam_line "$pam" pam_unix.so)

    key_q="$name.pwquality"
    line=$(pam_line "$pam" pam_pwquality.so)
    if check_module "$key_q" "$pam" pam_pwquality.so "$line" "$unix"; then
        [ -z "$(pam_arg "$line" conf)" ] ||
            record "$key_q.conf" "$pam" "conf= 옵션 없음" "다른 설정 파일 사용" manual
        for key in minlen dcredit ucredit lcredit ocredit; do
            src=$pam
            val=$(pam_arg "$line" "$key")
            if [ -z "$val" ]; then
                src="pwquality.conf, pwquality.conf.d"
                val=$(conf_get "$key" "${QUALITY_FILES[@]}")
            fi
            if [ "$key" = minlen ]; then
                judge "$key_q.$key" "$src" "$val" -ge "$MIN_LEN" "${MIN_LEN} 이상"
            else
                judge "$key_q.$key" "$src" "$val" -le -1 "-1 이하"
            fi
        done
        src=$pam
        val=$(pam_arg "$line" enforce_for_root)
        if [ -z "$val" ]; then
            src="pwquality.conf, pwquality.conf.d"
            val=$(conf_get enforce_for_root "${QUALITY_FILES[@]}")
        fi
        flag "$key_q.enforce_for_root" "$src" "$val"
    fi

    key_h="$name.pwhistory"
    line=$(pam_line "$pam" pam_pwhistory.so)
    old=$(pam_arg "$unix" remember)
    if [ -z "$line" ] && is_int "${old:-x}" && [ "$old" -ge "$REMEMBER" ]; then
        record "$key_h.remember" "$pam (pam_unix.so)" "pam_pwhistory 적용, root 포함" \
            "pam_unix remember=$old" manual
    elif check_module "$key_h" "$pam" pam_pwhistory.so "$line" "$unix"; then
        src=$pam
        val=$(pam_arg "$line" remember)
        [ -n "$val" ] || { src=$HISTORY_CONF; val=$(conf_get remember "$HISTORY_CONF"); }
        judge "$key_h.remember" "$src" "$val" -ge "$REMEMBER" "${REMEMBER} 이상"
        src=$pam
        val=$(pam_arg "$line" enforce_for_root)
        [ -n "$val" ] || { src=$HISTORY_CONF; val=$(conf_get enforce_for_root "$HISTORY_CONF"); }
        flag "$key_h.enforce_for_root" "$src" "$val"
    fi
done
if [ "$found_pam" -eq 0 ]; then
    record pam.password_stack "$ETC/pam.d" "system-auth 또는 common-password" "파일 없음" manual
fi

# ---------- 2. 신규 계정 기본 사용 기간 ----------
src="$ETC/login.defs"
if [ -r "$src" ]; then
    val=$(conf_get PASS_MAX_DAYS "$src")
    if is_int "${val:-x}" && [ "$val" -lt 1 ]; then
        record login_defs.PASS_MAX_DAYS "$src" "1~${MAX_DAYS}" "$val" fail
    else
        judge login_defs.PASS_MAX_DAYS "$src" "$val" -le "$MAX_DAYS" "1~${MAX_DAYS}"
    fi
    val=$(conf_get PASS_MIN_DAYS "$src")
    judge login_defs.PASS_MIN_DAYS "$src" "$val" -ge "$MIN_DAYS" "${MIN_DAYS} 이상"
else
    record login_defs "$src" "읽기 가능" "읽을 수 없음" manual
fi

# ---------- 3. 기존 계정 (root 포함) ----------
# login.defs 는 새 계정에만 적용되므로 shadow 의 실제 값을 확인
src="$ETC/shadow"
expected="비밀번호 변경 완료(변경일 존재), 최소 ${MIN_DAYS}일 이상, 최대 ${MAX_DAYS}일 이하"
if [ -r "$src" ]; then
    count=0
    while IFS=: read -r user hash last min max _; do
        [[ $hash == \$* ]] || continue # 비밀번호 로그인이 가능한 계정만
        count=$((count + 1))
        observed="최소 ${min:-없음}, 최대 ${max:-없음}"
        result=fail
        if [ -z "$last" ]; then
            # shadow(5): 변경일이 비어 있으면 사용 기간 기능이 꺼짐
            observed="변경일 없음, $observed"
        elif [ "$last" = 0 ]; then
            # chage -d 0: 변경을 요구하는 상태이며 아직 비밀번호를 바꾸지 않음
            observed="변경 필요 상태(변경일 0), $observed"
        elif is_int "${min:-x}" && is_int "${max:-x}" &&
             [ "$min" -ge "$MIN_DAYS" ] && [ "$max" -ge 1 ] && [ "$max" -le "$MAX_DAYS" ]; then
            result=pass
        fi
        record "shadow.$user.aging" "$src" "$expected" "$observed" "$result"
    done <"$src"
    [ "$count" -gt 0 ] ||
        record shadow.accounts "$src" "$expected" "비밀번호가 설정된 로컬 계정 없음" manual
else
    record shadow "$src" "$expected" "읽을 수 없음" manual
fi

# ---------- 결과 출력 ----------
join() { local IFS=';'; echo "$*"; }

if [ "${#vuln[@]}" -gt 0 ]; then
    status=fail reason=PASSWORD_POLICY_NOT_COMPLIANT code=1
    summary="취약 항목: $(join "${vuln[@]}")"
elif [ "${#manual[@]}" -gt 0 ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2
    summary="확인 필요: $(join "${manual[@]}")"
else
    status=pass reason=PASSWORD_POLICY_COMPLIANT code=0
    summary="비밀번호 복잡성, 이력, 사용 기간 정책이 기준을 충족함"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"