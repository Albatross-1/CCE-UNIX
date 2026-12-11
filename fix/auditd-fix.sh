#!/usr/bin/env bash
CODE=linux.auditd.service
CHECK_SCRIPT=auditd.sh
TITLE='감사 서비스 활성화'
TARGET=auditd.service
GOAL='부팅 시 감사 서비스를 시작하고 실행 상태 유지'
FIX_METADATA='{
  "mode": "auto",
  "description": "감사 서비스를 시작하고 부팅 시 자동 실행을 설정합니다.",
  "impact": "패키지가 설치될 수 있고 시스템 감사 로그가 생성됩니다.",
  "consent_flag": null,
  "inputs": [
    {"name": "policy-json", "format": "json-object", "description": "감사 패키지 설치 허용 여부", "example": {"install_package": false}, "required": false}
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$CHECK_DIR/lib/auditd.sh" || exit 3

auditd_backend() {
    if grep -Eq '^ID="?(ubuntu|debian)"?$' /etc/os-release; then
        AUDIT_BACKEND=apt
        AUDIT_PACKAGE=auditd
        AUDIT_PM=apt-get
    else
        AUDIT_BACKEND=rpm
        AUDIT_PACKAGE=audit
        AUDIT_PM=$(command -v dnf || command -v dnf5 || command -v yum || true)
    fi
}
auditd_version() {
    if [[ $AUDIT_PACKAGE == auditd ]]; then
        local package
        package=$(dpkg-query -W -f='${Status}\t${Version}' auditd 2>/dev/null) || return 0
        if [[ $package == 'install ok installed'$'\t'* ]]; then printf '%s\n' "${package#*$'\t'}"; fi
    else
        rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' audit 2>/dev/null | sed -n '/^[0-9]/{p;q;}'
    fi
    return 0
}
auditd_snapshot() {
    local version kernel= pid=0
    cce_auditd_unit || return 3
    version=$(auditd_version)
    if [[ -n $version ]]; then
        cce_auditd_kernel || return 3
        kernel=$AUDIT_KERNEL
        (( AUDIT_PID == 0 )) || pid=1
    fi
    printf '%s|%s|%s|%s|%s|%s\n' "$AUDIT_LOAD" "$AUDIT_ENABLED" "$AUDIT_ACTIVE" "$version" "$kernel" "$pid"
}
auditd_stop() {
    cce_auditd_unit || return 3
    [[ $AUDIT_ACTIVE == active ]] || return 0
    if command -v service >/dev/null; then service auditd stop >&2 || true; fi
    cce_auditd_unit || return 3
    if [[ $AUDIT_ACTIVE == active ]]; then auditctl --signal stop >&2 || return 3; fi
    local i
    for ((i=0; i<20; i++)); do
        cce_auditd_unit || return 3
        [[ $AUDIT_ACTIVE == active || $AUDIT_ACTIVE == deactivating ]] || return 0
        sleep .25
    done
    return 3
}
fix_plan() {
    auditd_backend
    local load enabled active version kernel pid
    BASELINE=$(auditd_snapshot) || die 'auditd 유닛과 커널 감사 상태를 확인하지 못했습니다.'
    IFS='|' read -r load enabled active version kernel pid <<< "$BASELINE"
    case $load/$enabled/$active in
        loaded/enabled/active)
            [[ $kernel == 1 || $kernel == 2 ]] && [[ $pid == 1 ]] ||
                die '활성 유닛과 커널 감사 상태가 일치하지 않습니다.'
            return 0 ;;
        loaded/enabled/inactive|loaded/disabled/active|loaded/disabled/inactive)
            [[ -n $version ]] || die '설치된 배포판 패키지를 확인하세요.'
            CHANGES+=('auditd 부팅 시 시작 설정 및 서비스 가동') ;;
        not-found//inactive)
            [[ -z $version && $FIX_POLICY == true && -n $AUDIT_PM ]] ||
                die 'auditd 설치가 허용됐는지와 패키지 관리자를 확인하세요.'
            CHANGES+=("설치: $AUDIT_PACKAGE" 'auditd 부팅 시 시작 설정 및 서비스 가동') ;;
        *) die '마스킹 또는 기타 비표준 감사 서비스 상태를 먼저 확인하세요.' ;;
    esac
}
auditd_state() {
    local action=$1
    cce_auditd_unit || return 3
    python3 -B "$FIX_DIR/fix_auditd_state.py" "$action" "$AUDIT_BACKEND" "$ETC/audit" "$BACKUP" \
        "$AUDIT_LOAD|$AUDIT_ENABLED|$AUDIT_ACTIVE" "$AUDIT_PM"
}

fix_apply() {
    local observed
    observed=$(auditd_snapshot) || die 'auditd 적용 전 상태 조회 실패'
    [[ $observed == "$BASELINE" ]] || die '미리보기 이후 감사 서비스 상태가 바뀌었습니다.'
    auditd_state before || die '적용 전 감사 상태를 백업하지 못했습니다.'
    printf '%s\n' "$BASELINE" > "$BACKUP/auditd-unit"
    if [[ $BASELINE == not-found* ]]; then
        auditd_state install || die '감사 패키지 설치 트랜잭션이 실패했습니다.'
        systemctl daemon-reload
    fi
    systemctl enable auditd.service
    systemctl start auditd.service
}
fix_capture_after() { auditd_state after; }
fix_validate_restore() {
    auditd_backend
    auditd_state validate || {
        log '적용 이후 감사 상태가 바뀌었거나 백업을 읽을 수 없습니다.'
        return 3
    }
}
auditd_restore_service() {
    local load enabled active version kernel pid
    IFS='|' read -r load enabled active version kernel pid < "$BACKUP/auditd-unit" || return 3
    cce_auditd_unit || return 3
    if [[ $AUDIT_LOAD == not-found && $load == not-found ]]; then return 0; fi
    if [[ $active == active ]]; then systemctl start auditd.service >&2 || return 3
    else auditd_stop || return 3; fi
    if [[ $enabled == enabled ]]; then systemctl enable auditd.service >&2
    else systemctl disable auditd.service >&2; fi
}
fix_restore() {
    [[ -f $BACKUP/auditd-unit ]] || return 0
    auditd_backend
    RESTORE_INCOMPLETE=1
    auditd_restore_service || { log '감사 서비스 상태 복구 실패'; return 3; }
    local failed=0
    auditd_state kernel || { log '커널 감사 상태 복구 실패'; failed=1; }
    auditd_state remove || { log '감사 패키지 트랜잭션 복구 실패'; failed=1; }
    auditd_state config || { log '감사 설정 파일 복구 실패'; failed=1; }
    systemctl daemon-reload >&2 || failed=1
    auditd_state verify || { log '복구 결과가 적용 전 감사 상태와 다릅니다.'; failed=1; }
    (( failed == 0 )) || return 3
    RESTORE_INCOMPLETE=0
}

fix_main "$@"
