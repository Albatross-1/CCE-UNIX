#!/usr/bin/env bash
cce_title='U-29 /etc/hosts.lpd 파일 소유자 및 권한 설정'
cce_criterion='/etc/hosts.lpd 소유자·권한 기준'
cce_fix_title='/etc/hosts.lpd 권한 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-29; }
cce_run_check "$@"
