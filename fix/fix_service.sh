# Disable only recognized service units and simple legacy service entries.
source "$FIX_DIR/fix_evidence.sh" || exit 3
cce_load_libraries net || exit 3
UNIT_ROWS=()
RELOAD_UNITS=()

unit_state() {
    local unit=$1 values key value enabled= active=
    values=$(cce_cmd systemctl show --property=UnitFileState --property=ActiveState "$unit") || return 1
    while IFS='=' read -r key value; do
        case $key in
            UnitFileState) enabled=$value ;;
            ActiveState) active=$value ;;
        esac
    done <<< "$values"
    [[ $enabled =~ ^(enabled|enabled-runtime|disabled|static)$ && $active =~ ^(active|inactive)$ ]] || return 1
    printf '%s\t%s\t%s\n' "$unit" "$enabled" "$active"
}

service_snapshot() {
    local row unit
    while IFS=$'\t' read -r unit _; do
        row=$(unit_state "$unit") || return 3
        printf '%s\n' "$row"
    done < "$BACKUP/service-before"
}

reload_super_servers() {
    local unit
    while IFS= read -r unit; do
        [[ -n $unit ]] || continue
        systemctl reload "$unit" >&2 || return 3
    done < "$BACKUP/service-reload"
}

fix_plan() {
    local facts key path observed expected unit row transform uid gid mode
    local -A seen=()
    run_check || die '원래 점검 결과를 확인할 수 없습니다.'
    (( CHECK_RC == 0 )) && return 0
    if [[ $CODE == U-43 && $CHECK_RC == 2 ]] &&
        printf '%s' "$CHECK_OUT" | state nis-only; then
        plan_path "$ETC/nsswitch.conf" 0 0644 nis
        return 0
    fi
    (( CHECK_RC == 1 )) || die '판정에 필요한 근거가 부족합니다. 수동 확인이 필요합니다.'
    facts=$(printf '%s' "$CHECK_OUT" | state failed-facts) || die '서비스 점검 근거를 읽지 못했습니다.'
    cce_service_rule "$CODE" || die '서비스 조치 범위를 확인할 수 없습니다.'
    cce_network boot && cce_service "$CCE_UNIT_NAMES" "$CCE_PROTO" "$CCE_PORTS" ||
        die '등록된 서비스와 리스너를 확인하지 못했습니다.'
    for unit in "${service_active[@]}" "${service_enabled[@]}"; do
        [[ $unit =~ ^[A-Za-z0-9_.@-]+\.(service|socket)$ && $unit != -* ]] ||
            die '서비스 유닛 이름을 확인하세요.'
        [[ ! ${seen[$unit]+yes} ]] || continue
        seen[$unit]=1
        row=$(unit_state "$unit") || die "복구할 수 없는 서비스 상태입니다: $unit"
        UNIT_ROWS+=("$row")
        CHANGES+=("$unit: 가동과 자동 시작 비활성화")
    done

    while IFS=$'\t' read -r key path observed expected; do
        [[ $expected != '점검 근거 확인' ]] || die "수동 확인이 필요합니다: $path"
        case "$key" in
            *.inetd) transform=inetd ;;
            *.xinetd) transform=xinetd ;;
            finger.service|rservices.service|dos.legacy|nis.service|nis.binding|tftp_talk.service|telnet.service)
                continue ;;
            *) die "업무 정책 또는 별도 서비스 확인이 필요합니다: $key" ;;
        esac
        read -r uid gid mode < <(stat -c '%u %g %a' -- "$path") || die "설정 파일을 확인하세요: $path"
        local names=$CCE_LEGACY_NAMES
        [[ $CODE != U-34 || $transform != xinetd ]] || names=finger
        plan_path "$path" "$uid" "$mode" "$transform" "$names"
    done <<< "$facts"

    if (( ${#FIX_FILES[@]} )); then
        for unit in inetd.service xinetd.service openbsd-inetd.service inetutils-inetd.service; do
            if cce_cmd systemctl is-active --quiet "$unit"; then
                [[ $(cce_cmd systemctl show -p CanReload --value "$unit") == yes ]] ||
                    die "설정 재적용을 지원하지 않는 서비스입니다: $unit"
                RELOAD_UNITS+=("$unit")
            fi
        done
    fi
    (( ${#CHANGES[@]} )) || die '알려진 유닛이나 표준 설정으로 리스너를 끌 수 없습니다.'
}

fix_apply() {
    local row unit enabled active suffix
    local before="$BACKUP/service-before"
    : > "$before"
    : > "$BACKUP/service-reload"
    for row in "${UNIT_ROWS[@]}"; do
        IFS=$'\t' read -r unit _ <<< "$row"
        [[ $(unit_state "$unit") == "$row" ]] || die "계획 이후 유닛이 바뀌었습니다: $unit"
        printf '%s\n' "$row" >> "$before"
    done
    if (( ${#RELOAD_UNITS[@]} )); then printf '%s\n' "${RELOAD_UNITS[@]}" > "$BACKUP/service-reload"; fi
    for suffix in socket service; do
        while IFS=$'\t' read -r unit enabled active; do
            [[ $unit == *."$suffix" ]] || continue
            if [[ $active == active ]]; then systemctl stop "$unit"; fi
            case $enabled in
                enabled) systemctl disable "$unit" ;;
                enabled-runtime) systemctl disable --runtime "$unit" ;;
            esac
        done < "$before"
    done
    apply_paths
    reload_super_servers
}

fix_capture_after() {
    service_snapshot > "$BACKUP/service-after"
}

fix_validate_restore() {
    [[ -f $BACKUP/service-after ]] && service_snapshot | fix_same "$BACKUP/service-after" -
}

fix_restore() {
    [[ -f $BACKUP/service-before ]] || return 0
    RESTORE_INCOMPLETE=1
    local unit enabled active current suffix
    for suffix in service socket; do
        while IFS=$'\t' read -r unit enabled active; do
            [[ $unit == *."$suffix" ]] || continue
            current=$(unit_state "$unit") || return 3
            if [[ $current != "$unit"$'\t'"$enabled"$'\t'* ]]; then
                case $enabled in
                    enabled) systemctl enable "$unit" >&2 || return 3 ;;
                    enabled-runtime) systemctl enable --runtime "$unit" >&2 || return 3 ;;
                    *) return 3 ;;
                esac
            fi
            if [[ $active == active && $current != *$'\t'active ]]; then
                systemctl start "$unit" >&2 || return 3
            fi
        done < "$BACKUP/service-before"
    done
    reload_super_servers || return 3
    service_snapshot | fix_same "$BACKUP/service-before" - || return 3
    RESTORE_INCOMPLETE=0
}
