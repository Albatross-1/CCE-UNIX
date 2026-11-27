#!/usr/bin/env bash
# U-01 조치(SSH): PermitRootLogin no 적용. 실패하면 원래 설정으로 복구
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
DIR=${SSH_DIR:-/etc/ssh}
MAIN="$DIR/sshd_config"
BACKUP="${BACKUP_ROOT:-/root}/u01_backup_$(date +%Y%m%d_%H%M%S)"
RE='^[[:space:]]*PermitRootLogin([[:space:]=]|$)'

die() { echo "[중단] $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ -f "$MAIN" ] || die "$MAIN 없음"
sshd -t || die "현재 설정에 이미 문법 오류가 있음"

files=("$MAIN")
for f in "$DIR"/sshd_config.d/*.conf; do
    [ -f "$f" ] && files+=("$f")
done

# Match 블록 안의 root 허용은 의도한 예외일 수 있어 자동 수정하지 않음
for f in "${files[@]}"; do
    awk 'tolower($1)=="match"{m=1} m && tolower($1)~/^permitrootlogin/{f=1} END{exit f}' "$f" ||
        die "$f 의 Match 블록에 PermitRootLogin 있음. 직접 확인 필요"
done

# 백업
mkdir -m 700 "$BACKUP"
for i in "${!files[@]}"; do cp -p "${files[$i]}" "$BACKUP/$i"; done

restore() {
    for i in "${!files[@]}"; do cp -p "$BACKUP/$i" "${files[$i]}"; done
    echo "[복구] 원래 설정으로 되돌림 (백업: $BACKUP)" >&2
}
trap restore ERR

# 기존 설정 줄을 모두 no 로 변경, 하나도 없으면 맨 위에 추가
found=0
for f in "${files[@]}"; do
    if grep -qiE "$RE" "$f"; then
        sed -i --follow-symlinks -E "s/$RE.*/PermitRootLogin no/I" "$f"
        found=1
        echo "수정: $f"
    fi
done
[ "$found" -eq 1 ] || sed -i --follow-symlinks '1i PermitRootLogin no' "$MAIN"

# 검증 후 반영
sshd -t
val=$(sshd -T | awk '$1=="permitrootlogin"{print $2}')
if [ "$val" != "no" ]; then
    restore
    die "적용값이 '$val'. 다른 설정 위치 확인 필요"
fi

if systemctl is-active --quiet sshd; then
    systemctl reload sshd
elif systemctl is-active --quiet ssh; then
    systemctl reload ssh
else
    echo "[주의] 실행 중인 ssh 서비스를 찾지 못함 (소켓 방식이면 다음 접속부터 적용)"
fi

trap - ERR
echo "[완료] PermitRootLogin no (백업: $BACKUP)"