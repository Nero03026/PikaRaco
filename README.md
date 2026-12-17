# PikaRaco（ピカラコ）

> *Keep it pikapika. Tiny paws, tidy Mac.*

PikaRaco 是一款以 **Swift 6 / SwiftUI** 打造的原生 macOS 清理與系統監控工具。它的設計原則很簡單：**先預覽、再清理，而且預設只移至垃圾桶**。任何清理都可以從垃圾桶還原，不會執行不可逆的 `rm -rf`。

- 系統需求：macOS 14 Sonoma 以上
- 架構：Universal（Apple Silicon 與 Intel）
- 介面語言：繁體中文

---

## 功能一覽

### 總覽
- 一鍵「智慧掃描」，同時檢查系統快取、開發者暫存、背景登入項目與已安裝軟體。
- 即時顯示 CPU、記憶體與垃圾桶大小，並提醒開啟「完全磁碟取用權限」。

### 系統與快取清理
- 掃描 `~/Library/Caches` 中的應用程式快取，以及 Chrome、Edge、Brave、Firefox、Arc、Opera 的瀏覽器快取。
- 也會掃描應用程式日誌、當機報告、視窗還原狀態（Saved Application State）與 Apple Mail 下載的附件副本。
- 每個項目都標示安全等級：**安全**、**建議確認**或**謹慎清理**。風險較高的項目預設不勾選，每項都可以在 Finder 中檢視。

### 開發者清理
- Xcode：`DerivedData`、`Archives`、`iOS DeviceSupport`、`CoreSimulator` 快取。
- 套件管理器：Homebrew、npm、Yarn、pnpm、Bun、pip、uv、Poetry、CocoaPods、SwiftPM、Cargo、Go Build、Gradle。
- Docker Desktop 的 `Docker.raw` 只顯示大小，不能直接刪除。App 提供 `docker system prune -a` 指令讓你自行執行，以免誤刪容器與 Volume 資料。

### 登入項目與背景活動
- 掃描 `~/Library/LaunchAgents`、`/Library/LaunchAgents`、`/Library/LaunchDaemons` 與 `/Library/PrivilegedHelperTools`。
- 自動比對已安裝軟體，辨識出軟體已移除或執行檔遺失的**孤立殘留**，並依情況建議「可以安全移除」、「沒在用可移除」或「建議保留」。
- 顯示每個背景服務的執行狀態與 CPU、記憶體用量，也可以暫停或啟動服務（例如 Homebrew 開發服務）。
- 偵測卡在 macOS 背景項目資料庫（BTM）的「幽靈項目」，並可透過 `sfltool resetbtm` 重建資料庫。

### 解除安裝軟體
- 掃描 `/Applications` 與 `~/Applications` 中的第三方應用程式。
- 自動找出 `~/Library` 底下的關聯殘留檔，包括 `Application Support`、`Caches`、`Preferences`、`Containers`、`Logs`、`Saved Application State`、`WebKit` 等。
- 支援批次解除安裝。正在執行的軟體會先被關閉，再移至垃圾桶。

### 預設開啟軟體
- 依類別檢視各副檔名目前的預設開啟程式，類別包括程式碼與文字、文件與電子書、影片、音訊、圖片與設計、壓縮檔。
- 可以加入自訂副檔名，也可以一次把整個類別改成同一個 App 開啟。

### 空間透鏡與大檔案
- 以視覺化方式呈現資料夾的空間比例，雙擊可以逐層往下探索。
- 依最小檔案大小（50 MB 到 1 GB 以上）與久未存取天數（30 天到 1 年以上）篩選大型舊檔案。

### 重複檔案掃描
- 用三階段比對兼顧速度與準確度：**檔案大小分組 → 頭尾 64 KB 特徵雜湊 → 完整串流 SHA-256**。
- 支援「智慧保留最新」與「保留最舊」。每組重複檔案至少保留一份，不會全部被刪除。Hardlink 不會被誤判為重複檔案。

### 效能最佳化與監控
- 即時顯示 CPU 負載趨勢、記憶體組成（Active / Wired / Compressed / Free）、Swap、磁碟容量與已開機時間。
- 列出最耗 CPU 與記憶體的處理程序，可以「安全關閉」或「強制結束」。系統核心處理程序會被鎖定保護，無法結束。
- 偵測持續高 CPU 或記憶體壓力緊繃時會顯示警示。
- 可執行 `/usr/sbin/purge` 釋放非活動的磁碟快取，需要管理員授權。
- 記錄本次所有清理操作，每一筆都可以一鍵「在垃圾桶中顯示」以便還原。

