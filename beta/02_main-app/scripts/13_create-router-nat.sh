#!/usr/bin/env bash
# 用途：建立或驗證主應用程式 VPC 的 Cloud Router、固定外部 IP 與手動 NAT。
# 流程：驗證設定，逐一檢查 router、egress IP、NAT 的完整合約，不符即停止。
# 重要變數：ROUTER_NAME、EGRESS_IP_NAME、NAT_NAME、MAIN_APP_SUBNET_NAME；資源影響：建立上述網路資源。
# 安全/驗證限制：NAT 僅指定主 app subnet 且使用固定 IP；不會自動修正既有 NAT 漂移。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

label_new_egress_ip() {
  local resource
  # 建立指令不支援 Label；只對剛預留成功的新 IP 設定帳單 Label。
  gcloud compute addresses update "$EGRESS_IP_NAME" --region="$GOOGLE_PROJECT_REGION" \
    --project="$GOOGLE_PROJECT_ID" --update-labels="${PROJECT_NAME}=ip"
  # 唯讀確認新 IP 的帳單 Label，不修改資源。
  resource="$(gcloud compute addresses describe "$EGRESS_IP_NAME" \
    --region="$GOOGLE_PROJECT_REGION" --project="$GOOGLE_PROJECT_ID" --format='json(labels)')"
  jq -e --arg key "$PROJECT_NAME" '.labels[$key] == "ip"' <<<"$resource" >/dev/null || {
    printf '無法確認固定出口 IP 的 %s Label。\n' "$PROJECT_NAME" >&2; return 1
  }
}

if [[ "${BETA_STRICT_PROFILE:-}" == 1 ]]; then
  source "${SCRIPT_DIR}/../../beta/02_main-app/scripts/lib/strict.sh"
  tag_value="$(beta_resolve_project_tag)"
  if beta_needs_create router; then
    # 在 Beta VPC 建立 Main App Router，不修改既有 Router。
    gcloud compute routers create "${ROUTER_NAME}" --network="${NETWORK_NAME}" --region="${GOOGLE_PROJECT_REGION}" \
      --description="Beta Main App 對外連線使用的 Cloud Router。" --project="${GOOGLE_PROJECT_ID}" || { printf 'Router 建立結果待確認，不會自動回滾\n' >&2; exit 1; }
  fi
  beta_check router after >/dev/null
  beta_tag_network_resource routers "$ROUTER_NAME" "$tag_value"
  if beta_needs_create ip; then
    # 預留 Beta Main App NAT 的區域 IPv4，可能產生費用。
    gcloud compute addresses create "${EGRESS_IP_NAME}" --region="${GOOGLE_PROJECT_REGION}" \
      --description="Beta Main App Cloud NAT 專用固定外部 IP。" --project="${GOOGLE_PROJECT_ID}" || { printf 'IP 建立結果待確認，不會自動回滾\n' >&2; exit 1; }
    label_new_egress_ip
  fi
  beta_check ip after >/dev/null
  beta_tag_network_resource addresses "$EGRESS_IP_NAME" "$tag_value"
  if beta_needs_create nat; then
    # 為 Beta Main App subnet 建立固定 IP NAT，可能產生費用。
    gcloud compute routers nats create "${NAT_NAME}" --router="${ROUTER_NAME}" --region="${GOOGLE_PROJECT_REGION}" \
      --nat-external-ip-pool="${EGRESS_IP_NAME}" --nat-custom-subnet-ip-ranges="${MAIN_APP_SUBNET_NAME}:ALL" --project="${GOOGLE_PROJECT_ID}" || { printf 'NAT 建立結果待確認，不會自動回滾\n' >&2; exit 1; }
  fi
  beta_check nat after >/dev/null
  exit 0
fi
source "${SCRIPT_DIR}/00_env.sh"

