#!/usr/bin/env bash
# /U-06.sh
# U-06 사용자 계정 su 기능 제한 - 점검 전용(Linux, Solaris, AIX, HP-UX). 설정은 바꾸지 않음
# 양호: su 를 특정 그룹 사용자만 사용하도록 제한 (Linux: pam_wheel 또는 su 파일 권한,
#       그 외: su 파일 권한). 일반 사용자 계정이 없으면 제한 불필요
# 취약: 모든 사용자가 su 를 사용할 수 있음
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
#       두 방식 중 하나만 충족하면 pass 이며, 나머지 방식의 항목도 pass 로 표시
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
# 필요: bash 4 이상, python3 / 실행: sudo bash U-06.sh
set -u
export PATH="$PATH:/usr/sbin:/sbin"
[ -d /usr/xpg4/bin ] && PATH=/usr/xpg4/bin:$PATH
ETC=${ETC_DIR:-/etc}
SU_LIST=${SU_PATHS:-"/usr/bin/su /bin/su"}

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

# 계정 DB 출력: db passwd|group (실제 /etc 점검이면 NIS/LDAP 포함)
db() {
    cat "$ETC/$1" 2>/dev/null
    if [ "$ETC" = /etc ] && command -v getent >/dev/null 2>&1; then
        echo
        getent "$1" 2>/dev/null
    fi
}

# 그룹 구성원(보조 그룹 + 기본 그룹). 그룹이 없으면 실패
members() {
    local line gid list
    line=$(db group | awk -F: -v g="$1" '$1 == g { print; exit }')
    [ -n "$line" ] || return 1
    IFS=: read -r _ _ gid list <<<"$line"
    { tr ',' '\n' <<<"$list"; db passwd | awk -F: -v g="$gid" '$4 == g { print $1 }'; } |
        awk 'NF && !seen[$0]++' | paste -s -d ',' -
}

# ---------- 일반 사용자 계정 확인 ----------
# 결과: USERS=none|exists|unknown
check_users() {
    local src="$ETC/passwd" min=$1 v list
    if [ ! -r "$src" ]; then
        USERS=unknown
        record users.general "$src" "읽기 가능" "파일 없음 또는 읽을 수 없음" manual
        return
    fi
    if [ -r "$ETC/login.defs" ]; then
        v=$(awk '$1 == "UID_MIN" { v=$2 } END { print v }' "$ETC/login.defs")
        [[ $v =~ ^[0-9]+$ ]] && min=$v
    fi
    list=$(db passwd | awk -F: -v min="$min" '
        $1 ~ /^[+#-]/ || NF < 7 { next }
        $3 !~ /^[0-9]+$/ || $3+0 < min { next }
        $3 == 60001 || $3 == 60002 || $3 == 65534 || $3 == 65535 || $3 == 4294967294 { next }
        $7 ~ /\/(nologin|false|sync|shutdown|halt)$/ { next }
        !seen[$1]++ { print $1 }' | paste -s -d ',' -)
    if [ -n "$list" ]; then
        USERS=exists
        record users.general "passwd (UID >= $min)" "일반 계정 확인" "일반 계정: $list" pass
    elif grep '^[+-]' "$src" >/dev/null 2>&1; then
        USERS=unknown
        record users.general "$src" "계정 확인 가능" "NIS 항목이 있어 확인 필요" manual
    else
        USERS=none
        record users.general "passwd (UID >= $min)" "일반 계정 확인" "일반 계정 없음" pass
    fi
}

# ---------- PAM (Linux) ----------
# pam.d 파일의 auth 줄 해석. 출력: "판정|내용|그룹"
parse_pam() {
    awk '
        { sub(/#.*/, "") }
        $1 == "@include" { if ($2 != "su") early = 1; else inc = 1; next }
        $1 != "auth" && $1 != "-auth" { next }
        {
            ctl = $2; i = 3
            if (ctl ~ /^\[/) { while (ctl !~ /\]$/ && i <= NF) ctl = ctl " " $(i++) }
            mod = $i; sub(/.*\//, "", mod)
            if (ctl == "include" || ctl == "substack") {
                if (mod == "su") { inc = 1; if (early) incbad = 1 }
                else if (ctl == "include") early = 1
                next
            }
            if (mod == "pam_wheel.so") {
                group = "wheel"; odd = 0
                for (j = i + 1; j <= NF; j++) {
                    if ($j ~ /^group=/) group = substr($j, 7)
                    if ($j == "deny" || $j == "root_only") odd = 1
                }
                if (ctl == "required" || ctl == "requisite") {
                    if (odd || early) { amb = 1; why = odd ? "deny/root_only 옵션 사용" : "앞선 인증 설정이 제한을 우회할 수 있음"; g = group }
                    else if (!ok) { ok = 1; g = group; line = $0 }
                } else if (ctl ~ /^\[/) { amb = 1; why = "복합 제어값 사용"; g = group }
                next
            }
            if ((ctl == "sufficient" && mod != "pam_rootok.so") || ctl ~ /^\[.*(done|success=[0-9])/) early = 1
        }
        END {
            gsub(/[[:space:]]+/, " ", line)
            if (ok) print "pass|" line "|" g
            else if (amb) print "manual|" why "|" g
            else if (inc && !incbad) print "include|su 설정 포함|"
            else print "fail|제한하는 pam_wheel.so 설정 없음|"
        }' "$1"
}

check_pam() { # 결과: PAM=pass|manual|fail
    local su="$ETC/pam.d/su" sul="$ETC/pam.d/su-l" state info group list
    local expected="auth required pam_wheel.so (use_uid 또는 group=)"
    PAM=fail
    if [ ! -f "$su" ]; then
        record pam.su "$su" "$expected" "파일 없음" fail
        return
    fi
    if [ ! -r "$su" ]; then
        PAM=manual
        record pam.su "$su" "읽기 가능" "읽을 수 없음" manual
        return
    fi
    IFS='|' read -r state info group < <(parse_pam "$su")
    [ "$state" != include ] || state=manual
    PAM=$state
    record pam.su "$su" "$expected" "$info" "$state"
    [ -n "$group" ] || return 0

    if list=$(members "$group"); then
        record pam.group "group: $group" "허용 그룹 존재" "구성원: ${list:-없음(root 외 su 불가)}" pass
    else
        [ "$PAM" != pass ] || PAM=manual
        record pam.group "group: $group" "허용 그룹 존재" "그룹 없음" manual
    fi
    # su - 는 su-l 설정을 사용하므로 같은 제한이 적용되는지 확인
    if [ "$PAM" = pass ] && [ -f "$sul" ]; then
        IFS='|' read -r state info group < <(parse_pam "$sul")
        case "$state" in
            pass|include) record pam.su_l "$sul" "su 설정 포함 또는 자체 제한" "$info" pass ;;
            *) PAM=manual
               record pam.su_l "$sul" "su 설정 포함 또는 자체 제한" "su - 에 제한이 적용되는지 확인 필요" manual ;;
        esac
    fi
}

# ---------- su 파일 권한 ----------
check_perm() { # 결과: PERM=pass|manual|fail
    local p q mode group list seen=() dup
    local expected="특정 그룹만 실행(예: 4750), 기타 사용자 실행 권한 없음"
    PERM=""
    for p in $SU_LIST; do
        [ -e "$p" ] || continue
        dup=0
        for q in ${seen[@]+"${seen[@]}"}; do [ "$p" -ef "$q" ] && dup=1; done
        [ "$dup" -eq 0 ] || continue
        seen+=("$p")
        read -r mode _ _ group _ < <(ls -ldL "$p")
        local state=pass note=""
        case "${mode:9:1}" in
            x|t) state=fail note="모든 사용자 실행 가능" ;;
        esac
        if [ "$state" = pass ]; then
            case "$mode" in *+) state=manual note="ACL 설정 있음" ;; esac
            case "$group" in
                users|staff|other|nogroup|nobody) state=manual note="범위가 넓은 그룹" ;;
            esac
            if list=$(members "$group"); then note="${note:+$note, }구성원: ${list:-없음}"
            else state=manual note="${note:+$note, }그룹 정보 확인 불가"; fi
        fi
        record su.permission "$p" "$expected" "$mode 그룹=$group, $note" "$state"
        # 하나라도 열려 있으면 fail, 그다음 manual
        case "$state:$PERM" in
            fail:*) PERM=fail ;;
            manual:|manual:pass) PERM=manual ;;
            pass:) PERM=pass ;;
        esac
    done
    if [ -z "$PERM" ]; then
        PERM=manual
        record su.permission "$SU_LIST" "su 파일 확인" "su 파일 없음" manual
    fi
}

