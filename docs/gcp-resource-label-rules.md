# GCP 資源 Label 規則

這份文件說明如何用 Label 標記資源，供任何專案參考。這裡的 tag 是指 GCP 資源 Label，不是 Resource Manager Tag，也不是 Compute Engine 的 network tag。

Label 用來分類資源與歸屬帳單。它不能用來設定 IAM 條件或組織政策。

## 命名

每個資源最多加一組這類 Label：

```text
${PROJECT_NAME}=${資源類型}
```

- key 固定使用該專案環境設定中的 `PROJECT_NAME`，不要另編 key，也不要填 `tagKeys/` 編號。
- value 只表示資源類型，不包含專案名稱、環境名稱、區域或個別資源的完整名稱。
- `PROJECT_NAME` 與 value 都必須是合法的 Label 字串：以小寫字母開頭，只含小寫字母、數字、連字號與底線，長度 1 到 63。

例如專案名稱是 `sample-app` 時，一台 VM 的 Label 是 `sample-app=vm`。

## 已確認的資源類型

| value | 適用資源 |
| --- | --- |
| `vm` | Compute Engine VM |
| `ip` | 區域或全域固定 IP。建立指令不能直接加 Label，建立後再補上 |
| `kms` | Cloud KMS CryptoKey。key ring 不能加 |
| `secret` | Secret Manager 的 Secret |
| `pub-sub` | Pub/Sub topic，以及由 Eventarc 等方式建立的 subscription |
| `cloud-run-service` | Cloud Run service |
| `cloud-run-job` | Cloud Run job |
| `cloud-run-worker` | Cloud Run worker。沒有建立這類資源時保留名稱，不為了標記而新增資源 |
| `storage` | Persistent Disk，包含 VM 開機磁碟。不是 Cloud Storage bucket |
| `gcs` | Cloud Storage bucket |
| `service-directory-namespace` | Service Directory namespace |
| `eventarc` | Eventarc trigger |
| `artifact-registry` | Artifact Registry repository |

Cloud Run 必須帶用途，不能只寫 `cloud-run`。

## 不能加這種 Label 的資源

這些資源沒有一般資源 Label。不要改用 Resource Manager Tag、network tag、Cloud Build 的文字 tags，或通知管道自己的設定欄位來冒充。

- VPC、subnet、Cloud Router
- Cloud NAT
- VPC 防火牆規則
- Cloud KMS key ring
- 服務帳戶
- 自訂 IAM role
- Cloud Build trigger。它的 `tags` 只是文字註記，不是 key/value Label，也不進帳單
- Service Directory 的 service 與 endpoint
- Cloud Monitoring 通知管道。管道上的 `labels` 是頻道設定，不是資源 Label
- Cloud Monitoring Uptime Check
- Cloud Monitoring 告警政策。它只有 `userLabels`，不是同一套帳單 Label

不能加 Label 的資源，以資源名稱、所屬專案與區域辨識即可。
