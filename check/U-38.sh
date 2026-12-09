#!/usr/bin/env bash
# /check/U-38.sh
# U-38 DoS 공격에 취약한 서비스 비활성화
#
# echo, discard, daytime, chargen 서비스가 활성화됐는지 확인해요.
# [양호] 불필요한 서비스가 비활성화된 상태
# [인수] --allow-services 이름,이름  업무에 필요한 NTP·DNS·SNMP 데몬 목록(mgmt 기준값, 예: chronyd,systemd-resolved).
#        주면 목록에 없는 NTP·DNS·SNMP 서비스가 활성일 때 취약으로 판정한다. (KISA 2026 가이드 U-38 대상 서비스)
# [기준] 2026 KISA 상세가이드 83~85쪽
# [실행] sudo bash check/U-38.sh
# [종료 코드] 0=양호  1=취약  2=수동 확인 또는 실행 오류

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2

cce_title='DoS 공격에 취약한 서비스 비활성화'
readonly cce_usage='[--allow-services 이름,이름]'

# 유닛 이름(확장자·인스턴스 제외) 또는 ss의 프로세스 이름(최대 15자)이 승인 목록에 있는지 확인한다.
allowed_service() {
    local name=$1 item
    for item in ${allowed_services//,/ }; do
        [[ $name == "$item" || $name == "${item:0:15}" ]] && return 0
    done
    return 1
}
ETC=${ETC_DIR:-/etc}

cce_check() {
    local names='echo|discard|daytime|chargen' result=pass allowed_services= strict=false unit line others=
    case $#:${1-} in
        0:) ;;
        2:--allow-services)
            [[ $2 =~ ^[A-Za-z0-9@._-]+(,[A-Za-z0-9@._-]+)*$ ]] ||
                { cce_manual check arguments '사용법: --allow-services 이름,이름' invalid_arguments; return; }
            allowed_services=$2 strict=true ;;
        *) cce_manual check arguments '사용법: --allow-services 이름,이름' invalid_arguments; return ;;
    esac
    cce_network boot &&
        cce_service '((in\.)?(echo|discard|daytime|chargen)(d)?)([-_.](tcp|udp|stream|dgram))?' 'tcp|udp' '7|9|13|19' || return
    if cce_service_present; then
        result=fail
    fi
    cce_record dos.legacy 'systemctl, ss' 'echo, discard, daytime, chargen 비활성' \
        "활성 유닛 ${#service_active[@]}개, 자동 시작 유닛 ${#service_enabled[@]}개, 리스너 ${#service_sockets[@]}개" "$result"
    cce_legacy_services "$ETC" "$names|7|9|13|19" dos fail

    # 시간 동기화·이름 조회·모니터링은 필요한 서버도 있어 활성 상태만으로 취약 판정하지 않아요.
    cce_service 'ntp|ntpd|ntpsec|chronyd|named|bind9|dnsmasq|unbound|systemd-resolved|snmpd|snmptrapd' 'tcp|udp' '53|123|161|162' || return
    if cce_service_present && [[ $strict == true ]]; then
        for unit in "${service_active[@]}" "${service_enabled[@]}"; do
            unit=${unit%.*}
            allowed_service "${unit%%@*}" || others+=" ${unit}"
        done
        for line in "${service_sockets[@]}"; do
            # 리스너는 담당 프로세스가 모두 승인 목록에 있어야 한다.
            local processes=$line process
            while [[ $processes =~ \"([^\"]+)\",pid= ]]; do
                process=${BASH_REMATCH[1]}
                allowed_service "$process" || others+=" ${process}"
                processes=${processes/\"$process\",pid=/}
            done
        done
        others=$(tr ' ' '\n' <<< "$others" | sed '/^$/d' | sort -u | paste -s -d ',' -)
        if [[ -n $others ]]; then
            cce_record dos.additional 'systemctl, ss' "NTP·DNS·SNMP 는 승인 서비스($allowed_services)만 사용" "승인되지 않은 서비스: $others" fail
        else
            cce_record dos.additional 'systemctl, ss' "NTP·DNS·SNMP 는 승인 서비스($allowed_services)만 사용" '발견된 서비스가 모두 승인 목록에 있음' pass
        fi
    elif cce_service_present; then
        cce_manual dos.additional 'systemctl, ss' 'NTP, DNS 또는 SNMP 관련 서비스가 발견됐습니다. 업무 필요성과 접근 제한을 확인하세요.'
    fi
}

cce_run_check "$@"
