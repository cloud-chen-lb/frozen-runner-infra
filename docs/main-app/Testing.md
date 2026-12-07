# 主服務本機測試

測試使用 mock `gcloud`，不會建立 live GCP 資源：

```bash
bash -n 02_main-app/scripts/*.sh
bash 02_main-app/tests/cloudbuild-tests.sh
bash 02_main-app/tests/cloudsql-scripts.sh
bash 02_main-app/tests/deploy-tests.sh
bash 02_main-app/tests/secrets-tests.sh
```
