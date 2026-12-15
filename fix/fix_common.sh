# Shared contract for fix/U-XX-fix.sh. Control scripts provide fix_plan and fix_apply.
FIX_DIR=$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 3
CHECK_DIR=$FIX_DIR/../check
source "$CHECK_DIR/lib/load.sh" result linux accounts config || exit 3

set -euo pipefail
ETC=${ETC_DIR:-/etc}
STATE=$FIX_DIR/fix_state.py
OPERATION=dry-run
OUTCOME=rejected
REASON=invalid_request
ROLLBACK=not_requested
RESTORE_INCOMPLETE=0
EXIT_STATUS=2
CHANGED=false
DRY=1
APPLIED=0
COMMITTED=0
NOT_RELOADED=0
BACKUP_ID=
BEFORE_CHECK=
AFTER_CHECK=
MESSAGES=()
CHANGES=()
FIX_CHECK_ARGS=()
SAVED=()
TEMPS=()
LOCKS=()

log() { MESSAGES+=("$*"); }
die() { log "[중단] $*"; exit "$EXIT_STATUS"; }
say() { printf '%s\n' "$*" >&2; }
make_temp() { REPLY=$(mktemp "$@") || die '임시 파일 생성 실패'; TEMPS+=("$REPLY"); }

state() { python3 "$STATE" "$@"; }
fix_same() { state compare "$1" "$2"; }
backup_file() {
    local file=$1 name=${2:-${#SAVED[@]}_${1##*/}}
    state backup "$BACKUP" "$CODE" "$file" "$name" "${3:-file}" || die "백업 실패: $file"
    SAVED+=("$file")
}

relabel() { ! command -v restorecon >/dev/null 2>&1 || restorecon "$@" >&2 || true; }
replace_file() { APPLIED=1; mv -f "$1" "$2" || die "교체 실패: $2"; relabel "$2"; }

lock_accounts() {
    (set -o noclobber; printf '%s' "$$" > "$ETC/$1.lock") 2>/dev/null ||
        die "$ETC/$1.lock 이 있어요: 다른 계정 작업이 끝난 뒤 실행하세요"
    LOCKS+=("$ETC/$1.lock")
}

run_check() {
    local raw rc=0
    raw=$(timeout 60 bash "$CHECK_DIR/${CHECK_SCRIPT:-$CODE.sh}" "${FIX_CHECK_ARGS[@]}") || rc=$?
    CHECK_OUT=$(printf '%s' "$raw" | state check "$CODE" "$rc") || return 3
    CHECK_STATUS=$(printf '%s' "$CHECK_OUT" | state status) || return 3
    CHECK_RC=$rc
}

check_items() { printf '%s' "$CHECK_OUT" | state items; }

# Persist side effects that the existing per-control file backups do not cover.
backup_side_effects() {
    case $CODE in
        U-01|U-62)
            local unit
            for unit in sshd ssh; do
                if systemctl is-active --quiet "$unit"; then
                    printf '%s\n' "$unit" > "$BACKUP/ssh-unit"
                    break
                fi
            done ;;
        U-02|U-03)
            if [[ ${PAM_BACKEND:-authselect} == authselect* ]] && command -v authselect >/dev/null 2>&1; then
                authselect current --raw > "$BACKUP/authselect-before"
            fi ;;
        U-06)
            backup_file "$ETC/group" group.state
            backup_file "$ETC/gshadow" gshadow.state
            # The existing fix refers to 0_su. These extra records use named payloads.
            SAVED=() ;;
    esac
    case $CODE in
        U-02|U-13)
            backup_file "$ETC/shadow" shadow.state
            backup_file "$ETC/security/opasswd" opasswd.state
            SAVED=() ;;
    esac
}

