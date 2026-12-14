# Frozen Runner Beta｜GCP 資源管理與架構

- **環境：** Beta；應用程式專案 `echox-beta`（`822056449733`），主要區域 `asia-east1`。`node-sphere` 只列本系統依賴的 Beta 共用入口。
- **盤點日期：** 2026-12-14（台灣時間）。以 `gcloud` 唯讀查詢各服務的資源與關聯；未啟用 API、未讀取秘密值、未修改 GCP 資源。
- **範圍：** Frozen Runner Beta 的入口、執行環境、資料庫、部署、監控與通知。`echox-beta` 為共用專案，本清單不是整個專案的資產匯出，也不涵蓋 Prod。

## 架構圖

每一個 GCP 節點都對應下方一筆清單。虛線表示檢查、設定參照或基礎設施相依，不代表業務流量；訪客、Safeheron 和 Telegram 是外部系統。

```mermaid
flowchart TB
    browser["使用者／API 呼叫端"]
    safe["Safeheron"]
    telegram["Telegram"]

    subgraph ingress["共用 Beta HTTPS 入口 · node-sphere"]
        fr["beta-cloud-alb-forwarding-rule"] --> proxy["beta-cloud-alb-target-proxy"] --> url["beta-cloud-alb"]
        proxy -.-> cmap["beta-cert-map"] -.-> centry["frozen-runner-beta-echox-io-entry"] -.-> cert["glb-ssl"]
    end

    subgraph appstack["Main App 與資料 · echox-beta"]
        be["frozen-runner-beta-backend"] --> neg["frozen-runner-beta-neg"] --> app["frozen-runner-main-app"]
        migration["frozen-runner-db-migration"]
        sql["echox-beta-postgresql"]
        sn["frozen-runner-main-app-subnet"] --> nat["frozen-runner-main-app-nat"] --> natip["frozen-runner-main-app-egress-ip"]
        app -->|Cloud SQL 掛載| sql
        migration -->|Cloud SQL 掛載| sql
        app -->|Direct VPC egress| sn
        migration -->|Direct VPC egress| sn
    end

    subgraph cosigner["Echox Co-Signer · echox-beta"]
        vm["frozen-runner-echox-cosigner"] --> vmip["frozen-runner-echox-cosigner-ip"]
        vm -. KMS 授權 .-> key["frozen-runner-echox-cosigner-kms-key"]
    end

    subgraph monitor["健康檢查、告警與通知 · echox-beta"]
        ac["frozen-runner-main-app-health"] --> ap["frozen-runner-main-app-health-failure"]
        cc["frozen-runner-echox-cosigner-cosigner-health"] --> cp["frozen-runner-echox-cosigner-health-failure"]
        cc -. 私人 HTTP GET /check .-> sd["Service Directory service：frozen-runner-echox-cosigner"]
        sd --> ep["Service Directory endpoint：vm"]
        ap --> channel["frozen-runner-alert-channel-telegram"]
        cp --> channel
        channel --> topic["frozen-runner-alert-topic-telegram"] --> push["frozen-runner-telegram-push"] --> notifier["frozen-runner-telegram-notifier"]
    end

    browser -->|HTTPS| fr
    url -->|frozen-runner-beta.echox.io| be
    natip --> safe
    vmip --> safe
    ac -. HTTPS GET /api/health .-> fr
    ep -. 私人 TCP 9999 .-> vm
    notifier --> telegram
```

## 架構說明

1. **入口與資料庫。** `frozen-runner-beta.echox.io` 的 Host 規則位於 `node-sphere` 的共用 HTTPS 負載平衡器，經 `echox-beta` 的全域 backend 和區域 serverless NEG 進入 Main App。Cloud Run ingress 設為 `internal-and-cloud-load-balancing`。Main App 和 migration Job 都掛載共用 PostgreSQL 執行個體，清單中另列已存在的 `frozen_runner` 資料庫。兩者均採 Direct VPC egress，所有流量送入指定子網；Cloud NAT 提供固定網際網路出口。這不代表 Cloud SQL 連線經過 NAT，盤點未讀取資料庫連線 URL。
2. **Co-Signer。** 已確認 `echox` 商戶 VM 為 `RUNNING`，位於共用 `default` VPC，使用自己的開機磁碟和固定外部 IP。商戶服務帳戶對專屬 KMS 金鑰有加解密權限。依 [Beta Co-Signer 維運文件](../../../beta/03_co-signer/README.md)，Beta 採 VM 本機 MySQL，不配置外部 Cloud SQL MySQL；本次未登入 VM 驗證實際程序、配對或本機資料庫。
3. **監控與通知。** Main App 每 5 分鐘透過公開 HTTPS 檢查 `/api/health`；Co-Signer 每 5 分鐘透過 Service Directory 在 VPC 檢查 VM 的 HTTP `/check`（TCP `9999`），已核對 endpoint 與 VM 內部位址相符。兩條已啟用的告警政策都在事件開啟時通知，實際只接 Telegram：Cloud Monitoring → Pub/Sub → 驗證身分的 push subscription → Cloud Run notifier → Telegram。同專案雖有 Slack 管道，但這兩條政策沒有接它。本次確認的是接線設定，並未觸發測試告警或驗證 Telegram 實際收件。
4. **部署。** `frozen-runner-auto-deploy` 監聽應用程式儲存庫 `echox-project-frozen-runner` 的 `develop` 分支，建置設定檔為該儲存庫根目錄下的 `cicd/beta/cloudbuild-auto-deploy.yaml`。Main App、migration Job 與 Telegram notifier 分別使用同一個 Artifact Registry 儲存庫中的映像。

