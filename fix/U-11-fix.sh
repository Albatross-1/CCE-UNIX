#!/usr/bin/env bash
# /U-11-fix.sh
# U-11 조치 (Linux): 로그인이 불필요한 계정의 쉘을 nologin 으로 변경
# 대상: 가이드 목록(daemon, bin, sys, adm 등) 중 로그인 쉘이 있는 계정
# 업무상 로그인이 필요하면 --skip 계정
# 사용: sudo bash U-11-fix.sh --dry-run  /  sudo bash U-11-fix.sh
# 같은 폴더에 점검 파일 U-11.sh 필요. 먼저 --dry-run 으로 확인
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=재점검 pass, 2=dry-run 또는 출력 실패, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
CODE=U-11
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONF=${U11_CONF:-"$SCRIPT_DIR/U-11.conf"}
BACKUP="${BACKUP_ROOT:-/root}/u11_backup_$(date +%Y%m%d_%H%M%S)_$$"
GOAL="불필요 계정의 로그인 차단 쉘 설정"
TARGET_SRC="$ETC/passwd"

RECHECK=""
RESULT="실패"
DRY=0
APPLIED=0
RESTORED=false
TMP=""
LOCKFILE=""
MESSAGES=()
CHANGES=()
SAVED=()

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
    filename=${filename%-fix.sh} # U-11-fix.sh 도 code 는 U-11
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

