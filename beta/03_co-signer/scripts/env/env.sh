# ROLE_ID 是專案自訂 IAM role 的識別字；格式為 IAM role ID，供建立與比對 role 使用。
ROLE_ID="SafeheronCoSignerBuilderRole"
# ROLE_TITLE 是 IAM role 顯示名稱；格式為人類可讀的文字標題。
ROLE_TITLE="Safeheron Co-Signer 建置操作員"
# ROLE_DESCRIPTION 是 IAM role 說明；格式為人類可讀的文字，描述此 role 的用途。
ROLE_DESCRIPTION="建立 Safeheron Co-Signer 服務所需的權限"
# KMS_KEYRING 是 Co-Signer 共用 Cloud KMS keyring 名稱；格式為 GCP 資源名稱，由 PROJECT_NAME 加上 -kms 產生。
KMS_KEYRING="${PROJECT_NAME}-kms"
