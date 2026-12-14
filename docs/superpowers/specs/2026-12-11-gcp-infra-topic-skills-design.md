# gcp-infra 主題技能設計

## 目的

把可重複使用的 GCP 腳本規則放進 `gcp-infra`，並依 `frontend-c` 的分主題方式組織。根目錄 `SKILL.md` 只做路由。規則放在各主題 `SKILL.md`。為什麼這樣定，放在 `references/docs/`。不建 checker，也不建 `references/rules/`。

這份規格取代 `docs/superpowers/plans/2026-12-11-beta-monitor-build-resource-iam.md` 任務 2 對技能的寫法。服務帳戶不再以「有證據即可授專案級」為規則。

## 結構

```text
.opencode/skills/gcp-infra/
  SKILL.md
  script-responsibility/SKILL.md
  identity-and-access/SKILL.md
  script-layout/SKILL.md
  safe-rerun/SKILL.md
  resource-metadata/SKILL.md
  gcloud-contract/SKILL.md
  operator-contract/SKILL.md
  references/docs/README.md
  references/docs/<同上主題>.md
```

寫任何腳本都先讀 `script-responsibility`。碰到帳戶或授權再讀 `identity-and-access`。其餘依任務讀，不一次讀完。下層主題只能補充或收緊職責，不得默默放寬。

## 腳本職責

腳本依設定組合 `gcloud`，建立或更新這次要的資源，然後停止。它不是稽核或政策驗證系統，也不替操作人員決定設定夠不夠。

要做：推導名稱與明確範圍；不存在就建立，能更新就更新，不能更新就說明並繼續，不刪除重建；只接上這次需要的身分、權限與資源連接；查詢或操作錯誤要顯示並停止，不能當成不存在；失敗不自動刪除已建立資源，並回報做到哪；不讀、不印、不建立秘密值。

不做：格式檢查、設定漂移比對、身分核對、部署後狀態稽核；不因可選設定沒填而拒絕建立；不自動擴權，也不自動回滾。

## 兩種身分

`EXEC_IAM_ACCOUNT` 是跑腳本的人。可以授予專案範圍的資源權限，讓他建立、更新、連接這次要的資源。專案級對這個帳戶是允許的，不必先證明無法縮到單一資源。授的是這次佈建事先需要的權限，不是失敗後補上的權限。寫明授了什麼、撤權時移除什麼。只有需求明確包含 exec account 或暫時權限時，才使用暫時權限生命週期。`99` 只撤這次建立且已核准撤銷的 binding，包含這次加上的 service account user 與 token creator。不刪資源或服務帳戶，也不撤其他人或其他用途的角色。

服務帳戶是資源建立後實際運作的身分。能小就小，但不因此拆成多個服務帳戶。一個帳戶可以操作本腳本建立的多個資源。它只能操作本腳本建立的資源，不得把服務帳戶的角色授在整個專案。能寫入日誌不等於需要讀取日誌或其他資料。

建立與授權可以分屬兩支腳本。授權腳本只能把服務帳戶綁到先前腳本已經建立的那個具體資源，並寫明建立者。不得因為授權腳本自己沒建立該資源，就改授整個專案，或綁到這組腳本沒建立的資源。無法綁到該具體資源時停止並說明，不自動升權。這條不適用於執行者帳戶。

Google 管理的服務代理只授予該 API 必要的角色。這不能用來把我們建立的服務帳戶升到專案級。

## 其餘主題

- `script-layout`：擁有者範圍、編號、一階段一腳本、環境設定自給自足、可選路徑可跳過、共用資源只建一次、入口動詞與目標一致。
- `safe-rerun`：用退出狀態與可辨識的 Not Found 判斷不存在；結果不明或清理失敗時先查，不直接重跑。不重複職責主題的建立與刪除原則。
- `resource-metadata`：由 `project_name`、服務與用途推導名稱；支援描述就填用途與範圍；Label 合併，不支援就不加。不收專案 Label 對照表。
- `gcloud-contract`：每條指令緊鄰註解、明確 project 與 region／location／global、不依賴本機設定、不印秘密。這是目標規範，不宣稱現有腳本都已遵守。
- `operator-contract`：文件列出執行者、前置條件、副作用、可略過步驟，以及非顯而易見的影響。會寫入或刪除的測試入口必須揭露。撤權能不能刪資源以身分主題為準。

## 不寫進技能

Label key／value 清單、區域、商戶代號、這次的角色組合、Telegram／Slack 的 token 步驟、某個環境不能從零佈建，都不進主題。Beta 裡服務帳戶的專案級日誌或整個儲存庫寫入是現況，不是以後要複製的規則。
