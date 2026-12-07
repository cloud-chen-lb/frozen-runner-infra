# 建立新Merchant流程

## 設定 FrozenAlert

1. 到 frozen-runner 建立新商戶 取得 <merchant-id>
* 注意 <merchant-id> 不是商戶代碼 進入編輯商戶 複製網址列的 merchant-id 會以 `merchant-` 開頭

2. 請 frozen-alert 開一組新的商戶，提供

- frozen runner 服務的固定ip位址

正式站固定 `34.80.1.28`
測試站固定 `35.221.155.211`

- hook url

正式站：
https://frozen-runner.uupay.website/api/alerts/frozenalert/watchlist/<merchant-id>

測試站：
https://frozen-runner-beta.echox.io/api/alerts/frozenalert/watchlist/<merchant-id>

3. 取得 API Key 和 Hook Secret 後 編輯商戶 FrozenAlert 資訊並測試

## 建立和準備 Co-Signer

1. 建立 `scripts/env/env-merchant-<merchant>.sh`，例如：

```bash
# echox 商戶 Co-Signer VM 的非機密設定；由建立 VM 與 KMS key 的腳本載入。
# VM_ZONE 是 VM 所在的 Compute Engine zone；格式為 zone 名稱，必須與 GOOGLE_PROJECT_REGION 同區域，例如 asia-east1-a。
VM_ZONE="asia-east1-a"
# VM_MACHINE_TYPE 是 VM 機器類型；格式為 Compute Engine machine type 名稱，例如 e2-medium。
VM_MACHINE_TYPE="e2-medium"
# VM_VPC_NETWORK 是 VM 使用的 subnet 名稱；格式為 GCP subnet 資源名稱，應填該商戶 Co-Signer subnet。
VM_VPC_NETWORK="${PROJECT_NAME}-cosigner-subnet"
# VM_SSH_SOURCE_CIDR 限制可以連線到 VM 的來源 IP 範圍；格式為 CIDR
VM_SSH_SOURCE_CIDR="122.116.23.174/32"
```

2. 建立 co-signer 環境

```sh
# 建立KMS
./03_co-signer/scripts/05_create-merchant-cloud-kms.sh MERCHANT_SLUG

# 建立MySQL資料庫使用者，執行以後會問 mysql 使用者密碼
./03_co-signer/scripts/06_create-mysql-database-user.sh MERCHANT_SLUG

# 建立VM
./03_co-signer/scripts/08_create-vm.sh MERCHANT_SLUG
```

