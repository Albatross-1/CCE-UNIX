# 호출자가 전달한 파일 소유자 UID와 권한을 기대 UID 및 허용 마스크와 대조한다.
# 기대 UID를 생략하면 root의 UID 0을 사용한다.
cce_mode_ok() {
    # 실제 UID, 권한, 마스크와 선택적인 기대 UID를 받는다.
    (( $# == 3 || $# == 4 )) || return 1
    # 소유자가 일치하고 권한과 마스크가 모두 유효한 8진수인지 확인한다.
    [[ $1 =~ ^[0-9]+$ && $1 == "${4-0}" && $2 =~ ^[0-7]{1,4}$ && $3 =~ ^[0-7]{1,4}$ ]] || return 1
    # 허용 마스크에 없는 권한 비트가 하나라도 켜져 있으면 실패한다.
    (( (8#$2 & ~8#$3) == 0 ))
}

# GNU stat으로 지정 경로의 숫자 UID, GID, 8진수 권한을 한 줄로 출력한다.
# 기본값은 심볼릭 링크 자체이며 follow를 지정하면 링크의 대상을 조회한다.
cce_file_stat() {
    # 경로 하나와 선택적인 링크 조회 방식을 받는다.
    (( $# == 1 || $# == 2 )) && [[ -n $1 ]] || return 2
    # 링크를 따라갈지에 따라 stat에 전달할 옵션을 구성한다.
    local -a options=()
    # 지정된 두 가지 조회 방식만 허용한다.
    case ${2-nofollow} in
        # GNU stat의 기본 동작은 최종 링크 자체를 조회한다.
        nofollow) ;;
        # 최종 링크가 가리키는 대상의 속성을 조회한다.
        follow) options+=(-L) ;;
        # 해석할 수 없는 링크 모드를 사용 오류로 반환한다.
        *) return 2 ;;
    esac
    # 파일 이름은 출력하지 않고 속성 필드만 공백으로 구분한다.
    cce_cmd stat "${options[@]}" -c '%u %g %a' -- "$1" || return 1
}

# Use the same paths and permission masks for the file checks and fixes.
cce_metadata_rule() {
    local etc=${ETC_DIR:-/etc} directory scan
    META_FILES=() META_MASKS=() META_REQUIRED=0 META_OWNER=root
    case $1 in
        U-16) META_FILES=("$etc/passwd"); META_MASK=0644; META_REQUIRED=1 ;;
        U-18) META_FILES=("$etc/shadow"); META_MASK=0400; META_REQUIRED=1 ;;
        U-37) cce_scheduler_targets; return ;;
        U-19) META_FILES=("$etc/hosts"); META_MASK=0644; META_REQUIRED=1 ;;
        U-20) META_FILES=("$etc/inetd.conf" "$etc/xinetd.conf"); META_MASK=0600 ;;
        U-21) META_FILES=("$etc/syslog.conf" "$etc/rsyslog.conf"); META_MASK=0640; META_OWNER=system ;;
        U-22) META_FILES=("$etc/services"); META_MASK=0644; META_REQUIRED=1; META_OWNER=system ;;
        U-29) META_FILES=("$etc/hosts.lpd"); META_MASK=0600 ;;
        *) return 2 ;;
    esac
    local -a directories=()
    case $1 in
        U-20) directories=("$etc/xinetd.d" "$etc/systemd") ;;
        U-21) directories=("$etc/rsyslog.d") ;;
    esac
    for directory in "${directories[@]}"; do
        [[ -e $directory || -L $directory ]] || continue
        [[ -d $directory && ! -L $directory ]] || return 1
        scan=$(mktemp) || return 1
        if ! cce_cmd find -P "$directory" -type f -print0 > "$scan"; then
            rm -f -- "$scan"
            return 1
        fi
        local file
        while IFS= read -r -d '' file; do META_FILES+=("$file"); done < "$scan"
        rm -f -- "$scan"
    done
}

cce_metadata_owner() {
    [[ $1 == 0 ]] && return 0
    [[ $META_OWNER == system ]] || return 1
    local record
    record=$(cce_cmd getent passwd "$1") || return 1
    [[ ${record%%:*} == bin || ${record%%:*} == sys ]]
}

