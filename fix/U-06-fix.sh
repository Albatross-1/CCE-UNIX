#!/usr/bin/env bash
# /U-06-fix.sh
# U-06 조치 (Linux): /etc/pam.d/su 에 pam_wheel 을 설정해 wheel 그룹만 su 를 사용하도록 제한
# su 파일의 권한과 그룹은 바꾸지 않음 (패키지 업데이트 때 원래 값으로 돌아갈 수 있음)
# 관리자 차단 방지: 실행한 관리자 계정이 wheel 에 없으면 변경하지 않음
# 사용: sudo bash U-06-fix.sh --dry-run
#       sudo bash U-06-fix.sh
#       sudo bash U-06-fix.sh --add-user 계정 [--add-user 계정 ...]   (wheel 에 추가 후 제한)
#       같은 폴더에 점검 파일 U-06.sh 필요
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=재점검 pass, 2=dry-run 또는 출력 실패, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
PAMSU="$ETC/pam.d/su"
PAMSUL="$ETC/pam.d/su-l"
MODDIRS=${PAM_MODULE_DIRS:-"/usr/lib64/security /lib64/security /usr/lib/security /lib/security /usr/lib/*-linux-gnu*/security /lib/*-linux-gnu*/security"}
GROUP=wheel
LINE=$'auth\t\trequired\tpam_wheel.so use_uid'
BACKUP="${BACKUP_ROOT:-/root}/u06_backup_$(date +%Y%m%d_%H%M%S)"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

RECHECK=""
RESULT="실패"
DRY=0
NEEDED=0
BACKUP_DONE=0
APPLIED=0
GROUP_CREATED=0
TMP=""
RESTORED=false
MESSAGES=()
ADD=()
ADDED=()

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
    filename=${filename%-fix.sh} # U-06-fix.sh 도 code 는 U-06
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

