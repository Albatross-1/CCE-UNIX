#!/usr/bin/env bash
# KISA U-48 expn, vrfy 명령어 제한
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='expn, vrfy 명령어 제한'
cce_criterion='메일 주소 조회 명령(EXPN·VRFY) 제한 기준'

cce_mail_product() {
    local unit base product=
    for unit in "${service_active[@]}"; do
        base=${unit%.*}
        base=${base%%@*}
        case $base in
            postfix|sendmail|exim|exim4) ;;
            *) continue ;;
        esac
        if [[ -n $product && $product != "$base" ]]; then
            return 1
        fi
        product=$base
    done
    [[ -n $product ]] || return 1
    printf '%s\n' "$product"
}

cce_check() {

    cce_network boot && cce_service 'postfix|sendmail|exim4|exim' 'tcp' '25' || return
    if ! cce_service_present; then
        cce_record mail.expn_vrfy 'systemctl, ss' '메일 미사용 또는 EXPN/VRFY 제한' '메일 서비스 비활성' pass
        return
    fi
    local product
    product=$(cce_mail_product) || {
        cce_manual mail.product 'systemctl, ss' '실행 중인 메일 제품을 하나로 확인하지 못했습니다.'
        return
    }
    case $product in
        postfix)
            local vrfy lower
            command -v postconf >/dev/null 2>&1 || {
                cce_manual mail.vrfy postconf '활성 Postfix 설정 조회에 실패했습니다.'
                return
            }
            vrfy=$(cce_cmd postconf -h disable_vrfy_command) || {
                cce_manual mail.vrfy postconf 'disable_vrfy_command 조회에 실패했습니다.'
                return
            }
            lower=$(tr '[:upper:]' '[:lower:]' <<< "$vrfy")
            if [[ $lower == yes ]]; then
                cce_record mail.vrfy postconf 'disable_vrfy_command=yes' "$vrfy" pass
            else
                cce_record mail.vrfy postconf 'disable_vrfy_command=yes' "$vrfy" fail
            fi
            ;;
        sendmail)
            local cf=/etc/mail/sendmail.cf opts lower
            if [[ ! -r $cf ]]; then
                cce_manual mail.expn_vrfy "$cf" '활성 Sendmail 설정 파일을 읽지 못했습니다.'
                return
            fi
            opts=$(awk -F= '/^[[:space:]]*O[[:space:]]+PrivacyOptions=/{print $2}' "$cf" | tail -n1)
            lower=$(tr '[:upper:]' '[:lower:]' <<< "$opts")
            if [[ $lower == *goaway* || ( $lower == *noexpn* && $lower == *novrfy* ) ]]; then
                cce_record mail.expn_vrfy "$cf" 'noexpn, novrfy 또는 goaway' "$opts" pass
            else
                cce_record mail.expn_vrfy "$cf" 'noexpn, novrfy 또는 goaway' "${opts:-미설정}" fail
            fi
            ;;
        *)
            cce_manual mail.expn_vrfy "$product" '이 메일 제품의 EXPN/VRFY 제한은 수동 확인이 필요합니다.'
            ;;
    esac
}

cce_run_check "$@"
