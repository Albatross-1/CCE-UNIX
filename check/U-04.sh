#!/usr/bin/env bash
# /U-04.sh
# U-04 비밀번호 파일 보호 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 양호: 쉐도우(또는 OS 보안 저장소)에 비밀번호를 암호화해 저장
# 취약: /etc/passwd 에 비밀번호(해시 포함) 저장, 빈 비밀번호 필드, 암호화되지 않은 저장
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail). 비밀번호 값은 출력하지 않음
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-04.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}
TCB=${TCB_DIR:-/tcb}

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

# 비밀번호 필드 분류 -> locked | empty | hashed | plain
classify() {
    local v=$1 locked=0
    [ -n "$v" ] || { echo empty; return; }
    case "$v" in
        '*'|NP|'*NP*'|UP) echo locked; return ;;
        '*LK*'*) locked=1; v=${v#'*LK*'} ;;
        '!'*|'*'*) locked=1; while [[ $v == '!'* || $v == '*'* ]]; do v=${v:1}; done ;;
    esac
    local crypt='^\$[0-9A-Za-z_-]+\$.+'          # $1$, $5$, $6$, $y$ 등
    local aix='^\{[0-9A-Za-z_-]+\}.+'            # {ssha256} 등
    local des='^[./0-9A-Za-z]{13}([./0-9A-Za-z]{11})*$'
    if [ -z "$v" ] && [ "$locked" -eq 1 ]; then echo locked
    elif [[ $v =~ $crypt || $v =~ $des ]]; then echo hashed
    elif [ "$OS" = AIX ] && [[ $v =~ $aix ]]; then echo hashed
    else echo plain; fi
}

# /etc/passwd 두 번째 필드 점검. $1 = 보안 저장소를 가리키는 표시(x, !, *)
check_passwd() {
    local marker=$1 src="$ETC/passwd" user pw rest total=0
    local stored="" empty="" nis="" odd=""
    REF_USERS=()     # 비밀번호가 별도 저장소에 있는 계정
    if [ ! -r "$src" ]; then
        record passwd.file "$src" "읽기 가능" "파일 없음 또는 읽을 수 없음" manual
        return
    fi
    while IFS=: read -r user pw rest || [ -n "$user" ]; do
        case "$user" in ""|\#*) continue ;; +*|-*) add nis "$user"; continue ;; esac
        total=$((total + 1))
        if [ "$pw" = "$marker" ]; then REF_USERS+=("$user"); continue; fi
        case "$(classify "$pw")" in
            locked) ;;                    # 저장된 비밀번호 없음(로그인 잠금)
            empty)  add empty "$user" ;;
            hashed) add stored "$user" ;;
            *)      add odd "$user" ;;
        esac
    done <"$src"

    local expected="비밀번호 필드가 '$marker' 또는 잠금 표시"
    if [ "$total" -eq 0 ]; then
        record passwd.accounts "$src" "$expected" "계정 없음" manual
        return
    fi
    [ -z "$stored" ] || record passwd.hash_stored "$src" "$expected" "해시가 직접 저장된 계정: $stored" fail
    [ -z "$empty" ] || record passwd.empty_field "$src" "$expected" "빈 비밀번호 필드 계정: $empty" fail
    [ -z "$odd" ] || record passwd.unprotected "$src" "$expected" "평문 또는 알 수 없는 값 계정: $odd" fail
    [ -z "$nis" ] || record passwd.nis_entry "$src" "로컬 계정" "NIS 항목: $nis" manual
    [ -n "$stored$empty$odd" ] ||
        record passwd.password_field "$src" "$expected" "계정 ${total}개 모두 충족" pass
}

# 저장소의 "계정 -> 값" 판정 결과 기록
report_store() { # report_store key 파일 plain목록 empty목록 missing목록
    local expected="암호화 저장 또는 잠금"
    [ -z "$3" ] || record "$1.unencrypted" "$2" "$expected" "암호화되지 않은(알 수 없는 형식) 계정: $3" fail
    [ -z "$4" ] || record "$1.empty" "$2" "$expected" "빈 비밀번호 계정: $4" fail
    [ -z "$5" ] || record "$1.missing" "$2" "계정 항목 존재" "항목 없는 계정: $5" manual
    [ -n "$3$4$5" ] || record "$1.encrypted" "$2" "$expected" "충족" pass
}

