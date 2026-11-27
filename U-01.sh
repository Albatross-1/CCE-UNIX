#!/usr/bin/env bash
# U-01 root 계정 원격 접속 제한 (Linux): 점검 -> 확인 후 SSH 조치 -> 재점검
# 사용: sudo bash U-01.sh          (취약하면 조치 여부를 물어봄)
#       sudo bash U-01.sh --check  (점검만)
# 종료 코드: 0=양호, 1=취약, 2=수동확인 또는 실행 오류
set -uo pipefail
export PATH="$PATH:/usr/sbin:/sbin"

SSH_DIR=${SSH_DIR:-/etc/ssh}
ETC=${ETC_DIR:-/etc}
MAIN="$SSH_DIR/sshd_config"
RE='^[[:space:]]*PermitRootLogin([[:space:]=]|$)'

good()   { echo "  [양호] $*"; }
bad()    { echo "  [취약] $*"; }
manual() { echo "  [확인] $*"; }

# 상태값 우선순위: 취약 > 수동확인 > 양호
mark() { # mark 변수명 새상태
    local cur=${!1}
    [ "$cur" = "취약" ] && return
    [ "$cur" = "수동확인" ] && [ "$2" = "양호" ] && return
    printf -v "$1" '%s' "$2"
}

config_files() {
    local f
    [ -f "$MAIN" ] && echo "$MAIN"
    for f in "$SSH_DIR"/sshd_config.d/*.conf; do
        [ -f "$f" ] && echo "$f"
    done
}

# Match 블록 안에서 root 접속을 no 이외로 둔 줄 출력
match_root() {
    local f
    while IFS= read -r f; do
        awk -v file="$f" '
            tolower($1)=="match" {m=1}
            m && tolower($1) ~ /^permitrootlogin/ {
                line=tolower($0); gsub(/"/,"",line)
                if (line !~ /permitrootlogin[ \t=]+no([ \t]|$)/) print file ":" NR ": " $0
            }' "$f"
    done < <(config_files)
}

check_ssh() {
    SSH_STATE="양호"
    echo "== SSH =="
    if ! { pgrep -x sshd >/dev/null 2>&1 ||
           systemctl is-active --quiet ssh.socket 2>/dev/null ||
           systemctl is-active --quiet sshd.socket 2>/dev/null; }; then
        good "SSH 서비스 미사용"
        return
    fi

    local conf val m
    if conf=$(sshd -T 2>/dev/null); then
        val=$(awk '$1=="permitrootlogin"{print $2}' <<<"$conf")
        case "$val" in
            no) good "PermitRootLogin no" ;;
            "") manual "PermitRootLogin 값을 읽지 못함"; mark SSH_STATE 수동확인 ;;
            *)  bad "PermitRootLogin $val"; mark SSH_STATE 취약 ;;
        esac
    else
        manual "sshd -T 실행 실패 (설정 문법 확인 필요)"; mark SSH_STATE 수동확인
    fi

    m=$(match_root)
    if [ -n "$m" ]; then
        manual "Match 블록에 root 접속 허용 설정 있음"
        echo "$m" | sed 's/^/         /'
        mark SSH_STATE 수동확인
    fi
}

check_telnet() {
    TELNET_STATE="양호"
    echo "== Telnet =="
    if ! command -v ss >/dev/null 2>&1; then
        manual "ss 명령이 없어 23번 포트 확인 불가"; mark TELNET_STATE 수동확인
        return
    fi
    if [ -z "$(ss -H -lnt 'sport = :23' 2>/dev/null)" ]; then
        good "Telnet 미사용 (23/tcp 대기 없음)"
        return
    fi

    local pam="$ETC/pam.d/login"
    [ -f "$ETC/pam.d/remote" ] && pam="$ETC/pam.d/remote"

    if grep -qsE '^[[:space:]]*auth[[:space:]]+(required|requisite)[[:space:]]+([^[:space:]]*/)?pam_securetty\.so' "$pam"; then
        good "$pam 에 pam_securetty 적용"
    else
        bad "$pam 에 pam_securetty 없음"; mark TELNET_STATE 취약
    fi

    if [ ! -f "$ETC/securetty" ]; then
        bad "$ETC/securetty 파일 없음"; mark TELNET_STATE 취약
    elif grep -qE '^[[:space:]]*pts/' "$ETC/securetty"; then
        bad "$ETC/securetty 에 pts/ 항목 존재"; mark TELNET_STATE 취약
    else
        good "$ETC/securetty 에 pts/ 항목 없음"
    fi

    if [ -z "$(find /lib /lib64 /usr/lib /usr/lib64 -name pam_securetty.so 2>/dev/null)" ]; then
        manual "pam_securetty.so 모듈 없음: Telnet 비활성화 권장"; mark TELNET_STATE 수동확인
    fi
}

