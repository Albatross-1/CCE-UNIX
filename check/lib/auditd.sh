# Read the unit once and distinguish a missing unit from an unreachable systemd.
cce_auditd_unit() {
    local result rc=0 key value
    AUDIT_LOAD= AUDIT_ENABLED= AUDIT_ACTIVE=
    result=$(cce_cmd systemctl show auditd.service -p LoadState -p UnitFileState -p ActiveState) || rc=$?
    while IFS='=' read -r key value; do
        case $key in
            LoadState) AUDIT_LOAD=$value ;;
            UnitFileState) AUDIT_ENABLED=$value ;;
            ActiveState) AUDIT_ACTIVE=$value ;;
        esac
    done <<< "$result"
    [[ -n $AUDIT_LOAD && -n $AUDIT_ACTIVE ]] || return 1
    (( rc == 0 )) || [[ $AUDIT_LOAD == not-found && $AUDIT_ACTIVE == inactive ]]
}

cce_auditd_kernel() {
    local result key value
    AUDIT_KERNEL= AUDIT_PID=
    result=$(cce_cmd auditctl -s) || return 1
    while read -r key value; do
        case $key in
            enabled) AUDIT_KERNEL=$value ;;
            pid) AUDIT_PID=$value ;;
        esac
    done <<< "$result"
    [[ $AUDIT_KERNEL =~ ^[012]$ && $AUDIT_PID =~ ^[0-9]+$ ]]
}
