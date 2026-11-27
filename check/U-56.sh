#!/usr/bin/env bash
# KISA U-56 FTP 서비스 접근 제어 설정
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux config net ip ftp || exit 2

readonly cce_title='FTP 서비스 접근 제어 설정'

proftpd_ip_limit() {
    local line order= deny_all=false address
    local -a words allowed=()
    for line in "${ftp_login_rules[@]}"; do
        read -ra words <<< "${line,,}"
        case "${words[0]}" in
            order) order=${words[*]:1}; order=${order//[[:space:]]/} ;;
            allow)
                [[ ${words[1]-} == from ]] || return 1
                line=${words[*]:2}
                read -ra words <<< "${line//,/ }"
                allowed+=("${words[@]}")
                ;;
            denyall) deny_all=true ;;
            deny) [[ ${words[*]:1} != 'from all' ]] || deny_all=true ;;
            denyuser|denygroup|denyclass) ;;
            *) return 1 ;;
        esac
    done
    (( ${#allowed[@]} )) && [[ $order == deny,allow || ( $order == allow,deny && $deny_all == true ) ]] || return 1
    for address in "${allowed[@]}"; do
        cce_restricted_source "$address" || return 1
    done
}

vsftpd_ip_limit() {
    ftp_yes tcp_wrappers && grep -Eq '/libwrap\.so([.[:space:]]|$)' "/proc/$ftp_pid/maps" 2>/dev/null || return 1
    local path raw line daemons sources name match address deny=false
    local -a names clients
    for path in /etc/hosts.allow /etc/hosts.deny; do
        [[ -e $path || -L $path ]] || continue
        cce_check_file "$path" || return 1
        while IFS= read -r raw || [[ -n $raw ]]; do
            line=${raw%%#*}
            [[ $line == *[![:space:]]* ]] || continue
            [[ $line == *:* ]] || return 1
            daemons=${line%%:*}
            sources=${line#*:}
            read -ra names <<< "${daemons//,/ }"
            match=false
            for name in "${names[@]}"; do
                case ${name,,} in
                    vsftpd|all) match=true ;;
                    */*|*@*|except) return 1 ;;
                esac
            done
            [[ $match == true ]] || continue
            [[ $sources != *:* ]] || return 1
            read -ra clients <<< "${sources//,/ }"
            for address in "${clients[@]}"; do
                [[ ${address,,} != except ]] || return 1
                if [[ $path == /etc/hosts.allow ]]; then
                    cce_restricted_source "$address" || return 1
                elif [[ ${address,,} == all ]]; then
                    deny=true
                fi
            done
        done < "$path"
    done
    [[ $deny == true ]]
}

check_ftp_source() {
    if { [[ $ftp_name == proftpd ]] && proftpd_ip_limit; } || { [[ $ftp_name == vsftpd ]] && vsftpd_ip_limit; }; then
        cce_record ftp.source "$ftp_config" '특정 IP 또는 호스트만 허용' '출발지 허용 목록 적용' pass
    else
        cce_manual ftp.source "$ftp_config" '데몬의 출발지 제한을 확인하지 못했습니다. 방화벽 등 적용 정책을 확인하세요.'
    fi
}

ftp_listens_only_on_loopback() {
    (( ${#service_sockets[@]} > 0 && ${#ftp_legacy[@]} == 0 )) || return 1
    local line
    for line in "${service_sockets[@]}"; do
        cce_socket "$line" && cce_loopback "$socket_address" || return 1
    done
}

cce_check() {
    ftp_in_use || return
    if ftp_listens_only_on_loopback; then
        cce_record ftp.source ss '특정 출발지에서만 접속' '루프백 주소에만 바인딩' pass
        return
    fi
    ftp_each login check_ftp_source
}

cce_run_check "$@"
