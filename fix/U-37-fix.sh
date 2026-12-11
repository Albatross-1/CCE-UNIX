#!/usr/bin/env bash
CODE=U-37
TITLE='crontab 설정파일 권한 설정 미흡'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
