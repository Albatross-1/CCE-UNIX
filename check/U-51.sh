#!/usr/bin/env bash
# KISA U-51 DNS 서비스의 취약한 동적 업데이트 설정 금지
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net config || exit 2


readonly cce_title='DNS 서비스의 취약한 동적 업데이트 설정 금지'
cce_criterion='DNS 동적 업데이트 제한 기준'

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
        cce_record dns.dynamic_update 'systemctl, ss' 'BIND 미사용 또는 동적 업데이트 제한' 'BIND 서비스 비활성' pass
        return
    fi

    local named_config_dump flat updates policy_found
    cce_named_config || return
    flat=$(tr '\n' ' ' <<< "$named_config_dump")
    updates=$(grep -oiE 'allow-update(-forwarding)?[^{}]*\{[^}]*\}' <<< "$flat" || true)
    if grep -Eiq '^[[:space:]]*update-policy([[:space:]]|$)' <<< "$named_config_dump"; then
        policy_found=true
    else
        policy_found=false
    fi

    if grep -Eiq '(^|[^[:alnum:]_])(any|0\.0\.0\.0/0|::/0)([^[:alnum:]_]|$)' <<< "$updates"; then
        cce_record dns.dynamic_update named-checkconf '전체 IPv4/IPv6 범위 동적 업데이트 허용 금지' "$updates" fail
    elif [[ $policy_found == true || -n $updates ]]; then
        cce_manual dns.dynamic_update named-checkconf \
            "동적 업데이트 정책이 설정되어 있습니다. 승인된 키·주체와 zone별 범위를 확인하세요: $updates"
    else
        cce_record dns.dynamic_update named-checkconf \
            'allow-update 및 update-policy 미설정(기본 거부)' \
            'include를 포함한 유효 설정에서 업데이트 허용 항목 없음' pass
    fi
}

cce_run_check "$@"
