IPC-2581 疊圖比對 V49.7｜正式版

使用方式
1. 解壓縮到新的資料夾，不要覆蓋或混放舊版檔案。
2. 執行 Start.cmd。app 是必要程式資料夾，請完整保留。
3. 選擇 Allegro 執行版本，上方加入 Final，下方加入 SI，按「開始疊圖」。

本包內容
Start.cmd：啟動程式。
Readme.txt：操作說明。
app：實際使用的程式、設定及內建自我檢查資料。
不附歷史報告、舊存證與獨立開發測試，無須執行 Test.cmd。
app 內少數 Tests 檔及 test_data 是執行時會使用的自我檢查，請勿刪除。

V49.1 新增：Final 已有 IPC 參考層時詢問是否覆蓋
- 例如拿上次疊好的成品當 Final。工具開啟 Final 工作副本後若發現 IPC_ 開頭的參考層，會在視窗內詢問：
  「刪除舊層並重疊」或「停止」。同一批次只問一次，後續 SI 沿用。
- 選擇覆蓋：只在工作副本刪除 MANUFACTURING 下 IPC_／IPC- 開頭的舊參考層（只刪圖形、不動零件；Allegro 確認該層已空才刪層），
  其他圖層不動，原始 Final 不會被修改。明細記錄在工作資料夾的 ipc_cleared.txt。
- 舊層若無法完全清空（例如有零件圖形在該層上），會停止並說明是哪一層。

V49 新增：SolderMask／PasteMask／Silkscreen 檢查與匯出
- 依 Film 成員判定 SI 的 SolderMask、PasteMask、Silkscreen 底片（TOP／BOTTOM 各一張）。
  Component、ASM 底片不視為絲印。同一類有多張候選時依名稱判定，仍無法唯一判定則列出、不納入。
- 免開 SI（17.4／24.1／25.1）：判定出的非銅層一併寫入 Mapping 檔匯出，類別名稱取自所選
  Allegro 安裝的 Mapping 範本，不自行猜測。PasteMask 一律匯出為 SolderPaste 類別、
  Silkscreen 一律匯出為 Silkscreen 類別。無法確認類別或 Film 設定不在範圍內時，改走原流程。
- 原流程：17.4／24.1／25.1 同樣以 Mapping 檔匯出（V49.6 起）；17.2 依 SI 原本的 Film 設定匯出，只檢查並提醒。
- 每張 SI 核對 XML：每張非銅層 Film 要有對應層、類別正確、有圖形；
  例如 PasteMask 被勾成 SolderMask、Silkscreen 被勾成 Misc Fab，會在訊息區提醒到 SI 修正。
- 匯入後確認非銅層也出現在 IPC 參考層（黃色）。
- 非銅層的問題只提醒，不影響銅層疊圖與成品輸出。結果記錄在工作資料夾的 noncopper_check.tsv。

沿用 V48 的功能
Final 在上、SI 多檔清單在下，標籤可選填。
17.4／24.1／25.1 預設優先免開 SI；未通過檢查會記錄原因並改走原流程。
執行 17.2 維持原流程。原流程仍失敗則停止。
取消、來源變動、子程序狀態異常等無法安全交接情況會停止。
Final 仍需開板匯入；SI 黃色、Final 原色與存檔重開檢查均保留。
原流程對照預設關閉，位於「進階診斷」。
Film 缺漏／多張候選會列出相關銅層與名稱，不自動新增缺少的 Film。
紅色差異顯示仍暫緩。

版本說明
V49.7：免開 SI 放寬 Film 出圖選項（Film mirrored、Rotation、Offset、Draw missing pad apertures、Use aperture rotation、Draw holes only、Vector based pad behavior）；原流程本來就以相同選項匯出，放寬只讓更多 SI 走較快的免開 SI。Plot mode 負片仍走原流程。
V49.6：原流程（17.4／24.1／25.1）也改用 Mapping 檔匯出，SI 的 Film 沒設 IPC 類別或勾錯，SolderMask／PasteMask／Silkscreen 仍以正確類別匯出；17.2 維持依 SI 原設定只檢查提醒。免開 SI 接受未勾選「Vector based pad behavior」的 Film。
V49.5 修正部分電腦一開 Allegro 就關閉：改以完整路徑載入 overlay.il（原本只寫檔名，部分電腦的 Allegro 不會在目前資料夾找檔案）；仍無法載入時會明確提示。
V49.4 修正 V49.3 的嚴重錯誤：V49.3 清除舊 IPC 參考層時會誤刪 Final 本身的圖形（V49.3 的成品請勿使用）。V49.4 只刪除「本身圖層就是該 IPC 參考層」的物件，其他圖層的物件一律不動；ipc_cleared.txt 另記錄被排除的數量。
V49.3（已撤回）覆蓋時改為資料庫與圖層選取兩種方式一起找出舊 IPC 參考層的圖形（只選線、shape、文字等圖形，不選零件），刪除後由 Allegro 確認該層已空才刪層；刪不掉時在 ipc_clear_diag.txt 記錄剩下的物件類型。
V49.2 修正覆蓋時舊 IPC 參考層的清除：改由板子資料庫列出圖形逐一刪除並確認清空，ipc_cleared.txt 記錄實際刪除數量；17.4 實測確認非銅層匯出與覆蓋流程。
V49.1 新增 Final 已有 IPC 參考層時詢問覆蓋。
V49 新增非銅層（SolderMask／PasteMask／Silkscreen）判定、免開 SI 匯出與 XML／匯入核對；銅層流程未變。
已完成非銅層判定規則以兩組實際 Film 參數離線驗證。
此版本尚未在 Windows／Allegro 實際啟動，不能視為四版本皆已實測通過。
特別需要實測：本機 Mapping 範本的非銅層類別名稱、非銅層匯入後的位置與名稱、覆蓋時舊 IPC 參考層的刪除。
若執行異常，請保留並提供本批 IPC2581_work 工作紀錄。
