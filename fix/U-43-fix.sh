#!/usr/bin/env bash
CODE=U-43
TITLE='NIS 서비스 비활성화'
FIX_METADATA='{
  "mode": "auto",
  "description": "점검에서 확인한 NIS·NIS+ 유닛을 중지하고 자동 시작을 끕니다. NSS의 nis 참조만 남으면 해당 소스를 제거합니다.",
  "impact": "NIS를 쓰는 호스트의 계정 조회나 인증이 중단될 수 있습니다. nisplus 및 호환 항목은 수동으로 검토합니다.",
  "consent_flag": "--accept-access-impact",
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
source "$FIX_DIR/fix_service.sh" || exit 3

fix_main "$@"
