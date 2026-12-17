#!/usr/bin/env bash
cce_title='U-19 /etc/hosts 파일 소유자 및 권한 설정'
cce_criterion='/etc/hosts 소유자·권한 기준'
cce_fix_title='/etc/hosts 권한 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-19; }
cce_run_check "$@"
