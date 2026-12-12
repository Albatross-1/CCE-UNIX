#!/usr/bin/env bash
CODE=U-45
TITLE='메일 서비스 보안 패치'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "실행 중인 Postfix, Sendmail 또는 Exim의 배포판 보안 권고와 업데이트 후보를 확인하세요. 필요한 보안 패치를 적용한 뒤 메일 송수신을 확인하세요. 변경 전에 복구 가능한 시스템 스냅샷을 만들고 승인된 벤더 패키지만 갱신하세요. 되돌릴 때 정비 시간에 검증된 스냅샷을 복구하세요. 롤백 명령은 libvirt 예시입니다. 다른 플랫폼에서는 해당 관리 도구에서 같은 스냅샷을 복구하세요.",
  "impact": "패키지 갱신 중 서비스 재시작이나 재부팅이 필요할 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "package",
      "format": "패키지명",
      "description": "승인된 배포판 패키지",
      "example": "postfix",
      "required": true
    },
    {
      "name": "package-manager",
      "format": "명령",
      "description": "대상 배포판 패키지 관리자",
      "example": "apt-get",
      "required": true
    },
    {
      "name": "upgrade-action",
      "format": "인자",
      "description": "패키지 관리자의 갱신 동작",
      "example": "upgrade",
      "required": true
    },
    {
      "name": "domain",
      "format": "libvirt 도메인 이름",
      "description": "변경한 VM의 이름",
      "example": "mail-vm",
      "required": true
    },
    {
      "name": "snapshot",
      "format": "스냅샷 이름",
      "description": "패치 전 검증한 스냅샷 이름",
      "example": "before-patch",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "<package-manager>",
    "<upgrade-action>",
    "<package>"
  ],
  "rollback_command": [
    "sudo",
    "virsh",
    "snapshot-revert",
    "<domain>",
    "<snapshot>"
  ],
  "platform_commands": [
    {
      "platform": "Debian/Ubuntu",
      "command_template": [
        "sudo",
        "apt-get",
        "install",
        "--only-upgrade",
        "<package>"
      ],
      "rollback_command": [
        "sudo",
        "virsh",
        "snapshot-revert",
        "<domain>",
        "<snapshot>"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux",
      "command_template": [
        "sudo",
        "dnf",
        "upgrade",
        "<package>"
      ],
      "rollback_command": [
        "sudo",
        "virsh",
        "snapshot-revert",
        "<domain>",
        "<snapshot>"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
