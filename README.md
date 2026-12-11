# ABTV

原生 **Apple TV（tvOS 17+）** 第三方哔哩哔哩大屏客户端，完全基于 **SwiftUI + AVFoundation / AVKit + C DSP** 原生构建（零重型第三方框架依赖），针对 Siri Remote 焦点导航、实时预览信息流与客厅观影体验深度打磨。

![ABTV Preview](assets/preview.png)

> **免责声明 / Disclaimer**
> 本项目为非官方第三方开源客户端，仅用于技术学习与个人自建部署，与哔哩哔哩官方无任何关联。项目仓库不包含任何官方私有签名凭据或商标/图标素材，请自行遵守相关服务条款。

---

## 核心特性

- **原生 tvOS 大屏浏览体验**
  - **自动播放背景预览流**：首页推荐列表支持焦点切换即时预加载与背景视频预览，配合动态聚焦卡片与频道导航栏
  - 多频道分类索引、专题合集、UP 主个人空间与作品页、全局大屏键盘检索（支持首字母与系统键盘/手机输入）
  - 原生 3 层 3D 视差 App Icon 与 Top Shelf 视觉资产，全部界面图标采用 Apple 原生 SF Symbols 与 SwiftUI 绘制
- **纯原生 AVFoundation + 自定义 DASH/CDN 媒体引擎**
  - 内置 `DASHFragmentIndex`、`CDNMediaLoader`、`IndexedPlaybackSource` 与 `NativePlaybackSource`，直接驱动原生 `AVPlayer` 播放分片音视频流与多清晰度切换（含 4K / 高码率）
  - 内置 `PlaybackGain.c` 音频响度均衡（Loudness Normalization）C 语言 DSP 处理，消除不同视频音量忽大忽小的问题
  - 支持进度条拖拽缩略图预览（`PlayerSeekPreview`）、断点续播、倍速、循环、画面镜像与播放实验室自定义项
- **实时弹幕与 Siri Remote 精细交互**
  - 原生 Protobuf 弹幕流解析与指令弹幕（`BiliDanmaku` / `TVCommandDanmaku`），支持平滑滚屏渲染与一键开关
  - **长按确定键一键三连**（原生 SwiftUI 环形进度动效）、快捷点赞/投币/收藏夹管理、追番追更、选集抽屉与手机扫码分享
- **安全轻量的账号与会话管理**
  - 采用公开 Web 二维码扫码登录流程，Cookie 会话通过 Apple Keychain（`KeychainBiliSessionStorage`）安全持久化存储
  - 支持免登录访客浏览，无需配置任何私有 AppKey / AppSecret 即可直接编译运行

---

## 环境要求

- macOS 14+ & Xcode 15+（需安装 tvOS SDK）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）
- Apple TV（tvOS 17+）或 Xcode tvOS Simulator

---

## 快速开始

### 1. 克隆仓库并生成 Xcode 工程

```bash
git clone https://github.com/dishenghk/ABTV.git
cd ABTV
./scripts/bootstrap.sh
```

脚本会运行 `xcodegen generate` 生成 `ABTV.xcodeproj`（项目不依赖任何第三方重型框架，无需额外拉取二进制包）。

### 2. 运行单元测试

```bash
DEST=$(xcrun simctl list devices available "Apple TV" | grep -m1 -oE '[0-9A-F-]{36}')
xcodebuild -project ABTV.xcodeproj -scheme ABTV \
  -destination "platform=tvOS Simulator,id=$DEST" \
  test
```

> 注：涉及真实线上网络视频流的集成测试默认跳过，如需手动运行可附加环境变量 `ABTV_LIVE_PLAYBACK=1`。

### 3. 部署到 Apple TV 真机

1. 用 Xcode 打开 `ABTV.xcodeproj`，在 `Signing & Capabilities` 中选择你的 Apple 开发者账号（免费个人 Apple ID 也可自签名 7 天）。
2. 选择局域网内配对好的 Apple TV 真机，点击 Run（`⌘R`），或使用命令行构建安装：

```bash
xcodebuild -project ABTV.xcodeproj -scheme ABTV -configuration Debug \
  -destination "platform=tvOS,id=<YOUR_APPLE_TV_UDID>" \
  DEVELOPMENT_TEAM=<YOUR_TEAM_ID> CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates build
```

---

## 目录结构

```text
ABTV/
├── ABTV/
│   ├── App/                 # 应用入口（ABTVApp）与顶层路由（ABTVRootView）
│   ├── Core/
│   │   ├── Auth/            # Web 扫码登录客户端、Keychain 会话存储与认证状态
│   │   ├── Models/          # 统一视频卡片与业务数据模型
│   │   └── Network/         # 频道目录、推荐流、弹幕、收藏、追番、互动操作接口
│   ├── Features/
│   │   ├── Home/            # 推荐预览信息流、顶部导航栏、频道与专题浏览
│   │   ├── Search/          # 大屏字母键盘、热词与搜索结果页
│   │   ├── Video/           # 全屏播放器、DASH/CDN 加载器、响度 DSP、弹幕、选集/收藏/分享面板
│   │   ├── Account/         # 个人中心、历史/收藏/追番、播放实验室与隐私设置
│   │   └── Login/           # 扫码登录面板与二维码渲染
│   ├── Resources/           # 原创 BrandAssets（App Icon & Top Shelf）
│   └── Info.plist
├── ABTVTests/               # 单元测试（认证、目录解析、DASH/CDN 加载、一键三连、搜索、二维码等）
├── ABTVUITests/             # tvOS 遥控器 UI 自动化测试
├── scripts/bootstrap.sh     # 一键生成 Xcode 工程
└── project.yml              # XcodeGen 工程声明
```

---

## 协议

本项目遵循 **GNU General Public License v3.0** 协议开源，详见 [LICENSE](LICENSE)。
