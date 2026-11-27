snmp_level() {
    case "${1,,}" in
        auth|authnopriv) REPLY=auth ;;
        priv|authpriv) REPLY=priv ;;
        noauth|noauthnopriv) REPLY=noauth ;;
        *) return 1 ;;
    esac
}

snmp_user() {
    local source=$1 model
    shift
    model=${2-}
    if [[ ${1-} == -s && ${model,,} == usm ]]; then shift 2; fi
    [[ -n ${1-} && $1 != -* ]] || return 1
    snmp_level "${2-}" || REPLY=auth
    snmp_users+=("$1")
    snmp_levels+=("$REPLY")
    snmp_user_sources+=("$source")
}

snmp_access_rules() {
    local index group model level item
    for index in "${!snmp_access_group[@]}"; do
        group=${snmp_access_group[index]}
        model=${snmp_access_model[index],,}
        level=${snmp_access_level[index],,}
        case $model in
            v1|v2c) snmp_legacy+=("${snmp_access_source[index]}") ;;
        esac
        for item in "${!snmp_group_name[@]}"; do
            [[ $group == "${snmp_group_name[item]}" ]] || continue
            [[ $model == any || $model == "${snmp_group_model[item]}" ]] || continue
            case "${snmp_group_model[item]}" in
                v1|v2c) ;;
                usm)
                    snmp_level "$level" || return 1
                    snmp_users+=("${snmp_group_user[item]}")
                    snmp_levels+=("$REPLY")
                    snmp_user_sources+=("${snmp_access_source[index]}")
                    ;;
                *) return 1 ;;
            esac
        done
    done
}

