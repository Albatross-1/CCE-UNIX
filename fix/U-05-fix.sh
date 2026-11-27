#!/usr/bin/env bash
# /U-05-fix.sh
# U-05 조치 (Linux): root 외 UID 0 계정의 UID 를 사용하지 않는 UID 로 변경
# /etc/passwd 의 UID 필드만 바꿈. 계정 삭제, 파일 소유자 변경은 하지 않음
# (usermod -u 는 홈 디렉터리 파일 소유자까지 바꿀 수 있어 사용하지 않음)
# 사용: sudo bash U-05-fix.sh --dry-run   (변경 예정만 확인)
#       sudo bash U-05-fix.sh             (적용. 같은 폴더에 점검 파일 U-05.sh 필요)
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=재점검 pass, 2=dry-run 또는 출력 실패, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
PASSWD="$ETC/passwd"
LOCK="$ETC/passwd.lock"
BACKUP="${BACKUP_ROOT:-/root}/u05_backup_$(date +%Y%m%d_%H%M%S)"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

RECHECK=""
RESULT="실패"
DRY=0
NEEDED=0
BACKUP_DONE=0
APPLIED=0
LOCKED=0
TMP=""
RESTORED=false
MESSAGES=()
TARGETS=()
NEWIDS=()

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
    filename=${filename%-fix.sh} # U-05-fix.sh 도 code 는 U-05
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
    command -v restorecon >/dev/null 2>&1 && restorecon "$PASSWD" >&2
    RESTORED=$ok
    if [ "$ok" = true ]; then log "[복구] 원래 파일로 되돌림"
    else log "[복구 실패] $BACKUP/passwd 로 직접 복구 필요"; fi
}

