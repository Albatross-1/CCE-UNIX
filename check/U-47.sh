#!/usr/bin/env bash
# KISA U-47 스팸 메일 릴레이 제한
set -uo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/load.sh" result linux net || exit 2


readonly cce_title='스팸 메일 릴레이 제한'
cce_criterion='외부 메일 릴레이 제한 기준'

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
        cce_record mail.relay 'systemctl, ss' '메일 미사용 또는 릴레이 제한' '메일 서비스 비활성' pass
        return
    fi
    local product
    product=$(cce_mail_product) || {
        cce_manual mail.product 'systemctl, ss' '실행 중인 메일 제품을 하나로 확인하지 못했습니다.'
        return
    }
    case $product in
        postfix)
            local relay recip nets combined lower prefix allowed_prefix external_nets
            command -v postconf >/dev/null 2>&1 || {
                cce_manual mail.relay postconf '활성 Postfix 릴레이 설정 조회에 실패했습니다.'
                return
            }
            relay=$(cce_cmd postconf -h smtpd_relay_restrictions) || {
                cce_manual mail.relay postconf 'smtpd_relay_restrictions 조회에 실패했습니다.'
                return
            }
            recip=$(cce_cmd postconf -h smtpd_recipient_restrictions) || {
                cce_manual mail.relay postconf 'smtpd_recipient_restrictions 조회에 실패했습니다.'
                return
            }
            nets=$(cce_cmd postconf -h mynetworks) || {
                cce_manual mail.relay postconf 'mynetworks 조회에 실패했습니다.'
                return
            }
            combined="$relay $recip"
            lower=$(tr '[:upper:]' '[:lower:]' <<< "$combined")
            if ! grep -q 'reject_unauth_destination' <<< "$lower"; then
                cce_record mail.relay postconf 'reject_unauth_destination 적용' "$combined" fail
            elif grep -Eqi '(^|[,[:space:]])(0\.0\.0\.0/0|::/0|\[::\]/0)([,[:space:]]|$)' <<< "$nets"; then
                cce_record mail.relay postconf '허용 네트워크에 전체 IPv4/IPv6 범위 없음' "mynetworks=$nets" fail
            else
                prefix=${lower%%reject_unauth_destination*}
                if grep -Eqi '(^|[,[:space:]])permit([,[:space:]]|$)' <<< "$prefix"; then
                    cce_record mail.relay postconf '무조건 permit이 relay 거부보다 앞서지 않음' "$combined" fail
                else
                    allowed_prefix=$(sed -e 's/permit_mynetworks//g' \
                        -e 's/permit_sasl_authenticated//g' <<< "$prefix" | tr -d ',[:space:]')
                    if [[ -n $allowed_prefix ]]; then
                        cce_manual mail.relay postconf \
                            "relay 거부 앞의 추가 restriction을 확인해야 합니다: $allowed_prefix"
                    elif [[ $lower == *permit_mynetworks* ]]; then
                        external_nets=$(sed -E \
                            -e 's/127\.0\.0\.0\/8//g' \
                            -e 's/\[::1\]\/128//g' \
                            -e 's/::1\/128//g' <<< "$nets" | tr -d ',[:space:]')
                        if [[ -n $external_nets ]]; then
                            cce_manual mail.relay postconf \
                                "mynetworks=$nets; 업무상 승인된 중계 네트워크인지 확인하세요."
                        else
                            cce_record mail.relay postconf 'reject_unauth_destination 및 루프백만 허용' \
                                "mynetworks=$nets relay=$relay" pass
                        fi
                    else
                        cce_record mail.relay postconf 'reject_unauth_destination 및 인증된 relay' \
                            "mynetworks=$nets relay=$relay" pass
                    fi
                fi
            fi
            ;;
        sendmail)
            if [[ ! -r /etc/mail/sendmail.cf ]]; then
                cce_manual mail.relay /etc/mail/sendmail.cf '활성 Sendmail 설정 파일을 읽지 못했습니다.'
            elif grep -qi 'promiscuous_relay' /etc/mail/sendmail.cf; then
                cce_record mail.relay /etc/mail/sendmail.cf 'promiscuous_relay 미사용' 'promiscuous_relay 발견' fail
            else
                cce_manual mail.relay '/etc/mail/sendmail.cf, /etc/mail/access' \
                    'Sendmail의 유효 access DB와 relay 허용 대상을 승인 목록과 대조해야 합니다.'
            fi
            ;;
        *)
            cce_manual mail.relay "$product" '이 메일 제품의 유효 relay 정책은 수동 확인이 필요합니다.'
            ;;
    esac
}

cce_run_check "$@"
