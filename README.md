# TwiClip for iOS

原生 **Swift + SwiftUI (iOS 17.0+)** 多源视频客户端，同时支持解析 **`https://twiclip.app/`**、**`https://pektino.com/en`**、**`https://www.xvideos.com/`** 与 **`https://91pinse.com/`** 四大视频站并支持顶部一键切换，提供榜单与分类浏览、关键词搜索、沉浸式全屏上下滑动播放（含 `.jpg` 伪装分片 HLS 实时流适配）、离线优先收藏夹、视频下载离线媒体库（内置无损 MPEG-TS 转标准 `.mp4` 引擎，支持一键导出系统相册与「文件」App），以及粘贴多平台链接直接解析下载视频。

## 核心功能

- **四大视频站一键切换（TwiClip + Pektino + XVideos + 91PinSe）**：在「发现」页顶部分段栏一键切换四大视频源；完整支持 91PinSe 七大榜单、中文关键词搜索、`.jpg` 伪装 HLS 在线播放及多线程分片下载无损封装为标准单文件 `.mp4`。
- **榜单浏览与多维筛选**：完整支持 `热门/趋势`、`24小时`、`7天`、`30天`、`最新/宝藏/随机`、`全部视频`，支持按视频时长、分类或点赞筛选与多维排序，触底无限滚动分页加载，自动检测并隐藏失效视频卡片。
- **全屏上下滑沉浸式播放**：基于 iOS 17 原生纵向分页滚动与 `AVPlayer` 预加载池，支持上下整页切换、离线文件优先零流量秒开、双击点赞收藏、倍速调节（`0.75x ~ 2.0x`）、`±10s` 快进退与循环播放。
- **离线优先收藏夹**：使用 `SwiftData` 本地持久化收藏记录与元数据，断网或原视频下架仍可查看历史记录，支持下拉与远端同步最新点赞与播放量。
- **队列化视频下载与导出**：内置多线程队列下载与断点续传，保存在 App 独立离线媒体库（不占用 iCloud 备份额度），支持**一键写入 iOS 系统相册**或**导出至「文件」App / AirDrop**。
- **X / Twitter 链接直解析下载**：粘贴任意 `x.com` / `twitter.com` 公开视频推文链接即可直接解析下载 MP4，并自动使用 `AVAssetImageGenerator` 提取首帧生成本地高清封面。

## 安装方式

### 方式一：直接下载 IPA 侧载安装（无需 Mac）

1. 前往本仓库的 **[Releases](../../releases)** 页面（或 **Actions** 最新构建的 Artifacts），下载 `TwiClip-unsigned.ipa`。
2. 使用以下任一工具签名并安装到 iPhone / iPad（需 iOS 17.0 及以上）：
   - **AltStore / SideStore**（免费 Apple ID 自签）
   - **Sideloadly / Feather**
   - **TrollStore**（免签直装）

### 方式二：macOS + Xcode 源码构建

1. 克隆仓库并在 Xcode 16+ 中直接打开 `TwiClip.xcodeproj`（也可执行 `brew install xcodegen && xcodegen generate` 重新生成完整含测试 Target 的工程）。
2. 在 `Signing & Capabilities` 中选择你的个人 Apple ID Team 并修改唯一 `Bundle Identifier`。
3. 连接真机或选择模拟器，按 `Cmd + R` 运行。

## 目录结构

```text
TwiClip/
├── App/                  # 应用入口、Tab 导航、全局设置与 Toast
├── Core/
│   ├── Downloads/        # 队列/断点下载管理器与相册/文件导出服务
│   ├── Models/           # 数据模型、榜单约束规则、X 推文链接解析校验
│   ├── Networking/       # 无 Referer API 客户端与二级封面图片缓存
│   └── Storage/          # SwiftData 实体与离线优先收藏仓库
├── Features/
│   ├── Discover/         # 6 大榜单双列网格与多维筛选
│   ├── Downloads/        # 下载队列管理、离线视频库与 X 链接解析弹窗
│   ├── Favorites/        # 本地收藏夹网格与同步
│   ├── Player/           # AVPlayer 预加载池与全屏纵向滑动播放器
│   └── Settings/         # 播放偏好、并发下载数与缓存管理
└── Resources/            # Assets.xcassets 图标与色彩资源
TwiClipTests/             # XCTest 核心解析与规则单元测试
Config/Info.plist         # iOS 应用权限与后台音频配置
project.yml               # XcodeGen 声明式工程配置
```
