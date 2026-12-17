#!/usr/bin/env bash
cce_title='crontab 설정파일 권한 설정 미흡'
cce_criterion='예약 작업 파일 소유자·권한 기준'
cce_fix_title='예약 작업 파일 권한 제한'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-37; }
cce_run_check "$@"
