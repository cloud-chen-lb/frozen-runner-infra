# 主應用程式網路設定，值均為非秘密資料；由 00_env.sh 驗證後供 VPC、subnet、
# Private Services Access、Cloud Router/NAT 腳本使用。CIDR 為「網路位址/前綴長度」，
# 需填入尚未與既有 VPC 資源重疊的私有 IPv4 網段；變更既有 CIDR 前須確認相容性。
# MAIN_APP_SUBNET_CIDR 是主應用程式 subnet 的 IPv4 CIDR，格式為例如 10.20.0.0/24。
MAIN_APP_SUBNET_CIDR="10.20.0.0/24"
# COSIGNER_SUBNET_CIDR 是 Co-Signer VM subnet 的 IPv4 CIDR，格式為例如 10.40.0.0/24。
COSIGNER_SUBNET_CIDR="10.40.0.0/24"
# PRIVATE_SERVICES_RANGE_CIDR 是 Cloud SQL Private Services Access 保留範圍的 IPv4 CIDR，格式為例如 10.30.0.0/16。
PRIVATE_SERVICES_RANGE_CIDR="10.30.0.0/16"

# NETWORK_NAME 是 custom-mode VPC 名稱；格式為 GCP 資源名稱，通常由 PROJECT_NAME 加上 -vpc 產生。
NETWORK_NAME="${PROJECT_NAME}-vpc"
# MAIN_APP_SUBNET_NAME 是主應用程式 subnet 名稱；由 PROJECT_NAME 加上 -main-app-subnet 產生。
MAIN_APP_SUBNET_NAME="${PROJECT_NAME}-main-app-subnet"
# COSIGNER_SUBNET_NAME 是 Co-Signer VM subnet 名稱；由 PROJECT_NAME 加上 -cosigner-subnet 產生。
COSIGNER_SUBNET_NAME="${PROJECT_NAME}-cosigner-subnet"
# PRIVATE_SERVICES_RANGE_NAME 是 Private Services Access 保留範圍名稱；由 PROJECT_NAME 加上 -private-services-range 產生。
PRIVATE_SERVICES_RANGE_NAME="${PROJECT_NAME}-private-services-range"
# ROUTER_NAME 是 Cloud Router 名稱；由 PROJECT_NAME 加上 -router 產生，供主應用程式 Cloud NAT 使用。
ROUTER_NAME="${PROJECT_NAME}-router"
# EGRESS_IP_NAME 是主應用程式 Cloud NAT 固定出口 IP 的保留名稱；由 PROJECT_NAME 加上 -main-app-egress-ip 產生。
EGRESS_IP_NAME="${PROJECT_NAME}-main-app-egress-ip"
# NAT_NAME 是主應用程式 Cloud NAT 名稱；由 PROJECT_NAME 加上 -main-app-nat 產生。
NAT_NAME="${PROJECT_NAME}-main-app-nat"

# 共用監控通知設定：Telegram Bot Token 由 Secret Manager 提供；Slack 06 互動輸入 Token，07 不需要 Token。
# 已驗證後填 projects/專案ID或編號/notificationChannels/數字；24、商戶 12 等使用。留空無法接上 Slack，改值會變更目標；這是資源名稱，非 token。
MONITORING_SLACK_CHANNEL="projects/frozen-runner-production/notificationChannels/2736037223606780792"
# 首次建立及測試前填含開頭 # 的 Slack 頻道名稱，例如 '#ops-alerts'；06 與 07 使用。留空或改名會使查找失敗；不是 token。
MONITORING_SLACK_CHANNEL_NAME="frozen-runner-alerts"
# 首次佈建前填 projects/專案ID/topics/主題，供 05 首次建立使用；24 與 Co-Signer 監控執行前會核對既有主題，留空或不符則停止。只修改此設定不會改變線上資源；這是資源名稱，非 token。
MONITORING_TELEGRAM_TOPIC=""
# 05 建立後填 projects/專案ID或編號/notificationChannels/數字；24 與商戶 12 使用。留空無法接上 Telegram，改值會變更目標；非 token。
MONITORING_TELEGRAM_CHANNEL=""
# 接上 Main App 前填同專案唯一、完全相符的既有告警政策顯示名稱；24 用它查找政策，並檢查接收流量的 Telegram 轉送修訂版本。
# 修訂版本必須先依核准流程實際手動發布並包含該名稱；只改此設定不會更新線上資源。留空或不符時 24 停止；此名稱不是憑證。
MONITORING_MAIN_APP_POLICY_NAME=""
# 首次佈建前填 Telegram 數字 chat ID（群組可為負數）；05 用於部署，24 在有填寫時比對線上設定。
# 留空無法首次佈建；只修改此處不會變更線上收件目標，須依核准流程實際發布；不要填 Bot Token。
TELEGRAM_CHAT_ID=""
# 首次佈建前填 Secret Manager 的 secret 名稱，不是 token 內容；05 用於部署，24 在有填寫時比對線上設定。
# 留空無法首次佈建；只修改此處不會切換線上 secret，須依核准流程實際發布。
TELEGRAM_TOKEN_SECRET=""
# 首次佈建前填 Secret Manager 固定數字版本；05 用於部署，24 在有填寫時比對線上設定。
# 留空無法首次佈建；只修改此處不會切換線上版本，須依核准流程實際發布；此處不是 token 內容。
TELEGRAM_TOKEN_SECRET_VERSION=""
