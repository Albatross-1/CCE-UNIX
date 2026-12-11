#!/usr/bin/env bash
# /fix/U-12-fix.sh
# U-12 조치: 10분(TMOUT=600초) 동안 아무것도 안 하면 자동 로그아웃 (csh 는 autologout=10)
#
# [방법] 기존 파일을 보존하고 로그인 셸이 읽는 드롭인을 추가합니다.
# [주의] 새로 로그인할 때부터 적용됨. 감시(모니터링) 전용 계정은 예외를 따로 검토해야함.
# [실행] sudo bash fix/U-12-fix.sh --dry-run
#        sudo bash fix/U-12-fix.sh --apply

CODE=U-12
TITLE='세션 종료 시간 설정'
GOAL='TMOUT=600, export TMOUT'
FIX_METADATA='{
  "mode": "auto",
  "description": "새 로그인 셸의 유휴 종료 시간을 드롭인으로 설정합니다.",
  "impact": "새 로그인부터 유휴 셸 세션이 자동 종료될 수 있습니다.",
  "consent_flag": null,
  "inputs": []
}'
source "$(dirname -- "${BASH_SOURCE[0]}")/fix_common.sh" || exit 2

TARGET=$ETC/profile
CSH_LIST=${CSH_PATHS:-"/bin/csh /usr/bin/csh /bin/tcsh /usr/bin/tcsh"}
SH_DROPIN=$ETC/profile.d/00-cce-u12.sh
CSH_DIR=$ETC/profile.d
[[ ! -d $ETC/csh/cshrc.d ]] || CSH_DIR=$ETC/csh/cshrc.d
CSH_DROPIN=$CSH_DIR/00-cce-u12.csh
ADD_SH=0 ADD_CSH=0

# 파일 안의 설정 줄 카운트: "PASS 줄 개수  FAIL 줄 개수  애매한 줄 개수"
scan() {   # 파일 sh|csh
    awk -v mode="$2" '
        { line=$0; if (mode=="sh") sub(/(^|[[:space:]])#.*/, "", line); else sub(/#.*/, "", line) }
        mode=="sh" && line ~ /(^|[;&|[:space:]])TMOUT=/ {
            if (line ~ /^[[:space:]]*((export|readonly|typeset|declare)([[:space:]]+-[a-zA-Z]+)*[[:space:]]+)?TMOUT=["\047]?[A-Za-z0-9_]*["\047]?[[:space:]]*(;[[:space:]]*(export|readonly)[[:space:]]+TMOUT[[:space:]]*)*;?[[:space:]]*$/) {
                v=line; sub(/.*TMOUT=["\047]?/, "", v); sub(/[^A-Za-z0-9_].*/, "", v)
                if (v ~ /^[0-9]+$/ && v+0>=1 && v+0<=600) g++; else b++
            } else c++ }
        mode=="csh" && line ~ /(^|[;[:space:]])set[[:space:]].*autologout[[:space:]]*=/ {
            if (line ~ /^[[:space:]]*set[[:space:]]+(-r[[:space:]]+)?autologout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/) {
                v=line; sub(/.*=[[:space:]]*/, "", v); if (v+0>=1 && v+0<=10) g++; else b++
            } else c++ }
        END { print g+0, b+0, c+0 }' "$1"
}
sh_files() {   # 모든 사용자에게 적용되는 설정 파일 중 있는 것
    local file
    for file in "$ETC/profile" "$ETC"/profile.d/*.sh "$ETC/bashrc" "$ETC/bash.bashrc"; do
        [[ ! -f $file ]] || printf '%s\n' "$file"
    done
}

fix_plan() {
    local file good bad complex csh=0
    [[ -f $TARGET ]] || die "$TARGET 없음"
    while IFS= read -r file; do
        read -r good bad complex <<< "$(scan "$file" sh)"
        (( complex == 0 )) || die "$file 의 TMOUT 문장이 복잡함: 직접 수정"
    done < <(sh_files)
    for file in $CSH_LIST; do [[ ! -x $file ]] || csh=1; done
    if (( csh )); then
        for file in "$ETC/csh.cshrc" "$ETC/csh.login" "$CSH_DIR"/*.csh; do
            [[ -f $file ]] || continue
            read -r good bad complex <<< "$(scan "$file" csh)"
            (( complex == 0 )) || die "$file 의 autologout 문장이 복잡함: 직접 수정"
        done
    fi
    run_check || die '세션 정책 점검 결과를 읽지 못했습니다.'
    [[ $CHECK_STATUS != pass ]] || return 0
    if [[ ! -e $SH_DROPIN && ! -L $SH_DROPIN && -d ${SH_DROPIN%/*} ]]; then
        ADD_SH=1; CHANGES+=("$SH_DROPIN: TMOUT=600, readonly, export")
    fi
    if (( csh )) && [[ ! -e $CSH_DROPIN && ! -L $CSH_DROPIN && -d $CSH_DIR ]]; then
        ADD_CSH=1; CHANGES+=("$CSH_DROPIN: autologout=10")
    fi
    (( ADD_SH || ADD_CSH )) || die '기존 드롭인이나 시작 파일을 먼저 확인하세요.'
}

fix_apply() {
    if (( ADD_SH )); then backup_file "$SH_DROPIN"; fi
    if (( ADD_CSH )); then backup_file "$CSH_DROPIN"; fi
    if (( ADD_SH )); then
        make_temp "$SH_DROPIN.XXXXXX"
        printf '%s\n' 'TMOUT=600' 'readonly TMOUT' 'export TMOUT' > "$REPLY"
        chmod 0644 "$REPLY"
        sh -n "$REPLY" || die 'TMOUT 드롭인 문법 검사 실패'
        replace_file "$REPLY" "$SH_DROPIN"
    fi
    if (( ADD_CSH )); then
        make_temp "$CSH_DROPIN.XXXXXX"
        printf '%s\n' 'set autologout=10' > "$REPLY"
        chmod 0644 "$REPLY"
        replace_file "$REPLY" "$CSH_DROPIN"
    fi
}

fix_main "$@"
