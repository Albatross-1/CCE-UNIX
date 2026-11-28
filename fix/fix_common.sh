# /fix/fix_common.sh
# 조치(fix) 스크립트 12개가 함께 쓰는 "공통 도구 상자"예요. 직접 실행하지 않아요.
#
# 모든 조치 스크립트는 같은 순서로 움직여요.
#   1) fix_plan  : 무엇을 바꿀지 계획 (아직 아무것도 안 바꿈)
#   2) --dry-run 이면 계획만 보여 주고 끝
#   3) fix_apply : 원본을 백업한 뒤 변경. 중간에 실패하면 백업으로 자동 복구
#   4) 점검 스크립트(check/U-XX.sh)를 다시 실행해 결과 확인
#   5) 결과를 JSON 한 줄로 출력
#
# 각 스크립트가 준비할 것: CODE, TITLE, GOAL, TARGET, fix_plan, fix_apply
#   선택: fix_option(추가 옵션 처리), fix_undo(파일 복구 외에 되돌릴 작업)

# 이 파일이 있는 폴더를 기준으로 팀 공통 함수를 불러와요.
FIX_DIR=$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 2
CHECK_DIR=$FIX_DIR/../check
source "$CHECK_DIR/lib/load.sh" result linux accounts config || exit 2

set -euo pipefail       # 오류가 나면 바로 멈추기 (조치는 조심해야 하니까요)
ETC=${ETC_DIR:-/etc}

# ---------- 상태를 기억하는 상자들 ----------
RESULT='실패'           # 성공 / 실패 / 미실행(dry-run)
RECHECK=               # 재점검 결과 (pass / fail)
DRY=0                  # 1 이면 연습 모드
APPLIED=0              # 1 이면 파일을 바꾸기 시작함 (실패하면 복구 대상)
COMMITTED=0            # 1 이면 되돌리지 않기로 확정함
RESTORED=false         # 복구에 성공했는지
NOT_RELOADED=0         # 서비스에 새 설정을 알려 주지 못했는지
MESSAGES=()            # 사람에게 알려 줄 말
CHANGES=()             # 바꿀(바꾼) 내용
SAVED=()               # 백업한 파일
CREATED=()             # 원래 없었던 파일 (복구할 때 삭제)
TEMPS=()               # 임시 파일 (끝나면 삭제)
LOCKS=()               # 잠금 파일 (끝나면 삭제)

log() { MESSAGES+=("$*"); }                    # 결과에 남길 말 추가
die() { log "[중단] $*"; exit 1; }             # 말을 남기고 멈추기
say() { printf '%s\n' "$*" >&2; }              # 화면에 바로 보여 주기

# 임시 파일 만들기. 만든 경로는 REPLY 에 담겨요.
make_temp() { REPLY=$(mktemp "$@") || die '임시 파일 생성 실패'; TEMPS+=("$REPLY"); }

# 바꾸기 전에 원본을 백업해요.
backup_file() {
    if [[ -f $1 ]]; then
        cp -p "$1" "$BACKUP/${#SAVED[@]}_${1##*/}" || die "백업 실패: $1"
        SAVED+=("$1")
    else
        CREATED+=("$1")
    fi
}

# 파일의 보안 꼬리표(SELinux)를 원래대로 맞추기
relabel() { ! command -v restorecon >/dev/null 2>&1 || restorecon "$@" >&2 || true; }

# 임시 파일을 진짜 파일 자리에 넣기 (권한·주인은 원본과 같게 미리 만들어 둬야 해요)
replace_file() { APPLIED=1; mv -f "$1" "$2" || die "교체 실패: $2"; relabel "$2"; }

# 다른 계정 관리 명령과 동시에 파일을 고치지 않도록 잠그기
lock_accounts() {
    (set -o noclobber; printf '%s' "$$" > "$ETC/$1.lock") 2>/dev/null ||
        die "$ETC/$1.lock 이 있어요: 다른 계정 작업이 끝난 뒤 실행하세요"
    LOCKS+=("$ETC/$1.lock")
}

