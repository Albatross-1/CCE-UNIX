#!/usr/bin/env bash
# /fix/U-07-fix.sh
# U-07 조치: 불필요한 계정 삭제 (홈 폴더는 남겨 둠)
#
# [질문 모드] 옵션 없이 실행하면 확인할 계정을 하나씩 보여 주고 물어봄.
#             y = 유지,  n = 삭제,  q = 그만하기
#             사용 중인 계정은 삭제하지 않고 건너뛰기.
#             선택은 저장하지 않아서 실행할 때마다 다시 물어봄. (설정 파일을 만들지 않음)
#             유지 선택은 이번 재점검에만 반영됨.
# [지정 모드] --user 계정 (여러 번 가능). 터미널이 없으면 U-07.conf 의 "remove 계정"만 처리
# [실행] sudo bash fix/U-07-fix.sh --dry-run
#        sudo bash fix/U-07-fix.sh

CODE=U-07
TITLE='불필요한 계정 제거'
GOAL='선택한 불필요 계정 삭제'
FIX_METADATA='{
  "mode": "manual",
  "description": "선택한 불필요 계정을 삭제합니다.",
  "impact": "해당 계정의 로그인이 중단됩니다. 홈 디렉터리는 유지됩니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "user", "format": "account-name", "description": "삭제할 계정", "example": "operator", "required": true}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/passwd
CONF=${U07_CONF:-"$CHECK_DIR/U-07.conf"}
INPUT=${U07_INPUT:-/dev/tty}          # 대답을 입력받는 곳 (키보드)
UNIT_DIRS=${UNIT_DIRS:-"/etc/systemd/system /run/systemd/system /usr/lib/systemd/system"}
CRON_DIR=${CRON_DIR:-/var/spool/cron}
USERS=()
KEEP=()