restore() {
    local kind=$1 unit current feature
    if [[ $kind == explicit ]] && declare -F fix_validate_restore >/dev/null; then fix_validate_restore || return 3; fi
    if [[ $kind == explicit ]]; then state validate "$BACKUP" "$CODE" || return 3; fi
    if [[ -f $BACKUP/pam-profiles ]]; then
        local -a profiles
        mapfile -t profiles < "$BACKUP/pam-profiles"
        if (( ${#profiles[@]} )); then
            DEBIAN_FRONTEND=noninteractive pam-auth-update --disable "${profiles[@]}" >&2 || return 3
        fi
    fi
    if [[ -f $BACKUP/authselect-before ]]; then
        read -r -a original < "$BACKUP/authselect-before" || return 3
        current=$(authselect current --raw) || return 3
        if [[ -f $BACKUP/authselect-custom ]]; then
            local profile
            read -r profile < "$BACKUP/authselect-custom" || return 3
            [[ $profile == cce-u02-"$BACKUP_ID" ]] || return 3
            local -a selected=("custom/$profile" "${original[@]:1}")
            if [[ $current == "${selected[*]}" ]]; then
                authselect select "${original[@]}" >&2 || return 3
            elif [[ $current != "${original[*]}" ]]; then
                return 3
            fi
            local profile_directory=/etc/authselect/custom/$profile
            if [[ -d $profile_directory && ! -L $profile_directory ]]; then
                [[ -f $profile_directory/.cce-backup-id &&
                   $(<"$profile_directory/.cce-backup-id") == "$BACKUP_ID" ]] || return 3
                rm -r -- "$profile_directory" || return 3
            fi
        elif [[ $current != "${original[*]}" ]]; then
            feature=with-faillock
            [[ $CODE != U-02 ]] || feature=with-pwhistory
            if [[ $current == "${original[*]} $feature" ]]; then
                authselect disable-feature "$feature" >&2 || return 3
            else
                return 3
            fi
        fi
    fi
    state restore "$BACKUP" "$CODE" validated || return 3
    if [[ -f $BACKUP/ssh-unit ]]; then
        read -r unit < "$BACKUP/ssh-unit" || return 3
        [[ $unit == ssh || $unit == sshd ]] || return 3
        sshd -t && systemctl reload "$unit" >&2 || return 3
    fi
    if declare -F fix_restore >/dev/null; then fix_restore || return 3; fi
    state restored "$BACKUP" "$CODE" || return 3
    log '[복구] 원래 설정으로 되돌렸습니다.'
}

report() {
    local rc=$? summary
    trap - EXIT
    set +e
    if (( rc && APPLIED )) && [[ $OPERATION == apply ]]; then
        if restore automatic; then
            ROLLBACK=restored
            CHANGED=false
            OUTCOME=rolled_back
        else
            rc=3
            CHANGED=true
            ROLLBACK=failed
            OUTCOME=error
            if (( RESTORE_INCOMPLETE )); then OUTCOME=rollback_incomplete; fi
            REASON=restore_failed
        fi
    fi
    local file
    for file in "${TEMPS[@]}" "${LOCKS[@]}"; do rm -f -- "$file"; done
    summary=$(IFS=$'\n'; printf '%s' "${MESSAGES[*]}")
    printf '%s\0' "$BEFORE_CHECK" "$AFTER_CHECK" "$summary" "${CHANGES[@]}" |
        state report "$CODE" "$TITLE" "$OPERATION" "$OUTCOME" "$REASON" "$BACKUP_ID" "$CHANGED" "$ROLLBACK" >&"$REPORT_FD" || rc=3
    exit "$rc"
}

fix_main() {
    if [[ $# == 1 && $1 == --describe ]]; then
        state describe "$CODE" "$TITLE" "${0##*/}" "$FIX_METADATA"
        return
    fi

    local requested= consent=0 shadow_consent=0 policy_json='{}' backup_root=${BACKUP_ROOT:-/var/backups/kisa}
    exec {REPORT_FD}>&1
    trap report EXIT
    while (( $# )); do
        case $1 in
            --describe)
                die '설명 옵션은 단독으로 실행하세요.' ;;
            --contract-version)
                (( $# == 1 )) && [[ -z $requested ]] || die '계약 버전 옵션은 단독으로 실행하세요.'
                trap - EXIT
                printf '2\n'
                return ;;
            --dry-run|--apply|--rollback)
                [[ -z $requested ]] || die '실행 모드는 하나만 지정하세요.'
                requested=${1#--}; shift ;;
            --backup-id)
                [[ $# -ge 2 && -z $BACKUP_ID ]] || die '백업 ID를 하나 지정하세요.'
                BACKUP_ID=$2; shift 2 ;;
            --backup-root)
                [[ $# -ge 2 ]] || die '백업 경로를 지정하세요.'
                backup_root=$2; shift 2 ;;
            --policy-json)
                [[ $# -ge 2 ]] || die '정책 JSON 객체를 지정하세요.'
                policy_json=$2; shift 2 ;;
            --accept-access-impact) consent=1; shift ;;
            --accept-shadow-group-impact) shadow_consent=1; shift ;;
            *)
                declare -F fix_option >/dev/null || die "알 수 없는 옵션: $1"
                OPTION_USED=1
                fix_option "$@"
                shift "$OPTION_USED" ;;
        esac
    done
    OPERATION=${requested:-dry-run}
    if [[ ${FIX_GUIDE_ONLY:-0} == 1 ]]; then
        REASON=manual_action_required
        die '수동 조치 항목입니다. --describe로 조치 및 복구 명령을 확인하세요.'
    fi
    (( EUID == 0 )) || die 'sudo로 실행하세요.'
    [[ $(uname -s) == Linux ]] || die 'Linux 전용 스크립트입니다.'
    FIX_POLICY=$(state policy "$CODE" "$policy_json") || die '정책 JSON을 확인하세요.'
    [[ $backup_root == /* && $backup_root != / ]] || die '절대 백업 경로를 지정하세요.'
    if [[ $OPERATION == rollback ]]; then
        [[ $BACKUP_ID =~ ^[0-9]{8}T[0-9]{6}Z\.[a-zA-Z0-9]{8}$ ]] || die '유효한 --backup-id가 필요합니다.'
    else
        [[ -z $BACKUP_ID ]] || die '--backup-id는 롤백에만 사용합니다.'
    fi
    if [[ $OPERATION == apply ]]; then
        case $CODE in
            U-01|U-03|U-06|U-20|U-27|U-34|U-36|U-38|U-43|U-44|U-52) (( consent )) || die '--accept-access-impact 동의가 필요합니다.' ;;
            U-18)
                if [[ -z $FIX_POLICY ]]; then
                    FIX_POLICY=inspect
                    if awk -F= '$1=="ID" || $1=="ID_LIKE" { gsub(/"/," ",$2); n=split(tolower($2),tags,/[[:space:]]+/); for(i=1;i<=n;i++) if(tags[i] ~ /^(rhel|fedora|rocky|centos|almalinux|amzn|ol)$/) found=1 } END {exit !found}' /etc/os-release; then
                        FIX_POLICY=enforce-0400
                    fi
                fi
                if [[ $FIX_POLICY == enforce-0400 ]]; then
                    (( shadow_consent )) || die '--accept-shadow-group-impact 동의가 필요합니다.'
                else
                    OPERATION=dry-run
                    DRY=1
                    log '이 배포판의 shadow 정책은 점검만 수행합니다.'
                fi ;;
        esac
    fi

    if [[ $OPERATION != dry-run ]]; then
        DRY=0
        exec {mutation_lock}>/run/lock/cce-fix.lock
        flock -n "$mutation_lock" || die '다른 조치가 진행 중입니다.'
    fi
    if [[ $OPERATION == rollback ]]; then
        BACKUP="$backup_root/$CODE/$BACKUP_ID"
        [[ -f $BACKUP/manifest.json ]] || die '해당 항목의 백업이 없습니다.'
        EXIT_STATUS=3 OUTCOME=error REASON=restore_failed ROLLBACK=failed
        run_check && BEFORE_CHECK=$CHECK_OUT
        if ! restore explicit; then
            if (( RESTORE_INCOMPLETE )); then OUTCOME=rollback_incomplete; fi
            die '지정한 백업을 복구하지 못했습니다.'
        fi
        CHANGED=true ROLLBACK=restored
        run_check || die '복구 후 점검 결과를 읽지 못했습니다.'
        AFTER_CHECK=$CHECK_OUT OUTCOME=rolled_back REASON=rollback_completed
        return 0
    fi
    # Keep existing per-control planning and options.
    fix_plan >&2
    EXIT_STATUS=3 OUTCOME=error REASON=check_error
    run_check || die '점검 JSON과 종료 코드를 확인하세요.'
    BEFORE_CHECK=$CHECK_OUT
    if [[ $OPERATION == dry-run ]]; then
        OUTCOME=planned REASON=dry_run
        return 0
    fi
    if (( ! ${#CHANGES[@]} )); then
        OUTCOME=no_change REASON=no_change_needed
        if [[ $CODE == U-21 && $CHECK_RC == 2 ]] &&
            printf '%s' "$CHECK_OUT" | state not-applicable; then
            return 0
        fi
        if (( CHECK_RC )); then OUTCOME=incomplete REASON=manual_action_required; return 1; fi
        return 0
    fi

    OUTCOME=error REASON=apply_failed
    (umask 077; mkdir -p -- "$backup_root/$CODE") || die '백업 디렉터리를 만들지 못했습니다.'
    [[ $(realpath -e -- "$backup_root/$CODE") == "$backup_root/$CODE" ]] || die '백업 경로에 링크가 있습니다.'
    [[ $(stat -c '%u:%a' -- "$backup_root") == 0:700 && $(stat -c '%u:%a' -- "$backup_root/$CODE") == 0:700 ]] ||
        die '백업 경로는 root 소유의 0700 디렉터리여야 합니다.'
    BACKUP=$(mktemp -d "$backup_root/$CODE/$(date -u +%Y%m%dT%H%M%SZ).XXXXXXXX")
    BACKUP_ID=${BACKUP##*/}
    state init "$BACKUP" "$CODE"
    backup_side_effects
    # From here even a legacy script's partial apply has a transaction to undo.
    APPLIED=1
    fix_apply >&2
    APPLIED=1
    CHANGED=true
    REASON=check_error
    run_check || die '적용 후 점검 결과를 읽지 못했습니다.'
    AFTER_CHECK=$CHECK_OUT
    if (( CHECK_RC || NOT_RELOADED )); then
        OUTCOME=incomplete REASON=recheck_not_met
        return 1
    fi
    REASON=backup_seal_failed
    if declare -F fix_capture_after >/dev/null; then fix_capture_after; fi
    state seal "$BACKUP" "$CODE"
    OUTCOME=applied REASON=fix_applied
    return 0
}
