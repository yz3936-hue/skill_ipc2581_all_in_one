# IPC-2581 疊圖比對（skill_ipc2581_all_in_one）

把 SI 提供的 BRD 以 IPC-2581 匯入 Final BRD，成為 `ipc_` 開頭的黃色參考層，直接在 Final 上比對 SI 走線。
Final 一張、SI 可一次加入多張（DDR／PCIe／NAND），整批自動處理；只動工作副本，原始 SI 與 Final 不變。

## 下載最新版

**最新正式版：V49.7** → [releases/IPC2581_Overlay_v49_7.zip](releases/IPC2581_Overlay_v49_7.zip)

> ⚠️ **V49.3 已撤回**：覆蓋舊 IPC 參考層時會誤刪 Final 本身的圖形。用 V49.3「刪除舊層並重疊」產出的成品請勿使用，請刪除後用 V49.4 重跑（原始 Final 檔未受影響）。

V49.7：免開 SI 放寬 Film 出圖選項。V49.6：原流程也用 Mapping 檔匯出非銅層。V49.5：修正部分電腦一開 Allegro 就關閉。V49.4：覆蓋時只刪除真正位於舊 IPC 參考層上的圖形。V49.1：Final 已有 IPC 參考層時詢問是否覆蓋。V49：新增 SolderMask／PasteMask／Silkscreen 的判定、匯出與核對（見下方版本紀錄）。
舊版 V49.6：[zip](releases/IPC2581_Overlay_v49_6.zip)　V49.5：[zip](releases/IPC2581_Overlay_v49_5.zip)　V49.4：[zip](releases/IPC2581_Overlay_v49_4.zip)　V49.2：[zip](releases/IPC2581_Overlay_v49_2.zip)　V49.1：[zip](releases/IPC2581_Overlay_v49_1.zip)　V49：[zip](releases/IPC2581_Overlay_v49.zip)　V48.1：[zip](releases/IPC2581_Overlay_v48_1.zip)／[7z](releases/IPC2581_Overlay_v48_1.7z)

在 GitHub 網頁點上面的連結，再按右上角的「Download raw file」（下載圖示）即可下載。
解壓後請先看裡面的 `Readme.txt`。

## 快速使用

1. 解壓到新的資料夾（例如 `C:/skill/IPC2581_Overlay_v49_7`），不要覆蓋或混放舊版
2. 執行 `Start.cmd`（`app` 資料夾是必要程式，請完整保留）
3. 選 Allegro 執行版本（17.2／17.4／24.1／25.1），沒自動找到時按「指定程式」選 `allegro.exe`
4. 上方加入 Final，下方加入 SI（標籤選填），按「開始疊圖」

成品放在 Final 同一個資料夾，檔名為 `<Final>_final+<SI>_<標籤>.brd`，同名時自動加 `_2`、`_3`。
工作紀錄在 Final 旁的 `IPC2581_work`，回報問題時請一併提供。

## 資料夾說明

| 位置 | 內容 |
|---|---|
| `releases/` | 每一版的壓縮檔，下載這裡的就好 |
| `src/` | 最新版的原始檔（與壓縮檔內容相同），方便在網頁上直接看內容與每版差異 |
| `docs/` | 簡報與介面示意圖 |

## 簡報

- [組內功能介紹與使用教學](docs/IPC2581_Overlay_team_intro.pptx)
- [主管簡報：導入效益說明](docs/IPC2581_Overlay_manager_brief.pptx)

## 介面示意（V49.4）

![IPC-2581 疊圖比對 V49.4 示意圖](docs/IPC2581_Overlay_v49_4_mockup.png)

## 版本紀錄

