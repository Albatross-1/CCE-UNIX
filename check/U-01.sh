#!/usr/bin/env bash
# U-01 root 계정 원격 접속 제한 - 점검 전용(Linux). 설정은 바꾸지 않음
# 결과: YAML (표준 출력)
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
set -u
export PATH="$PATH:/usr/sbin:/sbin"

# 상태 우선순위: 취약 > 수동확인 > 양호
SERVICE=""
declare -A STATE=([SSH]="양호" [Telnet]="양호")
declare -A DETAIL=([SSH]="" [Telnet]="")

# YAML 작은따옴표 문자열 ( ' 는 '' 로 바꿔야 함 )
quote() { local q="'"; printf "'%s'" "${1//$q/$q$q}"; }

add() { # add 상태 메시지
    DETAIL[$SERVICE]+="      - status: $1"$'\n'
    DETAIL[$SERVICE]+="        message: $(quote "$2")"$'\n'
}
good()  { add 양호 "$*"; }
bad()   { add 취약 "$*"; STATE[$SERVICE]="취약"; }
check() {
    add 수동확인 "$*"
    [ "${STATE[$SERVICE]}" = "취약" ] || STATE[$SERVICE]="수동확인"
}

[ "$(id -u)" -eq 0 ] || { echo "root 권한 필요: sudo bash $0" >&2; exit 2; }

# ---------- SSH ----------
SERVICE=SSH
if pgrep -x sshd >/dev/null 2>&1 ||
   systemctl is-active --quiet ssh.socket 2>/dev/null ||
   systemctl is-active --quiet sshd.socket 2>/dev/null; then
    # sshd -T: Include 파일까지 반영한 실제 적용값
    if conf=$(sshd -T 2>/dev/null); then
        val=$(awk '$1=="permitrootlogin"{print $2}' <<<"$conf")
        case "$val" in
            no) good "PermitRootLogin no" ;;
            "") check "PermitRootLogin 값을 읽지 못함" ;;
            *)  bad "PermitRootLogin $val" ;;
        esac
    else
        check "sshd -T 실행 실패 (설정 문법 확인 필요)"
    fi
    # Match 블록은 위 결과에 반영되지 않으므로 별도 확인
    if grep -rqsiE '^[[:space:]]*Match[[:space:]]' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/; then
        check "Match 블록 존재: 내부의 PermitRootLogin 확인"
    fi
else
    good "SSH 서비스 미사용"
fi

# ---------- Telnet ----------
SERVICE=Telnet
if ! command -v ss >/dev/null 2>&1; then
    check "ss 명령이 없어 23번 포트 확인 불가"
elif [ -z "$(ss -H -lnt 'sport = :23' 2>/dev/null)" ]; then
    good "Telnet 미사용 (23/tcp 대기 없음)"
else
    # RHEL 계열의 원격 로그인은 /etc/pam.d/remote 를 사용
    pam=/etc/pam.d/login
    [ -f /etc/pam.d/remote ] && pam=/etc/pam.d/remote

    if grep -qsE '^[[:space:]]*auth[[:space:]]+(required|requisite)[[:space:]]+([^[:space:]]*/)?pam_securetty\.so' "$pam"; then
        good "$pam 에 pam_securetty 적용"
    else
        bad "$pam 에 pam_securetty 없음"
    fi

    if [ ! -f /etc/securetty ]; then
        bad "/etc/securetty 파일 없음 (root 제한이 동작하지 않음)"
    elif grep -qE '^[[:space:]]*pts/' /etc/securetty; then
        bad "/etc/securetty 에 pts/ 항목 존재"
    else
        good "/etc/securetty 에 pts/ 항목 없음"
    fi

    if [ -z "$(find /lib /lib64 /usr/lib /usr/lib64 -name pam_securetty.so 2>/dev/null)" ]; then
        check "pam_securetty.so 모듈 없음: Telnet 비활성화 권장"
    fi
fi

# ---------- 결과 출력 ----------
total="양호" code=0
for s in SSH Telnet; do
    case "${STATE[$s]}" in
        취약) total="취약"; code=1 ;;
        수동확인) [ "$code" -eq 1 ] || { total="수동확인"; code=2; } ;;
    esac
done

echo "---"
echo "check_id: U-01"
echo "title: $(quote "root 계정 원격 접속 제한")"
echo "hostname: $(quote "$(uname -n)")"
echo "checked_at: $(quote "$(date +%Y-%m-%dT%H:%M:%S%:z)")"
echo "result: $total"
echo "items:"
for s in SSH Telnet; do
    echo "  - service: $s"
    echo "    result: ${STATE[$s]}"
    echo "    details:"
    printf '%s' "${DETAIL[$s]}"
done
exit "$code"