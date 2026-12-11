#!/usr/bin/env bash
cce_title='U-21 /etc/(r)syslog.conf 파일 소유자 및 권한 설정'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-21; }
cce_run_check "$@"