| 版本 | 重點 |
|---|---|
| V49.7 | 免開 SI 放寬 Film 出圖選項：Film mirrored、Rotation（0/90/180/270）、Offset、Draw missing pad apertures、Use aperture rotation、Draw holes only、Vector based pad behavior 皆接受。依據：原流程重建 Film 時這些選項原樣保留，兩條流程匯出時選項相同，舊檢查只擋住較快的路徑。Plot mode 負片、已有 IPC 分類文字仍走原流程；未知數值仍退回原流程 |
| V49.6 | 實測發現 SI 的 Film 全部未設 IPC 類別時，原流程匯不出非銅層（0／6）。原流程（17.4／24.1／25.1）改以 Mapping 檔匯出：銅層取自 Editor 修正後記錄，非銅層類別取自本機範本；無法使用時維持依 SI 設定匯出並提醒，17.2 不變。免開 SI 接受「Vector based pad behavior」勾或不勾（此選項影響 Gerber pad 畫法），其他設定檢查不變 |
| V49.5 | 修正部分電腦一開 Allegro 就關閉：同事電腦的 Allegro 不會在目前資料夾找 SKILL 檔，`load("overlay.il")` 失敗後腳本一路執行到 exit。改以 Editor 工作資料夾組出完整路徑載入，其他輸出檔也改用完整路徑；仍載入失敗時記錄 overlay_load_failed.txt 並明確提示 |
| V49.4 | 修正 V49.3：圖形選取不再使用 invisible 選項，且只刪除「本身圖層就是該 IPC 參考層」的物件（線段以所屬線判斷），其他圖層一律不動；ipc_cleared.txt 增加 ignored_other_layers 欄 |
| V49.3（已撤回） | 加入 invisible 選項造成全板選取，誤刪 Final 本身圖形；請勿使用此版成品 |
| V49.3 原始說明 | V49.2 實測：舊 IPC 層有圖形時資料庫方式找不到，Allegro 拒絕刪層而安全停止。改為資料庫＋只顯示該層的圖形選取（線、shape、segment、figure、文字，不選零件）一起刪除，再由 Allegro 確認已空才刪層；刪不掉時在 ipc_clear_diag.txt 記錄剩下的物件類型 |
| V49.2 | 覆蓋時改由板子資料庫列出舊 IPC 參考層上的圖形逐一刪除，確認清空才刪層（V49.1 用畫面選取，在批次中選不到圖形，清空檢查沒有作用）；ipc_cleared.txt 記錄實際刪除數量 |
| V49.1 | Final 已有 IPC 參考層時，在視窗內詢問「刪除舊層並重疊」或「停止」（同批次只問一次）；只在工作副本刪除 MANUFACTURING 下 IPC_ 開頭的舊參考層，先刪圖形、確認清空才刪層，明細記錄於 ipc_cleared.txt |
| V49 | 新增 SolderMask／PasteMask／Silkscreen：依 Film 成員判定底片；免開 SI 時一併寫入 Mapping 匯出（類別取自本機 Mapping 範本）；核對 XML 類別與圖形（例如 PasteMask 被勾成 SolderMask 會提醒）；匯入後確認出現在 IPC 參考層。非銅層問題只提醒，不影響銅層疊圖 |
| V48.1 | 精簡發行檔案、整理啟動位置（Start.cmd + app）、更新版本標記；疊圖邏輯沿用 V48 |
| V47–V48 | 依本次輸入判斷是否可走免開 SI；Final 在上、SI 多檔清單在下 |
| V40–V43 | 免開 SI 快速路徑：直接讀 SI 銅層清單與 Film 參數後匯出，未通過改走原流程 |
| V38–V39 | 銅層清單獨立核對；修正前先記錄 Film 設定 |
| V35 | 改為命令列批次匯入（ipc2581_in），不再操作 IPC2581 In 視窗 |

V48.1 以前的版本節點整理自程式內的版本註記，舊版壓縮檔未收錄。

## 環境與狀態

Windows、Allegro PCB Editor 17.2／17.4／24.1／25.1、Windows PowerShell 5.1。
**實測（2026-12-07，Allegro 17.4，免開 SI）：** V49.1 非銅層 6 張底片匯出、XML 類別核對、匯入為黃色參考層皆正常；覆蓋舊 IPC 參考層的流程可完成。
**V49.4 實測（2026-12-07，Allegro 17.4，免開 SI）：** 以已疊過圖的成品（28 MB，含 19 個舊 IPC 層、約 6 萬個圖形）當 Final 選擇覆蓋：每層只刪除該層自己的圖形（其他圖層略過數 0、Allegro 無刪除警告）；清除後 Final 回到 12,283,692 bytes（原 Final 12,283,676 bytes），重疊後成品 28,206,172 bytes，與第一次疊圖成品相同；非銅層 6/6 通過。
**V49.7 實測（2026-12-10，Allegro 17.4）：** 一張 Film 全部未設 IPC 類別、內層未勾 Vector based pad behavior 的 SI（V49.5 走原流程，非銅層 0／6）改走免開 SI；6 張非銅層以正確類別匯出（SOLDERMASK／PASTEMASK／SILKSCREEN），核對 6／6 通過，成品多出 6 個非銅層黃色參考層；Final 原色未變。同一張 SI 關閉「優先免開 SI」改走原流程（新的 Mapping 檔匯出）：同樣 6／6 通過，匯入與成品 .brd 大小與免開 SI 完全相同（17,983,640／17,983,588 bytes），XML 只差 54 bytes。
V49.2 實測：舊 IPC 層為空時可清除。V49.3 實測發現誤刪 Final 圖形，已撤回。24.1／25.1／17.2 尚待實測。