valid_cidr() {
  local cidr octet
  cidr="$1"
  [[ "${cidr}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])$ ]] || return 1
  IFS=. read -r -a octets <<<"${cidr%/*}"
  for octet in "${octets[@]}"; do (( octet <= 255 )) || return 1; done
  [[ "${cidr#*/}" -ge 1 ]]
}

if ! valid_cidr "${MAIN_APP_SUBNET_CIDR}" || [[ ! "${GOOGLE_PROJECT_REGION}" =~ ^[a-z][a-z0-9-]*[0-9]$ ]]; then
  printf 'Invalid main-app subnet CIDR or region\n' >&2
  exit 1
fi

router_description=''
# 唯讀查詢 ${GOOGLE_PROJECT_ID} 的 Cloud Router 設定，不修改資源。
if router_description="$(gcloud compute routers describe "${ROUTER_NAME}" \
  --region="${GOOGLE_PROJECT_REGION}" --project="${GOOGLE_PROJECT_ID}" 2>/dev/null)"; then
  if ! grep -Fq "${NETWORK_NAME}" <<<"${router_description}" || \
    ! grep -Fq "${GOOGLE_PROJECT_REGION}" <<<"${router_description}"; then
    printf 'Drift: %s router contract does not match\n' "${ROUTER_NAME}" >&2
    exit 1
  fi
else
  # 在 ${GOOGLE_PROJECT_ID} 新增 Cloud Router。
  gcloud compute routers create "${ROUTER_NAME}" --network="${NETWORK_NAME}" \
    --region="${GOOGLE_PROJECT_REGION}" \
    --description="主應用程式對外連線使用的 Cloud Router。" \
    --project="${GOOGLE_PROJECT_ID}"
fi

ip_description=''
# 唯讀查詢 ${GOOGLE_PROJECT_ID} 的固定外部 IP，不修改資源。
if ip_description="$(gcloud compute addresses describe "${EGRESS_IP_NAME}" \
  --region="${GOOGLE_PROJECT_REGION}" --project="${GOOGLE_PROJECT_ID}" 2>/dev/null)"; then
  if ! grep -Eq '^status:[[:space:]]*(RESERVED|IN_USE)$' <<<"${ip_description}" || \
    ! grep -Eq '^addressType:[[:space:]]*EXTERNAL$' <<<"${ip_description}" || \
    ! grep -Eq "^region:[[:space:]].*/regions/${GOOGLE_PROJECT_REGION}$" <<<"${ip_description}"; then
    printf 'Drift: %s address contract does not match\n' "${EGRESS_IP_NAME}" >&2
    exit 1
  fi
else
  # 在 ${GOOGLE_PROJECT_ID} 新增固定外部 IP。
  gcloud compute addresses create "${EGRESS_IP_NAME}" --region="${GOOGLE_PROJECT_REGION}" \
    --description="主應用程式 Cloud NAT 使用的固定外部 IP。" \
    --project="${GOOGLE_PROJECT_ID}"
  label_new_egress_ip
fi

nat_description=''
# 唯讀查詢 ${GOOGLE_PROJECT_ID} 的 Cloud NAT 設定，不修改資源。
if nat_description="$(gcloud compute routers nats describe "${NAT_NAME}" \
  --router="${ROUTER_NAME}" --region="${GOOGLE_PROJECT_REGION}" \
  --project="${GOOGLE_PROJECT_ID}" 2>/dev/null)"; then
  nat_ip_lines="$(grep -Ec "^-[[:space:]].*/addresses/[^[:space:]]+$" <<<"${nat_description}" || true)"
  nat_subnet_lines="$(grep -Ec '^- name:[[:space:]].*/subnetworks/[^[:space:]]+$' <<<"${nat_description}" || true)"
  if ! grep -Eq '^natIpAllocateOption:[[:space:]]*MANUAL_ONLY$' <<<"${nat_description}" || \
    ! grep -Eq '^sourceSubnetworkIpRangesToNat:[[:space:]]*LIST_OF_SUBNETWORKS$' <<<"${nat_description}" || \
    [[ "${nat_ip_lines}" -ne 1 ]] || \
    ! grep -Eq "^-[[:space:]].*/addresses/${EGRESS_IP_NAME}$" <<<"${nat_description}" || \
    [[ "${nat_subnet_lines}" -ne 1 ]] || \
    ! grep -Eq "^-[[:space:]]name:[[:space:]].*/subnetworks/${MAIN_APP_SUBNET_NAME}$" <<<"${nat_description}" || \
    ! grep -Eq '^  sourceIpRangesToNat:[[:space:]]*$' <<<"${nat_description}" || \
    ! grep -Eq '^  - ALL$' <<<"${nat_description}"; then
    printf 'Drift: %s NAT contract does not match\n' "${NAT_NAME}" >&2
    exit 1
  fi
else
  # 在 ${GOOGLE_PROJECT_ID} 新增 Cloud NAT。
  gcloud compute routers nats create "${NAT_NAME}" --router="${ROUTER_NAME}" \
    --region="${GOOGLE_PROJECT_REGION}" \
    --nat-external-ip-pool="${EGRESS_IP_NAME}" \
    --nat-custom-subnet-ip-ranges="${MAIN_APP_SUBNET_NAME}:ALL" \
    --project="${GOOGLE_PROJECT_ID}"
fi
