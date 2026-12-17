#!/usr/bin/env bash
# KISA U-40 NFS 접근 통제
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net modes config || exit 2


readonly cce_title='NFS 접근 통제'
cce_criterion='NFS 공유 접근 제한 기준'

cce_check() {

    cce_network boot && cce_service 'nfs-server|nfs-kernel-server|nfsd|nfs' 'tcp|udp' '2049' || return

    local active_exports= file line uid gid mode metadata client options prefix client_count
    local configured_rules=0
    local -a files=() failures=()

    [[ -e /etc/exports || -L /etc/exports ]] && files+=(/etc/exports)
    cce_glob '/etc/exports.d/*.exports' || {
        cce_manual nfs.exports.d /etc/exports.d 'NFS 추가 설정 파일 목록을 확인하지 못했습니다.'
        return
    }
    files+=("${cce_paths[@]}")

    if command -v exportfs >/dev/null 2>&1; then
        if ! active_exports=$(cce_cmd exportfs -v); then
            cce_manual nfs.exports exportfs '현재 적용된 NFS export를 조회하지 못했습니다.'
            return
        fi
    elif (( ${#files[@]} > 0 )) || cce_service_present; then
        cce_manual nfs.exports exportfs 'NFS 설정 또는 서비스가 있지만 exportfs를 실행할 수 없습니다.'
        return
    fi

    for file in "${files[@]}"; do
        if [[ ! -f $file || ! -r $file ]]; then
            cce_manual nfs.config "$file" 'NFS export 설정 파일을 읽지 못했습니다.'
            continue
        fi
        if ! metadata=$(cce_file_stat "$file" follow); then
            cce_manual nfs.config_stat "$file" 'NFS export 설정 파일의 권한을 확인하지 못했습니다.'
        else
            read -r uid gid mode <<< "$metadata"
            if cce_mode_ok "$uid" "$mode" 0644 0; then
                cce_record nfs.config_mode "$file" 'root 소유, 644 이하' "uid=$uid mode=$mode" pass
            else
                cce_record nfs.config_mode "$file" 'root 소유, 644 이하' "uid=$uid mode=$mode" fail
            fi
        fi

        while IFS= read -r line || [[ -n $line ]]; do
            line=${line%$'\r'}
            line=${line%%#*}
            line=${line#"${line%%[![:space:]]*}"}
            [[ -n $line ]] || continue
            if [[ $line == *\\ ]]; then
                cce_manual nfs.config "$file" '줄 연결 문법이 있어 export 규칙을 자동 판정하지 못했습니다.'
                continue
            fi
            if ! cce_words "$line" || (( ${#cce_tokens[@]} < 2 )); then
                cce_manual nfs.config "$file" 'export 규칙 구문을 해석하지 못했습니다.'
                continue
            fi

            configured_rules=$((configured_rules + 1))
            client_count=0
            for token in "${cce_tokens[@]:1}"; do
                if [[ $token == -* ]]; then
                    options=${token#-}
                    [[ ,${options,,}, == *,no_root_squash,* ]] &&
                        failures+=("$file: no_root_squash 기본 옵션")
                    continue
                fi

                client=${token%%(*}
                client_count=$((client_count + 1))
                options=
                [[ $token == *'('* ]] && options=${token#*(}
                options=${options%)}
                if [[ $client == '*' ]]; then
                    failures+=("$file: 모든 호스트 허용(*)")
                elif [[ $client == *'*'* || $client == *'?'* || $client == *'['* || $client == @* ]]; then
                    cce_manual nfs.client "$file" "와일드카드 또는 netgroup($client)의 실제 허용 범위를 확인하세요."
                elif [[ $client == 0.0.0.0/0 || $client == ::/0 ]]; then
                    failures+=("$file: 전체 IPv4/IPv6 범위 허용($client)")
                elif [[ $client == */* ]]; then
                    prefix=${client##*/}
                    if [[ $client == *:* && $prefix != 128 ]] || [[ $client != *:* && $prefix != 32 ]]; then
                        cce_manual nfs.network "$file" "호스트가 아닌 네트워크 범위($client)의 승인 여부를 확인하세요."
                    fi
                fi
                [[ ,${options,,}, == *,no_root_squash,* ]] &&
                    failures+=("$file: $client 에 no_root_squash")
            done
            (( client_count > 0 )) || cce_manual nfs.config "$file" 'export 경로에 허용 클라이언트가 없습니다.'
        done < "$file"
    done

    if [[ -n $active_exports ]]; then
        grep -qiE '(^|[,[:space:]])no_root_squash([,)]|$)' <<< "$active_exports" &&
            failures+=('적용된 export에 no_root_squash가 있습니다')
        grep -Eqi '(^|[[:space:]])(0\.0\.0\.0/0|::/0)(\(|[[:space:]]|$)' <<< "$active_exports" &&
            failures+=('적용된 export에 전체 IPv4/IPv6 네트워크가 있습니다')
        grep -qiE '(^|[[:space:]])\*([[:space:]()]|$)' <<< "$active_exports" &&
            failures+=('적용된 export에서 모든 호스트(*)를 허용합니다')

        grep -Eqi '(^|[[:space:]])[^[:space:]]*[*?][^[:space:]]*' <<< "$active_exports" &&
            cce_manual nfs.client exportfs '적용된 export에 와일드카드 호스트가 있어 허용 범위를 확인해야 합니다.'
    fi

    if (( configured_rules > 0 )) && [[ -z $active_exports ]]; then
        cce_manual nfs.config_not_active '/etc/exports, /etc/exports.d, exportfs' \
            'export 규칙은 있지만 현재 적용된 export가 없습니다. 서비스 시작 시 적용될 설정을 확인하세요.'
    fi

    if (( ${#failures[@]} > 0 )); then
        cce_record nfs.exports_rules 'exportfs -v, /etc/exports, /etc/exports.d/*.exports' \
            '허용 호스트 제한 및 root_squash 적용' "${failures[*]}" fail
    elif [[ -n $active_exports ]]; then
        cce_record nfs.exports_rules 'exportfs -v, /etc/exports, /etc/exports.d/*.exports' \
            '허용 호스트 제한 및 root_squash 적용' "적용된 export 확인: ${active_exports//$'\n'/; }" pass
    elif (( configured_rules == 0 )); then
        cce_record nfs.exports_rules 'exportfs -v, /etc/exports, /etc/exports.d/*.exports' \
            'NFS 미사용 또는 export 없음' '현재 적용되거나 설정된 export 없음' pass
    fi
}

cce_run_check "$@"