# 이번 실행에서 바꾼 것만 되돌림
restore() {
    local ok=true u
    if [ "$APPLIED" -eq 1 ]; then
        cp -p "$BACKUP/su" "$PAMSU" || ok=false
        command -v restorecon >/dev/null 2>&1 && restorecon "$PAMSU" >&2
    fi
    for u in ${ADDED[@]+"${ADDED[@]}"}; do gpasswd -d "$u" "$GROUP" >&2 || ok=false; done
    [ "$GROUP_CREATED" -eq 0 ] || groupdel "$GROUP" >&2 || ok=false
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 이번 변경을 되돌림"
    else log "[복구 실패] $BACKUP/su 와 $GROUP 그룹을 직접 확인"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구한 뒤 JSON 출력
report() {
    local code=$? status=fail reason changed=0
    local config_result=fail restore_result=fail
    trap - EXIT
    set +e
    [ "$APPLIED" -eq 0 ] && [ "$GROUP_CREATED" -eq 0 ] && [ "${#ADDED[@]}" -eq 0 ] || changed=1
    if [ "$RESULT" = "실패" ] && [ "$changed" -eq 1 ]; then restore; fi
    [ -z "$TMP" ] || rm -f "$TMP"
    [ "$RESULT" != "성공" ] || config_result=pass
    if [ "$RESULT" = "성공" ] || [ "$RESTORED" = true ]; then restore_result=pass; fi

    if [ "$RESULT" = "미실행" ]; then
        reason=DRY_RUN code=2
    elif [ "$RESULT" != "성공" ]; then
        if [ "$(id -u)" -ne 0 ]; then reason=NOT_ROOT
        elif [ "$changed" -eq 0 ]; then reason=FIX_ABORTED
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

    cce_fact fix.config "$PAMSU" "su 를 $GROUP 그룹으로 제한" "$RESULT" "$config_result"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        local restore_note="복구 실패"
        if [ "$RESULT" = "성공" ]; then restore_note="적용 성공으로 복구 불필요"
        elif [ "$RESTORED" = true ]; then restore_note="복구 완료"; fi
        cce_fact fix.restored "$BACKUP" "실패 시에만 복구" "$restore_note" "$restore_result"
    fi
    if [ "${#ADDED[@]}" -gt 0 ]; then
        cce_fact fix.members "group: $GROUP" "관리자 추가" "${ADDED[*]}" "$config_result"
    fi
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "U-06.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

db() {
    cat "$ETC/$1" 2>/dev/null || true
    if [ "$ETC" = /etc ] && command -v getent >/dev/null 2>&1; then echo; getent "$1" 2>/dev/null || true; fi
}
user_exists() { db passwd | U06="$1" awk -F: '$1 == ENVIRON["U06"] { f=1 } END { exit !f }'; }
group_exists() { db group | awk -F: -v g="$GROUP" '$1 == g { f=1 } END { exit !f }'; }
# wheel 구성원 (보조 그룹 + 기본 그룹), 한 줄에 하나
members() {
    local line gid list
    line=$(db group | awk -F: -v g="$GROUP" '$1 == g && !f { print; f=1 }')
    [ -n "$line" ] || return 0
    IFS=: read -r _ _ gid list <<<"$line"
    { tr ',' '\n' <<<"$list"; db passwd | awk -F: -v g="$gid" '$4 == g { print $1 }'; } |
        awk 'NF && !seen[$0]++'
}
is_member() { grep -Fxq -- "$1" <<<"$(members)"; }

run_check() { # CHECK_STATUS, CHECK_REASON, CHECK_EVIDENCE 설정
    local check="$SCRIPT_DIR/U-06.sh" output parsed
    [ -f "$check" ] || die "점검 불가: $check 없음"
    output=$(bash "$check") || true
    parsed=$(printf '%s' "$output" | LC_ALL=C.UTF-8 python3 -I -c 'import json, sys
d = json.load(sys.stdin)
print(d["status"])
print(d["reason_code"])
print(d["evidence"])') || die "점검 결과를 읽지 못함"
    { read -r CHECK_STATUS; read -r CHECK_REASON; read -r CHECK_EVIDENCE || true; } <<<"$parsed"
}

# ---------- 사전 확인 (여기서 중단하면 아무것도 바뀌지 않음) ----------
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1; shift ;;
        --add-user)
            [ $# -ge 2 ] || die "--add-user 뒤에 계정 이름 필요"
            ADD+=("$2"); shift 2 ;;
        *) die "알 수 없는 옵션: $1" ;;
    esac
done
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ "$(uname -s)" = Linux ] || die "Linux 전용 조치 스크립트"

run_check
if [ "$CHECK_STATUS" = pass ]; then
    log "[안내] 이미 양호($CHECK_REASON)하여 변경하지 않음"
    RESULT="성공" RECHECK=pass
    exit 0
fi

NEEDED=1
[ -f "$PAMSU" ] && [ ! -L "$PAMSU" ] || die "$PAMSU 가 없거나 링크임: 직접 확인 필요"
found=0
for d in $MODDIRS; do [ ! -f "$d/pam_wheel.so" ] || found=1; done
[ "$found" -eq 1 ] || die "pam_wheel.so 모듈을 찾지 못함 (적용하면 su 가 모두 거부될 수 있음)"
# 기존 pam_wheel 제한 설정이 있는데 양호가 아니면 사람이 판단해야 함
! awk '{ sub(/#.*/, "") } ($1=="auth" || $1=="-auth") && /pam_wheel\.so/ && $2!="sufficient" { f=1 } END { exit !f }' "$PAMSU" ||
    die "기존 pam_wheel 설정이 있으나 양호가 아님: $CHECK_EVIDENCE"
# 새 줄은 pam_rootok 바로 뒤에 넣으며, 그 앞에 우회 가능한 설정이 없어야 함
awk '{ sub(/#.*/, "") }
     $1=="@include" { exit 1 }
     $1!="auth" && $1!="-auth" { next }
     $2=="sufficient" && /pam_rootok\.so/ { ok=1; exit }
     $2=="include" || ($2=="sufficient" && !/pam_wheel\.so/) || $2 ~ /^\[/ { exit 1 }
     END { exit !ok }' "$PAMSU" ||
    die "'auth sufficient pam_rootok.so' 가 없거나 앞선 설정이 복잡함: 직접 확인 필요"
if [ -f "$PAMSUL" ]; then
    awk '{ sub(/#.*/, "") }
         ($1=="@include" && $2=="su") || (($1=="auth" || $1=="-auth") && ($2=="include" || $2=="substack") && $3=="su") { f=1 }
         END { exit !f }' "$PAMSUL" || die "$PAMSUL 가 su 설정을 포함하지 않음: su - 설정을 직접 확인"
fi

# 추가할 계정 확인
for u in ${ADD[@]+"${ADD[@]}"}; do
    [[ $u =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]] && [ "$u" != root ] || die "추가할 수 없는 계정 이름: $u"
    user_exists "$u" || die "없는 계정: $u"
done

# 관리자 차단 방지: 변경 후 구성원 = 현재 구성원 + 추가할 계정
after=$( { members; for u in ${ADD[@]+"${ADD[@]}"}; do echo "$u"; done; } | awk 'NF && $0 != "root" && !seen[$0]++' )
[ -n "$after" ] || die "$GROUP 에 일반 관리자 계정이 없음: --add-user 계정 으로 지정"
for admin in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
    [ -n "$admin" ] && [ "$admin" != root ] || continue
    grep -Fxq -- "$admin" <<<"$after" ||
        die "작업 중인 계정 $admin 이 $GROUP 에 없어 차단됨: --add-user $admin 추가"
done
log "[대상] 변경 후 su 허용 계정: $(paste -s -d ',' - <<<"$after") (root 는 항상 가능)"

if [ "$DRY" -eq 1 ]; then
    RESULT="미실행"
    log "[dry-run] 추가할 줄: auth required pam_wheel.so use_uid. 아무것도 변경하지 않음"
    exit 2
fi

# ---------- 백업과 적용 ----------
mkdir -m 700 "$BACKUP"
cp -p "$PAMSU" "$BACKUP/su"
[ ! -f "$ETC/group" ] || cp -p "$ETC/group" "$BACKUP/group"
BACKUP_DONE=1

# 그룹과 관리자를 먼저 준비한 뒤 제한을 적용
if ! group_exists; then
    groupadd "$GROUP" >&2 || die "$GROUP 그룹 생성 실패"
    GROUP_CREATED=1
fi
for u in ${ADD[@]+"${ADD[@]}"}; do
    is_member "$u" && continue
    usermod -aG "$GROUP" "$u" >&2 || die "$u 를 $GROUP 에 추가하지 못함"   # -a: 기존 그룹 유지
    ADDED+=("$u")
done
while IFS= read -r u; do
    is_member "$u" || die "$u 의 $GROUP 구성원 확인 실패"
done <<<"$after"

TMP=$(mktemp "$ETC/pam.d/.su.u06.XXXXXX")
cp --preserve=all "$PAMSU" "$TMP"
U06_LINE="$LINE" awk '
    { print }
    !done { s=$0; sub(/#.*/, "", s); split(s, f, " ")
            if ((f[1]=="auth" || f[1]=="-auth") && f[2]=="sufficient" && s ~ /pam_rootok\.so/) { print ENVIRON["U06_LINE"]; done=1 } }
    END { exit !done }' "$BACKUP/su" >"$TMP" || die "새 설정 작성 실패"
# 검증: 추가한 한 줄을 빼면 원본과 같아야 함
U06_LINE="$LINE" awk '$0==ENVIRON["U06_LINE"] && !s { s=1; next } { print } END { exit !s }' "$TMP" |
    cmp -s - <(awk '{ print }' "$BACKUP/su") || die "새 설정 검증 실패"
cmp -s "$PAMSU" "$BACKUP/su" || die "작업 중 $PAMSU 가 변경됨: 다시 실행하세요"
APPLIED=1
mv -f "$TMP" "$PAMSU"
TMP=""
command -v restorecon >/dev/null 2>&1 && restorecon "$PAMSU" >&2 || true
log "[완료] pam_wheel 설정 적용"
RESULT="성공"

# ---------- 재점검 ----------
run_check
RECHECK=$(cce_normalize_result "$CHECK_STATUS")
if [ "$RECHECK" != pass ]; then
    log "[재점검] $CHECK_EVIDENCE"
    exit 1
fi
exit 0