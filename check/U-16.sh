#!/usr/bin/env bash
cce_title='U-16 /etc/passwd 파일 소유자 및 권한 설정'
cce_criterion='/etc/passwd 소유자·권한 기준'
cce_fix_title='/etc/passwd 권한 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-16; }
cce_run_check "$@"