check_shadow() { # Linux, Solaris, HP-UX 표준 모드
    local src="$ETC/shadow" user pw rest plain="" empty="" missing=""
    local -A seen=()
    if [ ! -f "$src" ]; then
        record shadow.file "$src" "파일 존재" "쉐도우 파일 없음" fail
        return
    fi
    if [ ! -r "$src" ]; then
        record shadow.file "$src" "읽기 가능" "읽을 수 없음" manual
        return
    fi
    while IFS=: read -r user pw rest || [ -n "$user" ]; do
        case "$user" in ""|\#*|+*|-*) continue ;; esac
        seen[$user]=1
        case "$(classify "$pw")" in
            empty) add empty "$user" ;;
            plain) add plain "$user" ;;
        esac
    done <"$src"
    for user in ${REF_USERS[@]+"${REF_USERS[@]}"}; do
        [ -n "${seen[$user]:-}" ] || add missing "$user"
    done
    report_store shadow "$src" "$plain" "$empty" "$missing"
}

check_aix() {
    local src="$ETC/security/passwd" line user="" v plain="" empty="" missing=""
    local -A seen=()
    check_passwd '!'
    if [ ! -r "$src" ]; then
        record security_passwd.file "$src" "읽기 가능" "파일 없음 또는 읽을 수 없음" manual
        return
    fi
    local stanza='^([^[:space:]*][^:]*):[[:space:]]*$'
    local entry='^[[:space:]]*password[[:space:]]*=[[:space:]]*([^[:space:]]*)'
    while IFS= read -r line || [ -n "$line" ]; do
        if [[ $line =~ $stanza ]]; then
            user=${BASH_REMATCH[1]}
        elif [[ -n $user && $line =~ $entry ]]; then
            v=${BASH_REMATCH[1]}
            seen[$user]=1
            case "$(classify "$v")" in
                empty) add empty "$user" ;;
                plain) add plain "$user" ;;
            esac
        fi
    done <"$src"
    for user in ${REF_USERS[@]+"${REF_USERS[@]}"}; do
        [ -n "${seen[$user]:-}" ] || add missing "$user"
    done
    report_store security_passwd "$src" "$plain" "$empty" "$missing"
}

check_hpux_trusted() {
    local dir="$TCB/files/auth" user f v plain="" empty="" missing=""
    check_passwd '*'
    for user in ${REF_USERS[@]+"${REF_USERS[@]}"}; do
        f="$dir/${user:0:1}/$user"
        if [ ! -r "$f" ]; then add missing "$user"; continue; fi
        # u_pwd=값: 형식. 값이 비어 있으면 빈 비밀번호
        if ! grep ':u_pwd=' "$f" >/dev/null 2>&1; then add missing "$user"; continue; fi
        v=$(tr ':' '\n' <"$f" | sed -n 's/^[[:space:]]*u_pwd=//p' | tail -n 1)
        case "$(classify "$v")" in
            empty) add empty "$user" ;;
            plain) add plain "$user" ;;
        esac
    done
    report_store tcb "$dir" "$plain" "$empty" "$missing"
}

command -v python3 >/dev/null 2>&1 || { echo "python3 필요" >&2; exit 2; }

if [ "$(id -u)" -ne 0 ]; then
    cce_fact privilege.root "id -u" "0" "$(id -u)" manual
    cce_finish manual NOT_ROOT "root 권한 필요: sudo bash $0"
    exit 2
fi

OS=$(uname -s)
case "$OS" in
    Linux|SunOS) check_passwd x; check_shadow ;;
    AIX)         check_aix ;;
    HP-UX)
        if [ -f "$TCB/files/auth/system/default" ]; then check_hpux_trusted
        else check_passwd x; check_shadow; fi ;;
    *) record os.type "uname -s" "Linux, SunOS, AIX, HP-UX" "$OS" manual ;;
esac

# ---------- 결과 출력 (취약 > 수동확인 > 양호) ----------
if [ -n "$VULN" ]; then
    status=fail reason=PASSWORD_FILE_NOT_PROTECTED code=1 summary="취약 항목: $VULN"
elif [ -n "$MANUAL" ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=pass reason=PASSWORD_FILE_PROTECTED code=0
    summary="비밀번호가 쉐도우 또는 보안 저장소에 보호되어 저장됨"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"