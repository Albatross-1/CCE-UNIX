#!/usr/bin/env bash
# /U-04-fix.sh
# U-04 조치 (Linux): pwconv 로 쉐도우 비밀번호 적용. 실패하면 passwd, shadow 를 복구
# 평문·빈 비밀번호는 자동으로 바꾸지 않음 (재점검에서 남은 항목으로 표시)
# 사용: sudo bash U-04-fix.sh   (같은 폴더에 점검 파일 U-04.sh 필요)
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail). 비밀번호 값은 출력하지 않음
# 종료 코드: 0=재점검 pass, 그 외=실패 또는 남은 항목 있음
# 주의: 백업에는 비밀번호 정보가 있으므로 확인 후 삭제
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
PASSWD="$ETC/passwd"
SHADOW="$ETC/shadow"
BACKUP="${BACKUP_ROOT:-/root}/u04_backup_$(date +%Y%m%d_%H%M%S)"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

RECHECK=""
RESULT="실패"
NEEDED=0
HAD_SHADOW=0
BACKUP_DONE=0
RESTORED=false
MESSAGES=()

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
    filename=${filename%-fix.sh} # U-04-fix.sh 도 code 는 U-04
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
    cp -p "$BACKUP/passwd" "$PASSWD" || ok=false
    if [ "$HAD_SHADOW" -eq 1 ]; then
        cp -p "$BACKUP/shadow" "$SHADOW" || ok=false
    else
        rm -f "$SHADOW" || ok=false # 원래 없던 파일
    fi
    command -v restorecon >/dev/null 2>&1 && restorecon "$PASSWD" "$SHADOW" >&2
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 원래 파일로 되돌림"
    else log "[복구 실패] $BACKUP 백업으로 직접 복구 필요"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? status=fail reason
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
        status=pass
        if [ "$NEEDED" -eq 1 ]; then reason=FIX_APPLIED; else reason=NO_CHANGE_NEEDED; fi
    else
        if [ "$NEEDED" -eq 1 ]; then reason=FIX_APPLIED_ITEMS_REMAINING
        else reason=MANUAL_ACTION_REQUIRED; fi
    fi

    cce_fact fix.config "$PASSWD, $SHADOW" "쉐도우 비밀번호 적용" "$RESULT" "$config_result"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        cce_fact fix.restored "$BACKUP" "실패 시 복구" "$RESTORED" "$restore_result"
        cce_fact fix.change pwconv "적용" "실행" "$config_result"
    fi
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "U-04.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

# pwconv 가 필요한 상태인지: x 가 아닌 필드, shadow 없음, shadow 에 없는 계정
needs_conv() {
    [ -f "$SHADOW" ] || return 0
    awk -F: 'f==1 { s[$1]=1; next } $2!="x" || !($1 in s) { n=1 } END { exit !n }' \
        f=1 "$SHADOW" f=2 "$PASSWD"
}

# 변환 전후 비교: 계정 정보 유지, 필드 x, 비밀번호 값 보존 (값은 출력하지 않음)
verify() { # verify 이전passwd 이전shadow
    awk -F: '
        function info() { return $3 FS $4 FS $5 FS $6 FS $7 }
        f==1 { old[$1]=info(); op[$1]=$2; n1++; next }
        f==2 { os[$1]=$2; next }
        f==3 { n3++; if ($2!="x" || !($1 in old) || old[$1]!=info()) bad=1; next }
        f==4 { ns[$1]=$2 }
        END {
            for (u in old) {
                if (!(u in ns)) bad=1
                else if (op[u]!="x") { if ((ns[u] "") != (op[u] "")) bad=1 }
                else if ((u in os) && (ns[u] "") != (os[u] "")) bad=1
            }
            exit (bad || n1!=n3)
        }' f=1 "$1" f=2 "$2" f=3 "$PASSWD" f=4 "$SHADOW"
}

# ---------- 사전 확인 (여기서 중단하면 아무것도 바뀌지 않음) ----------
[ $# -eq 0 ] || die "알 수 없는 옵션: $1"
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ "$(uname -s)" = Linux ] || die "Linux 전용 조치 스크립트"
command -v pwconv >/dev/null 2>&1 || die "pwconv 명령 없음"
[ -f "$PASSWD" ] || die "$PASSWD 없음"
awk -F: 'NF!=7 || $1=="" || $1 ~ /^[+#-]/ || seen[$1]++ { bad=1 } END { exit (bad || NR==0) }' "$PASSWD" ||
    die "$PASSWD 에 형식 오류, 중복 계정, NIS 항목 또는 주석이 있음: 직접 확인 필요"
if [ -f "$SHADOW" ]; then
    HAD_SHADOW=1
    awk -F: 'NF!=9 || $1=="" || $1 ~ /^[+#-]/ || seen[$1]++ { bad=1 } END { exit bad }' "$SHADOW" ||
        die "$SHADOW 에 형식 오류, 중복 계정 또는 NIS 항목이 있음: 직접 확인 필요"
    # pwconv 는 passwd 에 없는 shadow 항목을 삭제하므로 먼저 확인
    awk -F: 'f==1 { p[$1]=1; next } !($1 in p) { bad=1 } END { exit bad }' f=1 "$PASSWD" f=2 "$SHADOW" ||
        die "passwd 에 없는 shadow 계정이 있음: 직접 확인 필요"
fi

# ---------- 백업과 적용 ----------
if needs_conv; then
    NEEDED=1
    mkdir -m 700 "$BACKUP"
    cp -p "$PASSWD" "$BACKUP/passwd"
    [ "$HAD_SHADOW" -eq 0 ] || cp -p "$SHADOW" "$BACKUP/shadow"
    BACKUP_DONE=1

    pwconv >&2 || die "pwconv 실행 실패"

    old_shadow=/dev/null
    [ "$HAD_SHADOW" -eq 0 ] || old_shadow="$BACKUP/shadow"
    verify "$BACKUP/passwd" "$old_shadow" || die "적용 후 검증 실패"
    log "[완료] pwconv 적용"
else
    log "[안내] 이미 쉐도우 비밀번호 사용 중이라 변경하지 않음"
fi
RESULT="성공"

# ---------- 재점검 ----------
check="$SCRIPT_DIR/U-04.sh"
[ -f "$check" ] || die "재점검 불가: $check 없음"
rc=0
output=$(bash "$check") || rc=$?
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