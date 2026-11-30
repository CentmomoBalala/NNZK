# 极氪背屏 iOS 版（个人自用 · AltStore 侧载）

由 Android 版（`源码/v18/java`）逐条转译。前端（zeekr-app.html / viewer 3D / 座舱三机位 / 调试台）**零改动复用**。

## 目录
```
ios/
├── project.yml            # XcodeGen 工程描述
├── ZeekrRear/
│   ├── App.swift          # 入口（启动本地 HTTP 服务 → 载入页面）
│   ├── WebView.swift      # WKWebView + prompt() 同步桥垫片（网页零改动）
│   ├── Bridge.swift       # ZeekrBridge 全部接口（getVehicleStatus/ctrlRaw/readAsset/…）
│   ├── ZeekrClient.swift  # GW1/GW2/GW3 取数+登录+控车（对应 ZeekrClient.java）
│   ├── Crypto.swift       # 签名/加密（GW1 sha1 / GW2 HMAC-SHA1 / GW3 HMAC-SHA256 / VIN-AES）
│   ├── Flatten.swift      # 车况 JSON 拍平+别名映射
│   ├── Http.swift         # HTTPS 客户端
│   ├── LocalServer.swift  # 127.0.0.1 静态文件服务（Laya 加载 .lh/.obj 必需）
│   ├── Info.plist
│   └── Assets/            # 整套前端（从 Android assets 拷贝）
```

## 构建（免 Mac · GitHub Actions 自动出 IPA）
1. github.com → **New repository**（名字如 zeekr-ios，Public/Private 均可）
2. **Add file → Upload files** → 把本目录 `ios/` 里的**全部内容**拖进去（含隐藏的 `.github/`）
   （网页上传不认 .github 隐藏目录的话：点 Add file → Create new file，路径输 `.github/workflows/build-ipa.yml`，把该文件内容粘进去）
3. 打开 **Actions** 标签 → 允许 workflows → **build-ipa → Run workflow**
4. 跑完（约 5 分钟）→ 进该次运行 → **Artifacts** → 下载 `ZeekrRear-ipa`
5. iPhone 装 **AltStore**（或 SideStore）→ My Apps → `+` → 选 `ZeekrRear.ipa` → 安装
6. 免费 Apple ID：**7 天重签**一次（AltStore 手机与电脑同网自动续）

小组件用 Scriptable（见 `../Scriptable/ZeekrWidget.js`），不依赖 IPA。

## 构建（有 Mac 时）
```bash
brew install xcodegen
cd ios
xcodegen generate          # 生成 ZeekrRear.xcodeproj
open ZeekrRear.xcodeproj   # Xcode 里选真机，改 Signing Team 为你自己的 Apple ID
```
无开发者账号：Xcode → Settings → Accounts 登录免费 Apple ID 即可真机调试（7 天有效）。

## AltStore 侧载（7 天重签）
1. Mac 上 Xcode → Product → Archive → Distribute App → **Custom → Ad Hoc** 导出 `.ipa`
   （或用 `xcodebuild -exportArchive`）
2. iPhone 装 [AltStore](https://altstore.io)（AltServer 在 Mac 上运行）
3. AltStore → My Apps → `+` 选 `.ipa` 安装
4. 每 7 天 AltStore 自动重签（手机与 Mac 同网，AltServer 在线即可）

## 转译对照表
| Android | iOS |
|---|---|
| `@JavascriptInterface` 同步返回 | `prompt()` 垫片（WKWebView 同步桥） |
| `file://` + allowFileAccess | 本地 HTTP 服务 `127.0.0.1:<port>` |
| SharedPreferences | UserDefaults |
| `ZeekrClient.java`（GW1/2/3） | `ZeekrClient.swift` 逐条对应 |
| `Crypto.java`（api_sms.py 原语） | `Crypto.swift`（CommonCrypto） |
| 前台 4s 轮询 `fgPoll` | `Bridge.startPolling()`（Timer 4s） |
| readAsset 桥（base64） | 同语义（Bundle/Assets base64） |

## 已知差异 / 待办
- 小组件（4 个）未移植（iOS 需 WidgetKit 重写，个人自用可不做）
- `loginByPwd` 未移植（短信登录链路完整可用）
- 控车 `ctrlRaw`/`carControl` 逻辑同 Android；GW3 token 首次控车时自动登录
- 横竖屏均支持，建议竖屏使用