fix_option() {
    [[ $1 == --user && $# -ge 2 ]] || die '사용법: [--dry-run] [--user 계정]...'
    USERS+=("$2"); OPTION_USED=2
}

in_list() { grep -Fxq -- "$1" <<< "$2"; }
field() { U="$1" awk -F: -v n="$2" '$1 == ENVIRON["U"] { print $n; exit }' "$ETC/passwd"; }   # 계정의 n번째 칸

# ---------- 이 계정이 쓰이고 있는지 조사 ----------
# LOCKED = 지우면 안 되는 이유,  HINT = 쓰고 있을지도 모르는 흔적
add_lock() { LOCKED="${LOCKED:+$LOCKED, }$1"; }
add_hint() { HINT="${HINT:+$HINT, }$1"; }
inspect() {
    local user=$1 uid=$2 me dir file unit home package
    LOCKED= HINT=
    # 지금 내가 쓰는 계정, 로그인 중, 프로그램 실행 중
    for me in "${SUDO_USER:-}" "$(logname 2>/dev/null || true)"; do
        [[ $user != "$me" ]] || LOCKED='현재 작업 계정'
    done
    if grep -Fxq -- "$user" <<< "$(who 2>/dev/null | awk '{ print $1 }')"; then add_lock '로그인 중'; fi
    if [[ $ETC == /etc ]] && pgrep -u "$uid" >/dev/null 2>&1; then add_lock '프로세스 실행 중'; fi
    # 이 계정으로 돌아가는 서비스
    for dir in $UNIT_DIRS; do
        [[ -d $dir ]] || continue
        while IFS= read -r file; do
            unit=${file##*/}
            case "$file" in *.d/*.conf) unit=${file%/*}; unit=${unit##*/}; unit=${unit%.d} ;; esac
            if systemctl is-active --quiet "$unit" 2>/dev/null || systemctl is-enabled --quiet "$unit" 2>/dev/null; then
                add_lock "사용 중인 서비스 $unit"
            else
                add_hint "꺼진 서비스 $unit"
            fi
        done < <(U="$user" find "$dir" -type f \( -name '*.service' -o -path '*.service.d/*.conf' \) \
                    -exec awk '{ sub(/\r$/, "") } $0 == "User=" ENVIRON["U"] { print FILENAME }' {} + 2>/dev/null | sort -u)
    done
    # 예약 작업, 설치한 프로그램, 시스템 계정
    [[ ! -s $CRON_DIR/$user ]] || add_hint 'cron 작업 있음'
    if cat "$ETC/crontab" "$ETC"/cron.d/* 2>/dev/null |
       U="$user" awk '$1 !~ /^#/ && ($6 == ENVIRON["U"] || ($1 ~ /^@/ && $2 == ENVIRON["U"])) { f=1 } END { exit !f }'; then
        add_hint '시스템 cron 에서 사용'
    fi
    home=$(field "$user" 6)
    if [[ $home != / && -d $home ]] && command -v rpm >/dev/null 2>&1; then
        package=$(rpm -qf --qf '%{NAME}\n' "$home" 2>/dev/null | head -n 1) || package=
        case "$package" in ''|filesystem|setup|basesystem|*' '*) ;; *) add_hint "설치 패키지 $package" ;; esac
    fi
    if (( uid < $(cce_login_defs_number "$ETC/login.defs" UID_MIN 1000) )); then
        case "$user" in lp|uucp|nuucp|games|gopher) ;; *) add_hint '시스템(서비스) 계정' ;; esac
    fi
}

# 화면에 보여 줄 쉬운 이유 하나
reason_text() {
    local text pattern='사용 중인 서비스 ([^,@]+)(@[^,]*)?\.service'
    if [[ $LOCKED == *'현재 작업 계정'* ]]; then text='지금 작업에 쓰는 계정'
    elif [[ $LOCKED == *'로그인 중'* ]]; then text='지금 로그인해 있음'
    elif [[ $LOCKED =~ $pattern ]]; then text="${BASH_REMATCH[1]} 서비스가 사용 중"
    elif [[ -n $LOCKED ]]; then text='이 계정으로 프로그램이 실행 중'
    elif [[ $HINT == *cron* ]]; then text='예약 작업(cron)이 있음'
    elif [[ $HINT =~ 설치\ 패키지\ ([^,]+) ]]; then text="${BASH_REMATCH[1]} 프로그램이 설치되어 있음"
    elif [[ $HINT == *'꺼진 서비스'* ]]; then text='꺼져 있는 서비스에 등록됨'
    elif [[ -n $HINT ]]; then text='시스템(서비스) 계정'
    elif [[ $1 == '삭제 지정' ]]; then text='설정 파일에서 삭제로 지정함'
    else text='사용 흔적을 찾지 못함'; fi
    printf '%s' "$text"
}

# ---------- 질문 모드 ----------
# 점검 스크립트가 걸러 낸 계정 목록을 "계정<탭>이유"로 만들기
# allow 줄을 뺀 임시 설정으로 점검해서 매번 다시 물어봄.
candidates() {
    local temp key value result why name
    temp=$(mktemp) || return 1
    [[ ! -f $CONF ]] || awk '{ l=$0; sub(/\r$/, "", l); sub(/#.*/, "", l); split(l, f, " ") } f[1] != "allow"' "$CONF" > "$temp"
    U07_CONF="$temp" run_check
    rm -f "$temp"
    while IFS=$'\t' read -r key value result; do
        case "$key" in
            account.remove_listed) why='삭제 지정' ;;
            account.default_login) why='로그인 가능한 기본 계정' ;;
            account.unused) why='접속 기록 없음' ;;
            *) continue ;;
        esac
        value=${value##*: }
        for name in ${value//,/ }; do printf '%s\t%s\n' "$name" "$why"; done
    done < <(check_items)
}

ask() {   # 질문하고 대답을 ANSWER 에 담기. q 면 모두 취소
    printf '%s' "$1" >&2
    IFS= read -r ANSWER <&3 || die '입력이 끝나 취소함'
    case "$ANSWER" in q|Q) die '사용자가 취소함' ;; esac
}

