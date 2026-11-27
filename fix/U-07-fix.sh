#!/usr/bin/env bash
# /U-07-fix.sh
# U-07 조치 (Linux): 지정한 불필요 계정 삭제 (userdel, 홈 디렉터리는 보존)
# 질문 모드 (옵션 없이 터미널에서 실행): 검토 대상 계정을 하나씩 보여 주고 유지 여부를 질문
#   y = 유지 / n = 삭제. 사용 중인 계정은 삭제하지 않고 건너뜀
#   선택은 저장하지 않고(설정 파일을 만들거나 바꾸지 않음) 실행할 때마다 다시 질문
#   유지 선택은 이번 실행의 재점검에만 반영: U-07.sh 단독 실행에서는 확인 필요로 표시될 수 있음
# 지정 모드: --user 계정 (반복 가능). 터미널이 없으면 conf 의 "remove 계정" 만 처리
# 사용: sudo bash U-07-fix.sh --dry-run
#       sudo bash U-07-fix.sh
#       sudo bash U-07-fix.sh --user 계정
# 같은 폴더에 점검 파일 U-07.sh 필요. 먼저 --dry-run 으로 확인
# 결과: JSON 한 줄 (표준 출력, status/result 는 pass|fail)
# 종료 코드: 0=재점검 pass, 2=dry-run 또는 출력 실패, 그 외=실패 또는 남은 항목 있음
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
ETC=${ETC_DIR:-/etc}
CODE=U-07
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONF=${U07_CONF:-"$SCRIPT_DIR/U-07.conf"}
BACKUP="${BACKUP_ROOT:-/root}/u07_backup_$(date +%Y%m%d_%H%M%S)_$$"
GOAL="선택한 불필요 계정 삭제"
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
    filename=${filename%-fix.sh} # U-07-fix.sh 도 code 는 U-07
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

