#!/usr/bin/env bash
# /U-01.fix
# U-01 조치(SSH): PermitRootLogin no 적용. 실패하면 원래 설정으로 복구
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail) / 종료 코드: 0=조치 성공, 그 외=실패
# code 는 파일 이름에서 가져오므로 fix/U-01.sh 로 저장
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
RELOADED=1
ERRLINE=""

log() { MESSAGES+=("$*"); }
die() { log "[중단] $*"; exit 1; }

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

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? after status=fail reason state=fail item
    local before_result=fail restore_result=fail change_result=fail
    trap - EXIT ERR
    set +e
    if [ "$RESULT" != "성공" ]; then
        [ -z "$ERRLINE" ] || log "명령 실패 (${ERRLINE}번째 줄)"
        [ "$BACKUP_DONE" -eq 0 ] || restore
    fi
    after=$(current_value)
    [ "$after" != "no" ] || state=pass

    # 조치 성공 + 서비스 반영까지 확인된 경우만 pass
    if [ "$RESULT" = "성공" ]; then
        change_result=pass
        if [ "$RELOADED" -eq 1 ]; then status=pass reason=FIX_APPLIED
        else reason=SERVICE_NOT_RELOADED; fi
    else
        if [ "$BACKUP_DONE" -eq 0 ]; then reason=FIX_ABORTED
        elif [ "$RESTORED" = true ]; then reason=FIX_FAILED_RESTORED
        else reason=FIX_FAILED_RESTORE_FAILED; fi
    fi
    [ "$(id -u)" -eq 0 ] || reason=NOT_ROOT

    [ "$BEFORE" != "no" ] || before_result=pass
    # 복구가 필요 없었거나 복구에 성공하면 pass
    if [ "$RESULT" = "성공" ] || [ "$RESTORED" = true ]; then restore_result=pass; fi

    cce_fact ssh.permit_root_login "sshd -T" "no" "${after:-확인 불가}" "$state"
    cce_fact fix.before "sshd -T (조치 전)" "no" "${BEFORE:-확인 불가}" "$before_result"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        cce_fact fix.restored "$BACKUP" "실패 시 복구" "$RESTORED" "$restore_result"
    fi
    for item in ${CHANGED[@]+"${CHANGED[@]}"}; do
        cce_fact fix.changed_file "$item" "PermitRootLogin no" "수정 시도" "$change_result"
    done

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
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
    RELOADED=0
    log "[주의] 실행 중인 ssh 서비스를 찾지 못함 (소켓 방식이면 다음 접속부터 적용)"
fi

RESULT="성공"
log "[완료] PermitRootLogin no"