需要 SSH 安裝時，確認來源 CIDR 後，將本機 SSH 公鑰放到 VM；詳見 [臨時 SSH 流程](../../03_co-signer/README.md#安裝時的臨時-ssh)。

```sh
./03_co-signer/scripts/09_add-vm-ssh-key.sh MERCHANT_SLUG
```

3. 安裝 co-signer

登入 [safeheron console](https://console.safeheron.com/application/api-cosigner)

去GCE看 剛剛建立的VM ip
然後 ssh 進去該VM

`遠端`

```sh
# 這邊的username是本機的 .ssh/id_rsa.pub 出來的 09_add-vm-ssh-key.sh 會把此公鑰上傳到VM上
ssh USERNAME@VM_IP

# 建立目錄
mkdir -p ~/safeheron && cd ~/safeheron

# 下載 co-signer，連結在 https://console.safeheron.com/application/api-cosigner 替換掉 {URL}
curl -fo cosigner "{URL}"

# 增加co-signer執行權限
chmod +x cosigner

# 安裝環境
sudo ./cosigner setup
```

完成連線及 Co-Signer 安裝後，在本機移除臨時 SSH 公鑰與防火牆規則：

```sh
./03_co-signer/scripts/10_remove-vm-ssh-key.sh MERCHANT_SLUG
```

先到這邊為主，接下來整理要給對方設定Safeheron的值

** 記得要設定 新co-signer新的ip到逃跑的負載平衡白名單

## 整理要給對方的值

需要:

- API Public Key

```sh
# 產生私鑰
openssl genpkey -out api_private.pem -algorithm RSA -pkeyopt rsa_keygen_bits:4096

# 從私鑰產生公鑰
openssl rsa -in api_private.pem -out api_public.pem -pubout

# 顯示公鑰
cat ./api_public.pem
```

- frozen runner 服務的固定ip位址

正式站固定 `34.80.1.28`

- Co-Signer Public Key

```sh
# 產生私鑰
openssl genpkey -out callback_handler_private.pem -algorithm RSA -pkeyopt rsa_keygen_bits:4096

# 從私鑰產生公鑰
openssl rsa -in callback_handler_private.pem -out callback_handler_public.pem -pubout

# 顯示公鑰
cat ./callback_handler_public.pem
```

- Co-Signer 的固定ip位址

提供 `08_create-vm.sh` 建立的VM IP

- Co-Signer Callback URL

根據一開始獲得的 <merchant-id> 組合成 callback
https://frozen-runner.echox.io/api/safeheron/co-signer/callback/<merchant-id>

## 等待對方提供後 (未完善)

1. 啟動 co-signer

用 script 取得設定檔案

`本地`

```sh
./03_co-signer/scripts/07_print-merchant-co-signer-env.sh MERCHANT_SLUG
```

將 {MYSQL-PASSWORD} 換成 06_create-mysql-database-user.sh 中使用的 MySQL 使用者密碼

`遠端`

```sh
# 建立設定檔案
nano .env
```

## 啟動

```sh
# 正式 co-singer
sudo ./cosigner start

# 測試 co-singer
sudo ./cosigner start --enable-mysql
```

```sh
# 取得激活碼
sudo ./cosigner view-activation-code

# 取得簽署公鑰
sudo ./cosigner export-public-key
```

2. 去 frozen-runner 設定商戶 Safeheron

## 商戶健康監控

監控腳本已有離線實作，但尚未在 GCP 驗證；**未取得明確正式環境操作授權前不得部署**。
腳本可能建立部分資源後停止，詳見 [README](../../03_co-signer/README.md)。

1. 取得授權後，先由管理員依 [Slack 設定手冊](../monitoring/SlackMonitoring.md) 設定並測試
   共用通知管道，將完整資源名稱填入 `01_share-resources/scripts/env/env.sh`；共用監控前置資源預計
   只設定一次。另依 [Telegram 手冊](../monitoring/TelegramMonitoring.md) 建立 Bot、Secret、執行
   有效 IAM 預檢；首次建立獲准後依序執行共用 API → Telegram `05` → 填入 `05` 輸出的
   Telegram 管道名稱 → `11`，再執行下列商戶 `12`。
2. 獲准部署且商戶 VM 建立及 Co-Signer 安裝、配對、啟用完成後，才以
   該商戶 slug 執行商戶監控設定。部署前確認 `/check` 可由 VM 私人 IP 存取；不可
   將 TCP 9999 對公網開放。預期防火牆僅允許 `35.199.192.0/19` 來源，並以該 VM
   實際 service account 限定目標及 `tcp:9999`。
   將 `MERCHANT_SLUG` 換成實際商戶 slug，執行 `bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG`。
3. 每商戶獨立檢查 HTTP 200 和 JSON `$.status` 字串 `UP`；每五分鐘檢查、
   逾時 10 秒，至少兩個來源失敗持續五分鐘才開啟通知。來源標籤及政策仍待驗證，
   實際通知時間受排程影響，不保證五分鐘內送達，也不設定恢復通知。

VM 刪除重建可能改變私人 IP；endpoint 不符時腳本停止而非自動覆寫。先確認
商戶、VM 私人 IP、網路及 endpoint，經授權手動更新 endpoint，再重新驗證私人連線
與檢查。故障排查與安全限制見 [監控手冊](MonitoringOperations.md#co-signer-健康監控)
及 [Slack 手冊](../monitoring/SlackMonitoring.md)；測試通知不代表完整告警驗證，模擬故障或停用正式 Co-Signer 須事先
明確核准。