# 백업해 둔 파일로 되돌리기
restore() {
    local ok=true i file
    for ((i = 0; i < ${#SAVED[@]}; i++)); do
        file=${SAVED[i]}
        cmp -s "$BACKUP/${i}_${file##*/}" "$file" && continue     # 안 바뀐 파일은 건너뛰기
        cp -p "$BACKUP/${i}_${file##*/}" "$file" || ok=false
        relabel "$file"
    done
    for file in "${CREATED[@]}"; do rm -f "$file" || ok=false; done
    if declare -F fix_undo >/dev/null; then fix_undo || ok=false; fi
    RESTORED=$ok
    if [[ $ok == true ]]; then log '[복구] 원래 설정으로 되돌림'
    else log "[복구 실패] $BACKUP 백업으로 직접 복구 필요"; fi
}

cleanup() {
    local file
    for file in "${TEMPS[@]}" "${LOCKS[@]}"; do rm -f "$file"; done
}

# ---------- 점검 결과 읽기 ----------
# 점검 스크립트 실행. CHECK_OUT(JSON 전체), CHECK_STATUS(pass/fail)를 채워요.
run_check() {
    local script=$CHECK_DIR/$CODE.sh pattern='"status":"(pass|fail)"'
    [[ -f $script ]] || die "점검 불가: $script 없음"
    CHECK_OUT=$(bash "$script") || true
    [[ $CHECK_OUT =~ $pattern ]] || die '점검 결과를 읽지 못함'
    CHECK_STATUS=${BASH_REMATCH[1]}
}

# 점검 결과의 근거를 "이름<탭>확인값<탭>pass/fail" 줄로 바꿔요.
check_items() {
    local rest=$CHECK_OUT key value result
    local text='"(([^"\\]|\\.)*)"'
    local pattern="\\{\"key\":$text,\"source\":$text,\"expected\":$text,\"observed\":$text,\"result\":\"(pass|fail)\"\\}"
    while [[ $rest =~ $pattern ]]; do
        rest=${rest#*"${BASH_REMATCH[0]}"}
        key=${BASH_REMATCH[1]} value=${BASH_REMATCH[7]} result=${BASH_REMATCH[9]}
        value=${value//\\\"/\"}
        value=${value//\\\\/\\}
        printf '%s\t%s\t%s\n' "$key" "$value" "$result"
    done
}

# ---------- 마지막 결과 출력 (어떻게 끝나든 실행) ----------
report() {
    local code=$? status=fail reason i note config=fail restored=fail summary output
    trap - EXIT
    set +e
    if [[ $RESULT == 실패 ]] && (( APPLIED )); then restore; fi
    cleanup
    [[ $RESULT != 성공 ]] || config=pass
    [[ $RESULT != 성공 && $RESTORED != true ]] || restored=pass

    # 어떤 상황으로 끝났는지 이유 코드 정하기
    if [[ $RESULT == 미실행 ]]; then reason=dry_run; code=2
    elif [[ $RESULT != 성공 ]]; then
        if (( EUID != 0 )); then reason=permission_required
        elif (( COMMITTED && ! APPLIED )); then reason=fix_failed_after_commit
        elif (( ! APPLIED )); then reason=fix_aborted
        elif [[ $RESTORED == true ]]; then reason=fix_failed_restored
        else reason=fix_failed_restore_failed; fi
    elif [[ -z $RECHECK ]]; then reason=recheck_failed
    elif (( NOT_RELOADED )); then reason=service_not_reloaded; code=1
    elif [[ $RECHECK == pass ]]; then
        status=pass
        if (( ${#CHANGES[@]} )); then reason=fix_applied; else reason=no_change_needed; fi
    elif (( ${#CHANGES[@]} )); then reason=fix_applied_items_remaining
    else reason=manual_action_required; fi

    cce_fact fix.config "$TARGET" "$GOAL" "$RESULT" "$config"
    if (( ${#SAVED[@]} )); then
        cce_fact fix.backup "$BACKUP" '백업 생성' '생성' pass
        note='복구 실패'
        if [[ $RESULT == 성공 ]]; then note='적용 성공으로 복구 불필요'
        elif [[ $RESTORED == true ]]; then note='복구 완료'
        elif (( ! APPLIED )); then note='되돌릴 변경 없음'; restored=pass; fi
        cce_fact fix.restored "$BACKUP" '실패할 때만 복구' "$note" "$restored"
    fi
    for ((i = 0; i < ${#CHANGES[@]}; i++)); do
        cce_fact "fix.change.$((i + 1))" "$TARGET" "${CHANGES[i]}" "$RESULT" "$config"
    done
    [[ -z $RECHECK ]] || cce_fact fix.recheck "check/$CODE.sh" pass "$RECHECK" "$RECHECK"

    summary=$(IFS=';'; printf '%s' "${MESSAGES[*]}")
    cce_title=$TITLE
    output=$(cce_finish "$status" "$reason" "$summary") || code=2
    # 공통 함수는 파일 이름(U-XX-fix)을 code 로 쓰므로 항목 번호만 남겨요.
    printf '%s\n' "${output/\"code\":\"$CODE-fix\"/\"code\":\"$CODE\"}"
    exit "$code"
}

# ---------- 전체 진행 순서 ----------
fix_main() {
    local change
    BACKUP="${BACKUP_ROOT:-/root}/${CODE//-/}_backup_$(date +%Y%m%d_%H%M%S)_$$"
    trap report EXIT

    # 옵션 읽기
    while (( $# )); do
        if [[ $1 == --dry-run ]]; then DRY=1; shift
        elif declare -F fix_option >/dev/null; then
            OPTION_USED=1                       # fix_option 이 사용한 단어 수
            fix_option "$@"
            shift "$OPTION_USED"
        else die "알 수 없는 옵션: $1"; fi
    done
    (( EUID == 0 )) || die 'sudo 로 실행하세요'
    [[ $(uname -s) == Linux ]] || die 'Linux 전용 스크립트예요'

    fix_plan                                    # 여기서 멈추면 아무것도 바뀌지 않아요
    if (( ${#CHANGES[@]} == 0 )); then
        log '[안내] 변경할 대상 없음'
    elif (( DRY )); then
        for change in "${CHANGES[@]}"; do log "[예정] $change"; done
        CHANGES=()
        RESULT='미실행'
        log '[dry-run] 아무것도 변경하지 않음'
        exit 2
    else
        mkdir -m 700 "$BACKUP" || die "백업 폴더 생성 실패: $BACKUP"
        fix_apply
        log "[완료] 변경 ${#CHANGES[@]}건 적용"
    fi
    RESULT='성공'

    run_check
    RECHECK=$CHECK_STATUS
    if [[ $RECHECK != pass ]]; then
        # 아직 남은 항목을 알려 주기
        while IFS=$'\t' read -r key value result; do
            [[ $result != fail ]] || log "[남은 항목] $key: $value"
        done < <(check_items)
        exit 1
    fi
    exit 0
}
