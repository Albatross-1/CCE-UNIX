declare -A REQUESTED_UIDS=()
AUTO_UID=0

uid_option() {
    local mapping name uid
    case $1 in
        --auto-uid) AUTO_UID=1 ;;
        --account)
            (( $# >= 2 )) || die '--account 이름:새UID를 지정하세요.'
            mapping=$2
            [[ $mapping =~ ^([a-zA-Z_][a-zA-Z0-9_.-]*):([1-9][0-9]{0,8})$ ]] ||
                die '--account 이름:새UID 형식이 필요합니다.'
            name=${BASH_REMATCH[1]} uid=${BASH_REMATCH[2]}
            [[ $name != root && ! ${REQUESTED_UIDS[$name]+exists} ]] || die "중복 또는 적용 불가 계정: $name"
            REQUESTED_UIDS[$name]=$uid
            OPTION_USED=2 ;;
        *) die "알 수 없는 옵션: $1" ;;
    esac
}

uid_mode() {
    if (( AUTO_UID && ${#REQUESTED_UIDS[@]} )); then
        die '--account와 --auto-uid는 함께 쓸 수 없습니다.'
    fi
    if (( ! DRY && ! AUTO_UID && ! ${#REQUESTED_UIDS[@]} )); then
        die '--account 이름:새UID 또는 --auto-uid를 지정하세요.'
    fi
}
