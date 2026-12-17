# 共用資源

> 共用基礎設施以 [模組 README](../../01_share-resources/README.md) 為準；正式監控依 [監控手冊](../../04_monitor/README.md) 操作。

本 module 建立主系統使用的 VPC、Private Services Access、Cloud
Router 與 Cloud NAT。所有指令都以 `global-env/env.sh` 的
`GOOGLE_PROJECT_ID` 為 GCP project target；`PROJECT_NAME` 只用於 resource
naming。

## 設定

先確認 repo root 的 `global-env/env.sh` 已設定非機密的
`PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、
`EXEC_IAM_ACCOUNT`。再確認 `scripts/env/env.sh` 的非機密設定：

- `PRIVATE_SERVICES_RANGE_CIDR`
- 其餘 `*_NAME` 由 `PROJECT_NAME` 組成，不要改成另一個 project 的名稱。

## 建立

由 repo root 依序執行。每支 script 都會先載入並驗證 env：

```bash
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/01_setup-exec-iam-account-role.sh
bash 01_share-resources/scripts/03_create-vpc.sh
bash 01_share-resources/scripts/04_create-private-services-access.sh
```

這些 scripts 會檢查既有資源契約與 drift；不符合時停止，不會直接覆寫。主服務 subnet 與 NAT 須依 [主服務網路流程](../../02_main-app/README.md#一次性基礎設施) 先執行 `12_create-main-app-subnet.sh`，再執行 `13_create-router-nat.sh`。

## 撤銷

完成所有需要 network 權限的操作後，撤銷本 module 給執行者的 custom role：

```bash
bash 01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```

此 script 只移除 `NetworkProvisioningOperator` 對
`EXEC_IAM_ACCOUNT` 的 project binding，不移除 VPC、subnet、NAT 或 runtime
service account。

## 共用健康監控

正式監控唯一入口為 [04_monitor 手冊](../../04_monitor/README.md)。先完成 Main App 與 Co-Signer 基礎設施，再依需求建立 Slack 或 Telegram 通知；Main App 使用 `09` 建立健康檢查及告警，選用 `10`／`11` 附加管道。商戶配對後先執行共用 `12`，每商戶執行 `13`，選用 `14`／`15` 附加管道。`09` 與 `13` 不接管道。

更新既有 Telegram notifier 使用 `18`，只更新映像及流量；政策說明使用 `17`。撤銷監控執行者權限使用 `99`。各步驟的權限、前置條件與限制以正式手冊為準。

### 舊資源人工退場

由授權人員依資源 ID 判定既有資源可沿用或需退役，確認新接線及通知後另行人工退場。setup 與 attach 不會移除舊管道，也不會自動刪除資源。正式端到端驗收及退場須另行授權；不要為測試中斷正式服務。