snmp_read_file() {
    local file=$1 depth=$2 line number=0 directive source pattern child field auth privacy keys user
    local -a args children
    (( depth < 32 )) && cce_check_file "$file" || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        number=$((number+1))
        cce_words "$line" || return 1
        (( ${#cce_tokens[@]} )) || continue
        directive=${cce_tokens[0],,}
        source=$file:$number
        args=("${cce_tokens[@]:1}")
        case $directive in
            includefile|includedir)
                (( ${#args[@]} == 1 )) || return 1
                pattern=${args[0]}
                [[ $directive != includedir ]] || pattern+=/*.conf
                cce_glob "$pattern" || return 1
                children=("${cce_paths[@]}")
                if [[ $directive == includefile ]] && (( ${#children[@]} == 0 )); then return 1; fi
                for child in "${children[@]}"; do
                    snmp_read_file "$child" "$((depth+1))" || return 1
                done
                ;;
            include*|\[*) return 1 ;;
            persistentdir)
                [[ ${args[0]-} == /* && ${#args[@]} == 1 ]] || return 1
                snmp_persistent+=("${args[0]}")
                ;;
            rocommunity|rwcommunity|rocommunity6|rwcommunity6|authcommunity)
                if [[ $directive == authcommunity ]]; then args=("${args[@]:1}"); fi
                [[ -n ${args[0]-} ]] || return 1
                snmp_secrets+=("${args[0]}")
                snmp_hosts+=("${args[1]:-default}")
                snmp_community_sources+=("$source")
                ;;
            com2sec|com2sec6)
                if [[ ${args[0]-} == -Cn ]]; then args=("${args[@]:2}"); fi
                (( ${#args[@]} == 3 )) || return 1
                snmp_secrets+=("${args[2]}")
                snmp_hosts+=("${args[1]}")
                snmp_community_sources+=("$source")
                ;;
            rouser|rwuser|authuser)
                if [[ $directive == authuser ]]; then args=("${args[@]:1}"); fi
                snmp_user "$source" "${args[@]}" || return 1
                ;;
            group)
                (( ${#args[@]} == 3 )) || return 1
                case "${args[1],,}" in v1|v2c) snmp_legacy+=("$source") ;; esac
                snmp_group_name+=("${args[0]}")
                snmp_group_model+=("${args[1],,}")
                snmp_group_user+=("${args[2]}")
                ;;
            access)
                (( ${#args[@]} == 8 )) || return 1
                [[ ${args[*]:5} != 'none none none' ]] || continue
                snmp_access_group+=("${args[0]}")
                snmp_access_model+=("${args[2]}")
                snmp_access_level+=("${args[3]}")
                snmp_access_source+=("$source")
                ;;
            createuser)
                if [[ ${args[0]-} == -e ]]; then args=("${args[@]:2}"); fi
                (( ${#args[@]} >= 3 )) || return 1
                user=${args[0]}
                auth=${args[2]}
                privacy=${args[4]-$auth}
                keys=false
                for field in "${args[@]:1}"; do
                    case $field in -l|-m) keys=true ;; esac
                done
                snmp_creators+=("$user")
                snmp_auth+=("$auth")
                snmp_priv+=("$privacy")
                snmp_has_priv+=("${args[3]-}")
                snmp_keys+=("$keys")
                snmp_creation_sources+=("$source")
                ;;
            authgroup|authaccess|setaccess|vacmgroup|vacmaccess) return 1 ;;
        esac
    done < "$file"
}

snmp_config() {
    local pid=$1 arg path directory home locations persistent_file persistent_dir value no_default=false
    local -a directories=() files=() explicit=() names=(snmp.conf snmp.local.conf snmpd.conf snmpd.local.conf)
    local -A seen=()
    cce_proc_args "$pid" || return 1
    for arg in "${cce_args[@]:1}"; do
        case $arg in
            -C) no_default=true ;;
            --*|-n*) return 1 ;;
        esac
    done
    cce_options -c "${cce_args[@]:1}" || return 1
    for value in "${cce_values[@]}"; do
        IFS=, read -ra files <<< "$value"
        explicit+=("${files[@]}")
    done
    for path in "${explicit[@]}"; do
        [[ $path == /* ]] && snmp_read_file "$path" 0 || return 1
        seen[$path]=1
    done
    if [[ $no_default == true ]]; then
        (( ${#explicit[@]} )) && snmp_access_rules
        return
    fi

    locations=$(cce_proc_env "$pid" SNMPCONFPATH) || return 1
    home=$(cce_proc_env "$pid" HOME) || return 1
    persistent_dir=$(cce_proc_env "$pid" SNMP_PERSISTENT_DIR) || return 1
    persistent_file=$(cce_proc_env "$pid" SNMP_PERSISTENT_FILE) || return 1
    if [[ -n $locations ]]; then
        IFS=: read -ra directories <<< "$locations"
    else
        directories=(/etc/snmp /usr/share/snmp /usr/lib/snmp /usr/lib64/snmp /usr/local/share/snmp)
        [[ -z $home ]] || directories+=("$home/.snmp")
    fi
    if [[ -n $persistent_dir ]]; then
        snmp_persistent+=("$persistent_dir")
    else
        snmp_persistent+=(/var/lib/net-snmp /var/lib/snmp /var/net-snmp)
    fi
    for directory in "${directories[@]}"; do
        [[ $directory == /* ]] || return 1
        for arg in "${names[@]}"; do
            path=$directory/$arg
            [[ -e $path || -L $path ]] || continue
            [[ ! ${seen[$path]+set} ]] || continue
            snmp_read_file "$path" 0 || return 1
            seen[$path]=1
        done
    done
    files=()
    for directory in "${snmp_persistent[@]}"; do
        files+=("$directory/snmpd.conf")
    done
    [[ -z $persistent_file ]] || files+=("$persistent_file")
    for path in "${files[@]}"; do
        [[ $path == /* ]] || return 1
        [[ -e $path || -L $path ]] || continue
        [[ ! ${seen[$path]+set} ]] || continue
        snmp_read_file "$path" 0 || return 1
        seen[$path]=1
    done
    (( ${#seen[@]} )) && snmp_access_rules
}

snmp_each() {
    local callback=$1 line entry root_pid=0 REPLY
    local -A checked=()
    cce_network boot && cce_service 'snmpd|snmptrapd|snmp|net-snmpd?|snmpdx' 'tcp|udp' '161|162' || return
    if ! cce_service_present; then
        cce_record snmp.service 'systemctl, ss' 'SNMP 미사용 또는 기준에 맞는 설정' 'SNMP 비활성' pass
        return
    fi
    for line in "${service_sockets[@]}"; do
        cce_socket "$line" || continue
        cce_socket_pids 'snmpd|snmptrapd'
        if (( ${#cce_pids[@]} == 0 )); then
            cce_manual snmp.listener ss "포트 $socket_port 리스너의 SNMP 정책을 확인해야 합니다."
        fi
        for entry in "${cce_pids[@]}"; do
            if [[ $entry == snmptrapd:* ]]; then
                cce_manual snmp.listener ss "포트 $socket_port SNMP 트랩 리스너는 수동 확인이 필요합니다."
                continue
            fi
            [[ ! ${checked[$entry]+set} ]] || continue
            checked[$entry]=1
            root_pid=${entry#*:}
            local -a snmp_community_sources=() snmp_secrets=() snmp_hosts=() snmp_legacy=()
            local -a snmp_users=() snmp_levels=() snmp_user_sources=() snmp_persistent=()
            local -a snmp_group_name=() snmp_group_model=() snmp_group_user=()
            local -a snmp_access_group=() snmp_access_model=() snmp_access_level=() snmp_access_source=()
            local -a snmp_creators=() snmp_auth=() snmp_priv=() snmp_has_priv=() snmp_keys=() snmp_creation_sources=()
            if snmp_config "$root_pid"; then
                "$callback"
            else
                cce_manual snmp.configuration snmpd '실행 중인 Net-SNMP 설정을 읽거나 해석하지 못했습니다.'
            fi
        done
    done
    if (( root_pid == 0 )); then
        cce_manual snmp.service 'systemctl, ss' '실행 중인 에이전트를 확인하지 못했습니다.'
    fi
}