check_all() {
    check_ssh
    check_telnet
    TOTAL="양호"
    mark TOTAL "$SSH_STATE"
    mark TOTAL "$TELNET_STATE"
    echo "== 결과 =="
    echo "  SSH    : $SSH_STATE"
    echo "  Telnet : $TELNET_STATE"
    echo "  U-01   : $TOTAL"
}

# SSH 조치: 백업 -> 수정 -> 검증 -> reload, 실패하면 복구
fix_ssh() {
    local files=() f i found=0 val svc="" backup
    [ -f "$MAIN" ] || { echo "[중단] $MAIN 없음"; return 1; }
    sshd -t || { echo "[중단] 현재 설정에 문법 오류가 있음"; return 1; }
    [ -z "$(match_root)" ] || { echo "[중단] Match 블록의 설정을 먼저 직접 확인하세요"; return 1; }

    while IFS= read -r f; do files+=("$f"); done < <(config_files)

    backup="${BACKUP_ROOT:-/root}/u01_backup_$(date +%Y%m%d_%H%M%S)"
    mkdir -m 700 "$backup" || return 1
    for i in "${!files[@]}"; do
        cp -p "${files[$i]}" "$backup/$i" || { echo "[중단] 백업 실패"; return 1; }
    done

    restore() {
        for i in "${!files[@]}"; do cp -p "$backup/$i" "${files[$i]}"; done
        echo "[복구] 원래 설정으로 되돌림 (백업: $backup)"
    }

    for f in "${files[@]}"; do
        if grep -qiE "$RE" "$f"; then
            sed -i --follow-symlinks -E "s/$RE.*/PermitRootLogin no/I" "$f" || { restore; return 1; }
            found=1
            echo "  수정: $f"
        fi
    done
    if [ "$found" -eq 0 ]; then
        sed -i --follow-symlinks '1i PermitRootLogin no' "$MAIN" || { restore; return 1; }
        echo "  추가: $MAIN"
    fi

    sshd -t || { restore; return 1; }
    val=$(sshd -T | awk '$1=="permitrootlogin"{print $2}')
    [ "$val" = "no" ] || { echo "[중단] 적용값이 '$val'"; restore; return 1; }

    if systemctl is-active --quiet sshd; then svc=sshd
    elif systemctl is-active --quiet ssh; then svc=ssh
    fi
    if [ -n "$svc" ]; then
        systemctl reload "$svc" || { restore; return 1; }
    else
        echo "  [주의] 실행 중인 ssh 서비스를 찾지 못함: 반영 여부 확인 필요"
    fi
    echo "  백업 위치: $backup"
}

exit_code() { case "$1" in 양호) exit 0 ;; 취약) exit 1 ;; *) exit 2 ;; esac; }

[ "$(id -u)" -eq 0 ] || { echo "root 권한 필요: sudo bash $0" >&2; exit 2; }

echo "######## 1. 조치 전 점검 ########"
check_all
before_ssh=$SSH_STATE before_telnet=$TELNET_STATE before=$TOTAL

[ "$TELNET_STATE" = "취약" ] && echo "※ Telnet 은 자동 조치하지 않음: 서비스 비활성화 권장"
if [ "${1:-}" = "--check" ] || [ "$SSH_STATE" != "취약" ]; then
    exit_code "$TOTAL"
fi

echo
echo "일반 계정의 SSH 접속과 sudo 사용을 먼저 확인하세요."
read -r -p "SSH 조치를 진행할까요? [y/N] " ans || ans=""
[[ "$ans" =~ ^[Yy]$ ]] || { echo "조치하지 않고 종료"; exit_code "$TOTAL"; }

echo
echo "######## 2. SSH 조치 ########"
fix_ssh || echo "[실패] SSH 조치를 완료하지 못함"

echo
echo "######## 3. 조치 후 점검 ########"
check_all

echo
echo "######## 요약 (조치 전 -> 조치 후) ########"
echo "  SSH    : $before_ssh -> $SSH_STATE"
echo "  Telnet : $before_telnet -> $TELNET_STATE"
echo "  U-01   : $before -> $TOTAL"
exit_code "$TOTAL"