cce_metadata_check() {
    local code=$1 owner_ok file uid gid mode metadata count=0 result unit rc i mask
    cce_root || return
    cce_metadata_rule "$code" || {
        cce_manual metadata.paths "${ETC_DIR:-/etc}" '점검 경로를 확인할 수 없습니다.'
        return
    }
    for i in "${!META_FILES[@]}"; do
        file=${META_FILES[i]}; mask=${META_MASKS[i]:-${META_MASK:-}}
        if [[ ! -e $file && ! -L $file ]]; then
            if (( META_REQUIRED )); then
                cce_record metadata.file "$file" '필수 파일 있음' '없음' fail
            fi
        elif { [[ -L $file || ! -f $file ]] && [[ $code != U-37 || -L $file || $file != "${ETC_DIR:-/etc}/cron.d" || ! -d $file ]]; } ||
            ! metadata=$(cce_file_stat "$file"); then
            cce_manual metadata.file "$file" '일반 파일의 메타데이터를 확인할 수 없습니다.'
        else
            count=$((count + 1))
            read -r uid gid mode <<< "$metadata"
            result=fail
            owner_ok=false
            if cce_metadata_owner "$uid"; then owner_ok=true; fi
            if [[ $owner_ok == true ]] && cce_mode_ok "$uid" "$mode" "$mask" "$uid"; then
                result=pass
            else
                cce_metadata_snippet "$code" "$file" "$uid" "$mode" "$mask" "$owner_ok"
            fi
            cce_record metadata.file "$file" "소유자 기준 및 허용 권한 $mask" "UID=$uid, GID=$gid, 권한=$mode" "$result"
        fi
    done
    (( count == 0 && ! META_REQUIRED )) || return 0
    case $code in
        U-20) cce_manual metadata.summary "${ETC_DIR:-/etc}" '적용 대상 설정 파일이 없습니다.' not_applicable ;;
        U-21)
            if cce_cmd systemctl is-active --quiet systemd-journald.service; then
                for unit in syslog rsyslog syslog-ng sysklogd; do
                    rc=0
                    cce_cmd systemctl is-active --quiet "$unit.service" || rc=$?
                    if [[ $rc != 3 && $rc != 4 ]]; then
                        cce_manual metadata.summary "${ETC_DIR:-/etc}" 'syslog 설정 경로를 확인하세요.'
                        return
                    fi
                done
                cce_manual metadata.summary "${ETC_DIR:-/etc}" 'journald만 가동 중입니다.' not_applicable
            else
                cce_manual metadata.summary "${ETC_DIR:-/etc}" 'syslog 설정 경로를 확인하세요.'
            fi ;;
        U-37) cce_record scheduler.files "${ETC_DIR:-/etc}" '예약 작업 경로의 권한 제한' '대상 파일 없음' pass ;;
        U-29) cce_record metadata.file "${ETC_DIR:-/etc}/hosts.lpd" '파일 없음 또는 권한 0600 이하' '없음' pass ;;
    esac
}

# Enumerate the managed scheduler paths, without following directory links.
cce_scheduler_targets() {
    local etc=${ETC_DIR:-/etc} bin=${BIN_DIR:-/usr/bin} file mode group
    META_FILES=() META_MASKS=() META_REQUIRED=0 META_OWNER=root
    for file in "$bin"/{crontab,at} "$etc"/{crontab,cron.allow,cron.deny,at.allow,at.deny,cron.d}; do
        [[ -e $file || -L $file ]] || continue
        mode=0640
        if [[ $file == "$bin/"* || $file == "$etc/cron.d" ]]; then mode=0750; fi
        if [[ $file == "$bin/crontab" ]] && grep -Eq '^ID="?(ubuntu|debian)"?$' /etc/os-release; then
            group=$(getent group crontab | cut -d: -f3) || group=
            if [[ -n $group && $(stat -c %g -- "$file") == "$group" ]]; then mode=2750; fi
        fi
        META_FILES+=("$file"); META_MASKS+=("$mode")
    done
    [[ ! -L $etc/cron.d ]] || return 1
    for file in "$etc"/cron.d/{*,.[!.]*,..?*}; do
        [[ -e $file || -L $file ]] || continue
        META_FILES+=("$file"); META_MASKS+=(0640)
    done
}

# 표시용 문자열만 저장한다. 명령을 중간에서 자르지 않는다.
cce_snippet_line() {
    local LC_ALL=C.UTF-8 line=$1 quoted
    if (( ${#cce_lines[@]} >= 20 )); then
        cce_lines[19]='"# 주의! 나머지 조치는 전체 근거를 확인하세요."'
        return
    fi
    if (( ${#line} > 200 )) || [[ $line == *[[:cntrl:]]* ]]; then
        line='# 주의! 경로를 안전하게 표시할 수 없어 직접 확인이 필요합니다.'
    fi
    cce_json_quote "$line" quoted
    cce_lines+=("$quoted")
}

cce_metadata_snippet() {
    local code=$1 file=$2 uid=$3 mode=$4 mask=$5 owner_ok=$6 new_mode
    if (( ! ${#cce_lines[@]} )); then
        cce_snippet_line '# 실행: 모든 서버 | 재시작: 불필요'
    fi
    if [[ $code == U-20 ]]; then
        if (( ${#cce_lines[@]} == 1 )); then
            cce_snippet_line '# 주의! 설정 파일의 읽기 권한을 제한하면 서비스 접근에 영향을 줄 수 있어 --accept-access-impact 동의가 필요합니다.'
        fi
        return 0
    fi
    if [[ ! $file =~ ^/[a-zA-Z0-9_./+-]+$ || $file == */../* || $file =~ md5[[:xdigit:]]{32} ||
          ! $uid =~ ^[0-9]+$ || ! $mode =~ ^[0-7]{1,4}$ ]]; then
        cce_snippet_line '# 주의! 대상 경로와 소유자 및 권한을 직접 확인하세요.'
        return
    fi
    if [[ $owner_ok == false ]]; then
        cce_snippet_line "chown root -- $file   # 현재: UID=$uid"
    fi
    if (( 8#$mode & ~8#$mask )); then
        printf -v new_mode '%04o' "$((8#$mode & 8#$mask))"
        cce_snippet_line "chmod $new_mode -- $file   # 현재: $mode"
    fi
}
