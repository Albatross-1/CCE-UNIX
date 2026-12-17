#!/usr/bin/env bash
# KISA U-50 DNS Zone Transfer 설정
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net config || exit 2


readonly cce_title='DNS Zone Transfer 설정'
cce_criterion='DNS 영역 전송 제한 기준'

cce_named_config() {
    local cmdline config chroot
    command -v named-checkconf >/dev/null 2>&1 || {
        cce_manual dns.config named-checkconf 'BIND 설정을 해석할 named-checkconf 명령이 없습니다.'
        return 1
    }
    cmdline=$(cce_cmd pgrep -a -o -x named) || {
        cce_manual dns.process pgrep '실행 중인 named 프로세스를 확인하지 못했습니다.'
        return 1
    }
    chroot=$(awk '{ for (i=2; i<=NF; i++) if ($i == "-t" || $i ~ /^-t./) { print "yes"; exit } }' <<< "$cmdline")
    if [[ -n $chroot ]]; then
        cce_manual dns.chroot named 'chroot 환경의 BIND 설정은 자동 판정할 수 없습니다.'
        return 1
    fi
    config=$(awk '
        {
            for (i=2; i<=NF; i++) {
                if ($i == "-c" && i < NF) { print $(i+1); exit }
                if ($i ~ /^-c./) { sub(/^-c/, "", $i); print $i; exit }
            }
        }
    ' <<< "$cmdline")
    if [[ -z $config ]]; then
        config=$(cce_config_path '' /etc/named.conf /etc/bind/named.conf) || {
            cce_manual dns.config named.conf '실행 중인 BIND의 기본 설정 파일을 하나로 확인하지 못했습니다.'
            return 1
        }
    elif [[ $config != /* || ! -r $config ]]; then
        cce_manual dns.config "$config" 'named가 사용하는 설정 파일을 읽을 수 없습니다.'
        return 1
    fi
    named_config_dump=$(cce_cmd named-checkconf -p -x "$config") || {
        cce_manual dns.config "$config" 'BIND 설정 또는 include 파일을 해석하지 못했습니다.'
        return 1
    }
}

cce_check() {

    cce_network boot && cce_service 'named|bind9' 'tcp|udp' '0' || return
    if ! cce_service_present; then
        cce_record dns.zone_transfer 'systemctl, ss' 'BIND 미사용 또는 zone transfer 제한' 'BIND 서비스 비활성' pass
        return
    fi

    local named_config_dump flat blocks zone_count
    cce_named_config || return
    flat=$(tr '\n' ' ' <<< "$named_config_dump")
    blocks=$(grep -oiE 'allow-transfer[^{}]*\{[^}]*\}' <<< "$flat" || true)
    zone_count=$(grep -Eic '^[[:space:]]*zone[[:space:]]' <<< "$named_config_dump" || true)

    if (( zone_count == 0 )); then
        cce_record dns.zone_transfer named-checkconf '전송할 zone 없음' '유효 설정에 zone 선언 없음' pass
        return
    fi
    if [[ -z $blocks ]]; then
        cce_manual dns.zone_transfer named-checkconf \
            '유효 설정에 allow-transfer가 없습니다. BIND 버전별 기본값과 승인된 보조 서버 목록을 확인하세요.'
        return
    fi
    if grep -Eiq '(^|[^[:alnum:]_])(any|0\.0\.0\.0/0|::/0)([^[:alnum:]_]|$)' <<< "$blocks"; then
        cce_record dns.zone_transfer named-checkconf '전체 IPv4/IPv6 범위 전송 허용 금지' "$blocks" fail
    else
        cce_manual dns.zone_transfer named-checkconf \
            "전송 ACL은 제한적으로 보이지만 zone별 적용과 승인된 보조 서버 목록을 대조해야 합니다: $blocks"
    fi
}

cce_run_check "$@"
