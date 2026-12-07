#!/usr/bin/env bash
# Main App 的非機密設定。密碼與 Secret 值不得放在本檔。
# CLOUD_BUILD_CONNECTION_NAME 是既有 Cloud Build GitHub connection 名稱。
CLOUD_BUILD_CONNECTION_NAME="Github_Connect_Project"
# CLOUD_BUILD_REPOSITORY_NAME 是既有第二代 repository 名稱。
CLOUD_BUILD_REPOSITORY_NAME="echox-project-frozen-runner"

NETWORK_NAME="${PROJECT_NAME}-vpc"
MAIN_APP_SUBNET_NAME="${PROJECT_NAME}-main-app-subnet"
# Beta Main App 專用子網路的 IPv4 CIDR，須與既有網路配置一致。
MAIN_APP_SUBNET_CIDR="10.20.0.0/24"
# 依專案名稱推導 Main App 的 Router、固定出口 IP 與 NAT 名稱。
ROUTER_NAME="${PROJECT_NAME}-router"
EGRESS_IP_NAME="${PROJECT_NAME}-main-app-egress-ip"
NAT_NAME="${PROJECT_NAME}-main-app-nat"
APP_SERVICE_ACCOUNT_NAME="cb-${PROJECT_NAME}-mini"
MIGRATION_SERVICE_ACCOUNT_NAME="cb-${PROJECT_NAME}-migration"
DEPLOY_SERVICE_ACCOUNT_NAME="cb-${PROJECT_NAME}-deploy"
POSTGRES_INSTANCE_NAME="echox-beta-postgresql"
# 沿用正式站的 PostgreSQL 命名方式，不包含密碼。
POSTGRES_IDENTIFIER_PREFIX="${PROJECT_NAME//-/_}"
POSTGRES_DATABASE_NAME="${POSTGRES_IDENTIFIER_PREFIX}"
POSTGRES_APP_USER="${POSTGRES_IDENTIFIER_PREFIX}_app"
POSTGRES_MIGRATION_USER="${POSTGRES_IDENTIFIER_PREFIX}_migration"
APP_SECRET_MAPPING="APP_INTERNAL_ADMIN_PASSWORD=${PROJECT_NAME}-app-internal-admin-password:latest,APP_ALERT_API_BEARER_TOKEN=${PROJECT_NAME}-app-alert-api-bearer-token:latest,APP_DATA_ENCRYPTION_SECRET=${PROJECT_NAME}-app-data-encryption-secret:latest,APP_DATABASE_URL=${PROJECT_NAME}-app-database-url:latest,APP_MAILGUN_API_KEY=${PROJECT_NAME}-app-mailgun-api-key:latest"
MIGRATION_SECRET_MAPPING="APP_DATABASE_URL=${PROJECT_NAME}-migration-database-url:latest"
# 部署前須在此清單補上 Beta 實際的非機密值：
# APP_INTERNAL_ADMIN_USERNAME、APP_ALERT_API_IP_ALLOWLIST、APP_FROZEN_ALERT_BASE_URL、
# APP_MAIL_PROVIDER、APP_MAILGUN_DOMAIN、APP_MAILGUN_API_URL、APP_EMAIL_FROM。
# 不要在此填入密碼、token、API key 或資料庫連線字串。
APP_RUNTIME_ENV_VARS="NEXT_PUBLIC_APP_DEFAULT_LOCALE=zh-TW,"\
"NEXT_PUBLIC_APP_LOG_LEVEL=log,"\
"APP_INTERNAL_ADMIN_USERNAME=product@echox.io,"\
"APP_ALERT_API_IP_ALLOWLIST=18.182.103.63,"\
"APP_PUBLIC_BASE_URL=https://frozen-runner-beta.echox.io,"\
"APP_FROZEN_ALERT_BASE_URL=https://api.frozenalert.com,"\
"APP_MAIL_PROVIDER=mailgun,"\
"APP_MAILGUN_DOMAIN=mg.echox.app,"\
"APP_MAILGUN_API_URL=https://api.mailgun.net,"\
"APP_EMAIL_FROM=noreply@mg.echox.app"
MIGRATION_RUNTIME_ENV_VARS=""
APP_MIN_INSTANCE="0"
APP_MAX_INSTANCE="1"
APP_CPU="1"
APP_MEMORY="1Gi"
APP_TIMEOUT=""
APP_CONCURRENCY=""
APP_VPC_ARGS="--network=${NETWORK_NAME} --subnet=${MAIN_APP_SUBNET_NAME} --vpc-egress=all-traffic"
MIGRATION_VPC_ARGS="--network=${NETWORK_NAME} --subnet=${MAIN_APP_SUBNET_NAME} --vpc-egress=all-traffic"
