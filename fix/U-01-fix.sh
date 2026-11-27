#!/usr/bin/env bash
# U-01 조치(SSH): PermitRootLogin no 적용. 실패하면 원래 설정으로 복구
# 결과: YAML (표준 출력) / 종료 코드: 0=성공, 그 외=실패
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
DIR=${SSH_DIR:-/etc/ssh}
MAIN="$DIR/sshd_config"
BACKUP="${BACKUP_ROOT:-/root}/u01_backup_$(date +%Y%m%d_%H%M%S)"
RE='^[[:space:]]*PermitRootLogin([[:space:]=]|$)'

RESULT="실패"
files=()
CHANGED=()       # 수정한 파일
MESSAGES=()      # 결과에 남길 메시지
BEFORE=""
BACKUP_DONE=0
RESTORED=false
ERRLINE=""

log() { MESSAGES+=("$*"); }
die() { log "[중단] $*"; exit 1; }

# YAML 작은따옴표 문자열, 빈 값은 null
quote() {
    local q="'"
    if [ -z "$1" ]; then echo null; else printf "'%s'\n" "${1//$q/$q$q}"; fi
}
list() { # list 키 값...
    local key=$1 v
    shift
    if [ "$#" -eq 0 ]; then echo "$key: []"; return; fi
    echo "$key:"
    for v in "$@"; do echo "  - $(quote "$v")"; done
}
current_value() { sshd -T 2>/dev/null | awk '$1=="permitrootlogin"{print $2}'; }

restore() {
    local i ok=true
    for i in "${!files[@]}"; do cp -p "$BACKUP/$i" "${files[$i]}" || ok=false; done
    RESTORED=$ok
    if [ "$ok" = true ]; then
        log "[복구] 원래 설정으로 되돌림"
    else
        log "[복구 실패] 백업 파일로 직접 복구 필요"
    fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 YAML 출력
report() {
    local code=$? after
    trap - EXIT ERR
    set +e
    if [ "$RESULT" != "성공" ]; then
        [ -z "$ERRLINE" ] || log "명령 실패 (${ERRLINE}번째 줄)"
        [ "$BACKUP_DONE" -eq 0 ] || restore
    fi
    after=$(current_value)

    echo "---"
    echo "check_id: U-01"
    echo "action: fix"
    echo "title: $(quote "root 계정 원격 접속 제한")"
    echo "hostname: $(quote "$(uname -n)")"
    echo "executed_at: $(quote "$(date +%Y-%m-%dT%H:%M:%S%:z)")"
    echo "result: $RESULT"
    echo "permit_root_login:"
    echo "  before: $(quote "$BEFORE")"
    echo "  after: $(quote "$after")"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        echo "backup: $(quote "$BACKUP")"
    else
        echo "backup: null"
    fi
    echo "restored: $RESTORED"
    list changed_files ${CHANGED[@]+"${CHANGED[@]}"}
    list messages ${MESSAGES[@]+"${MESSAGES[@]}"}
    exit "$code"
}
trap report EXIT
trap 'ERRLINE=$LINENO' ERR

[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ -f "$MAIN" ] || die "$MAIN 없음"
sshd -t || die "현재 설정에 이미 문법 오류가 있음"
BEFORE=$(current_value)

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
BACKUP_DONE=1

# 기존 설정 줄을 모두 no 로 변경, 하나도 없으면 맨 위에 추가
for f in "${files[@]}"; do
    if grep -qiE "$RE" "$f"; then
        sed -i --follow-symlinks -E "s/$RE.*/PermitRootLogin no/I" "$f"
        CHANGED+=("$f")
    fi
done
if [ "${#CHANGED[@]}" -eq 0 ]; then
    sed -i --follow-symlinks '1i PermitRootLogin no' "$MAIN"
    CHANGED+=("$MAIN")
fi

# 검증 후 반영
sshd -t
val=$(current_value)
[ "$val" = "no" ] || die "적용값이 '$val'. 다른 설정 위치 확인 필요"

if systemctl is-active --quiet sshd; then
    systemctl reload sshd
elif systemctl is-active --quiet ssh; then
    systemctl reload ssh
else
    log "[주의] 실행 중인 ssh 서비스를 찾지 못함 (소켓 방식이면 다음 접속부터 적용)"
fi

RESULT="성공"
log "[완료] PermitRootLogin no"