# 主服務本機測試

測試使用 mock `gcloud`，不會建立 live GCP 資源：

```bash
find 02_main-app/scripts -type f -name '*.sh' \
  -exec bash -c 'for script do bash -n "$script" || exit 1; done' _ {} +
bash 02_main-app/tests/cloudbuild-tests.sh
bash 02_main-app/tests/cloudsql-scripts.sh
bash 02_main-app/tests/deploy-tests.sh
bash 02_main-app/tests/secrets-tests.sh
```
