# Carrier5GSA 精简单页版 — 改动说明

基于 dreamw0rk/CarrierSelector-iOS（commit 020b5ec）修改，只保留中国电信独立5G（SA）开关这一件事：
连接/pairing → 选电信 SIM → 选中国电信澳门版配置文件（带独立5G开关）→ 安装 → 重启验证 → 可恢复系统默认配置文件。
未在本机编译验证（无 Xcode），需走 GitHub Actions 构建。

## 界面精简（导航层删除，源码文件保留以免引用断裂）

- `App/CarrierSelectorApp.swift`：去掉三标签 TabView，根视图只剩安装页 `InstallationScreen`。
- `App/InstallationScreen.swift`：标题改为「独立5G」；删除技术报告（诊断）、如何测试连接、操作记录、Credits、与当前配置文件比较的入口；「选择配置文件/选择其他配置文件」改为页面内跳转（NavigationLink）到配置文件列表，不再切标签；第 2 步说明改为选澳门版开启独立5G开关。
- `App/Screens.swift`：
  - 连接页删除操作记录、Credits 入口（保留 pairing 与「如何准备 iPhone」）。
  - `ProfilesScreen` 重写为精简列表：去掉搜索、收藏、俄罗斯运营商筛选（原默认开启，配合空 research 数据会把列表过滤为空）、比较、Credits 和内嵌 NavigationStack（现在是被 push 的页面）。
  - `ProfileDetail` 删除收藏、比较、research 说明区块，只剩版本信息和「选择安装」。
  - `GuideScreen`/`HistoryScreen`/`DiagnosticsScreen` 等视图代码保留但已无入口（不可达），避免删文件引发引用错误。

## 中文界面

- `App/*.swift`（20 个文件）与 `Core/*.swift`（14 个文件）：俄文界面文案按汉化映射表逐条替换为简体中文（共 661 处），含状态/错误提示、pairing 引导、验证结果等用户可见文本；短词和带插值的句子手工补译。
- 未译（故意保留）：运营商搜索关键词（мтс、мегафон、билайн、теле2、йота、вымпелком 等）和运营商名称（МТС/МегаФон/Билайн），避免影响搜索/匹配逻辑；日志解析的匹配字符串未动。

## 数据精简（Resources/）

与精简 IPA 一致，只留中国电信：

- `profiles.json` / `profile-capabilities.json`：只保留 `ios2721-v53/` 与 `full-v54/` 下的 `ChinaTelecom_USIM_cn`（大陆版，恢复用）和 `ChinaTelecom_USIM_mo`（澳门版，名称标注「独立5G开关」），共 4 条。
- `native-profiles.json`：只保留 iPhone18,1/18,2/18,3 家族与上述 4 条的 supportedSIMs。
- `models.json`：只保留 iPhone18,1/18,2/18,3。
- `apn.json`：只保留中国电信独立5G中文步骤一条。
- `russia-research.json`：sources/rules 置空。

## 应用信息（project.yml）

- `CFBundleDisplayName` 改为 `Carrier5GSA`（英文 ASCII，避免 SideStore 注册 App ID 时中文名被拒）。
- `NSLocalNetworkUsageDescription` 改为中文。
- Bundle ID 保持 `dev.carrierselector.ios` 不变（与汉化版/精简版同槽位，安装互相覆盖）。
- `.github/workflows/build.yml` 未改动，仍构建未签名 IPA artifact。

## 测试同步（Tests/）

workflow 构建前会跑 `tools/test.sh`，断言已同步到中文/精简数据，否则构建会在测试步失败：

- `Tests/DiagnosticsTests.swift`、`Tests/WorkflowTests.swift`：期望值改为中文显示文本。
- `Tests/TestRunner.swift`：目录断言改为精简版（4 条电信配置文件、澳门版标签、空 research）；stock 解析改用中国电信 46011 + iPhone18,2/V57AP 验证澳门版不改变 stock 身份；APN 断言改为 1 条中文指南。

## 上传与构建（GitHub 网页操作）

1. 打开 https://github.com/dreamw0rk/CarrierSelector-iOS ，点右上角 Fork，fork 到自己的账号（Wajbeyond）。
2. 把本压缩包解压，用解压出的文件替换 fork 仓库里的对应文件。网页端替换方法：在仓库页面点 Add file → Upload files，把改动过的文件按相同目录结构拖进去（同名文件会被覆盖），然后 Commit changes。改动文件清单见下方；最省事是把整个 `carrier-5gsa-src/` 里的内容全部上传覆盖（`.github/workflows/build.yml` 与原版相同，传不传都行；注意网页上传隐藏目录 `.github` 可能需要单独处理，它本来就在 fork 里，不用动）。
3. 打开 fork 仓库的 Actions 标签页，如果提示启用 workflow，点启用。
4. 左侧选「Build IPA」，点 Run workflow（分支选 main）手动触发；push 到 main 也会自动触发。
5. 等构建完成（约十几分钟），在该次运行页面底部 Artifacts 下载 `CarrierSelector-unsigned`，里面是未签名 IPA。
6. 用 SideStore 重新签名后安装。桌面名称 Carrier5GSA，与之前的汉化版/精简版同 Bundle ID，会互相覆盖。

## 改动文件清单（41 个 + Tests 3 个 + 本文件）

- App/：AppModel、CarrierSelectorApp、CatalogStore、DesignSystem、DeviceTransport、DiagnosticsModel、DiagnosticsScreen、DirectTelephonyModel、InstallationScreen、LibraryStore、LiveNetworkModel、OperationFeedback、PairingBackground、PairingCoordinator、PairingHost、PairingStore、ProfileComparisonScreen、ProfileResearchSections、ProfileToolsScreens、Screens（均为 .swift，中文文案；其中 CarrierSelectorApp/InstallationScreen/Screens 另有导航精简）
- Core/：CatalogDownload、ConnectionFailure、Diagnostics、DirectTelephony、Models、NetworkSummary、OperationContext、PairingRecord、PairingSession、ProfileComparison、ProfileResearch、ProfileSearch、ProfileVerification、StockProfile（均为 .swift，中文显示文本）
- Resources/：apn.json、models.json、native-profiles.json、profile-capabilities.json、profiles.json、russia-research.json（数据精简）
- project.yml（显示名 + 中文权限说明）
- Tests/：DiagnosticsTests.swift、WorkflowTests.swift、TestRunner.swift（断言同步）
- CHANGES.md（本文件，新增）
