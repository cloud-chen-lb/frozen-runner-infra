# 共用資源腳本

從專案根目錄執行，先取得操作授權。確認 `global-env/env.sh` 的 `PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、`EXEC_IAM_ACCOUNT` 與 `01_share-resources/scripts/env/env.sh` 的 `PRIVATE_SERVICES_RANGE_CIDR` 及資源名稱。專案 ID 是實際目標；名稱僅用於資源命名。設定檔不放秘密值。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入設定供其他腳本使用，不單獨執行。 |
| `01_setup-exec-iam-account-role.sh` | 設定執行者共用資源佈建角色。 |
| `02_enable-apis.sh` | 啟用共用 API；須授權全部專案層級變更。 |
| `03_create-vpc.sh` | 建立或檢查共用 VPC。 |
| `04_create-private-services-access.sh` | 建立或檢查 Private Services Access。 |
| `99_remove-exec-iam-account-role.sh` | 撤銷執行者角色綁定，不刪除資源。 |

## 網路資源

先由具備服務啟用權限的授權管理員執行 `02`；其管理的全部 API 都必須納入授權。API 啟用後，由具備自訂角色建立／更新及專案 IAM 綁定權限的管理員執行 `01`，將角色授予 `EXEC_IAM_ACCOUNT`。管理員與執行者可以是不同帳號；不要為此授予執行者一般 IAM 管理權限。

```bash
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/01_setup-exec-iam-account-role.sh
bash 01_share-resources/scripts/03_create-vpc.sh
bash 01_share-resources/scripts/04_create-private-services-access.sh
```

主服務 subnet 與 NAT 依 [主服務流程](../02_main-app/README.md) 設定；資源漂移時停止處理。

## 健康監控

正式監控的首次設定、更新與撤權請見 [監控手冊](../04_monitor/README.md)。共用 API 腳本仍維持原有職責。

## 撤銷執行者權限

僅在完成需網路權限的操作後執行：

```bash
bash 01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```
