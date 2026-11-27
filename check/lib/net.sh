cce_network() {
    cce_root || return 1
    local sockets active boot=
    if ! sockets=$(cce_cmd ss -H -lnutp); then
        cce_manual service.listeners ss '로컬 리스너를 조회하지 못했습니다.' command_failed
        return 1
    fi
    if ! active=$(cce_cmd systemctl list-units --type=service,socket --all --plain --no-legend --no-pager --full); then
        cce_manual service.active systemctl '활성 유닛을 조회하지 못했습니다.' command_failed
        return 1
    fi
    if [[ ${1-} == boot ]] &&
        ! boot=$(cce_cmd systemctl list-unit-files --type=service,socket --no-legend --no-pager --full); then
        cce_manual service.enabled systemctl '설치된 유닛을 조회하지 못했습니다.' command_failed
        return 1
    fi
    network_sockets=$sockets
    network_active=$active
    network_boot=$boot
}

cce_socket() {
    local socket_state rx tx local_address peer
    read -r socket_protocol socket_state rx tx local_address peer socket_processes <<< "$1"
    if [[ $local_address != *:* ]]; then
        return 1
    fi
    socket_port=${local_address##*:}
    socket_address=${local_address%:*}
    socket_address=${socket_address#\[}
    socket_address=${socket_address%\]}
    [[ $socket_port =~ ^[0-9]+$ ]]
}

cce_service() {
    local names=$1 protocols=$2 ports=$3 unit load state rest line base
    service_active=()
    service_enabled=()
    service_sockets=()
    while read -r unit load state rest; do
        base=${unit%.*}
        [[ ${base%%@*} =~ ^($names)$ && $state != inactive && $state != failed ]] && service_active+=("$unit")
    done <<< "$network_active"
    while read -r unit state rest; do
        base=${unit%.*}
        if [[ ${base%%@*} =~ ^($names)$ && ! $state =~ ^(disabled|masked|masked-runtime|static|alias|indirect)$ ]]; then
            service_enabled+=("$unit")
        fi
    done <<< "$network_boot"
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        if ! cce_socket "$line"; then
            cce_manual service.listeners ss '리스너 출력 형식을 해석할 수 없습니다.'
            return 1
        fi
        if [[ $socket_protocol =~ ^($protocols)$ && ( $socket_port =~ ^($ports)$ || $socket_processes =~ \"($names)\",pid= ) ]]; then
            service_sockets+=("$line")
        fi
    done <<< "$network_sockets"
}

cce_socket_pids() {
    local names=$1 match='[(]"([^"]+)",pid=([0-9]+),' entry=$socket_processes
    local process pid prefix
    cce_pids=()
    while [[ $entry =~ $match ]]; do
        prefix=${BASH_REMATCH[0]}
        process=${BASH_REMATCH[1]}
        pid=${BASH_REMATCH[2]}
        [[ $process =~ ^($names)$ ]] && cce_pids+=("$process:$pid")
        entry=${entry#*"$prefix"}
    done
}

cce_service_present() {
    (( ${#service_active[@]} + ${#service_enabled[@]} + ${#service_sockets[@]} > 0 ))
}