### 選單列小工具
- 常駐 macOS 選單列，顯示磁碟使用率與高負載警示，可以快速查看系統狀態、開啟主視窗或垃圾桶。

---

## 安全設計

PikaRaco 把「不誤刪」放在第一位：

1. **預設全部移至垃圾桶**：所有清理都透過 `FileManager.trashItem` 執行，不使用 `removeItem`、`unlink` 或 `rm`。需要管理員權限的項目也只是移入你的垃圾桶。
2. **清理前強制預覽**：每次清理前都會列出完整檔案清單與總大小，確認後才會執行。
3. **受保護路徑**：程式碼中直接寫死封鎖 `/System`、`/usr`、`/bin`、`/etc`、`/Applications`、`~`、`~/Desktop`、`~/Documents`、`~/Downloads`、`~/Library/Keychains` 等路徑。比對時不分大小寫、會忽略結尾斜線，並解析 symlink 與 `/private` 別名，無法用其他寫法繞過。
4. **嚴格的管理員白名單**：需要提權時，只允許處理 `/Applications` 中第一層的第三方 `.app`，以及 `/Library/LaunchAgents`、`/Library/LaunchDaemons`、`/Library/PrivilegedHelperTools` 底下的非 Apple 項目。`com.apple.*` 一律拒絕。
5. **以測試驗證**：上述規則都有屬性測試（property-based test）與回歸測試把關。這些測試使用固定亂數種子，結果可以重現。

---

## 安裝與建置

### 方式一：打包成 `.app` 或 `.dmg`（推薦）

```bash
# 建置 Universal 版 .app（輸出到 build/PikaRaco.app）
./scripts/build_app.sh
open build/PikaRaco.app

# 開發時只建置本機架構，速度較快
UNIVERSAL=0 ./scripts/build_app.sh

# 打包成可分發的 .dmg 與 .zip（含 Applications 捷徑與 SHA-256 校驗檔）
./scripts/package_dmg.sh
open build/dist/PikaRaco-<版本>-Universal.dmg
```

版本號取自 `Resources/Info.plist` 的 `CFBundleShortVersionString`。

打包時可以設定以下環境變數：

| 變數 | 說明 |
| --- | --- |
| `UNIVERSAL=0` | 只建置本機架構 |
| `DEVELOPER_ID` | 使用 Developer ID 簽章並啟用 Hardened Runtime。未設定時使用 ad-hoc 簽章 |
| `NOTARY_PROFILE` | `notarytool` 的 keychain profile，需搭配 `DEVELOPER_ID`，用來送出 Apple 公證 |
| `SKIP_APP_BUILD=1` | 打包 DMG 時沿用已建置的 `.app` |

### 方式二：使用 SwiftPM

```bash
swift run PikaRaco    # 直接執行（未打包，所以沒有 App 圖示）
swift test            # 執行全部測試
swift test --filter SafeFileOperationsTests   # 只執行單一測試套件
```

### 方式三：使用 Xcode

在 Xcode 直接開啟 `Package.swift`，即可開發、除錯與執行。

---

## 權限說明

### 完全磁碟取用權限
若要完整讀取垃圾桶大小、Safari 與 Mail 快取或部分受保護的資料夾，請到 **系統設定 → 隱私權與安全性 → 完全磁碟取用權限** 加入 `PikaRaco.app`。App 內有按鈕可以直接開啟這個設定頁。

### 管理員授權
以下操作會跳出系統密碼或 Touch ID 視窗：
- 移除系統層級的背景服務或 `/Applications` 中的軟體
- 執行 `purge` 釋放磁碟快取
- 重建 BTM 資料庫

如果取消授權，該操作會被略過，不影響其他項目。

---

## 專案結構

```
Sources/
├── PikaRacoCore/     # 核心邏輯：掃描、檔案操作、行程與系統監控（可獨立測試）
│   ├── Models/
│   └── Services/
└── PikaRaco/         # SwiftUI 介面
    ├── ViewModels/   # AppState：全域狀態與統一的清理流程
    ├── Views/
    └── Theme/
Tests/PikaRacoTests/  # swift-testing 測試，包含安全不變式的屬性測試
Resources/            # Info.plist、App 圖示、DMG 背景素材
scripts/              # .app 建置與 DMG 打包腳本
```

## 授權

PikaRaco 以 [MIT 授權條款](LICENSE) 釋出，可自由使用、修改與散布，包括商業用途，但須保留版權聲明。中文參考譯本請見 [LICENSE.zh-Hant.md](LICENSE.zh-Hant.md)，如有差異以英文原文為準。

本軟體按「現狀」提供，不附帶任何保證。執行清理前請先確認預覽清單，並定期備份重要資料。
