#!/usr/bin/env bash
# /U-12-fix.sh
# U-12 조치 (Linux): TMOUT 600초(csh 는 autologout 10분) 설정
# 기준을 만족하지 않는 단순 대입 줄은 주석 처리하고 /etc/profile 끝에 설정을 추가
# 복잡한 구문(if 한 줄, && 등)에 TMOUT 이 있으면 바꾸지 않고 중단
# 새 로그인부터 적용. 모니터링 전용 계정은 예외 처리를 별도 검토
# 사용: sudo bash U-12-fix.sh --dry-run  /  sudo bash U-12-fix.sh
# 같은 폴더에 점검 파일 U-12.sh 필요. 먼저 --dry-run 으로 확인
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=재점검 pass, 2=dry-run 또는 출력 실패, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
CODE=U-12
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONF=${U12_CONF:-"$SCRIPT_DIR/U-12.conf"}
BACKUP="${BACKUP_ROOT:-/root}/u12_backup_$(date +%Y%m%d_%H%M%S)_$$"
GOAL="세션 종료 시간 10분 이하"
TARGET_SRC="$ETC/profile"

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
    filename=${filename%-fix.sh} # U-12-fix.sh 도 code 는 U-12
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

parse_option() { die "알 수 없는 옵션: $1"; }
CSH_LIST=${CSH_PATHS:-"/bin/csh /usr/bin/csh /bin/tcsh /usr/bin/tcsh"}
EDIT_FILES=()
ADD_VALUE=0 ADD_EXPORT=0 ADD_CSH=0
# 파일 검사: scan 파일 sh|csh -> "good 수 / bad 수 / complex 수"
scan() {
    awk -v mode="$2" '
        { line=$0; if (mode=="sh") sub(/(^|[[:space:]])#.*/, "", line); else sub(/#.*/, "", line) }
        mode=="sh" && line ~ /(^|[;&|[:space:]])TMOUT=/ {
            if (line ~ /^[[:space:]]*((export|readonly|typeset|declare)([[:space:]]+-[a-zA-Z]+)*[[:space:]]+)?TMOUT=["\047]?[A-Za-z0-9_]*["\047]?[[:space:]]*(;[[:space:]]*(export|readonly)[[:space:]]+TMOUT[[:space:]]*)*;?[[:space:]]*$/) {
                v=line; sub(/.*TMOUT=["\047]?/, "", v); sub(/[^A-Za-z0-9_].*/, "", v)
                if (v ~ /^[0-9]+$/ && v+0>=1 && v+0<=600) g++; else b++
            } else c++ }
        mode=="csh" && line ~ /(^|[;[:space:]])set[[:space:]].*autologout[[:space:]]*=/ {
            if (line ~ /^[[:space:]]*set[[:space:]]+(-r[[:space:]]+)?autologout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/) {
                v=line; sub(/.*=[[:space:]]*/, "", v); if (v+0>=1 && v+0<=10) g++; else b++
            } else c++ }
        END { print g+0, b+0, c+0 }' "$1"
}
exports() {
    awk '{ sub(/(^|[[:space:]])#.*/, "") }
         /(^|[;[:space:]])(export|(declare|typeset)[[:space:]]+-[a-zA-Z]*x[a-zA-Z]*)[[:space:]]([^;]*[[:space:]])?TMOUT([=;[:space:]]|$)/ { f=1 } END { exit !f }' "$1"
}
plan() {
    local f g b c good=0 csh=0 cgood=0 exported=0
    [ -f "$ETC/profile" ] || die "$ETC/profile 없음"
    for f in "$ETC/profile" "$ETC"/profile.d/*.sh "$ETC/bashrc" "$ETC/bash.bashrc"; do
        [ -f "$f" ] || continue
        read -r g b c <<<"$(scan "$f" sh)"
        [ "$c" -eq 0 ] || die "$f 의 TMOUT 구문이 복잡함: 직접 수정"
        good=$((good + g))
        if [ "$b" -gt 0 ]; then EDIT_FILES+=("sh:$f"); CHANGES+=("$f: 기준 밖 TMOUT ${b}줄 주석 처리"); fi
        if [ "$b" -gt 0 ]; then ! exports <(disable_lines "$f" sh) || exported=1
        else ! exports "$f" || exported=1; fi
    done
    if [ "$good" -eq 0 ]; then
        ADD_VALUE=1 ADD_EXPORT=1; CHANGES+=("$ETC/profile: TMOUT=600, export TMOUT 추가")
        # 값 없는 readonly TMOUT 이 남으면 새 값을 넣을 수 없으므로 함께 주석 처리
        for f in "$ETC/profile" "$ETC"/profile.d/*.sh "$ETC/bashrc" "$ETC/bash.bashrc"; do
            [ -f "$f" ] && grep -Eq '^[[:space:]]*(readonly|(declare|typeset)[[:space:]]+-r[a-z]*)[[:space:]]+TMOUT[[:space:]]*;?[[:space:]]*(#.*)?$' "$f" || continue
            case " ${EDIT_FILES[*]-} " in *" sh:$f "*) ;; *) EDIT_FILES+=("sh:$f"); CHANGES+=("$f: readonly TMOUT 줄 주석 처리") ;; esac
        done
    elif [ "$exported" -eq 0 ]; then ADD_EXPORT=1; CHANGES+=("$ETC/profile: export TMOUT 추가"); fi

    for f in $CSH_LIST; do [ ! -x "$f" ] || csh=1; done
    [ "$csh" -eq 1 ] || return 0
    for f in "$ETC/csh.cshrc" "$ETC/csh.login" "$ETC"/profile.d/*.csh; do
        [ -f "$f" ] || continue
        read -r g b c <<<"$(scan "$f" csh)"
        [ "$c" -eq 0 ] || die "$f 의 autologout 구문이 복잡함: 직접 수정"
        cgood=$((cgood + g))
        if [ "$b" -gt 0 ]; then EDIT_FILES+=("csh:$f"); CHANGES+=("$f: 기준 밖 autologout ${b}줄 주석 처리"); fi
    done
    if [ "$cgood" -eq 0 ]; then
        [ -f "$ETC/csh.cshrc" ] || die "csh 가 설치됐으나 $ETC/csh.cshrc 없음"
        ADD_CSH=1; CHANGES+=("$ETC/csh.cshrc: set autologout=10 추가")
    fi
}
# 기준 밖 대입 줄을 ':' 명령(아무 일도 안 함)으로 바꿔 if 블록 문법을 유지
disable_lines() {
    awk -v mode="$2" '
        { line=$0; sub(/(^|[[:space:]])#.*/, "", line); bad=0 }
        mode=="sh" && line ~ /(^|[;[:space:]])TMOUT=/ { v=line; sub(/.*TMOUT=["\047]?/, "", v); sub(/[^A-Za-z0-9_].*/, "", v)
            if (!(v ~ /^[0-9]+$/ && v+0>=1 && v+0<=600)) bad=1 }
        mode=="sh" && add && line ~ /^[[:space:]]*(readonly|(declare|typeset)[[:space:]]+-r[a-z]*)[[:space:]]+TMOUT[[:space:]]*;?[[:space:]]*$/ { bad=1 }
        mode=="csh" && line ~ /autologout[[:space:]]*=/ { v=line; sub(/.*=[[:space:]]*/, "", v); if (!(v+0>=1 && v+0<=10)) bad=1 }
        bad { match($0, /^[[:space:]]*/); ind=substr($0, 1, RLENGTH); rest=substr($0, RLENGTH+1)
              if (mode=="sh") print ind ": # U-12 변경 전: " rest; else print ind "# U-12 변경 전: " rest; next }
        { print }' add="$ADD_VALUE" "$1"
}
rewrite() { # rewrite 파일: 표준 입력 내용으로 교체 (권한 유지)
    TMP=$(mktemp "$1.u12.XXXXXX"); cp --preserve=all "$1" "$TMP"; cat >"$TMP"
}
commit() { APPLIED=1; mv -f "$TMP" "$1"; TMP=""; command -v restorecon >/dev/null 2>&1 && restorecon "$1" >&2 || true; }
apply() {
    local e f mode files=()
    for e in ${EDIT_FILES[@]+"${EDIT_FILES[@]}"}; do files+=("${e#*:}"); done
    [ "$ADD_EXPORT" -eq 0 ] || files+=("$ETC/profile")
    [ "$ADD_CSH" -eq 0 ] || files+=("$ETC/csh.cshrc")
    while IFS= read -r f; do backup_file "$f"; done < <(printf '%s\n' "${files[@]}" | awk '!s[$0]++')
    for e in ${EDIT_FILES[@]+"${EDIT_FILES[@]}"}; do
        mode=${e%%:*} f=${e#*:}
        rewrite "$f" < <(disable_lines "$f" "$mode")
        [ "$mode" != sh ] || sh -n "$TMP" 2>/dev/null || bash -n "$TMP" || die "$f 문법 검사 실패"
        commit "$f"
    done
    if [ "$ADD_EXPORT" -eq 1 ]; then
        f="$ETC/profile"
        rewrite "$f" < <(cat "$f"; echo; echo "# U-12 세션 종료 시간"; [ "$ADD_VALUE" -eq 0 ] || echo "TMOUT=600"; echo "export TMOUT")
        sh -n "$TMP" || die "$f 문법 검사 실패"
        commit "$f"
    fi
    if [ "$ADD_CSH" -eq 1 ]; then
        f="$ETC/csh.cshrc"
        rewrite "$f" < <(cat "$f"; echo; echo "# U-12 세션 종료 시간"; echo "set autologout=10")
        commit "$f"
    fi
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
