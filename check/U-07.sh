#!/usr/bin/env bash
# /check/U-07.sh
# U-07 불필요한 계정 제거
#
# 아무도 안 쓰는 계정은 "주인 없는 열쇠". 그런 계정이 남아 있는지 찾아요.
# [취약] check/U-07.conf 에 "remove 계정이름" 으로 적은 계정이 남아 있음
# [직접 확인] 로그인할 수 있는데 최근 90일 접속 기록이 없는 계정
#             (계속 써야 하면 U-07.conf 에 "allow 계정이름")
# [인수] --allow 계정,계정  승인된 로그인 계정 목록(mgmt 기준값). 주면 목록에 없는 로그인 가능 계정은
#        접속 기록과 관계없이 취약으로 판정한다. (KISA 2026 가이드 U-07: 불필요한 계정 존재 시 취약)
# [실행] sudo bash check/U-07.sh      (확인만 하고 아무것도 바꾸지 않음)
# [종료 코드] 0=양호  1=취약  2=사람이 직접 확인해야 함

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux accounts config || exit 2

cce_title='불필요한 계정 제거'
cce_criterion='불필요한 계정 제거 기준'
readonly cce_usage='[--allow 계정,계정]'
ETC=${ETC_DIR:-/etc}
CONF=${U07_CONF:-"$(dirname -- "${BASH_SOURCE[0]}")/U-07.conf"}   # 선택 사항인 설정 파일
DAYS=${U07_DAYS:-90}

add() { printf -v "$1" '%s' "${!1:+${!1},}$2"; }     # 이름을 쉼표로 이어 붙이기
in_list() { grep -Fxq -- "$1" <<< "$2"; }            # 목록에 있는지 확인

# --allow 값(쉼표 목록)을 줄 단위 목록으로 바꾼다. 형식이 틀리면 1을 반환한다.
parse_allow() {
    # 빈 문자열은 "승인 대상 없음"이다.
    [[ -z $1 ]] && return 0
    [[ $1 =~ ^[A-Za-z0-9._-]+(,[A-Za-z0-9._-]+)*$ ]] || return 1
    tr ',' '\n' <<< "$1"
}

# 최근 90일 안에 접속한 계정 이름 모으기
recent_users() {
    cce_cmd lastlog -t "$DAYS" | awk 'NR > 1 { print $1 }'
    cce_cmd last -w -s "-${DAYS}days" | awk 'NF > 3 { print $1 }'
}

cce_check() {
    cce_root || return
    local src=$ETC/passwd user pw uid gid gecos home shell
    local allow remove recent listed= idle= base= nis= ok= approved= unapproved= strict=false
    case $#:${1-} in
        0:) ;;
        2:--allow) approved=$(parse_allow "$2") && strict=true ||
            { cce_manual check arguments '사용법: --allow 계정,계정' invalid_arguments; return; } ;;
        *) cce_manual check arguments '사용법: --allow 계정,계정' invalid_arguments; return ;;
    esac
    if [[ ! -r $src ]]; then
        cce_record passwd.file "$src" '읽기 가능' '파일 없음 또는 읽을 수 없음' manual
        return
    fi
    allow=$(cce_config_word_values "$CONF" allow)     # 써도 된다고 적은 계정
    remove=$(cce_config_word_values "$CONF" remove)   # 지워야 한다고 적은 계정
    recent=$(recent_users)

    # 계정을 한 줄씩 살펴봄
    while IFS=: read -r user pw uid gid gecos home shell || [[ -n $user ]]; do
        case "$user" in ''|\#*) continue ;; +*|-*) add nis "$user"; continue ;; esac
        if in_list "$user" "$remove"; then add listed "$user"; continue; fi
        [[ $user != root ]] || continue
        cce_no_login_shell "$shell" && continue       # 로그인 못 하는 계정은 통과
        in_list "$user" "$allow" && { add ok "$user"; continue; }
        if [[ $strict == true ]]; then
            # 승인 목록이 있으면 목록에 없는 로그인 가능 계정은 불필요한 계정이다.
            if in_list "$user" "$approved"; then add ok "$user"; else add unapproved "$user"; fi
            continue
        fi
        case "$user" in
            lp|uucp|nuucp) add base "$user" ;;        # 원래 로그인이 필요 없는 기본 계정
            *) if in_list "$user" "$recent"; then add ok "$user"; else add idle "$user"; fi ;;
        esac
    done < "$src"

    [[ -z $listed ]] || cce_record account.remove_listed "$CONF" '삭제 지정 계정 없음' "남아 있는 삭제 지정 계정: $listed" fail
    [[ -z $unapproved ]] || cce_record account.unapproved "$src" '승인 목록 외 로그인 계정 없음' "승인 목록에 없는 로그인 가능 계정: $unapproved" fail
    [[ -z $base ]] || cce_record account.default_login "$src" '기본 계정은 로그인 불가' "로그인 가능한 기본 계정: $base" manual
    [[ -z $idle ]] || cce_record account.unused "lastlog/last (${DAYS}일)" '오래 안 쓴 계정 없음' "접속 기록이 없는 로그인 계정: $idle" manual
    [[ -z $nis ]] || cce_record account.nis "$src" '로컬 계정' "외부(NIS) 항목: $nis" manual
    [[ -n $listed$unapproved$base$idle$nis ]] ||
        cce_record account.review "$src" '불필요한 계정 없음' "사용 중 또는 허용 계정: ${ok:-없음(root 외 로그인 계정 없음)}" pass
}

cce_run_check "$@"