# 사용 중인 계정을 지우려 할 때: 서비스 끄는 방법 알려 주기
show_stop_help() {
    local rest=$LOCKED units= pattern='사용 중인 서비스 ([^, ]+)(.*)'
    say '  → 사용 중이라 지금은 삭제할 수 없어 건너뜁니다.'
    while [[ $rest =~ $pattern ]]; do
        [[ ${BASH_REMATCH[1]} == *@.service ]] || units="$units ${BASH_REMATCH[1]}"
        rest=${BASH_REMATCH[2]}
    done
    [[ -z $units ]] || say "     삭제하려면 서비스를 끈 뒤 다시 실행 (서비스가 멈추니 백업 먼저):
     sudo systemctl disable --now$units"
}

# 계정 하나에 대해 y/n 묻기
ask_one() {   # 계정 이유
    local user=$1 uid
    uid=$(field "$user" 3)
    inspect "$user" "$uid"
    say "  상태: $(reason_text "$2")"
    while true; do
        ask '  유지할까요? [y/n]: '
        case "$ANSWER" in
            y|Y|yes) KEEP+=("$user"); say '  → 유지'; return ;;
            n|N|no)
                if [[ -n $LOCKED ]]; then show_stop_help; log "[건너뜀] 사용 중이라 삭제하지 않음: $user"; return; fi
                # 흔적이 있거나 시스템 계정이면 한 번 더 확인
                if (( ! DRY )) && { [[ -n $HINT ]] || (( uid < $(cce_login_defs_number "$ETC/login.defs" UID_MIN 1000) )); }; then
                    ask '  쓰이고 있을 수 있어요. 정말 삭제할까요? [y/N]: '
                    case "$ANSWER" in y|Y|yes) ;; *) continue ;; esac
                fi
                USERS+=("$user"); say '  → 삭제 예정'; return ;;
            *) say '  y 또는 n 을 입력하세요.' ;;       # Enter 만 눌러서는 삭제안됨
        esac
    done
}

