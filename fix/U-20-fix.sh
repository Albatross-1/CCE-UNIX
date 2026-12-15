#!/usr/bin/env bash
CODE=U-20
TITLE='/etc/(x)inetd.conf 파일 소유자 및 권한 설정'
FIX_METADATA='{
  "mode": "auto",
  "description": "inetd와 xinetd 설정 파일의 소유자와 권한을 조정합니다.",
  "impact": "대상 설정 파일의 소유자와 모드가 바뀔 수 있습니다. /etc/systemd 설정을 0600으로 바꾸면 systemd-resolved·networkd·timesyncd 등 root가 아닌 데몬이 설정을 못 읽을 수 있음",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_metadata.sh" || exit 3
fix_main "$@"
