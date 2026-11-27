cce_ipv4() {
    local part
    local -a parts
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -ra parts <<< "$1"
    for part in "${parts[@]}"; do
        [[ $part == 0 || $part != 0* ]] && (( 10#$part <= 255 )) || return 1
    done
}

cce_ip_key() {
    local value=${1%%%*} left right cell result= missing
    local -a a=() b=() ipv4
    if cce_ipv4 "$value"; then
        IFS=. read -ra ipv4 <<< "$value"
        printf '%d.%d.%d.%d\n' "$((10#${ipv4[0]}))" "$((10#${ipv4[1]}))" "$((10#${ipv4[2]}))" "$((10#${ipv4[3]}))"
        return
    fi
    if [[ $value == *:*.* ]]; then
        cell=${value##*:}
        cce_ipv4 "$cell" || return 1
        IFS=. read -ra ipv4 <<< "$cell"
        printf -v cell '%x:%x' "$((10#${ipv4[0]} * 256 + 10#${ipv4[1]}))" "$((10#${ipv4[2]} * 256 + 10#${ipv4[3]}))"
        value=${value%:*}:$cell
    fi
    [[ $value == *:* && $value =~ ^[[:xdigit:]:]+$ && $value != *:::* ]] || return 1
    if [[ $value == *::* ]]; then
        left=${value%%::*}
        right=${value#*::}
        [[ $right != *::* ]] || return 1
        [[ -z $left ]] || IFS=: read -ra a <<< "$left"
        [[ -z $right ]] || IFS=: read -ra b <<< "$right"
        missing=$((8 - ${#a[@]} - ${#b[@]}))
        (( missing > 0 )) || return 1
        while (( missing-- > 0 )); do a+=(0); done
        a+=("${b[@]}")
    else
        [[ $value != :* && $value != *: ]] || return 1
        IFS=: read -ra a <<< "$value"
        (( ${#a[@]} == 8 )) || return 1
    fi
    for cell in "${a[@]}"; do
        [[ $cell =~ ^[[:xdigit:]]{1,4}$ ]] || return 1
        printf -v result '%s%04x' "$result" "$((16#$cell))"
    done
    printf '%s\n' "$result"
}

cce_loopback() {
    case "${1,,}" in
        127.*|::1|0:0:0:0:0:0:0:1|::ffff:127.*) return 0 ;;
        *) return 1 ;;
    esac
}

cce_restricted_source() {
    local host=${1%/*} prefix= key inverted
    local -a mask
    [[ $1 != */* ]] || prefix=${1##*/}
    if key=$(cce_ip_key "$host"); then
        [[ $key != 0.0.0.0 && $key != 00000000000000000000000000000000 ]] || return 1
        [[ $1 != */* ]] && return 0
        if [[ $key == *.* ]]; then
            if cce_ipv4 "$prefix"; then
                IFS=. read -ra mask <<< "$prefix"
                inverted=$((0xffffffff ^ (mask[0] << 24 | mask[1] << 16 | mask[2] << 8 | mask[3])))
                (( inverted != 0xffffffff && (inverted & (inverted+1)) == 0 ))
            else
                [[ $prefix =~ ^[0-9]{1,2}$ ]] && (( 10#$prefix > 0 && 10#$prefix <= 32 ))
            fi
        else
            [[ $prefix =~ ^[0-9]{1,3}$ ]] && (( 10#$prefix > 0 && 10#$prefix <= 128 ))
        fi
    else
        [[ $1 == localhost || $1 =~ ^([a-zA-Z0-9][a-zA-Z0-9-]*\.)+[a-zA-Z0-9-]*[a-zA-Z][a-zA-Z0-9-]*\.?$ ]]
    fi
}