select_accounts() {
    local list user why i
    local -a names=() whys=()
    list=$(candidates) || die '확인할 계정 목록을 만들지 못함'
    while IFS=$'\t' read -r user why; do
        [[ -n $user && -n $(field "$user" 3) ]] || continue
        if [[ $user == root || $(field "$user" 3) == 0 ]]; then log "[제외] $user: UID 0 계정은 U-05 에서 처리"; continue; fi
        names+=("$user"); whys+=("$why")
    done <<< "$list"
    (( ${#names[@]} )) || return 0
    say ''
    say "확인할 계정 ${#names[@]}개를 하나씩 보여 드립니다. (y=유지, n=삭제, q=종료)"
    for ((i = 0; i < ${#names[@]}; i++)); do
        say ''
        say "[$((i + 1))/${#names[@]}] ${names[i]} 계정"
        ask_one "${names[i]}" "${whys[i]}"
    done
    say ''
    say '===== 확인 ====='
    say "  유지  : ${KEEP[*]:-없음}"
    say "  삭제  : ${USERS[*]:-없음}"
    (( ! DRY && ${#USERS[@]} )) || return 0
    ask '적용할까요? [y/N]: '
    case "$ANSWER" in y|Y|yes) ;; *) die '사용자가 취소함' ;; esac
}

# 유지 선택을 이번 재점검에만 반영 (임시 설정 파일은 끝날 때 삭제)
use_keep_for_recheck() {
    local user temp
    (( ${#KEEP[@]} )) || return 0
    make_temp; temp=$REPLY
    [[ ! -f $CONF ]] || K="${KEEP[*]}" awk 'BEGIN { n=split(ENVIRON["K"], a, " "); for (i=1;i<=n;i++) k[a[i]]=1 }
        { l=$0; sub(/\r$/, "", l); sub(/#.*/, "", l); split(l, f, " ") }
        !(f[1] == "remove" && (f[2] in k)) { print }' "$CONF" > "$temp"
    for user in "${KEEP[@]}"; do printf '\nallow %s\n' "$user"; done >> "$temp"
    export U07_CONF=$temp
    log "[유지 확인] ${KEEP[*]}: 이번 실행에만 반영, 저장하지 않음 (점검만 따로 실행하면 확인 필요로 표시될 수 있음)"
}

# ---------- 계획 ----------
fix_plan() {
    local user uid min allow list wheel left asked=0
    [[ -f $ETC/passwd ]] || die "$ETC/passwd 없음"
    allow=$(cce_config_word_values "$CONF" allow)
    min=$(cce_login_defs_number "$ETC/login.defs" UID_MIN 1000)

    # 옵션 없이 터미널에서 실행하면 질문 모드
    if (( ${#USERS[@]} == 0 )) && { : < "$INPUT"; } 2>/dev/null; then
        asked=1
        exec 3< "$INPUT"
        select_accounts
        use_keep_for_recheck
    elif (( ${#USERS[@]} == 0 )); then
        # 터미널이 없으면 설정 파일의 remove 계정
        while IFS= read -r user; do
            [[ -z $user || -z $(field "$user" 1) ]] || USERS+=("$user")
        done <<< "$(cce_config_word_values "$CONF" remove)"
    fi

    list=$(printf '%s\n' "${USERS[@]}" | awk 'NF && !seen[$0]++')
    USERS=()
    while IFS= read -r user; do
        [[ -n $user ]] || continue
        [[ $user =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]] || die "계정 이름 형식 오류: $user"
        [[ $(field "$user" 1) == "$user" ]] || die "없는 계정: $user"
        uid=$(field "$user" 3)
        [[ $user != root && $uid != 0 ]] || die "root 또는 UID 0 계정은 삭제하지 않음: $user (U-05 참고)"
        if (( ! asked )); then
            ! in_list "$user" "$allow" || die "$user 는 설정 파일의 허용 계정"
            if (( uid < min )); then
                case "$user" in lp|uucp|nuucp|games|gopher) ;; *) die "시스템 계정은 자동 삭제하지 않음: $user" ;; esac
            fi
        fi
        inspect "$user" "$uid"
        [[ -z $LOCKED ]] || die "$user 는 사용 중이라 삭제하지 않음: $LOCKED"
        USERS+=("$user")
        CHANGES+=("계정 삭제: $user (UID $uid, 홈 $(field "$user" 6) 보존)")
    done <<< "$list"
    (( ${#USERS[@]} )) || return 0
    command -v userdel >/dev/null 2>&1 || die 'userdel 명령 없음'
    # 관리자 그룹(Rocky 는 wheel, Ubuntu 는 sudo)에 사람이 한 명도 안 남으면 안됨.
    wheel=$(awk -F: '$1 == "wheel" || $1 == "sudo" { n=split($4, m, ","); for (i=1;i<=n;i++) if (m[i] != "" && m[i] != "root") print m[i] }' "$ETC/group" 2>/dev/null || true)
    if [[ -n $wheel ]]; then
        left=0
        while IFS= read -r user; do in_list "$user" "$(printf '%s\n' "${USERS[@]}")" || left=1; done <<< "$wheel"
        (( left )) || die '삭제하면 관리자(wheel/sudo) 계정이 남지 않음'
    fi
}

# ---------- 적용 ----------
fix_apply() {
    local user file
    for file in passwd shadow group gshadow subuid subgid; do
        [[ ! -f $ETC/$file ]] || backup_file "$ETC/$file"
    done
    APPLIED=1
    for user in "${USERS[@]}"; do
        userdel "$user" >&2 || die "userdel 실패: $user"       # -r 없음: 홈 폴더와 메일은 남김
        [[ -z $(field "$user" 1) ]] || die "삭제 확인 실패: $user"
        log "[확인] $user 가 갖고 있던 파일과 cron 작업은 직접 검토: find / -xdev -nouser"
    done
}

fix_main "$@"
