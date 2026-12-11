#!/usr/bin/env bash
CODE=U-22
TITLE='/etc/services 파일 소유자 및 권한 설정'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
