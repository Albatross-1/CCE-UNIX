#!/usr/bin/env bash
# KISA U-46 일반 사용자의 메일 서비스 실행 방지
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='일반 사용자의 메일 서비스 실행 방지'
cce_criterion='일반 사용자의 메일 서비스 실행 제한 기준'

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
        cce_record mail.restrictqrun 'systemctl, ss' '메일 미사용 또는 일반 사용자 실행 제한' '메일 서비스 비활성' pass
        return
    fi
    local product
    product=$(cce_mail_product) || {
        cce_manual mail.product 'systemctl, ss' '실행 중인 메일 제품을 하나로 확인하지 못했습니다.'
        return
    }
    case $product in
        postfix)
            local val lower
            command -v postconf >/dev/null 2>&1 || {
                cce_manual mail.authorized_submit_users postconf '활성 Postfix 설정 조회에 실패했습니다.'
                return
            }
            val=$(cce_cmd postconf -h authorized_submit_users) || {
                cce_manual mail.authorized_submit_users postconf 'authorized_submit_users 조회에 실패했습니다.'
                return
            }
            lower=$(tr '[:upper:]' '[:lower:]' <<< "$val")
            if [[ -n $val ]] && ! grep -Eqi '(^|[,[:space:]])(static:)?anyone([,[:space:]]|$)' <<< "$lower"; then
                cce_record mail.authorized_submit_users postconf 'authorized_submit_users 제한' "$val" pass
            else
                cce_record mail.authorized_submit_users postconf 'authorized_submit_users 제한' "$val" fail
            fi
            ;;
        sendmail)
            local cf=/etc/mail/sendmail.cf opts
            if [[ ! -r $cf ]]; then
                cce_manual mail.restrictqrun "$cf" '활성 Sendmail 설정 파일을 읽지 못했습니다.'
                return
            fi
            opts=$(awk -F= '/^[[:space:]]*O[[:space:]]+PrivacyOptions=/{print $2}' "$cf" | tail -n1)
            if grep -qi 'restrictqrun' <<< "$opts"; then
                cce_record mail.restrictqrun "$cf" 'PrivacyOptions에 restrictqrun 포함' "$opts" pass
            else
                cce_record mail.restrictqrun "$cf" 'PrivacyOptions에 restrictqrun 포함' "${opts:-미설정}" fail
            fi
            ;;
        *)
            cce_manual mail.restrictqrun "$product" '이 메일 제품의 일반 사용자 큐 실행 제한은 수동 확인이 필요합니다.'
            ;;
    esac
}

cce_run_check "$@"