USERS=()
KEEP=()
SELECT=0
INPUT=${U07_INPUT:-/dev/tty}
UNIT_DIRS=${UNIT_DIRS:-"/etc/systemd/system /run/systemd/system /usr/lib/systemd/system"}
CRON_DIR=${CRON_DIR:-/var/spool/cron}
say() { printf '%s\n' "$*" >&2; }
# 점검 파일이 문제로 본 계정 목록 (conf 지정, 로그인 가능한 기본 계정, 장기 미사용)
# 매번 다시 물을 수 있도록 allow 줄을 뺀 임시 설정으로 점검
candidates() {
    local check="$SCRIPT_DIR/$CODE.sh" output tmp
    [ -f "$check" ] || die "$check 없음"
    tmp=$(mktemp) || die "임시 파일 생성 실패"
    [ ! -f "$CONF" ] || awk '{ l=$0; sub(/\r$/, "", l); sub(/#.*/, "", l); split(l, f, " ") } f[1] != "allow"' "$CONF" >"$tmp"
    output=$(U07_CONF="$tmp" bash "$check") || true
    rm -f "$tmp"
    printf '%s' "$output" | LC_ALL=C.UTF-8 python3 -I -c 'import json, sys
keys = {"account.remove_listed": "삭제 지정", "account.default_login": "로그인 가능한 기본 계정", "account.unused": "접속 기록 없음"}
for item in json.load(sys.stdin)["evidence_items"]:
    if item["key"] in keys:
        for name in item["observed"].rsplit(": ", 1)[-1].split(","):
            print(name + "\t" + keys[item["key"]])' || die "점검 결과를 읽지 못함"
}
# 사용 여부 조사: LOCKED=삭제하면 안 되는 근거, HINT=사용 가능성이 있는 근거
inspect() {
    local u=$1 uid=$2 home me d f unit pkg
    LOCKED=""; HINT=""
    for me in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
        [ "$u" != "$me" ] || LOCKED="현재 작업 계정"
    done
    if grep -Fxq -- "$u" <<<"$(who 2>/dev/null | awk '{ print $1 }')"; then LOCKED="${LOCKED:+$LOCKED, }로그인 중"; fi
    if [ "$ETC" = /etc ] && command -v pgrep >/dev/null 2>&1 && pgrep -u "$uid" >/dev/null 2>&1; then
        LOCKED="${LOCKED:+$LOCKED, }프로세스 실행 중"
    fi
    for d in $UNIT_DIRS; do
        [ -d "$d" ] || continue
        while IFS= read -r f; do
            unit=${f##*/}
            case "$f" in *.d/*.conf) unit=${f%/*}; unit=${unit##*/}; unit=${unit%.d} ;; esac
            if command -v systemctl >/dev/null 2>&1 &&
               { systemctl is-active --quiet "$unit" 2>/dev/null || systemctl is-enabled --quiet "$unit" 2>/dev/null; }; then
                LOCKED="${LOCKED:+$LOCKED, }사용 중인 서비스 $unit"
            else
                HINT="${HINT:+$HINT, }꺼진 서비스 $unit"
            fi
        done < <(U="$u" find "$d" -type f \( -name '*.service' -o -path '*.service.d/*.conf' \) -exec awk '{ sub(/\r$/, "") } $0 == "User=" ENVIRON["U"] { print FILENAME }' {} + 2>/dev/null | sort -u)
    done
    [ ! -s "$CRON_DIR/$u" ] || HINT="${HINT:+$HINT, }cron 작업 있음"
    if cat "$ETC/crontab" "$ETC"/cron.d/* 2>/dev/null | U="$u" awk '$1 !~ /^#/ && ($6 == ENVIRON["U"] || ($1 ~ /^@/ && $2 == ENVIRON["U"])) { f=1 } END { exit !f }'; then
        HINT="${HINT:+$HINT, }시스템 cron 에서 사용"
    fi
    home=$(field "$u" 6)
    if [ "$home" != / ] && [ -d "$home" ] && command -v rpm >/dev/null 2>&1; then
        pkg=$(rpm -qf --qf '%{NAME}\n' "$home" 2>/dev/null | head -n 1) || pkg=""
        case "$pkg" in ""|filesystem|setup|basesystem|*" "*) ;; *) HINT="${HINT:+$HINT, }설치 패키지 $pkg" ;; esac
    fi
    if [ "$uid" -lt "$(defs UID_MIN 1000)" ]; then
        case "$u" in lp|uucp|nuucp|games|gopher) ;; *) HINT="${HINT:+$HINT, }시스템(서비스) 계정" ;; esac
    fi
}
# 화면에 보여 줄 쉬운 이유 하나만 고름
reason_text() {
    local s r='사용 중인 서비스 ([^,@]+)(@[^,]*)?\.service'
    if [[ $LOCKED == *"현재 작업 계정"* ]]; then s="지금 작업에 쓰는 계정"
    elif [[ $LOCKED == *"로그인 중"* ]]; then s="지금 로그인해 있음"
    elif [[ $LOCKED =~ $r ]]; then s="${BASH_REMATCH[1]} 서비스가 사용 중"
    elif [ -n "$LOCKED" ]; then s="이 계정으로 프로그램이 실행 중"
    elif [[ $HINT == *cron* ]]; then s="예약 작업(cron)이 있음"
    elif [[ $HINT =~ 설치\ 패키지\ ([^,]+) ]]; then s="${BASH_REMATCH[1]} 프로그램이 설치되어 있음"
    elif [[ $HINT == *"꺼진 서비스"* ]]; then s="꺼져 있는 서비스에 등록됨"
    elif [ -n "$HINT" ]; then s="시스템(서비스) 계정"
    elif [ "$1" = "삭제 지정" ]; then s="설정 파일에서 삭제로 지정함"
    else s="사용 흔적을 찾지 못함"; fi
    printf '%s' "$s"
}
# 한 줄 질문. q 를 입력하면 전체 취소
ask() {
    printf '%s' "$1" >&2
    IFS= read -r ANS <&3 || die "입력이 끝나 취소함"
    case "$ANS" in q|Q) die "사용자가 취소함" ;; esac
}
# 계정을 하나씩 보여 주고 유지할지 묻기: y=유지(허용 등록), n=삭제
select_accounts() {
    local list u why uid i n unit units rest
    local names=() whys=() del=() skip=()
    list=$(candidates) || die "검토 대상 계정을 만들지 못함"
    while IFS=$'\t' read -r u why; do
        [ -n "$u" ] || continue
        uid=$(field "$u" 3)
        [ -n "$uid" ] || continue
        if [ "$u" = root ] || [ "$uid" = 0 ]; then log "[제외] $u: UID 0 계정은 U-05 에서 처리"; continue; fi
        names+=("$u"); whys+=("$why")
    done <<<"$list"
    n=${#names[@]}
    [ "$n" -gt 0 ] || return 0
    say ""
    say "확인할 계정 ${n}개를 하나씩 보여 드립니다. (y=유지, n=삭제, q=종료)"
    for ((i = 0; i < n; i++)); do
        u=${names[i]}
        inspect "$u" "$(field "$u" 3)"
        say ""
        say "[$((i + 1))/$n] $u 계정"
        say "  상태: $(reason_text "${whys[i]}")"
        while true; do
            ask "  유지할까요? [y/n]: "
            case "$ANS" in
                y|Y|yes)
                    KEEP+=("$u")
                    say "  → 유지"
                    break ;;
                n|N|no)
                    if [ -n "$LOCKED" ]; then
                        say "  → 사용 중이라 지금은 삭제할 수 없어 건너뜁니다."
                        units=""; rest=$LOCKED
                        while [[ $rest =~ 사용\ 중인\ 서비스\ ([^, ]+)(.*) ]]; do
                            unit=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[2]}
                            [[ $unit == *@.service ]] || units="$units $unit"
                        done
                        [ -z "$units" ] || say "     삭제하려면 서비스를 끈 뒤 다시 실행 (서비스 중단, 백업 먼저):
     sudo systemctl disable --now$units"
                        skip+=("$u")
                        break
                    fi
                    if [ "$DRY" -eq 0 ] && { [ -n "$HINT" ] || [ "$(field "$u" 3)" -lt "$(defs UID_MIN 1000)" ]; }; then
                        ask "  쓰이고 있을 수 있어요. 정말 삭제할까요? [y/N]: "
                        case "$ANS" in y|Y|yes) ;; *) continue ;; esac
                    fi
                    del+=("$u")
                    say "  → 삭제 예정"
                    break ;;
                *) say "  y 또는 n 을 입력하세요." ;;
            esac
        done
    done
    say ""
    say "===== 확인 ====="
    say "  유지  : ${KEEP[*]-없음}"
    say "  삭제  : ${del[*]-없음}"
    [ "${#skip[@]}" -eq 0 ] || { say "  건너뜀: ${skip[*]}"; log "[건너뜀] 사용 중이라 삭제하지 않음: ${skip[*]}"; }
    USERS=(${del[@]+"${del[@]}"})
    [ "$DRY" -eq 0 ] || return 0
    # 삭제할 것이 없으면 마지막 확인 생략
    [ "${#del[@]}" -gt 0 ] || return 0
    ask "적용할까요? [y/N]: "
    case "$ANS" in y|Y|yes) ;; *) die "사용자가 취소함" ;; esac
}
# 유지 선택을 이번 재점검에만 반영 (임시 파일은 종료할 때 삭제)
recheck_conf() {
    local u
    [ "${#KEEP[@]}" -gt 0 ] || return 0
    TMP=$(mktemp) || die "임시 파일 생성 실패"
    [ ! -f "$CONF" ] || K="${KEEP[*]}" awk 'BEGIN { n=split(ENVIRON["K"], a, " "); for (i=1;i<=n;i++) k[a[i]]=1 }
        { l=$0; sub(/\r$/, "", l); sub(/#.*/, "", l); split(l, f, " ") }
        !(f[1] == "remove" && (f[2] in k)) { print }' "$CONF" >"$TMP"
    for u in "${KEEP[@]}"; do printf '\nallow %s\n' "$u"; done >>"$TMP"
    export U07_CONF="$TMP"
    log "[유지 확인] ${KEEP[*]}: 이번 실행에만 반영, 저장하지 않음 (U-07.sh 단독 실행에서는 확인 필요로 표시될 수 있음)"
}
parse_option() {
    [ "$1" = --user ] && [ $# -ge 2 ] || die "사용법: [--dry-run] [--user 계정]..."
    USERS+=("$2")
}
plan() {
    local u uid min allow wheel left list
    [ -f "$ETC/passwd" ] || die "$ETC/passwd 없음"
    allow=$(conf allow); min=$(defs UID_MIN 1000)
    # 옵션 없이 터미널에서 실행하면 선택 화면
    if [ "${#USERS[@]}" -eq 0 ] && { : <"$INPUT"; } 2>/dev/null; then
        SELECT=1
        exec 3<"$INPUT"
        select_accounts
        recheck_conf
    fi
    list=$( { for u in ${USERS[@]+"${USERS[@]}"}; do echo "$u"; done
              [ "$SELECT" -eq 1 ] || for u in $(conf remove); do [ -z "$(field "$u" 1)" ] || echo "$u"; done; } | awk 'NF && !s[$0]++')
    USERS=()
    while IFS= read -r u; do
        [ -n "$u" ] || continue
        [[ $u =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]] || die "계정 이름 형식 오류: $u"
        [ "$(field "$u" 1)" = "$u" ] || die "없는 계정: $u"
        uid=$(field "$u" 3)
        [ "$u" != root ] && [ "$uid" != 0 ] || die "root 또는 UID 0 계정은 삭제하지 않음: $u (U-05 참고)"
        [ "$SELECT" -eq 1 ] || ! in_list "$u" "$allow" || die "$u 는 conf 의 허용 계정"
        # 선택 모드의 시스템 계정은 사용 조사와 이름 입력 확인을 거침
        if [ "$SELECT" -eq 0 ] && [ "$uid" -lt "$min" ]; then
            case "$u" in lp|uucp|nuucp|games|gopher) ;; *) die "시스템 계정은 자동 삭제하지 않음: $u" ;; esac
        fi
        not_in_use "$u"
        if [ "$ETC" = /etc ] && command -v pgrep >/dev/null 2>&1 && pgrep -u "$uid" >/dev/null 2>&1; then
            die "$u 의 실행 중인 프로세스가 있음"
        fi
        USERS+=("$u")
        CHANGES+=("계정 삭제: $u (UID $uid, 홈 $(field "$u" 6) 보존)")
    done <<<"$list"
    [ "${#USERS[@]}" -gt 0 ] || return 0
    command -v userdel >/dev/null 2>&1 || die "userdel 명령 없음"
    # wheel 관리자가 모두 사라지지 않도록 확인
    wheel=$(awk -F: '$1 == "wheel" { n=split($4, m, ","); for (i=1;i<=n;i++) if (m[i] != "" && m[i] != "root") print m[i] }' "$ETC/group" 2>/dev/null || true)
    if [ -n "$wheel" ]; then
        left=0
        while IFS= read -r u; do in_list "$u" "$(printf '%s\n' "${USERS[@]}")" || left=1; done <<<"$wheel"
        [ "$left" -eq 1 ] || die "삭제하면 wheel 관리자가 남지 않음"
    fi
}
apply() {
    local u f
    for f in passwd shadow group gshadow subuid subgid; do backup_file "$ETC/$f"; done
    APPLIED=1
    for u in ${USERS[@]+"${USERS[@]}"}; do
        userdel "$u" >&2 || die "userdel 실패: $u"     # -r 없음: 홈과 메일은 보존
        [ -z "$(field "$u" 1)" ] || die "삭제 확인 실패: $u"
        log "[확인] $u 소유 파일과 cron 작업은 직접 검토: find / -xdev -nouser"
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