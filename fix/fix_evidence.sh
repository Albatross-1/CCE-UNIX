# Plan from the same check output used to verify this transaction.
FIX_FILES=()
FIX_UIDS=()
FIX_MASKS=()
FIX_TRANSFORMS=()
FIX_VALUES=()
declare -A FIX_PATH_INDEX=()

plan_path() {
    local path=$1 owner=$2 mask=$3 transform=${4-} value=${5-} index
    [[ $path == /* && $path != / && $(realpath -e -- "$path") == "$path" ]] ||
        die "경로 또는 링크를 수동 확인하세요: $path"
    if [[ ${FIX_PATH_INDEX["$path"]+present} ]]; then
        index=${FIX_PATH_INDEX[$path]}
        [[ ${FIX_UIDS[index]} == "$owner" && ${FIX_MASKS[index]} == "$mask" && -z $transform ]] ||
            die "동일 경로의 조치 기준이 서로 다릅니다: $path"
        return
    fi
    FIX_PATH_INDEX["$path"]=${#FIX_FILES[@]}
    FIX_FILES+=("$path")
    FIX_UIDS+=("$owner")
    FIX_MASKS+=("$mask")
    FIX_TRANSFORMS+=("$transform")
    FIX_VALUES+=("$value")
    CHANGES+=("$path: ${transform:-UID $owner, 허용 권한 $mask}")
}

plan_umask() {
    local source=$1 mask=$2 file=${1%:*} number=${1##*:}
    [[ $number =~ ^[1-9][0-9]*$ && $mask =~ ^[0-7]{1,4}$ ]] || die 'UMASK 숫자 설정을 확인하세요.'
    local uid gid mode
    read -r uid gid mode < <(stat -c '%u %g %a' -- "$file") || die "설정 파일 조회 실패: $file"
    if [[ ! ${FIX_PATH_INDEX["$file"]+present} ]]; then
        plan_path "$file" "$uid" "$mode" umask
    fi
    local index=${FIX_PATH_INDEX[$file]}
    FIX_VALUES[index]+="$number:$mask "
}

fix_plan() {
    local key path observed expected facts owner mask uid gid mode
    run_check || die '원래 점검 결과를 확인할 수 없습니다.'
    (( CHECK_RC == 0 )) && return 0
    (( CHECK_RC == 1 )) || die '판정에 필요한 근거가 부족합니다. 수동 확인이 필요합니다.'
    facts=$(printf '%s' "$CHECK_OUT" | state failed-facts) || die '점검 근거를 해석하지 못했습니다.'
    while IFS=$'\t' read -r key path observed expected; do
        [[ $expected != '점검 근거 확인' ]] || die "수동 확인이 필요합니다: $path"
        owner=0
        case "$CODE:$key" in
            U-14:account.root.home|U-14:path.directory)
                [[ $path == /* && -d $path ]] || die 'root PATH의 없는 경로와 상대 경로를 직접 확인하세요.'
                path=$(realpath -e -- "$path") || die 'root 경로를 확인하세요.'
                case $path in
                    /tmp|/var/tmp|/dev|/proc|/sys|/run|/) die "공유 디렉터리를 직접 확인하세요: $path" ;;
                esac
                mask=0755 ;;
            U-17:file.startup.permissions)
                case $path in
                    "${ETC%/}"/systemd/system/*|"${ETC%/}"/init.d/*|"${ETC%/}"/rc.d/*|"${ETC%/}"/rc[0-6S].d/*|/usr/lib/systemd/system/*|/usr/lib/systemd/user/*) ;;
                    *) die "표준 시작 스크립트 범위 밖 경로입니다: $path" ;;
                esac
                mask=7775 ;;
            U-24:file.environment.permissions)
                [[ $observed =~ \(UID\ ([0-9]+)\) ]] || die "계정 UID를 확인할 수 없습니다: $path"
                owner=${BASH_REMATCH[1]}
                mask=7755 ;;
            U-30:umask.setting) plan_umask "$path" "$observed"; continue ;;
            U-31:home.metadata)
                [[ $observed =~ ^계정=([^[:space:]]+)\ uid= ]] || die '홈 계정 이름을 확인하세요.'
                local record records home
                record=$(cce_nss_records passwd "${BASH_REMATCH[1]}") || die '홈 계정을 확인하세요.'
                IFS=: read -r _ _ owner _ _ home _ <<< "$record"
                [[ $owner =~ ^[0-9]+$ && $path == "$home" ]] || die "계정 홈을 확인하세요: $path"
                case $home in /root|/home/*|/var/home/*|/srv/*) ;; *) die "공용 또는 비표준 홈은 수동 확인하세요: $home" ;; esac
                records=$(cce_nss_records passwd) || die '공유 홈 여부를 확인하지 못했습니다.'
                [[ $(awk -F: -v home="$home" '$6==home {count++} END {print count+0}' <<< "$records") == 1 ]] ||
                    die "공유 홈입니다: $home"
                mask=7755 ;;
            U-67:log.file) mask=0644 ;;
            U-67:log.permissions) continue ;;
            U-27:trust.metadata|U-27:trust.entries)
                if [[ ! ${FIX_PATH_INDEX["$path"]+present} ]]; then
                    plan_path "$path" 0 0600 trust
                fi
                continue ;;
            *) die "자동 조치 범위 밖입니다: $key ($path)" ;;
        esac
        read -r uid gid mode < <(stat -c '%u %g %a' -- "$path") || die "메타데이터 조회 실패: $path"
        if [[ $CODE == U-24 && $uid == 0 ]]; then owner=0; fi
        [[ $uid =~ ^[0-9]+$ && $owner =~ ^[0-9]+$ && $mode =~ ^[0-7]{1,4}$ ]] || die '파일 메타데이터 형식을 확인하세요.'
        plan_path "$path" "$owner" "$mask"
    done <<< "$facts"
}

apply_paths() {
    local index file mode transform kind
    for index in "${!FIX_FILES[@]}"; do
        transform=${FIX_TRANSFORMS[index]}
        kind=metadata
        if [[ -n $transform ]]; then kind=file; fi
        backup_file "${FIX_FILES[index]}" "evidence-$index" "$kind"
    done
    for index in "${!FIX_FILES[@]}"; do
        file=${FIX_FILES[index]} transform=${FIX_TRANSFORMS[index]}
        if [[ -z $transform ]]; then
            state metadata "$BACKUP" "$CODE" "$file" "${FIX_UIDS[index]}" "${FIX_MASKS[index]}"
            continue
        fi
        make_temp "${file}.cce.XXXXXX"
        local temporary=$REPLY
        cp -a -- "$file" "$temporary"
        state rewrite "$BACKUP" "$CODE" "$file" "$transform" "${FIX_VALUES[index]}" > "$temporary"
        if [[ $transform == trust ]]; then
            mode=$(stat -c '%a' -- "$temporary")
            chown 0 -- "$temporary"
            chmod "$(printf '%04o' "$((8#$mode & 0600))")" -- "$temporary"
        fi
        state verify-before "$BACKUP" "$CODE" "$file"
        replace_file "$temporary" "$file"
    done
}

fix_apply() { apply_paths; }