# 어떤 식으로 끝나든 실행: 필요하면 복구하고 잠금을 푼 뒤 JSON 출력
report() {
    local code=$? status=fail reason i
    local config_result=fail restore_result=fail
    trap - EXIT
    set +e
    if [ "$RESULT" = "실패" ] && [ "$APPLIED" -eq 1 ]; then restore; fi
    [ -z "$TMP" ] || rm -f "$TMP"
    [ "$LOCKED" -eq 0 ] || rm -f "$LOCK"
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
        if [ "$NEEDED" -eq 1 ]; then reason=FIX_APPLIED; else reason=NO_CHANGE_NEEDED; fi
    else
        if [ "$NEEDED" -eq 1 ]; then reason=FIX_APPLIED_ITEMS_REMAINING
        else reason=MANUAL_ACTION_REQUIRED; fi
    fi

    cce_fact fix.config "$PASSWD" "root 외 UID 0 계정 제거" "$RESULT" "$config_result"
    if [ "$BACKUP_DONE" -eq 1 ]; then
        cce_fact fix.backup "$BACKUP" "백업 생성" "생성" pass
        cce_fact fix.restored "$BACKUP" "실패 시 복구" "$RESTORED" "$restore_result"
    fi
    for ((i = 0; i < ${#NEWIDS[@]}; i++)); do
        cce_fact "fix.change.${TARGETS[i]}" "$PASSWD" "UID 0 -> ${NEWIDS[i]}" "$RESULT" "$config_result"
    done
    if [ -n "$RECHECK" ]; then
        cce_fact fix.recheck "U-05.sh" "pass" "$RECHECK" "$RECHECK"
    fi

    local IFS=';'
    cce_finish "$status" "$reason" "${MESSAGES[*]-}" || code=2
    exit "$code"
}
command -v python3 >/dev/null 2>&1 || { echo "python3 필요 (설정은 변경하지 않음)" >&2; exit 2; }
trap report EXIT

# login.defs 값 읽기: defs 이름 기본값
defs() {
    local v=""
    [ ! -r "$ETC/login.defs" ] ||
        v=$(awk -v k="$1" '$1 == k { v=$2 } END { print v }' "$ETC/login.defs")
    [[ $v =~ ^[1-9][0-9]*$ ]] || v=$2
    echo "$v"
}

# 사용 중인 UID 인지 확인 (passwd, 이번에 배정한 값, NIS/LDAP)
uid_used() {
    local id
    awk -F: -v u="$1" '$3 + 0 == u + 0 { f=1 } END { exit !f }' "$PASSWD" && return 0
    for id in ${NEWIDS[@]+"${NEWIDS[@]}"}; do [ "$id" != "$1" ] || return 0; done
    [ "$ETC" = /etc ] && getent passwd "$1" >/dev/null 2>&1
}

# 변경 전후 비교: 대상 계정의 UID 만 지정한 값으로 바뀌었는지
verify() { # verify 이전passwd
    U05_MAP="$MAP" awk -F: '
        BEGIN { n=split(ENVIRON["U05_MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); new[p[1]]=p[2] } }
        NR==FNR { line[FNR]=$0; n1=FNR; next }
        {
            n2=FNR
            if ($1 in new) {
                split(line[FNR], o, ":")
                if ($1!=o[1] || $2!=o[2] || $3!=new[$1] || $4!=o[4] || $5!=o[5] || $6!=o[6] || $7!=o[7]) bad=1
            } else if (($0 "") != (line[FNR] "")) bad=1
            if ($1!="root" && $3+0==0) bad=1
        }
        END { exit (bad || n1!=n2) }' "$1" "$PASSWD"
}

# ---------- 사전 확인 (여기서 중단하면 아무것도 바뀌지 않음) ----------
case "$#:${1:-}" in
    0:) ;;
    1:--dry-run) DRY=1 ;;
    *) die "사용법: sudo bash U-05-fix.sh [--dry-run]" ;;
esac
[ "$(id -u)" -eq 0 ] || die "sudo 로 실행하세요"
[ "$(uname -s)" = Linux ] || die "Linux 전용 조치 스크립트"
[ -f "$PASSWD" ] || die "$PASSWD 없음"
awk -F: 'NF!=7 || $1=="" || $1 ~ /^[+#-]/ || $1 ~ /[[:space:]=]/ || $3 !~ /^[+]?[0-9]+$/ || seen[$1]++ { bad=1 }
         $1=="root" && $3=="0" { root=1 }
         END { exit (bad || !root) }' "$PASSWD" ||
    die "$PASSWD 에 형식 오류, 중복 계정, NIS 항목, 주석이 있거나 root(UID 0)가 없음: 직접 확인 필요"

list=$(awk -F: '$1!="root" && $3+0==0 { print $1 }' "$PASSWD")
while IFS= read -r name; do
    [ -z "$name" ] || TARGETS+=("$name")
done <<<"$list"

if [ "${#TARGETS[@]}" -eq 0 ]; then
    log "[안내] passwd 에 root 외 UID 0 계정이 없어 변경하지 않음"
else
    NEEDED=1
    # 로그인 중인 대상 계정이 있으면 중단
    sessions=$(who 2>/dev/null | awk '{ print $1 }') || sessions=""
    for name in "${TARGETS[@]}"; do
        [ "$name" != "${SUDO_USER:-}" ] ||
            die "$name 계정으로 sudo 실행 중: root 또는 다른 관리자 계정으로 실행하세요"
        ! grep -Fxq -- "$name" <<<"$sessions" ||
            die "$name 계정이 로그인 중: 세션을 종료한 뒤 다시 실행하세요"
    done

    next=$(defs UID_MIN 1000)
    max=$(defs UID_MAX 60000)
    MAP=""
    for name in "${TARGETS[@]}"; do
        while uid_used "$next"; do next=$((next + 1)); done
        [ "$next" -le "$max" ] || die "사용 가능한 UID 없음"
        NEWIDS+=("$next")
        MAP="$MAP $name=$next"
        log "[대상] $name: UID 0 -> $next"
        IFS=: read -r gid home < <(U05_U="$name" awk -F: '$1==ENVIRON["U05_U"] { print $4 ":" $6 }' "$PASSWD")
        [ "$gid" != 0 ] || log "[확인] $name: GID 0 은 변경하지 않음. 필요 없으면 별도 조정"
        if [ "$home" != / ] && [ "$home" != /root ] && [ -d "$home" ] &&
           [ "$(stat -c %u "$home" 2>/dev/null)" = 0 ]; then
            log "[확인] $name: 홈 $home 소유자가 root. 전용 홈이면 소유권을 직접 변경"
        fi
    done

    if [ "$DRY" -eq 1 ]; then
        RESULT="미실행"
        log "[dry-run] 아무것도 변경하지 않음"
        exit 2
    fi

    # ---------- 잠금, 백업, 적용 ----------
    # useradd/usermod 등이 확인하는 잠금 파일
    (set -o noclobber; printf '%s' "$$" >"$LOCK") 2>/dev/null ||
        die "$LOCK 있음: 다른 계정 작업이 끝난 뒤 실행하세요"
    LOCKED=1
    mkdir -m 700 "$BACKUP"
    cp -p "$PASSWD" "$BACKUP/passwd"
    BACKUP_DONE=1

    TMP=$(mktemp "$ETC/.passwd.u05.XXXXXX")
    cp --preserve=all "$PASSWD" "$TMP"      # 권한, 소유자, 보안 컨텍스트 유지
    U05_MAP="$MAP" awk -F: -v OFS=: '
        BEGIN { n=split(ENVIRON["U05_MAP"], a, " "); for (i=1;i<=n;i++) { split(a[i], p, "="); new[p[1]]=p[2] } }
        $1 in new { $3=new[$1] }
        { print }' "$BACKUP/passwd" >"$TMP" || die "새 파일 작성 실패"
    cmp -s "$PASSWD" "$BACKUP/passwd" || die "작업 중 passwd 가 변경됨: 다시 실행하세요"
    APPLIED=1
    mv -f "$TMP" "$PASSWD"
    TMP=""
    command -v restorecon >/dev/null 2>&1 && restorecon "$PASSWD" >&2 || true
    verify "$BACKUP/passwd" || die "적용 후 검증 실패"
    command -v nscd >/dev/null 2>&1 && nscd -i passwd >/dev/null 2>&1 || true
    log "[완료] UID 변경. 대상 계정의 기존 프로세스는 UID 0 이므로 재부팅 또는 종료 필요"
fi
RESULT="성공"

# ---------- 재점검 ----------
check="$SCRIPT_DIR/U-05.sh"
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