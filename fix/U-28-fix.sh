#!/usr/bin/env bash
CODE=U-28
TITLE='접속 IP 및 포트 제한'
FIX_GUIDE_ONLY=1
FIX_METADATA='{
  "mode": "manual",
  "guide_only": true,
  "description": "승인된 출발지와 서비스 포트를 방화벽 정책에 등록하세요. 기본 인바운드 거부는 관리자 접속을 허용하고 별도 세션에서 확인한 뒤 적용하세요. nft 적용 전 같은 파일을 nft -c -f로 검사하세요. 인프라 방화벽을 사용하는 경우 동일 범위를 확인하세요.",
  "impact": "기존 원격 관리와 애플리케이션 접속이 차단될 수 있습니다.",
  "consent_flag": null,
  "inputs": [
    {
      "name": "path",
      "format": "절대 경로",
      "description": "점검 결과에서 확인한 대상 파일",
      "example": "/etc/nftables.conf",
      "required": true
    },
    {
      "name": "backup",
      "format": "절대 경로",
      "description": "변경 전에 보관한 복구용 방화벽 규칙 파일",
      "example": "/root/cce-backup/example.conf",
      "required": true
    },
    {
      "name": "source",
      "format": "CIDR",
      "description": "허용할 출발지",
      "example": "192.0.2.0/24",
      "required": true
    },
    {
      "name": "port",
      "format": "TCP 포트",
      "description": "허용할 서비스 포트",
      "example": "443",
      "required": true
    },
    {
      "name": "zone",
      "format": "firewalld 영역",
      "description": "대상 인터페이스의 활성 영역",
      "example": "public",
      "required": true
    }
  ],
  "command_template": [
    "sudo",
    "nft",
    "-f",
    "<path>"
  ],
  "rollback_command": [
    "sudo",
    "nft",
    "-f",
    "<backup>"
  ],
  "platform_commands": [
    {
      "platform": "Debian/Ubuntu (UFW)",
      "command_template": [
        "sudo",
        "ufw",
        "allow",
        "from",
        "<source>",
        "to",
        "any",
        "port",
        "<port>",
        "proto",
        "tcp"
      ],
      "rollback_command": [
        "sudo",
        "ufw",
        "delete",
        "allow",
        "from",
        "<source>",
        "to",
        "any",
        "port",
        "<port>",
        "proto",
        "tcp"
      ]
    },
    {
      "platform": "RHEL/Rocky/Amazon Linux (firewalld)",
      "command_template": [
        "sudo",
        "firewall-cmd",
        "--zone=<zone>",
        "--add-rich-rule=rule family=ipv4 source address=<source> port port=<port> protocol=tcp accept"
      ],
      "rollback_command": [
        "sudo",
        "firewall-cmd",
        "--zone=<zone>",
        "--remove-rich-rule=rule family=ipv4 source address=<source> port port=<port> protocol=tcp accept"
      ]
    }
  ]
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 3
fix_main "$@"