# 바꾸기 전에 파일을 백업 목록에 추가
backup_file() {
    [ -f "$1" ] || return 0
    cp -p "$1" "$BACKUP/${#SAVED[@]}_${1##*/}"
    SAVED+=("$1")
}
restore() {
    local ok=true i f
    for ((i = 0; i < ${#SAVED[@]}; i++)); do
        f=${SAVED[i]}
        cmp -s "$BACKUP/${i}_${f##*/}" "$f" && continue
        cp -p "$BACKUP/${i}_${f##*/}" "$f" || ok=false
        command -v restorecon >/dev/null 2>&1 && restorecon "$f" >&2
    done
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 원래 파일로 되돌림"
    else log "[복구 실패] $BACKUP 백업으로 직접 복구 필요"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? status=fail reason c note
    local config_result=fail restore_result=fail
    trap - EXIT
    set +e
    if [ "$RESULT" = "실패" ] && [ "$APPLIED" -eq 1 ]; then restore; fi
    cleanup
    [ "$RESULT" != "성공" ] || config_result=pass
    if [ "$RESULT" = "성공" ] || [ "$RESTORED" = true ]; then restore_result=pass; fi

    if [ "$RESULT" = "미실행" ]; then
        reason=DRY_RUN code=2
    elif [ "$RESULT" != "성공" ]; then
        if [ "$(id -u)" -ne 0 ]; then reason=NOT_ROOT
        elif [ "$APPLIED" -eq 0 ]; then reason=FIX_ABORTED
        elif [ "$RESTORED" = true ]; then reason=FIX_FAILED_RESTORED
        else reason=FIX_FAILED_RESTORE_FAILED; fi
    elif [ -z "$RECHECK" ]; then
        reason=RECHECK_FAILED
    elif [ "$RECHECK" = pass ]; then
        status=pass
        if [ "${#CHANGES[@]}" -gt 0 ]; then reason=FIX_APPLIED; else reason=NO_CHANGE_NEEDED; fi
    else
        if [ "${#CHANGES[@]}" -gt 0 ]; then reason=FIX_APPLIED_ITEMS_REMAINING
        else reason=MANUAL_ACTION_REQUIRED; fi
    fi

    cce_fact fix.config "$TARGET_SRC" "$GOAL" "$RESULT" "$config_result"
    if [ "${#SAVED[@]}" -gt 0 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        note="복구 실패"
        if [ "$RESULT" = "성공" ]; then note="적용 성공으로 복구 불필요"
        elif [ "$RESTORED" = true ]; then note="복구 완료"; elif [ "$APPLIED" -eq 0 ]; then note="변경 전 중단"; restore_result=pass; fi
        cce_fact fix.restored "$BACKUP" "실패 시에만 복구" "$note" "$restore_result"
    fi
    for ((c = 0; c < ${#CHANGES[@]}; c++)); do
        cce_fact "fix.change.$((c + 1))" "$TARGET_SRC" "${CHANGES[c]}" "$RESULT" "$config_result"
    done
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "$CODE.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

conf() { [ ! -r "$CONF" ] || awk -v k="$1" '{ sub(/\r$/, ""); sub(/#.*/, "") } $1 == k && NF >= 2 { print $2 }' "$CONF"; }
in_list() { grep -Fxq -- "$1" <<<"$2"; }
defs() {
    local v=""
    [ ! -r "$ETC/login.defs" ] ||
        v=$(awk -v k="$1" '$1 == k { v=$2 } END { print v }' "$ETC/login.defs")
    [[ $v =~ ^[0-9]+$ ]] || v=$2
    echo "$v"
}
# passwd 의 계정 필드: field 계정 번호
field() { U="$1" awk -F: -v n="$2" '$1 == ENVIRON["U"] { print $n; exit }' "$ETC/passwd"; }
# 계정이 작업 중이면 중단
not_in_use() {
    local u=$1 me
    for me in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
        [ "$u" != "$me" ] || die "$u 는 지금 작업 중인 계정: 다른 관리자 계정으로 실행하세요"
    done
    ! grep -Fxq -- "$u" <<<"$(who 2>/dev/null | awk '{ print $1 }')" || die "$u 계정이 로그인 중: 세션 종료 후 다시 실행"
}
lock_accounts() {
    (set -o noclobber; printf '%s' "$$" >"$ETC/$1.lock") 2>/dev/null || die "$ETC/$1.lock 있음: 다른 계정 작업 후 실행"
    LOCKFILE="$ETC/$1.lock"
}
cleanup() {
    [ -z "$TMP" ] || rm -f "$TMP"
    [ -z "$LOCKFILE" ] || rm -f "$LOCKFILE"
}
run_check() {
    local check="$SCRIPT_DIR/$CODE.sh" output parsed
    [ -f "$check" ] || die "재점검 불가: $check 없음"
    output=$(bash "$check") || true
    parsed=$(printf '%s' "$output" | LC_ALL=C.UTF-8 python3 -I -c 'import json, sys
d = json.load(sys.stdin)
print(d["status"])
print(d["evidence"])') || die "재점검 결과를 읽지 못함"
    RECHECK=$(cce_normalize_result "${parsed%%$'\n'*}")
    [ "$RECHECK" = pass ] || log "[재점검] ${parsed#*$'\n'}"
}

SKIP=" "
USERS=()
TARGETS=" daemon bin sys adm listen nobody nobody4 noaccess diag operator games gopher "
parse_option() {
    [ "$1" = --skip ] && [ $# -ge 2 ] || die "사용법: [--dry-run] [--skip 계정]..."
    SKIP="$SKIP$2 "
}
plan() {
    local user pw uid gid gecos home shell s
    [ -f "$ETC/passwd" ] || die "$ETC/passwd 없음"
    NOLOGIN=""
    for s in ${NOLOGIN_PATHS:-/sbin/nologin /usr/sbin/nologin /bin/false /usr/bin/false}; do
        [ -x "$s" ] && { NOLOGIN=$s; break; }
    done
    while IFS=: read -r user pw uid gid gecos home shell || [ -n "$user" ]; do
        [[ -n $user && $TARGETS == *" $user "* && $SKIP != *" $user "* ]] || continue
        case "$shell" in /bin/false|/usr/bin/false|/sbin/nologin|/usr/sbin/nologin) continue ;; esac
        [ "$uid" != 0 ] || die "$user 의 UID 가 0: U-05 를 먼저 조치"
        USERS+=("$user")
        CHANGES+=("$user: 쉘 ${shell:-빈 값} -> ${NOLOGIN:-nologin}")
    done <"$ETC/passwd"
    [ "${#USERS[@]}" -eq 0 ] && return 0
    [ -n "$NOLOGIN" ] || die "nologin 또는 false 실행 파일 없음"
    command -v usermod >/dev/null 2>&1 || die "usermod 명령 없음"
}
apply() {
    local u
    backup_file "$ETC/passwd"; backup_file "$ETC/shadow"
    APPLIED=1
    for u in "${USERS[@]}"; do
        usermod -s "$NOLOGIN" "$u" >&2 || die "usermod 실패: $u"
        [ "$(field "$u" 7)" = "$NOLOGIN" ] || die "변경 확인 실패: $u"
    done
}

# ---------- 실행 ----------
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1; shift ;;
        *) parse_option "$@"; shift 2 ;;
    esac
done
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ "$(uname -s)" = Linux ] || die "Linux 전용 조치 스크립트"

plan            # 대상 확인. 여기서 중단하면 아무것도 바뀌지 않음
if [ "${#CHANGES[@]}" -eq 0 ]; then
    log "[안내] 변경할 대상 없음"
elif [ "$DRY" -eq 1 ]; then
    for c in "${CHANGES[@]}"; do log "[예정] $c"; done
    CHANGES=()
    RESULT="미실행"
    log "[dry-run] 아무것도 변경하지 않음"
    exit 2
else
    mkdir -m 700 "$BACKUP"
    apply
    log "[완료] 변경 ${#CHANGES[@]}건 적용"
fi
RESULT="성공"
run_check
[ "$RECHECK" = pass ] || exit 1
exit 0
