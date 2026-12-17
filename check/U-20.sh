#!/usr/bin/env bash
cce_title='U-20 /etc/(x)inetd.conf 파일 소유자 및 권한 설정'
cce_criterion='서비스 설정 파일 소유자·권한 기준'
cce_fix_title='서비스 설정 파일 접근 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-20; }
cce_run_check "$@"
