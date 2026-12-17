# frozen-runner-infra

這個 repo 是 `frozen-runner` 的 GCP infrastructure scripts repository，主要根據
[frozen-runner/cicd/prod/README.md](https://github.com/echox-project/frozen-runner/blob/main/cicd/prod/README.md)
建立與管理 GCP 資源和服務。

## 架構

```text
frozen-runner-infra/
├── global-env/                  # 共用 GCP project 與 region 設定
│   └── env.sh                   # 目前 active environment 設定
├── 01_cloudbuild/               # Cloud Build pipeline 基礎建設
│   ├── base/                    # API、IAM、GitHub connection/repository
│   │   ├── scripts/
│   │   │   ├── env/env.sh       # Cloud Build 專用 metadata
│   │   │   ├── 00_env.sh        # 載入共用與專用設定
│   │   │   ├── 01_setup-exec-iam-account-role.sh
│   │   │   ├── 02_enable-apis.sh
│   │   │   ├── 03_setup-cloud-build-iam.sh
│   │   │   └── 04_setup-github-connection.sh
│   │   └── README.md
│   ├── build-image/             # GAR 與 image build triggers
│   │   ├── scripts/
│   │   │   ├── 05_create-ci-trigger.sh
│   │   │   ├── 06_create-artifact-registry.sh
│   │   │   ├── 07_create-release-trigger.sh
│   │   │   ├── 08_run-release-trigger.sh
│   │   │   ├── 09_verify-images.sh
│   │   │   ├── 10_create-manual-release-trigger.sh
│   │   │   └── 11_run-manual-release-trigger.sh
│   │   └── README.md
│   └── deploy/                  # production deploy trigger 與 verification
│       ├── scripts/
│       ├── tests/scripts.sh
│       └── README.md
├── 01_share-resources/                  # VPC、subnet、Private Services Access、NAT
├── 02_main-app/                 # private PostgreSQL instance、database、users
├── 02_main-app/                 # runtime/deploy identities 與 secret metadata
├── 03_co-signer/                # Safeheron Co-Signer VM、KMS 與 IAM
│   ├── scripts/
│   │   ├── 00_env.sh           # 載入共用 active environment
│   │   ├── 01_setup-exec-iam-account-role.sh
│   │   ├── 02_create-cosigner-subnet.sh
│   │   ├── 03_create-mysql-instance.sh
│   │   ├── 04_create-cloud-kms-keyring.sh
│   │   ├── 05_create-merchant-cloud-kms.sh
│   │   ├── 06_create-mysql-database-user.sh
│   │   ├── 07_print-merchant-co-signer-env.sh
│   │   └── 08_create-vm.sh
│   └── README.md
└── README.md                   # Repo 架構與使用說明
```

### 共用環境設定

所有 infrastructure scripts 使用單一 active 設定檔：

```text
global-env/env.sh
```

至少需要設定：

```bash
PROJECT_NAME="frozen-runner"
GOOGLE_PROJECT_ID="YOUR_GCP_PROJECT_ID"
GOOGLE_PROJECT_REGION="YOUR_GCP_REGION"
```

切換 dev 或 prod 時，直接修改這份檔案中的 project 設定；scripts 不接受
`dev|prod` 參數。Cloud Build 專用的 connection/repository metadata 則放在：

```text
02_main-app/scripts/env/env.sh
```

## 共用建立順序

先確認 `global-env/env.sh` 的 `PROJECT_NAME`、`GOOGLE_PROJECT_ID`、
`GOOGLE_PROJECT_REGION`、`EXEC_IAM_ACCOUNT`。`GOOGLE_PROJECT_ID` 是所有
scripts 的實際 GCP project target；`PROJECT_NAME` 只用於 resource naming。
各 module 的 `scripts/env/env.sh` 只放必填的非機密設定，內容以 module
README 為準。

正式建立順序固定為：

1. [`01_share-resources/README.md`](01_share-resources/README.md)
2. [`02_main-app/README.md`](02_main-app/README.md)
3. [`03_co-signer/README.md`](03_co-signer/README.md)
4. [`04_monitor/README.md`](04_monitor/README.md)

完成 Main App 與 Co-Signer 後，依 [正式監控手冊](04_monitor/README.md) 建立監控：先準備選用的通知，再設定 Main App；商戶配對後設定共用及逐商戶監控。

反向撤銷 custom provisioning role 時先完成監控撤權，再處理 Co-Signer、main-app、
network，各執行對應的 `scripts/99_remove-exec-iam-account-role.sh`。這些
script 只移除 `EXEC_IAM_ACCOUNT` 的 provisioning role binding，不刪除
runtime/deploy identities 或已建立的資源；撤銷後可用 IAM policy 檢查確認只
留下 runtime/deploy service-account bindings。

### Cloud Build

先依 [`02_main-app/README.md`](02_main-app/README.md) 的實際順序執行
`00_env.sh` 載入設定、`01_setup-exec-iam-account-role.sh`、`02_enable-apis.sh`、
`03_setup-cloud-build-iam.sh`，以及需要時的
`04_setup-github-connection.sh`，建立必要 API、Cloud Build service account 與
GitHub connection/repository metadata。再閱讀
[`02_main-app/README.md`](02_main-app/README.md)，建立 GAR、
CI trigger、automatic `v*` release trigger，或手動指定如 `v0.1.0-pre` 的 image build
trigger。CI trigger 可用以下命令建立或確認：

```bash
bash 02_main-app/scripts/01_setup-exec-iam-account-role.sh
bash 02_main-app/scripts/02_enable-apis.sh
bash 02_main-app/scripts/03_setup-cloud-build-iam.sh
bash 02_main-app/scripts/04_setup-github-connection.sh \
  CONNECTION_NAME REPOSITORY_NAME \
  https://github.com/GITHUB_OWNER/GITHUB_REPOSITORY.git
  bash 02_main-app/scripts/06_create-ci-trigger.sh
```

Cloud Build image pipeline 只負責建立與 push app/migration image，不負責 Cloud Run
deploy、database migration 或 Co-Signer VM activation。

### Co-Signer

`03_co-signer/` 依 Safeheron 官方流程建立每個 Co-Signer 所需的 IAM、KMS 與 VM。執行
方式請看 [`03_co-signer/README.md`](03_co-signer/README.md)。Pairing Token、`.env`、
Safeheron activation 與 start/setup 不會寫入 Git 或由 Cloud Build 管理。

本計畫不建立或啟用 Co-Signer 資源；既有的
`03_co-signer/scripts/99_remove-exec-iam-account-role.sh` 仍可在需要時執行，
只撤銷既有 Co-Signer provisioning role binding。cleanup 不刪除未知人員的 roles，
也不建立 Co-Signer resource。

### Cleanup

以下只撤銷各 module 的 `EXEC_IAM_ACCOUNT` provisioning role binding，不刪除已建立
資源、不刪除 runtime/deploy service account，也不刪除未知人員的 roles：

```bash
bash 04_monitor/scripts/99_remove-exec-iam-account-role.sh
bash 03_co-signer/scripts/99_remove-exec-iam-account-role.sh
bash 02_main-app/scripts/99_remove-exec-iam-account-role.sh
bash 01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```

監控撤權的範圍與前置條件見 [監控手冊](04_monitor/README.md#撤銷執行者權限)。

### Local verification

這些命令只執行 local tests、shell syntax check、YAML parse 與 diff whitespace check，
不會宣稱或驗證 live GCP resource 已建立：

Main App 的測試命令見[主服務本機測試](docs/main-app/Testing.md)。

```bash
bash 01_share-resources/tests/scripts.sh
bash 01_share-resources/tests/monitoring-apis.sh
bash 03_co-signer/tests/scripts.sh
for test_script in 04_monitor/tests/*.sh; do
  bash "$test_script" || exit 1
done
node --test 04_monitor/tests/telegram-push.test.cjs
find 01_share-resources/scripts 03_co-signer/scripts 04_monitor/scripts \
  -type f -name '*.sh' -exec bash -c 'for script do bash -n "$script" || exit 1; done' _ {} +
ruby -e 'require "yaml"; ARGV.each { |path| YAML.load_file(path) }' \
  $(git ls-files '*.yaml' '*.yml')
git diff --check
```

在 sibling `frozen-runner` repo root 執行相同的 YAML parse 與 diff check：

```bash
ruby -e 'require "yaml"; ARGV.each { |path| YAML.load_file(path) }' \
  $(git ls-files '*.yaml' '*.yml')
git diff --check
```

## 安全邊界

- 不將 secret、Pairing Token、`.env` 或 service-account JSON key 寫入 repo。
- Runtime service account 與 Cloud Build service account 分開管理。
- GCP 資源建立前，確認 `global-env/env.sh` 指向正確 project，避免誤操作其他環境。
- Secret values、database passwords 與 secret versions 不提交、不放入 env、
  argv 或 Cloud Build substitutions；依各 module README 使用 stdin 或核准的
  Secret Manager 流程。
- 本 repo 的 local tests 只使用 mock `gcloud`/靜態檢查，不執行 live GCP、OAuth、
  trigger、image build、Cloud Run deploy 或 provisioning。
