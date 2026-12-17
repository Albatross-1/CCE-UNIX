#!/usr/bin/env bash
cce_title='U-21 /etc/(r)syslog.conf 파일 소유자 및 권한 설정'
cce_criterion='시스템 로그 설정 파일 소유자·권한 기준'
cce_fix_title='시스템 로그 설정 파일 권한 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-21; }
cce_run_check "$@"
