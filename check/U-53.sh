#!/usr/bin/env bash
# KISA U-53: 사용 중인 FTP 서비스의 접속 배너를 읽기 전용으로 점검합니다.
set -euo pipefail

# BEGIN CCE LIBS: result

# result
cce_facts=()

cce_normalize_result() {
    case "${1,,}" in
        pass|met) printf '%s\n' pass ;;
        *) printf '%s\n' fail ;;
    esac
}

cce_fact() {
    (( $# == 5 )) || return 2
    local result=fail
    case "${5,,}" in pass|met) result=pass ;; esac
    cce_facts+=("$1" "$2" "$3" "$4" "$result")
}

cce_json_quote() {
    local value=$1 number byte escape
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    for ((number=1; number<32; number++)); do
        printf -v byte '\\x%02x' "$number"
        printf -v byte '%b' "$byte"
        if [[ $value == *"$byte"* ]]; then
            printf -v escape '\\u%04x' "$number"
            value=${value//"$byte"/$escape}
        fi
    done
    REPLY=\"$value\"
}

cce_finish() {
    local filename=${0##*/} status reason summary key source expected observed result
    local REPLY index separator=
    status=$(cce_normalize_result "$1")
    cce_json_quote "${filename%.sh}"; filename=$REPLY
    cce_json_quote "$2"; reason=$REPLY
    cce_json_quote "$3"; summary=$REPLY
    printf '{"schema_version":1,"code":%s,"status":"%s","reason_code":%s,"evidence":%s,"evidence_items":[' \
        "$filename" "$status" "$reason" "$summary"
    for ((index=0; index<${#cce_facts[@]}; index+=5)); do
        cce_json_quote "${cce_facts[index]}"; key=$REPLY
        cce_json_quote "${cce_facts[index+1]}"; source=$REPLY
        cce_json_quote "${cce_facts[index+2]}"; expected=$REPLY
        cce_json_quote "${cce_facts[index+3]}"; observed=$REPLY
        result=${cce_facts[index+4]}
        printf '%s{"key":%s,"source":%s,"expected":%s,"observed":%s,"result":"%s"}' \
            "$separator" "$key" "$source" "$expected" "$observed" "$result"
        separator=,
    done
    printf ']}\n'
}

# END CCE LIBS

readonly DISCLOSURE_PATTERN='(vsftpd|proftpd|pure-?ftpd|[0-9]+\.[0-9]+(\.[0-9]+)?)'

unverified() {
    cce_finish fail "$1" "$2"
    exit 1
}

unit_disabled_or_missing() {
    grep -Fxq 'ActiveState=inactive' <<<"$1" &&
        grep -Eqx 'LoadState=not-found|UnitFileState=(disabled|masked|masked-runtime)' <<<"$1"
}

(( EUID == 0 )) || unverified permission_required 'FTP 리스너의 프로세스를 확인하려면 root 권한이 필요합니다.'

vsftpd_unit=$(systemctl show vsftpd.service -p LoadState -p ActiveState -p UnitFileState) ||
    unverified service_state_unavailable 'vsftpd 서비스 상태 조회에 실패했습니다.'
proftpd_unit=$(systemctl show proftpd.service -p LoadState -p ActiveState -p UnitFileState) ||
    unverified service_state_unavailable 'ProFTPD 서비스 상태 조회에 실패했습니다.'
listeners=$(ss -H -ltnp | awk '$4 ~ /:(21|990)$/ || /"(vsftpd|proftpd|pure-ftpd)(-[[:alnum:]_-]+)?"/') ||
    unverified listeners_unavailable 'FTP 리스너 조회에 실패했습니다.'

if [[ -z "$listeners" ]] && unit_disabled_or_missing "$vsftpd_unit" && unit_disabled_or_missing "$proftpd_unit"; then
    cce_fact ftp.vsftpd_unit systemd:vsftpd.service '미등록 또는 비활성화' "$vsftpd_unit" pass
    cce_fact ftp.proftpd_unit systemd:proftpd.service '미등록 또는 비활성화' "$proftpd_unit" pass
    cce_fact ftp.listener_count ss '0' '0' pass
    cce_finish pass ftp_not_in_use 'FTP 서비스가 미사용 상태이며 확인 범위의 FTP 리스너가 없습니다.'
    exit 0
fi

[[ -n "$listeners" && "$listeners" != *$'\n'* ]] ||
    unverified listener_scope_unconfirmed '단일 FTP 리스너를 확인하지 못했습니다.'

case "$listeners" in
    *'"vsftpd"'*)
        unit_name=vsftpd.service
        active_unit=$vsftpd_unit
        other_unit=$proftpd_unit
        ;;
    *'"proftpd"'*)
        unit_name=proftpd.service
        active_unit=$proftpd_unit
        other_unit=$vsftpd_unit
        ;;
    *)
        unverified unsupported_ftp_listener 'vsftpd 또는 ProFTPD 리스너를 확인하지 못했습니다.'
        ;;
esac
grep -Fxq 'ActiveState=active' <<<"$active_unit" && grep -Fxq 'ActiveState=inactive' <<<"$other_unit" ||
    unverified service_state_unconfirmed '리스너와 FTP 서비스의 가동 상태를 함께 확인하지 못했습니다.'

read -r _ _ _ local_address _ <<<"$listeners"
case "$local_address" in
    127.0.0.1:21|0.0.0.0:21) loopback=127.0.0.1 ;;
    '[::1]:21'|'[::]:21'|'*:21') loopback=::1 ;;
    *) unverified unsupported_binding '로컬에서 접근 가능한 TCP 21번의 FTP 리스너가 필요합니다.' ;;
esac

cce_fact ftp.active_unit "systemd:$unit_name" '리스너를 가진 활성 FTP 서비스' "$active_unit" pass
cce_fact ftp.listener ss '로컬에서 접근 가능한 TCP 21번' "$local_address" pass

# 확인한 로컬 리스너의 로그인 전 첫 응답 한 줄을 읽습니다.
greeting=$(timeout 3 bash -c '
    IFS= read -r -n 513 line <"/dev/tcp/$1/21" && printf "%s" "$line"
' _ "$loopback") || unverified banner_unavailable '로컬 FTP 배너 조회에 실패했습니다.'
(( ${#greeting} < 513 )) || unverified banner_too_long 'FTP 배너 길이가 점검 범위를 넘었습니다.'
greeting=${greeting%$'\r'}
[[ "$greeting" == '220 '* ]] ||
    unverified banner_type_unconfirmed '한 줄짜리 FTP 220 응답을 확인하지 못했습니다.'

expected='제품명이나 버전 형태의 문자열이 없음'
banner_source="FTP ($loopback) TCP/21"
if [[ "${greeting,,}" =~ $DISCLOSURE_PATTERN ]]; then
    cce_fact ftp.banner "$banner_source" "$expected" "$greeting" fail
    cce_finish fail ftp_banner_disclosure '접속 배너에서 FTP 제품명 또는 버전 형태의 문자열이 확인됐습니다.'
else
    cce_fact ftp.banner "$banner_source" "$expected" "$greeting" pass
    cce_finish pass ftp_banner_no_disclosure '접속 배너에서 FTP 제품명이나 버전 형태의 문자열이 확인되지 않았습니다.'
fi
