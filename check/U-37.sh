#!/usr/bin/env bash
cce_title='crontab 설정파일 권한 설정 미흡'
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux modes || exit 2

cce_check() { cce_metadata_check U-37; }
cce_run_check "$@"