command -v python3 >/dev/null 2>&1 || { echo "python3 필요" >&2; exit 2; }

if [ "$(id -u)" -ne 0 ]; then
    cce_fact privilege.root "id -u" "0" "$(id -u)" manual
    cce_finish manual NOT_ROOT "root 권한 필요: sudo bash $0"
    exit 2
fi

OS=$(uname -s)
USERS=unknown PAM=fail PERM=fail
case "$OS" in
    Linux) check_users 1000; check_pam; check_perm ;;
    SunOS) check_users 100; check_perm ;;
    AIX)   check_users 200; check_perm ;;
    HP-UX) check_users 100; check_perm ;;
    *) PERM=manual; record os.type "uname -s" "Linux, SunOS, AIX, HP-UX" "$OS" manual ;;
esac

# ---------- 결과 출력 ----------
if [ "$USERS" = none ]; then
    status=pass reason=NO_GENERAL_USER code=0
    summary="일반 사용자 계정이 없어 su 제한 불필요"
elif [ "$PAM" = pass ] || [ "$PERM" = pass ]; then
    status=pass reason=SU_RESTRICTED code=0
    method=""
    [ "$PAM" != pass ] || method="PAM(pam_wheel)"
    [ "$PERM" != pass ] || method="${method:+$method, }su 파일 권한"
    summary="su 가 특정 그룹으로 제한됨: $method"
elif [ "$PAM" = manual ] || [ "$PERM" = manual ] || [ "$USERS" = unknown ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2 summary="확인 필요: $MANUAL"
else
    status=fail reason=SU_NOT_RESTRICTED code=1 summary="su 사용 제한 없음: $VULN"
fi

# 양호이면 필요 없는 방식의 항목은 충족으로 표시 (실제 설정값은 observed 에 남김)
# cce_facts 는 key, source, expected, observed, result 5개씩 저장됨
if [ "$status" = pass ]; then
    for ((i = 0; i < ${#cce_facts[@]}; i += 5)); do
        [ "${cce_facts[i+4]}" = fail ] || continue
        case "${cce_facts[i]}" in
            pam.*|su.permission) ;;
            *) continue ;;
        esac
        if [ "$reason" = NO_GENERAL_USER ]; then why="일반 계정이 없어 제한 불필요"
        else why="$method 방식으로 제한되어 추가 적용 불필요"; fi
        cce_facts[i+2]="PAM 또는 파일 권한 중 하나로 제한 (현재 항목 기준: ${cce_facts[i+2]})"
        cce_facts[i+3]="${cce_facts[i+3]} -> $why"
        cce_facts[i+4]=pass
    done
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"