#!/usr/bin/env bash
# /U-01.sh
# U-01 root 계정 원격 접속 제한 - 점검 전용(Linux). 설정은 바꾸지 않음
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail). code 는 파일 이름에서 가져오므로 U-01.sh 로 저장
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
# 수동확인은 JSON 에서 fail 이며 reason_code 로 구분
set -u
export PATH="$PATH:/usr/sbin:/sbin"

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

command -v python3 >/dev/null 2>&1 || { echo "python3 필요" >&2; exit 2; }

if [ "$(id -u)" -ne 0 ]; then
    cce_fact privilege.root "id -u" "0" "$(id -u)" manual
    cce_finish manual NOT_ROOT "root 권한 필요: sudo bash $0"
    exit 2
fi

# ---------- SSH ----------
if pgrep -x sshd >/dev/null 2>&1 ||
   systemctl is-active --quiet ssh.socket 2>/dev/null ||
   systemctl is-active --quiet sshd.socket 2>/dev/null; then
    # sshd -T: Include 파일까지 반영한 실제 적용값
    if conf=$(sshd -T 2>/dev/null); then
        val=$(awk '$1=="permitrootlogin"{print $2}' <<<"$conf")
        case "$val" in
            no) result=pass ;;
            "") result=manual val="값 없음" ;;
            *)  result=fail ;;
        esac
        record ssh.permit_root_login "sshd -T" "no" "$val" "$result"
    else
        record ssh.permit_root_login "sshd -T" "no" "명령 실행 실패" manual
    fi
    # Match 블록은 위 결과에 반영되지 않으므로 별도 확인
    if grep -rqsiE '^[[:space:]]*Match[[:space:]]' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/; then
        record ssh.match_block "/etc/ssh/sshd_config, sshd_config.d" \
            "Match 블록 없음" "Match 블록 존재 (PermitRootLogin 확인 필요)" manual
    fi
else
    record ssh.service "pgrep, systemctl" "미사용 또는 root 접속 차단" "미사용" pass
fi

# ---------- Telnet ----------
if ! command -v ss >/dev/null 2>&1; then
    record telnet.service "ss" "미사용 또는 root 접속 차단" "ss 명령 없음" manual
elif [ -z "$(ss -H -lnt 'sport = :23' 2>/dev/null)" ]; then
    record telnet.service "ss -lnt" "미사용 또는 root 접속 차단" "23/tcp 대기 없음" pass
else
    # RHEL 계열의 원격 로그인은 /etc/pam.d/remote 를 사용
    pam=/etc/pam.d/login
    [ -f /etc/pam.d/remote ] && pam=/etc/pam.d/remote

    if grep -qsE '^[[:space:]]*auth[[:space:]]+(required|requisite)[[:space:]]+([^[:space:]]*/)?pam_securetty\.so' "$pam"; then
        record telnet.pam_securetty "$pam" "pam_securetty 적용" "적용" pass
    else
        record telnet.pam_securetty "$pam" "pam_securetty 적용" "미적용" fail
    fi

    if [ ! -f /etc/securetty ]; then
        record telnet.securetty /etc/securetty "파일 존재, pts/ 항목 없음" "파일 없음" fail
    elif grep -qE '^[[:space:]]*pts/' /etc/securetty; then
        record telnet.securetty /etc/securetty "파일 존재, pts/ 항목 없음" "pts/ 항목 존재" fail
    else
        record telnet.securetty /etc/securetty "파일 존재, pts/ 항목 없음" "pts/ 항목 없음" pass
    fi

    if [ -z "$(find /lib /lib64 /usr/lib /usr/lib64 -name pam_securetty.so 2>/dev/null)" ]; then
        record telnet.pam_module "/lib, /usr/lib" "pam_securetty.so 존재" "모듈 없음" manual
    fi
fi

# ---------- 결과 출력 ----------
join() { local IFS=';'; echo "$*"; }

if [ "${#vuln[@]}" -gt 0 ]; then
    status=fail reason=ROOT_REMOTE_LOGIN_ALLOWED code=1
    summary="취약 항목: $(join "${vuln[@]}")"
elif [ "${#manual[@]}" -gt 0 ]; then
    status=manual reason=MANUAL_REVIEW_REQUIRED code=2
    summary="확인 필요: $(join "${manual[@]}")"
else
    status=pass reason=ROOT_REMOTE_LOGIN_BLOCKED code=0
    summary="root 원격 접속이 차단되었거나 원격터미널 서비스를 사용하지 않음"
fi

cce_finish "$status" "$reason" "$summary" || exit 2
exit "$code"