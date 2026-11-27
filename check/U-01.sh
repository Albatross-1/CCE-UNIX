#!/usr/bin/env bash
# U-01 root 계정 원격 접속 제한 - 점검 전용(Linux). 설정은 바꾸지 않음
# 종료 코드: 0=양호, 1=취약, 2=수동확인(또는 실행 오류)
set -u
export PATH="$PATH:/usr/sbin:/sbin"

vuln=0
manual=0
good()  { echo "  [양호] $*"; }
bad()   { echo "  [취약] $*"; vuln=1; }
check() { echo "  [확인] $*"; manual=1; }

[ "$(id -u)" -eq 0 ] || { echo "root 권한 필요: sudo bash $0" >&2; exit 2; }

echo "== SSH =="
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

echo "== Telnet =="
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

echo "== 결과 =="
if [ "$vuln" -eq 1 ]; then echo "U-01: 취약"; exit 1; fi
if [ "$manual" -eq 1 ]; then echo "U-01: 수동확인"; exit 2; fi
echo "U-01: 양호"