## Frozen Runner 專用資源

專用資源位於 `echox-beta`；區域資源位於 `asia-east1`。僅由 Frozen Runner 的模組或商戶共用的資源仍列在本節；跨系統、專案層級或由其他專案管理的相依另列於下節。兩份清單中標為「清單」或「上層」的 Console 連結可能不會直達單筆，請以第一欄的名稱或 ID 定位。

### 入口與 Main App

| 資源名稱 | 類型 | 用途／主要相依 | Google Cloud Console |
| --- | --- | --- | --- |
| `frozen-runner-beta-backend` | 全域 backend service | 連接共用 URL map 與 Frozen Runner serverless NEG | [後端清單](https://console.cloud.google.com/net-services/loadbalancing/list/backends?project=echox-beta) |
| `frozen-runner-beta-neg` | Serverless NEG | 將後端導向 `frozen-runner-main-app` | [NEG 清單](https://console.cloud.google.com/net-services/loadbalancing/neg/list?project=echox-beta) |
| `frozen-runner-main-app` | Cloud Run 服務 | 系統 Web／API 與 `/api/health`；掛載 PostgreSQL | [服務](https://console.cloud.google.com/run/detail/asia-east1/frozen-runner-main-app/metrics?project=echox-beta) |
| `frozen-runner-db-migration` | Cloud Run Job | 執行 PostgreSQL schema migration | [工作](https://console.cloud.google.com/run/jobs/details/asia-east1/frozen-runner-db-migration/executions?project=echox-beta) |
| `frozen_runner` | PostgreSQL 資料庫 | `echox-beta-postgresql` 內的 Frozen Runner 資料庫 | [上層資料庫清單](https://console.cloud.google.com/sql/instances/echox-beta-postgresql/databases?project=echox-beta) |
| `frozen-runner-vpc` | VPC | Main App 和 migration Job 的 Direct VPC egress 所屬網路 | [VPC](https://console.cloud.google.com/networking/networks/details/frozen-runner-vpc?project=echox-beta) |
| `frozen-runner-main-app-subnet` | 子網 | Main App 和 migration Job 的 Direct VPC egress 子網 | [子網](https://console.cloud.google.com/networking/subnetworks/details/asia-east1/frozen-runner-main-app-subnet?project=echox-beta) |
| `frozen-runner-router` | Cloud Router | 管理 `frozen-runner-main-app-nat` | [路由器清單](https://console.cloud.google.com/hybrid/routers/list?project=echox-beta) |
| `frozen-runner-main-app-nat` | Cloud NAT | 為上述子網提供固定公開出口 | [NAT 清單](https://console.cloud.google.com/net-services/nat/list?project=echox-beta) |
| `frozen-runner-main-app-egress-ip` | 區域固定外部 IP | 由上述 Cloud NAT 使用；更換前檢查外部 IP 允許清單 | [IP 清單](https://console.cloud.google.com/networking/addresses/list?project=echox-beta) |

### Co-Signer

| 資源名稱 | 類型 | 用途／主要相依 | Google Cloud Console |
| --- | --- | --- | --- |
| `frozen-runner-echox-cosigner` | Compute Engine VM | Echox 商戶 Co-Signer；`asia-east1-a`、`RUNNING` | [VM](https://console.cloud.google.com/compute/instancesDetail/zones/asia-east1-a/instances/frozen-runner-echox-cosigner?project=echox-beta) |
| `frozen-runner-echox-cosigner` | 開機磁碟 | `asia-east1-a`，掛載到同名 VM；可能包含本機資料 | [磁碟](https://console.cloud.google.com/compute/disksDetail/zones/asia-east1-a/disks/frozen-runner-echox-cosigner?project=echox-beta) |
| `frozen-runner-echox-cosigner-ip` | 區域固定外部 IP | Echox Co-Signer 的固定網際網路出口 | [IP 清單](https://console.cloud.google.com/networking/addresses/list?project=echox-beta) |
| `frozen-runner-echox-cosigner-health` | VPC 防火牆規則 | 允許私人健康檢查的 TCP `9999`，目標為商戶服務帳戶 | [規則](https://console.cloud.google.com/networking/firewalls/details/frozen-runner-echox-cosigner-health?project=echox-beta) |
| `frozen-runner-echox-ssh-ingress` | VPC 防火牆規則 | 已啟用的 TCP `22` 維運規則，目標為商戶服務帳戶；變更前核對來源與維運需求 | [規則](https://console.cloud.google.com/networking/firewalls/details/frozen-runner-echox-ssh-ingress?project=echox-beta) |
| `echox-cosigner-sa@echox-beta.iam.gserviceaccount.com` | 服務帳戶 | VM 身分，具商戶 KMS 加解密權限，也是上述防火牆規則的目標 | [帳戶](https://console.cloud.google.com/iam-admin/serviceaccounts/details/105397866400177884967?project=echox-beta) |
| `frozen-runner-kms` | KMS key ring | 存放 Co-Signer 金鑰 | [金鑰環清單](https://console.cloud.google.com/security/kms/keyrings?project=echox-beta) |
| `frozen-runner-echox-cosigner-kms-key` | KMS CryptoKey | Echox Co-Signer 加解密；主要版本為 `ENABLED` | [上層金鑰環清單](https://console.cloud.google.com/security/kms/keyrings?project=echox-beta) |

### 監控與通知

| 資源名稱 | 類型 | 用途／主要相依 | Google Cloud Console |
| --- | --- | --- | --- |
| `frozen-runner-main-app-health` | Uptime Check | Beta 公開 HTTPS `/api/health`；ID `frozen-runner-main-app-health-7_p_AjqrmtY` | [檢查](https://console.cloud.google.com/monitoring/uptime/frozen-runner-main-app-health-7_p_AjqrmtY?project=echox-beta) |
| `frozen-runner-echox-cosigner-cosigner-health` | 私人 Uptime Check | 經 Service Directory 查 Echox Co-Signer `/check`；ID `frozen-runner-echox-cosigner-cosigner-health-MlIbsYExWq0` | [檢查](https://console.cloud.google.com/monitoring/uptime/frozen-runner-echox-cosigner-cosigner-health-MlIbsYExWq0?project=echox-beta) |
| `frozen-runner-main-app-health-failure` | 告警政策 | Main App 健康檢查失敗告警；已啟用，接 Telegram 管道 | [政策](https://console.cloud.google.com/monitoring/alerting/policies/7841519586547144931?project=echox-beta) |
| `frozen-runner-echox-cosigner-health-failure` | 告警政策 | Echox Co-Signer 健康檢查失敗告警；已啟用，接 Telegram 管道 | [政策](https://console.cloud.google.com/monitoring/alerting/policies/18350258806710406241?project=echox-beta) |
| `frozen-runner-cosigner-monitoring` | Service Directory namespace | Beta Co-Signer 私人檢查的共用命名空間 | [命名空間清單](https://console.cloud.google.com/net-services/service-directory/namespaces?project=echox-beta) |
| `frozen-runner-echox-cosigner` | Service Directory service | Echox 商戶健康檢查的服務目標，位於上述命名空間 | [上層命名空間清單](https://console.cloud.google.com/net-services/service-directory/namespaces?project=echox-beta) |
| `vm` | Service Directory endpoint | 上述 service 下的端點，指向 VM 內部位址與 `9999` | [上層命名空間清單](https://console.cloud.google.com/net-services/service-directory/namespaces?project=echox-beta) |
| `frozen-runner-alert-channel-telegram` | Monitoring 通知管道（Pub/Sub） | ID `4760153866408304047`；兩條健康告警的通知管道 | [通知管道清單](https://console.cloud.google.com/monitoring/alerting/notifications?project=echox-beta) |
| `frozen-runner-alert-topic-telegram` | Pub/Sub topic | 接收 Cloud Monitoring 告警訊息 | [主題](https://console.cloud.google.com/cloudpubsub/topic/detail/frozen-runner-alert-topic-telegram?project=echox-beta) |
| `frozen-runner-telegram-push` | Pub/Sub push subscription | 以 `frozen-runner-monitor` 身分將訊息推送到通知服務 | [訂閱](https://console.cloud.google.com/cloudpubsub/subscription/detail/frozen-runner-telegram-push?project=echox-beta) |
| `frozen-runner-telegram-notifier` | Cloud Run 服務 | 接收 Pub/Sub 訊息並送至 Telegram，ingress 為 `internal` | [服務](https://console.cloud.google.com/run/detail/asia-east1/frozen-runner-telegram-notifier/metrics?project=echox-beta) |
| `frozen-runner-monitor@echox-beta.iam.gserviceaccount.com` | 服務帳戶 | Telegram 通知服務執行身分，也是 push 訂閱的 OIDC 身分 | [帳戶](https://console.cloud.google.com/iam-admin/serviceaccounts/details/115665846312802224492?project=echox-beta) |
| `echox-beta-frozen-runner-telegram-mon-source` | Cloud Storage bucket | Telegram notifier 的 Cloud Build 來源儲存區 | [Bucket](https://console.cloud.google.com/storage/browser/echox-beta-frozen-runner-telegram-mon-source?project=echox-beta) |
| `frozen-runner-telegram-bot-token` | Secret Manager Secret | 通知服務引用的 Bot token 容器；未讀取內容 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-telegram-bot-token/versions?project=echox-beta) |

### 部署與應用程式身分

| 資源名稱 | 類型 | 用途／主要相依 | Google Cloud Console |
| --- | --- | --- | --- |
| `frozen-runner-auto-deploy` | Cloud Build 觸發條件 | `develop` push 觸發 Beta 部署；使用 deploy 服務帳戶 | [觸發條件清單](https://console.cloud.google.com/cloud-build/triggers?project=echox-beta) |
| `echox-project-frozen-runner` | Cloud Build 儲存庫連線資源 | `frozen-runner-auto-deploy` 的原始碼來源 | [儲存庫與連線清單](https://console.cloud.google.com/cloud-build/repositories?project=echox-beta) |
| `frozen-runner-container-repository` | Artifact Registry Docker 儲存庫 | Main App、migration Job、Telegram notifier 映像 | [儲存庫](https://console.cloud.google.com/artifacts/docker/echox-beta/asia-east1/frozen-runner-container-repository?project=echox-beta) |
| `cb-frozen-runner-deploy@echox-beta.iam.gserviceaccount.com` | 服務帳戶 | Beta Cloud Build 部署身分 | [帳戶](https://console.cloud.google.com/iam-admin/serviceaccounts/details/110542724219554847910?project=echox-beta) |
| `cb-frozen-runner-mini@echox-beta.iam.gserviceaccount.com` | 服務帳戶 | Main App 執行身分 | [帳戶](https://console.cloud.google.com/iam-admin/serviceaccounts/details/101245725837035637524?project=echox-beta) |
| `cb-frozen-runner-migration@echox-beta.iam.gserviceaccount.com` | 服務帳戶 | migration Job 執行身分 | [帳戶](https://console.cloud.google.com/iam-admin/serviceaccounts/details/109384877277690452006?project=echox-beta) |
| `frozen-runner-app-alert-api-bearer-token` | Secret Manager Secret | Main App 告警 API 驗證用 token 容器 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-app-alert-api-bearer-token/versions?project=echox-beta) |
| `frozen-runner-app-data-encryption-secret` | Secret Manager Secret | Main App 資料加密設定 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-app-data-encryption-secret/versions?project=echox-beta) |
| `frozen-runner-app-database-url` | Secret Manager Secret | Main App 資料庫連線設定 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-app-database-url/versions?project=echox-beta) |
| `frozen-runner-app-internal-admin-password` | Secret Manager Secret | Main App 內部管理認證設定 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-app-internal-admin-password/versions?project=echox-beta) |
| `frozen-runner-app-mailgun-api-key` | Secret Manager Secret | Main App 寄信服務認證設定 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-app-mailgun-api-key/versions?project=echox-beta) |
| `frozen-runner-migration-database-url` | Secret Manager Secret | migration Job 專用資料庫連線設定 | [Secret](https://console.cloud.google.com/security/secret-manager/secret/frozen-runner-migration-database-url/versions?project=echox-beta) |

## 共用資源與跨專案相依

下列資源不是 Frozen Runner 可獨立調整的範圍。變更前須與資源管理者確認其他相依系統；屬於共用設施的專用子項目（例如 Beta 網域的憑證對應項目）也在此列出。

| 資源名稱 | 類型 | GCP 專案 | 用途／主要相依 | Google Cloud Console |
| --- | --- | --- | --- | --- |
| `echox-beta` | GCP 專案 | `echox-beta` | Frozen Runner Beta 與其他系統共用的執行專案 | [專案](https://console.cloud.google.com/home/dashboard?project=echox-beta) |
| `beta-cloud-alb-forwarding-rule` | 全域轉送規則 | `node-sphere` | 共用 HTTPS 入口，TCP 443 接到 HTTPS proxy | [清單](https://console.cloud.google.com/net-services/loadbalancing/list/loadBalancers?project=node-sphere) |
| `beta-cloud-alb-target-proxy` | 全域 HTTPS proxy | `node-sphere` | 套用共用憑證對應表後轉給 URL map | [上層負載平衡器](https://console.cloud.google.com/net-services/loadbalancing/details/http/beta-cloud-alb?project=node-sphere) |
| `beta-cloud-alb` | 全域 URL map | `node-sphere` | 共用路由表，將 Beta 網域路由到 Frozen Runner backend | [負載平衡器](https://console.cloud.google.com/net-services/loadbalancing/details/http/beta-cloud-alb?project=node-sphere) |
| `beta-cert-map` | 憑證對應表 | `node-sphere` | 提供共用 HTTPS proxy 的網域與憑證對應 | [清單](https://console.cloud.google.com/security/ccm/maps?project=node-sphere) |
| `frozen-runner-beta-echox-io-entry` | 憑證對應表項目 | `node-sphere` | 共用憑證對應表內的 Beta 專用項目，對應 `glb-ssl`，狀態 `ACTIVE` | [上層憑證對應表清單](https://console.cloud.google.com/security/ccm/maps?project=node-sphere) |
| `glb-ssl` | 受管 TLS 憑證 | `node-sphere` | 被 Beta 網域對應項目引用，狀態 `ACTIVE`；變更前查其他引用 | [憑證清單](https://console.cloud.google.com/security/ccm/list?project=node-sphere) |
| `echox-beta-postgresql` | Cloud SQL PostgreSQL | `echox-beta` | Main App 和 migration Job 掛載的共用執行個體，含其他系統資料庫 | [執行個體](https://console.cloud.google.com/sql/instances/echox-beta-postgresql/overview?project=echox-beta) |
| `default` | VPC | `echox-beta` | 承載 Echox Co-Signer 和其他工作負載 | [VPC](https://console.cloud.google.com/networking/networks/details/default?project=echox-beta) |
| `default` | 子網 | `echox-beta` | 共用 VPC 的 `asia-east1` 子網，承載 Co-Signer VM | [子網](https://console.cloud.google.com/networking/subnetworks/details/asia-east1/default?project=echox-beta) |
| `service-822056449733@gcp-sa-monitoring-notification.iam.gserviceaccount.com` | Google 管理的服務代理 | `echox-beta` | 專案層級身分；具私人檢查所需的 Service Directory 角色及通知 topic 發布權限 | [上層專案 IAM](https://console.cloud.google.com/iam-admin/iam?project=echox-beta) |
| `Github_Connect_Project` | Cloud Build GitHub 連線 | `echox-beta` | `echox-project-frozen-runner` 儲存庫連線的上層相依；變更前檢查同一連線下的其他儲存庫 | [儲存庫與連線清單](https://console.cloud.google.com/cloud-build/repositories?project=echox-beta) |

## 盤點限制與維護規則

- Cloud Asset API 在 `echox-beta` 未啟用，改用各服務的 `gcloud list`、`describe` 和必要的 `get-iam-policy` 唯讀查詢。未做全專案資源或 IAM 稽核；未列出的資源不能當成不存在。
- 負載平衡器的 Host 規則、憑證對應和 Cloud Run 後端已確認；權威 DNS 記錄歸屬、Safeheron 外部允許清單及 VM 內部設定未驗證。KMS 或其他項目如果只有名稱相似，須另查資源綁定，不能由名稱推論歸屬。
- **調整前：** 先以資源類型、專案、區域／可用區和實際名稱重新唯讀確認，核對使用量、配置引用、共用範圍與負責方。變更後更新架構圖、清單、盤點日期及未驗證事項。
- **移除前：** 除上述核對外，確認資料保留、備份或復原方式及變更批准；特別檢查 VM／磁碟／固定 IP、KMS、共用 PostgreSQL、告警政策和通知管道的相依。**停機、未畫在圖上、沒有近期流量，都不是刪除依據。** Agent 可據此提出建議，不可視本文件為操作授權。
- **操作手冊：** [Beta 維運入口](../../../beta/README.md)・[監控](../../../beta/04_monitor/README.md)・[資源 Label 規則](../../gcp-resource-label-rules.md)。維運手冊描述操作方式，不作為資源已部署的證據。
