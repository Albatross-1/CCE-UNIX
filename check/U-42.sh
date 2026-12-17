#!/usr/bin/env bash
# KISA U-42 불필요한 RPC 서비스 비활성화
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='불필요한 RPC 서비스 비활성화'
cce_criterion='불필요한 RPC 서비스 비활성화 기준'

cce_check() {

    local rpc_names='rpcbind|rpc-statd|nfs-lock|rpc\.cmsd|rpc\.ttdbserverd|sadmind|rusersd|walld|sprayd|rstatd|rpc\.nisd|rexd|rpc\.pcnfsd|rpc\.statd|rpc\.ypupdated|rpc\.rquotad|kcms_server|cachefsd'
    cce_network boot && cce_service "$rpc_names" 'tcp|udp' '111' || return

    local result=pass
    cce_legacy_services /etc "$rpc_names" rpc.service fail
    cce_service_present && result=fail
    cce_record rpc.service 'systemctl, ss, inetd/xinetd' '불필요한 RPC 서비스 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동시작 ${#service_enabled[@]}개, 리스너 ${#service_sockets[@]}개" "$result"
}

cce_run_check "$@"
