#!/usr/bin/env bash
cce_code=linux.auditd.service
cce_title='감사 서비스 활성화'
cce_criterion='감사 서비스 활성화 기준'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux auditd || exit 2

cce_check() {
    cce_root || return
    if ! cce_auditd_unit; then
        cce_manual auditd.unit systemctl '감사 서비스 상태를 읽지 못했습니다.'
        return
    fi
    local result=fail
    if [[ $AUDIT_LOAD == loaded && $AUDIT_ENABLED == enabled && $AUDIT_ACTIVE == active ]]; then
        if ! cce_auditd_kernel; then
            cce_manual auditd.kernel auditctl '커널 감사 상태를 읽지 못했습니다.'
            return
        fi
        if (( AUDIT_KERNEL > 0 && AUDIT_PID > 0 )); then result=pass; fi
        cce_record auditd.kernel auditctl '감사 사용 및 감사 프로세스 가동' "enabled=$AUDIT_KERNEL pid=$AUDIT_PID" "$result"
    fi
    cce_record auditd.unit systemctl 'loaded/enabled/active' "$AUDIT_LOAD/${AUDIT_ENABLED:-없음}/$AUDIT_ACTIVE" "$result"
}
cce_run_check "$@"
