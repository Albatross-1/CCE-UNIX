#!/usr/bin/env bash
# /U-03-fix.sh
# U-03 조치 (Rocky/RHEL 8 이상, authselect): 계정 잠금 임계값 설정
# 적용: authselect with-faillock, faillock.conf 의 deny(1~10), unlock_time, silent
# 실패하면 faillock.conf 와 authselect 기능을 원래대로 복구
# 사용: sudo bash U-03-fix.sh   (같은 폴더에 점검 파일 U-03.sh 필요)
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=조치 성공하고 재점검 pass, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
BACKUP="${BACKUP_ROOT:-/root}/u03_backup_$(date +%Y%m%d_%H%M%S)"
CONF="$ETC/security/faillock.conf"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

DENY=10          # KISA 기준: 10회 이하
UNLOCK_TIME=120  # 잠금 해제 시간(초). 설정이 없을 때만 적용

RECHECK=""
RESULT="실패"
CHANGED=()
MESSAGES=()
BACKUP_DONE=0
FEATURE_ADDED=0
RESTORED=false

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
    filename=${filename%-fix.sh} # U-03-fix.sh 도 code 는 U-03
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

restore() {
    local ok=true
    cp -p "$BACKUP/faillock.conf" "$CONF" || ok=false
    if [ "$FEATURE_ADDED" -eq 1 ]; then
        authselect disable-feature with-faillock >&2 || ok=false
    fi
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 원래 설정으로 되돌림"
    else log "[복구 실패] $BACKUP 백업으로 직접 복구 필요"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? status=fail reason item
    local config_result=fail restore_result=fail
    trap - EXIT
    set +e
    if [ "$RESULT" != "성공" ] && [ "$BACKUP_DONE" -eq 1 ]; then restore; fi
    [ "$RESULT" != "성공" ] || config_result=pass
    if [ "$RESULT" = "성공" ] || [ "$RESTORED" = true ]; then restore_result=pass; fi

    if [ "$RESULT" != "성공" ]; then
        if [ "$(id -u)" -ne 0 ]; then reason=NOT_ROOT
        elif [ "$BACKUP_DONE" -eq 0 ]; then reason=FIX_ABORTED
        elif [ "$RESTORED" = true ]; then reason=FIX_FAILED_RESTORED
        else reason=FIX_FAILED_RESTORE_FAILED; fi
    elif [ -z "$RECHECK" ]; then
        reason=RECHECK_FAILED
    elif [ "$RECHECK" = pass ]; then
        status=pass reason=FIX_APPLIED
    else
        reason=FIX_APPLIED_ITEMS_REMAINING
    fi

    cce_fact fix.config "faillock.conf, authselect" "정책 설정 성공" "$RESULT" "$config_result"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        cce_fact fix.restored "$BACKUP" "설정 실패 시 복구" "$RESTORED" "$restore_result"
    fi
    for item in ${CHANGED[@]+"${CHANGED[@]}"}; do
        cce_fact fix.change "${item%%:*}" "기준 적용" "${item#*: }" "$config_result"
    done
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "U-03.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

# 설정 파일의 마지막 값 (값 없는 옵션은 yes)
conf_get() { # conf_get 키 파일
    awk -v key="$1" '
        { sub(/#.*/, ""); gsub(/=/, " ") }
        $1 == key { val = (NF > 1 ? $2 : "yes") }
        END { if (val != "") print val }' "$2"
}

# 기존 설정 줄을 지우고 새 줄을 끝에 추가 (주석은 유지)
set_line() { # set_line 키 새줄
    sed -i --follow-symlinks -E "/^[[:space:]]*$1([[:space:]=]|$)/d" "$CONF"
    sed -i --follow-symlinks -e '$a\' "$CONF"
    echo "$2" >>"$CONF"
    CHANGED+=("faillock.conf: $2")
}

# PAM 파일에 preauth, authfail, account 줄이 있고 deny 인자가 기준을 벗어나지 않는지 확인
pam_ok() {
    awk -v max="$DENY" '
        { sub(/#.*/, "") }
        !/pam_faillock\.so/ { next }
        $1 == "auth" && /preauth/  { p = 1 }
        $1 == "auth" && /authfail/ { f = 1 }
        $1 == "account"            { a = 1 }
        { for (i = 1; i <= NF; i++) if ($i ~ /^deny=/) {
              split($i, v, "="); if (v[2] !~ /^[0-9]+$/ || v[2] < 1 || v[2] > max + 0) bad = 1 } }
        END { exit !(p && f && a && !bad) }' "$1"
}

# ---------- 사전 확인 (여기서 중단하면 아무것도 바뀌지 않음) ----------
[ $# -eq 0 ] || die "알 수 없는 옵션: $1"
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
command -v authselect >/dev/null 2>&1 || die "authselect 없음: 지원 대상(Rocky/RHEL 8 이상)이 아님"
[ -f "$CONF" ] || die "$CONF 없음: pam_faillock 설정 파일 지원 여부 확인 필요"
authselect check >&2 || die "authselect 설정이 유효하지 않음 (PAM 파일 직접 수정 여부 확인)"
read -r profile features <<<"$(authselect current --raw)"
[ -n "$profile" ] || die "authselect 프로필 확인 실패"
if [[ " $features " != *" with-faillock "* ]]; then
    authselect list-features "$profile" | grep -x 'with-faillock' >/dev/null ||
        die "$profile 프로필에 with-faillock 기능 없음: 커스텀 프로필 필요"
fi
if grep -qsE '^[^#]*pam_tally2?\.so' "$ETC/pam.d/system-auth" "$ETC/pam.d/password-auth"; then
    die "pam_tally 설정이 남아 있음: faillock 과 중복되므로 직접 확인 필요"
fi

# ---------- 백업 ----------
mkdir -m 700 "$BACKUP"
cp -p "$CONF" "$BACKUP/faillock.conf"
authselect current --raw >"$BACKUP/authselect.txt"
BACKUP_DONE=1

# ---------- 설정 (더 강한 기존 값은 유지) ----------
cur=$(conf_get deny "$CONF")
if ! { [[ $cur =~ ^[0-9]+$ ]] && [ "$cur" -ge 1 ] && [ "$cur" -le "$DENY" ]; }; then
    set_line deny "deny = $DENY"
fi
[[ $(conf_get unlock_time "$CONF") =~ ^([0-9]+|never)$ ]] ||
    set_line unlock_time "unlock_time = $UNLOCK_TIME"
[ -n "$(conf_get silent "$CONF")" ] || set_line silent "silent"

if [[ " $features " != *" with-faillock "* ]]; then
    authselect enable-feature with-faillock >&2
    FEATURE_ADDED=1
    CHANGED+=("authselect: with-faillock 활성화")
fi

# ---------- 검증 ----------
authselect check >&2 || die "적용 후 authselect 검사 실패"
for name in system-auth password-auth; do
    pam_ok "$ETC/pam.d/$name" || die "$name 의 pam_faillock 적용 또는 deny 값 확인 실패"
done

RESULT="성공"
log "[완료] 계정 잠금 임계값 설정"

# ---------- 재점검 ----------
check="$SCRIPT_DIR/U-03.sh"
[ -f "$check" ] || die "재점검 불가: $check 없음"
rc=0
output=$(ROOT= bash "$check") || rc=$?
parsed=$(printf '%s' "$output" | LC_ALL=C.UTF-8 python3 -I -c 'import json, sys
d = json.load(sys.stdin)
print(d["status"])
print(d["evidence"])') || die "재점검 결과를 읽지 못함"
RECHECK=$(cce_normalize_result "${parsed%%$'\n'*}")
if [ "$RECHECK" != pass ]; then
    log "[재점검] ${parsed#*$'\n'}"
    [ "$rc" -ne 0 ] || rc=1
fi
exit "$rc"