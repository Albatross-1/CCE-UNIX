#!/usr/bin/env bash
# KISA U-45 메일 서비스 버전 점검
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='메일 서비스 버전 점검'
cce_criterion='메일 서비스 보안 버전 기준'

cce_check() {
    cce_network boot && cce_service 'postfix|sendmail|exim4|exim' 'tcp' '25' || return

    if ! cce_service_present; then
        cce_record mail.version 'systemctl, ss' '메일 서비스 미사용 또는 최신 보안 패치' '메일 서비스 비활성' pass
        return
    fi

    local ver= updates= rc=0
    if command -v postconf >/dev/null 2>&1; then
        ver=$(cce_cmd postconf -h mail_version || true)
    fi

    if command -v dnf >/dev/null 2>&1; then
        updates=$(cce_cmd dnf -q check-update postfix sendmail) || rc=$?
        if (( rc == 100 )) && [[ -n $updates ]]; then
            cce_record mail.version 'dnf check-update' '최신 보안 패치 적용' "업데이트 필요: ${updates//$'\n'/; }" fail
            return
        fi
    elif command -v apt >/dev/null 2>&1; then
        updates=$(cce_cmd apt list --upgradable | grep -E '^(postfix|sendmail|exim4)/' || true)
        if [[ -n $updates ]]; then
            cce_record mail.version 'apt list --upgradable' '최신 보안 패치 적용' "업데이트 필요: ${updates//$'\n'/; }" fail
            return
        fi
    fi

    cce_manual mail.version 'systemctl, postconf' "메일 서비스 구동 중(${ver:-버전 확인 필요}); 벤더 최신 패치 여부 수동 확인 필요"
}

cce_run_check "$@"
