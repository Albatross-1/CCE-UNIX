#!/usr/bin/env bash
# /U-02-fix.sh
# U-02 조치 (Rocky/RHEL 8, authselect). 실패하면 설정 파일과 authselect 기능을 복구
# 사용: sudo bash U-02-fix.sh                (정책 설정 -> 계정 기간 -> 비밀번호 변경 -> 재점검)
#       sudo bash U-02-fix.sh --defer        (비밀번호를 지금 바꾸지 않고 chage -d 0 으로 변경 강제)
#       sudo bash U-02-fix.sh --config-only  (정책 설정 -> 재점검, 계정은 변경하지 않음)
# 같은 폴더에 점검 파일 U-02.sh 필요 (재점검 결과는 파일로 저장하지 않음)
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=성공하고 재점검 pass, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
BACKUP="${BACKUP_ROOT:-/root}/u02_backup_$(date +%Y%m%d_%H%M%S)"
QUALITY="$ETC/security/pwquality.conf"
HISTORY="$ETC/security/pwhistory.conf"
LOGIN="$ETC/login.defs"
FILES=("$QUALITY" "$HISTORY" "$LOGIN")

APPLY_ACCOUNTS=1
DEFER=0
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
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
    filename=${filename%-fix.sh} # U-02-fix.sh 도 code 는 U-02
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
    local i ok=true
    for i in "${!FILES[@]}"; do cp -p "$BACKUP/$i" "${FILES[$i]}" || ok=false; done
    if [ "$FEATURE_ADDED" -eq 1 ]; then
        authselect disable-feature with-pwhistory >&2 || ok=false
    fi
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 원래 설정으로 되돌림"
    else log "[복구 실패] 백업으로 직접 복구 필요"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? status=fail reason item
    local config_result=fail restore_result=fail
    trap - EXIT
    set +e
    if [ "$RESULT" != "성공" ] && [ "$BACKUP_DONE" -eq 1 ]; then restore; fi
    [ "$RESULT" != "성공" ] || config_result=pass
    # 복구가 필요 없었거나 복구에 성공하면 pass
    if [ "$RESULT" = "성공" ] || [ "$RESTORED" = true ]; then restore_result=pass; fi

    # 설정 성공 + 재점검 pass 인 경우만 전체 pass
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

    cce_fact fix.config "pwquality.conf, pwhistory.conf, login.defs, authselect" \
        "정책 설정 성공" "$RESULT" "$config_result"
    if [ "$BACKUP_DONE" -gt 0 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        cce_fact fix.restored "$BACKUP" "설정 실패 시 복구" "$RESTORED" "$restore_result"
    fi
    for item in ${CHANGED[@]+"${CHANGED[@]}"}; do
        # 설정 실패 시의 변경 항목은 복구 대상이므로 fail
        cce_fact fix.change "${item%%:*}" "기준 적용" "${item#*: }" "$config_result"
    done
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "U-02.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

# 설정 파일의 마지막 값 (값 없는 옵션은 yes)
conf_get() {
    awk -v key="$1" '
        { sub(/#.*/, ""); gsub(/=/, " ") }
        $1 == key { val = (NF > 1 ? $2 : "yes") }
        END { if (val != "") print val }' "$2"
}

# 기존 설정 줄을 지우고 새 줄을 끝에 추가
set_line() { # set_line 파일 키 새줄
    sed -i --follow-symlinks -E "/^[[:space:]]*$2([[:space:]=]|$)/d" "$1"
    sed -i --follow-symlinks -e '$a\' "$1"
    echo "$3" >>"$1"
    CHANGED+=("${1##*/}: $3")
}

# 기준을 만족하지 않을 때만 변경 (더 강한 기존 값은 유지)
ensure() { # ensure 파일 키 최솟값 최댓값 새줄
    local v
    v=$(conf_get "$2" "$1")
    if [[ $v =~ ^-?[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then return 0; fi
    set_line "$1" "$2" "$5"
}
ensure_flag() { [ -n "$(conf_get "$2" "$1")" ] || set_line "$1" "$2" "$2"; }

pwhistory_ordered() { # password 스택에서 pam_pwhistory 가 pam_unix 위에 있는지
    awk '$1=="password" && /pam_pwhistory\.so/ && !h {h=NR}
         $1=="password" && /pam_unix\.so/ && !u {u=NR}
         END {exit !(h && u && h<u)}' "$1"
}

# ---------- 사전 확인 ----------
case "${1:-}" in
    "") ;;
    --accounts) ;; # 이전 옵션 (이제 기본 동작)
    --config-only) APPLY_ACCOUNTS=0 ;;
    --defer) DEFER=1 ;;
    *) die "알 수 없는 옵션: $1" ;;
esac
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ -f "$QUALITY" ] || die "$QUALITY 없음"
[ -f "$LOGIN" ] || die "$LOGIN 없음"
[ -f "$HISTORY" ] || die "$HISTORY 없음: pam 이 설정 파일을 지원하는지 확인 필요"
rpm -ql pam | grep -x '/etc/security/pwhistory.conf' >/dev/null ||
    die "pam 패키지가 pwhistory.conf 를 지원하지 않음"
authselect check >&2 || die "authselect 설정이 유효하지 않음"
read -r profile features <<<"$(authselect current --raw)"
[ -n "$profile" ] || die "authselect 프로필 확인 실패"
if [[ " $features " != *" with-pwhistory "* ]]; then
    authselect list-features "$profile" | grep -x 'with-pwhistory' >/dev/null ||
        die "$profile 프로필에 with-pwhistory 기능 없음: 커스텀 프로필 필요"
fi

