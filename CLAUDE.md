# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 專案概述

PikaRaco 是一款原生 macOS（14 以上）清理與系統監控工具，使用 Swift 6 / SwiftUI 開發，只用 SwiftPM 建置。專案中沒有 `.xcodeproj`，請直接在 Xcode 開啟 `Package.swift`。介面字串、錯誤訊息與 README 都是繁體中文（`defaultLocalization: "zh-Hant"`），新增的使用者可見文字也請用繁體中文。

## 常用指令

```bash
swift build                      # Debug 建置
swift run PikaRaco               # 直接執行（未打包，沒有 App 圖示與 Info.plist）
swift test                       # 執行全部測試（使用 swift-testing，不是 XCTest）
swift test --filter SafeFileOperationsTests              # 執行單一測試套件（以 struct 名稱過濾）
swift test --filter "PropertyBasedAndInvariantTests/testInvariant1ProtectedPathClosure"  # 執行單一測試

UNIVERSAL=0 ./scripts/build_app.sh   # 只為本機架構建置 build/PikaRaco.app（開發時較快）
./scripts/build_app.sh               # 建置 Universal（arm64 + x86_64）Release .app，並做 ad-hoc 簽章
./scripts/package_dmg.sh             # 先建置 .app，再產生 build/dist/*.dmg、.zip 與 SHA256SUMS.txt
```

打包用的環境變數：
- `DEVELOPER_ID`：使用 Developer ID 簽章並啟用 Hardened Runtime。
- `NOTARY_PROFILE`：notarytool 的 keychain profile，必須與 `DEVELOPER_ID` 一起設定才會送出公證。
- `SKIP_APP_BUILD=1`：沿用已建置的 `.app`，不重新建置。

版本號只取自 `Resources/Info.plist` 的 `CFBundleShortVersionString`，升版時只需修改這裡。README 中的 DMG 檔名寫的是舊版本號。

## 架構

專案分成兩個 target，測試只依賴核心函式庫：

- **`PikaRacoCore`**（函式庫，`Sources/PikaRacoCore`）：所有掃描、檔案系統、行程與 shell 邏輯都在這裡。
  - `Models/Models.swift`：共用的 `Sendable` 值型別。
  - `Services/`：每個功能一個服務，包括垃圾與開發者快取掃描、磁碟與空間透鏡、大檔案、重複檔案、軟體卸載、背景與登入項目（BTM）、預設開啟軟體、行程最佳化與系統監控。
  - 服務多為 `Sendable` struct，`SystemMonitorService` 與 `ProcessOptimizerService` 則是 actor。耗時的工作放在 `Task.detached` 中執行。
- **`PikaRaco`**（執行檔，`Sources/PikaRaco`）：SwiftUI 介面層。`PikaRacoApp` 宣告一個 `WindowGroup` 與一個 `MenuBarExtra`，兩者共用同一個 `AppState`。
- **`ViewModels/AppState.swift`**：唯一的 `@MainActor @Observable` 狀態物件。它持有所有服務、所有模組狀態（項目、掃描旗標、勾選狀態）、每 2 秒執行一次的監控迴圈，以及清理流程。`Views/` 底下的畫面與 `SidebarSection` 的各個 case 一一對應，透過 `.environment` 讀寫 `AppState`。`Theme/DesignSystem.swift` 集中管理共用樣式。

### 清理流程（所有刪除都必須經過這條流程）

1. 各模組的 `requestClean…()` 先建立 `PendingCleanTarget`，再呼叫 `presentClean(...)`，由它設定 `pendingCleanRequest`。
2. `ContentView` 依這個請求顯示 `CleanPreviewSheet`，讓使用者在執行前一定能看到完整清單與總大小。
3. `executePendingClean()` 先結束需要關閉的 App，再呼叫 `SafeFileOperations.moveItemsToTrash`，把結果寫入 `operationHistory`，最後執行請求的 `onCompleted` 回呼。這個回呼以標準化後的路徑比對，只移除成功移至垃圾桶的項目。

### 安全不變式（由 `PropertyBasedAndInvariantTests` 驗證）

`SafeFileOperations.swift` 是安全性的核心，規則如下：

- **只移至垃圾桶，絕不直接刪除**：一律使用 `FileManager.trashItem`，禁止使用 `removeItem`、`unlink` 或 `rm`（I6）。需要管理員權限時，改用 `osascript` 提權執行 `/bin/mv` 移入 `~/.Trash` 再 `chown`，同樣不刪除。
- **`isProtectedPath`**：比對路徑時不分大小寫，並統一去除結尾斜線。原始路徑與解析 symlink 後的目標都會檢查，也處理 `/etc`、`/var`、`/tmp` 對應到 `/private/...` 的別名（I1）。新增受保護路徑時，請擴充 `exactProtected` 或 `protectedPrefixes`。
- **`isAllowedAdminTrashPath`** 是嚴格的白名單（I2），只允許兩類路徑：
  - `/Applications` 第一層的第三方 `.app`（不可是巢狀 `.app`，也不可是 `com.apple.*`）。
  - `/Library/{LaunchAgents,LaunchDaemons,PrivilegedHelperTools}` 底下直接一層、非 Apple 的項目。

  含有換行或 NUL 字元的路徑一律拒絕。
- 重建 BTM 資料庫（`sfltool resetbtm`）必須直接在使用者工作階段執行，絕不能經過 osascript 或管理員提權（有 Bug #3 回歸測試）。
- 每組重複檔案至少要保留一份，請透過 `DuplicateGroup.setSelected` 與 `enforceKeepOneInvariant` 操作（I4）。重複檔案掃描分三階段：檔案大小 → 頭尾 64 KB 雜湊 → 完整 SHA-256。三階段的結果必須與「全部做完整雜湊」的暴力比對結果相同，hardlink 只計算一次（I3、I5）。
- 執行子行程請用 `ShellRunner.run(CommandSpec)`，組 shell 指令時請用 `ShellRunner.singleQuote` 為參數加引號。

`PropertyBasedAndInvariantTests` 使用固定種子的 `SplitMix64` 亂數產生器，所以模糊測試的結果可以重現。新增性質測試時，請繼續使用固定種子。
