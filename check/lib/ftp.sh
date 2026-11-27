ftp_names='ftp|ftpd|in\.ftpd|vsftpd|proftpd|pure-ftpd([-[:alnum:]_]+)?|wu-ftpd|gssftp|tnftpd|inetutils-ftpd'
declare -gA ftp_settings=()

ftp_legacy_entries() {
    local file line path
    local -a inetd=(/etc/inetd.conf) xinetd=(/etc/xinetd.conf) extra=()
    ftp_legacy=()
    cce_glob '/etc/inetd.d/*.conf'
    inetd+=("${cce_paths[@]}")
    for file in "${inetd[@]}"; do
        [[ -e $file || -L $file ]] || continue
        cce_check_file "$file" || return 1
        if awk -v names="$ftp_names" '
            { sub(/#.*/, ""); name=$1; sub(/.*:/, "", name) }
            NF>=6 {
                if (name ~ "^(" names ")$") found=1
                for (i=6; i<=NF; i++) {
                    name=$i; sub(/.*\//, "", name)
                    if (name ~ "^(" names ")$") found=1
                }
            }
            END { exit !found }
        ' "$file"; then
            ftp_legacy+=("$file")
        fi
    done
    file=/etc/xinetd.conf
    if [[ -e $file || -L $file ]]; then
        cce_check_file "$file" || return 1
        while IFS= read -r line || [[ -n $line ]]; do
            cce_words "$line" || return 1
            case "${cce_tokens[0]-}" in
                include|includedir)
                    (( ${#cce_tokens[@]} == 2 )) || return 1
                    path=${cce_tokens[1]}
                    [[ ${cce_tokens[0]} != includedir ]] || path+=/*
                    cce_glob "$path" || return 1
                    extra+=("${cce_paths[@]}")
                    ;;
            esac
        done < "$file"
    fi
    cce_glob '/etc/xinetd.d/*'
    xinetd+=("${cce_paths[@]}" "${extra[@]}")
    for file in "${xinetd[@]}"; do
        [[ -e $file || -L $file ]] || continue
        if [[ $file == /etc/xinetd.d/* && ${file##*/} == *.* ]]; then
            continue
        fi
        cce_check_file "$file" || return 1
        if awk -v names="$ftp_names" '
            function finish() { if (ftp && !disabled) found=1; ftp=0; disabled=0; section=0 }
            { sub(/#.*/, ""); line=tolower($0) }
            line ~ /^[[:space:]]*service[[:space:]]/ {
                if (section) finish()
                section=1; name=$2; sub(/\{.*/, "", name)
                ftp=(name ~ "^(" names ")$")
            }
            section && line ~ /^[[:space:]]*server[[:space:]]*=/ {
                name=line; sub(/.*\//, "", name); sub(/[[:space:]}].*/, "", name)
                if (name ~ "^(" names ")$") ftp=1
            }
            section && line ~ /(^|[[:space:]{])disable[[:space:]]*=[[:space:]]*yes([[:space:]}]|$)/ { disabled=1 }
            section && line ~ /}/ { finish() }
            END { if (section) finish(); exit !found }
        ' "$file"; then
            ftp_legacy+=("$file")
        fi
    done
}

ftp_prepare() {
    cce_network boot && cce_service "$ftp_names" tcp '21|990' || return 1
    if ! ftp_legacy_entries; then
        cce_manual ftp.legacy 'inetd, xinetd' '레거시 FTP 설정을 읽지 못했습니다.'
        return 1
    fi
    local file
    for file in "${ftp_legacy[@]}"; do
        cce_manual ftp.legacy "$file" '활성 레거시 FTP 항목의 정책을 수동 확인해야 합니다.'
    done
}

ftp_in_use() {
    if cce_service_present || (( ${#ftp_legacy[@]} )); then
        return 0
    fi
    cce_record ftp.service 'systemctl, ss, inetd, xinetd' 'FTP 미사용 또는 기준에 맞는 설정' 'FTP 비활성' pass
    return 1
}

ftp_vsftpd_line() {
    local line=$1 key
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -n $line && $line != \#* ]] || return 0
    key=${line%%=*}
    [[ $line == *=* && $key =~ ^[a-z][a-z0-9_]*$ ]] || return 1
    ftp_settings[$key]=${line#*=}
}

ftp_vsftpd_file() {
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        ftp_vsftpd_line "$line" || return 1
    done < "$ftp_config"
}

ftp_vsftpd_load() {
    local arg explicit=
    for arg in "$@"; do
        case $arg in
            -o?*) ;;
            -*) return 1 ;;
            *) [[ -z $explicit ]] || return 1; explicit=$arg ;;
        esac
    done
    ftp_config=$(cce_config_path "$explicit" /etc/vsftpd.conf /etc/vsftpd/vsftpd.conf) || return 1
    for arg in "$@"; do
        if [[ $arg == -o* ]]; then
            ftp_vsftpd_line "${arg:2}" || return 1
        else
            ftp_vsftpd_file || return 1
        fi
    done
    [[ -n $explicit ]] || ftp_vsftpd_file
}

ftp_proftpd_file() {
    local file=$1 depth=$2 line key tag scope section length child found=false
    local -a children
    (( depth < 32 )) && cce_check_file "$file" || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        cce_words "$line" || return 1
        (( ${#cce_tokens[@]} )) || continue
        key=${cce_tokens[0],,}
        if [[ $key == include ]]; then
            (( ${#cce_tokens[@]} == 2 )) && cce_glob "${cce_tokens[1]}" || return 1
            children=("${cce_paths[@]}")
            for child in "${children[@]}"; do
                ftp_proftpd_file "$child" "$((depth+1))" || return 1
            done
            continue
        fi

        line=${cce_tokens[*]}
        if [[ $line == \<*\> ]]; then
            tag=${line:1:${#line}-2}
            tag=${tag,,}
            length=${#ftp_sections[@]}
            if [[ $tag == /* ]]; then
                (( length )) && [[ ${ftp_sections[length-1]%% *} == "${tag#/}" ]] || return 1
                unset 'ftp_sections[length-1]'
                continue
            fi
            case "${tag%% *}" in virtualhost|anonymous) return 1 ;; esac
            if [[ $ftp_keys == login && " $tag " == ' limit '* && " $tag " == *' login '* ]]; then
                [[ $ftp_login_seen == false ]] || return 1
                (( length == 0 )) || { (( length == 1 )) && [[ ${ftp_sections[0]} == global ]]; } || return 1
                ftp_login_seen=true
                tag='limit login'
            fi
            ftp_sections+=("$tag")
            continue
        fi

        if [[ $key =~ ^($ftp_keys)$ ]]; then
            for section in "${ftp_sections[@]}"; do
                [[ $section == global || ( $section == 'ifmodule mod_tls.c' && $ftp_tls_module == true ) ]] || return 1
            done
            (( ${#cce_tokens[@]} >= 2 )) && [[ ! ${ftp_settings[$key]+set} ]] || return 1
            ftp_settings[$key]=${cce_tokens[*]:1}
        fi
        length=${#ftp_sections[@]}
        if [[ $ftp_keys == login && $length -gt 0 && ${ftp_sections[length-1]} == 'limit login' ]]; then
            ftp_login_rules+=("$line")
        fi
    done < "$file"
}

ftp_proftpd_load() {
    local pid=$1 arg
    shift
    local -a ftp_sections=()
    local ftp_login_seen=false ftp_tls_module=false
    cce_options -c "$@" && (( ${#cce_values[@]} <= 1 )) || return 1
    for arg in "$@"; do
        [[ $arg != -D* && $arg != -S* ]] || return 1
    done
    ftp_config=$(cce_config_path "${cce_values[0]-}" /etc/proftpd.conf /etc/proftpd/proftpd.conf) || return 1
    if [[ $ftp_keys == *tlsengine* ]] && grep -Eq '/mod_tls\.so([.[:space:]]|$)' "/proc/$pid/maps" 2>/dev/null; then
        ftp_tls_module=true
    fi
    ftp_proftpd_file "$ftp_config" 0 && (( ${#ftp_sections[@]} == 0 ))
}

ftp_daemon_args() {
    local name=$1 pid=$2 unit main command argv_pattern='argv\[\]=(.*)[[:space:]]+;[[:space:]]+ignore_errors='
    if cce_proc_args "$pid" && [[ ${cce_args[0]##*/} == "$name" ]]; then
        return 0
    fi
    for unit in "${service_active[@]}"; do
        main=$(cce_cmd systemctl show -p MainPID --value "$unit") || continue
        [[ $main == "$pid" ]] || continue
        command=$(cce_cmd systemctl show -p ExecStart --value "$unit") || continue
        if [[ $command =~ $argv_pattern && $command != *argv\[\]=*argv\[\]=* ]]; then
            command=${BASH_REMATCH[1]}
            [[ $command != *[\\\$%]* ]] && cce_words "$command" || continue
            cce_args=("${cce_tokens[@]}")
            [[ ${cce_args[0]-} == */"$name" ]] && return 0
        fi
    done
    return 1
}

ftp_each() {
    local ftp_keys=$1 callback=$2 line entry ftp_config ftp_name ftp_pid
    local -a ftp_login_rules
    local -A seen=()
    if (( ${#service_sockets[@]} == 0 )); then
        cce_manual ftp.service 'systemctl, ss' '실행 중인 FTP 리스너를 확인하지 못했습니다.'
        return
    fi
    for line in "${service_sockets[@]}"; do
        cce_socket "$line" || continue
        cce_socket_pids 'vsftpd|proftpd'
        if (( ${#cce_pids[@]} == 0 )); then
            cce_manual ftp.listener ss "TCP $socket_port 리스너의 FTP 설정을 확인해야 합니다."
        fi
        for entry in "${cce_pids[@]}"; do
            [[ ! ${seen[$entry]+set} ]] || continue
            seen[$entry]=1
            ftp_name=${entry%:*}
            ftp_pid=${entry#*:}
            ftp_settings=()
            ftp_login_rules=()
            if ! ftp_daemon_args "$ftp_name" "$ftp_pid" ||
                { [[ $ftp_name == vsftpd ]] && ! ftp_vsftpd_load "${cce_args[@]:1}"; } ||
                { [[ $ftp_name == proftpd ]] && ! ftp_proftpd_load "$ftp_pid" "${cce_args[@]:1}"; }; then
                cce_manual ftp.configuration "$ftp_name" '실행 중인 FTP 설정을 해석하지 못했습니다.'
                continue
            fi
            "$callback"
        done
    done
}

ftp_yes() {
    local value=${ftp_settings[$1]-${2:-NO}}
    [[ ${value^^} == YES ]]
}
