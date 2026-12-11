# File checks and fixes share the path and mode rules from check/lib/modes.sh.
source "$CHECK_DIR/lib/modes.sh" || exit 3
TARGET=$ETC
GOAL='파일 소유자와 권한 기준 적용'
FILES=()
OWNERS=()
MODES=()

fix_plan() {
    local file uid gid mode metadata owner new_mode i mask
    cce_metadata_rule "$CODE" || die '점검 경로를 확인할 수 없습니다.'
    for i in "${!META_FILES[@]}"; do
        file=${META_FILES[i]}; mask=${META_MASKS[i]:-${META_MASK:-}}
        if [[ ! -e $file && ! -L $file ]]; then
            (( ! META_REQUIRED )) || die "필수 파일이 없습니다: $file"
            continue
        fi
        if [[ $CODE == U-37 && $file == "$ETC/cron.d" ]]; then
            [[ -d $file && ! -L $file ]] || die "일반 디렉터리가 아닙니다: $file"
        else
            [[ -f $file && ! -L $file ]] || die "일반 파일이 아닙니다: $file"
        fi
        metadata=$(cce_file_stat "$file") || die "파일 메타데이터를 읽을 수 없습니다: $file"
        read -r uid gid mode <<< "$metadata"
        [[ $uid =~ ^[0-9]+$ && $mode =~ ^[0-7]{1,4}$ ]] || die "파일 메타데이터가 올바르지 않습니다: $file"
        owner=$uid
        cce_metadata_owner "$uid" || owner=0
        printf -v new_mode '%04o' "$((8#$mode & 8#$mask))"
        if [[ $owner != "$uid" ]] || (( 8#$new_mode != 8#$mode )); then
            FILES+=("$file"); OWNERS+=("$owner"); MODES+=("$new_mode")
            CHANGES+=("$file: UID $uid -> $owner, 권한 $mode -> $new_mode")
        fi
    done
}

fix_apply() {
    local i
    for i in "${!FILES[@]}"; do
        backup_file "${FILES[i]}" "metadata-$i" metadata
    done
    for i in "${!FILES[@]}"; do
        state metadata "$BACKUP" "$CODE" "${FILES[i]}" "${OWNERS[i]}" "${MODES[i]}"
    done
}