# ---------- 백업 ----------
mkdir -m 700 "$BACKUP"
for i in "${!FILES[@]}"; do cp -p "${FILES[$i]}" "$BACKUP/$i"; done
cp -p "$ETC/shadow" "$BACKUP/shadow" # 계정 값 참고용 (자동 복구하지 않음)
BACKUP_DONE=1

# ---------- 설정 ----------
ensure "$QUALITY" minlen 8 999 "minlen = 8"
for key in dcredit ucredit lcredit ocredit; do
    ensure "$QUALITY" "$key" -999 -1 "$key = -1"
done
ensure_flag "$QUALITY" enforce_for_root

ensure "$HISTORY" remember 4 999 "remember = 4"
ensure_flag "$HISTORY" enforce_for_root

ensure "$LOGIN" PASS_MAX_DAYS 1 90 "PASS_MAX_DAYS 90"
ensure "$LOGIN" PASS_MIN_DAYS 1 90 "PASS_MIN_DAYS 1"

if [[ " $features " != *" with-pwhistory "* ]]; then
    authselect enable-feature with-pwhistory >&2
    FEATURE_ADDED=1
    CHANGED+=("authselect: with-pwhistory 활성화")
fi

# ---------- 검증 ----------
authselect check >&2 || die "적용 후 authselect 검사 실패"
for name in system-auth password-auth; do
    pwhistory_ordered "$ETC/pam.d/$name" || die "$name 에 pam_pwhistory 적용 확인 실패"
done

RESULT="성공"
log "[완료] 비밀번호 정책 설정"

# 여기부터는 계정 변경: 검증된 설정은 유지하고 자동 복구하지 않음
BACKUP_DONE=2

# ---------- 기존 계정 ----------
users=()
while IFS=: read -r user hash _; do
    if [[ $hash == \$* ]]; then users+=("$user"); fi
done <"$ETC/shadow"

if [ "$APPLY_ACCOUNTS" -eq 1 ] && [ ! -t 0 ]; then
    log "[건너뜀] 대화형 터미널이 아니어서 계정을 변경하지 않음"
    APPLY_ACCOUNTS=0
fi
if [ "$APPLY_ACCOUNTS" -eq 1 ] && [ "${#users[@]}" -gt 0 ]; then
    echo "대상 계정: ${users[*]}" >&2
    echo "다른 터미널에 root 셸(sudo -i)을 열어 두었는지 확인하세요." >&2
    ans=""
    read -r -p "사용 기간 적용과 비밀번호 변경을 진행할까요? [y/N] " ans || true
    if [[ ! $ans =~ ^[Yy]$ ]]; then
        log "[건너뜀] 사용자가 계정 변경을 취소함"
        APPLY_ACCOUNTS=0
    fi
fi

if [ "$APPLY_ACCOUNTS" -eq 1 ]; then
    today=$(($(date +%s) / 86400))
    for user in ${users[@]+"${users[@]}"}; do
        # 1) 최소 1일, 최대 90일
        if chage -m 1 -M 90 "$user"; then
            CHANGED+=("$user: 최소 1일, 최대 90일")
        else
            log "[실패] $user: 사용 기간 적용 실패"
            continue
        fi
        # 2) 변경일이 없거나 90일이 지난 계정만 비밀번호 변경 (입력은 passwd 가 직접 받음)
        last=$(awk -F: -v u="$user" '$1==u {print $3}' "$ETC/shadow")
        if [ -n "$last" ] && [ "$last" -gt 0 ] && [ $((today - last)) -lt 90 ]; then
            log "[유지] $user: 비밀번호 변경일이 90일 이내"
            continue
        fi
        if [ "$DEFER" -eq 1 ]; then
            if chage -d 0 "$user"; then
                CHANGED+=("$user: 다음 로그인 때 비밀번호 변경 강제 (chage -d 0)")
                log "[필요] $user: 비밀번호를 바꾸기 전까지 취약. 만료 상태에서는 cron 작업이 실패할 수 있음"
            else
                log "[실패] $user: 변경 강제 설정 실패"
            fi
            continue
        fi
        echo >&2
        echo "== $user 비밀번호 변경: 대/소문자, 숫자, 특수문자 포함 8자 이상 ==" >&2
        ok=0
        passwd "$user" >&2 && ok=1
        # passwd 성공 여부와 함께 변경일이 실제로 기록됐는지 확인
        last=$(awk -F: -v u="$user" '$1==u {print $3}' "$ETC/shadow")
        if [ "$ok" -eq 1 ] && [ -n "$last" ] && [ "$last" != 0 ]; then
            CHANGED+=("$user: 비밀번호 변경")
        else
            log "[필요] $user: 비밀번호 변경 미완료 (sudo passwd $user)"
        fi
    done
else
    log "[안내] 기존 계정은 변경하지 않음"
fi

# ---------- 3) 재점검 ----------
check="$SCRIPT_DIR/U-02.sh"
[ -f "$check" ] || die "재점검 불가: $check 없음"
rc=0
output=$(bash "$check") || rc=$? # 파일을 만들지 않고 변수에 저장
parsed=$(printf '%s' "$output" | LC_ALL=C.UTF-8 python3 -I -c 'import json, sys
d = json.load(sys.stdin)
print(d["status"])
print(d["evidence"])') || die "재점검 결과를 읽지 못함"
RECHECK=${parsed%%$'\n'*}
# 이전 양식(양호)의 U-02.sh 도 인식
case "$RECHECK" in pass|met|양호) RECHECK=pass ;; *) RECHECK=fail ;; esac
# 남은 항목이 있으면 최종 JSON 의 evidence 에 함께 기록
[ "$RECHECK" = pass ] || log "[재점검] ${parsed#*$'\n'}"
exit "$rc"