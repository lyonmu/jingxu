# 景序 · Jingxu

景序是一款 macOS 菜单栏壁纸应用。选好图源和更换间隔，点击一次就能随机换图。多屏默认各用一张不同的照片。可以只用 Mac 上的照片，也可以从 Wikimedia Commons 与 Openverse 发现新风景。

**当前阶段为本地测试版。** 目标系统为 macOS 13 及以上，使用 Swift 6、SwiftUI 和 AppKit，不依赖第三方运行库。界面跟随系统外观，浅色使用「霞光白」，深色使用「暮光紫」。切换外观保留照片原色。

## 构建与运行

使用装有完整 Xcode 和 Swift 6 工具链的 Mac。工程使用 Xcode 16 引入的同步目录结构。可以打开 [Jingxu.xcodeproj](Jingxu.xcodeproj)，选择共享方案 `Jingxu` 和本机运行。也可以在仓库根目录构建通用版本。

```sh
xcodebuild -project Jingxu.xcodeproj -scheme Jingxu \
  -configuration Release -derivedDataPath .build/Xcode \
  -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- \
  clean build

app=.build/Xcode/Build/Products/Release/Jingxu.app
codesign --verify --deep --strict "$app"
lipo -archs "$app/Contents/MacOS/Jingxu"
open "$app"
```

应用启动后，请在菜单栏找照片图标。景序默认隐藏 Dock 图标。长期使用时，可以退出应用，将 `Jingxu.app` 复制到「应用程序」后再打开。登录时启动默认关闭，可在「设置 → 通用」中开启。若系统要求批准，请前往系统设置的登录项页面。

构建使用本地临时签名，Bundle ID 为 `com.lyonmu.Jingxu`。公开分发前仍需确认标识、正式签名与公证。Swift Package Manager 用于运行测试，验证沙盒和登录项请使用 Xcode 构建的应用包。

## 第一次换图

1. 打开面板。默认选中自然风光、多屏壁纸独立和每小时更换。希望全程离线时，请先进入「设置 → 通用」，关闭两个在线入口，开启本地图源并选择照片文件夹。
2. 点「开始随机更换」，景序会直接选图、校验并设置桌面。手动模式下按钮为「随机换一张」，只换这一次。打开应用或调整设置本身不会触发首次换图。
3. 开始后，首页显示当前照片和下次时间，可随时暂停或恢复。独立模式下可切换查看各屏的照片，在「来源与许可」查看作者、原始页面、像素和许可，也可收藏或保存当前选中的照片。
4. 「上一张」回看上一轮壁纸，「下一张」先沿历史前进。要直接随机换图，点「立即换一张」或在首页按 `N`。图库中单击缩略图只查看详情，点「应用」才会换图。独立模式下，手动选中的照片用于主屏，其他屏幕继续随机选图。

「主题」和「图库」都在菜单栏面板的设置页内。首页点「主题」可直接编辑，点「应用」后生效。点「历史」或「我的收藏」会直接进入图库对应分栏。查看照片详情时，点「返回」回到列表，再点一次回到首页。

### 图源与主题

| 入口 | 行为 |
| --- | --- |
| Wikimedia Commons | 按主题读取精选分类，核验作者、许可、图片尺寸和版本。 |
| Openverse | 提供主题和关键词搜索，只检索 Wikimedia 作品。即使关闭 Commons 精选分类，仍会访问 Wikimedia 核实许可并取图。 |
| 本地图源 | 只读扫描用户选择的文件夹顶层，忽略隐藏项、符号链接和子目录。支持静态 JPEG，扩展名为 `.jpg` 或 `.jpeg`。 |

- 在线主题可多选自然风光、山峰、森林、海岸、城市和星空。星空的 Commons 入口选用极光分类。开启 Openverse 后可提交自定义关键词，清空后恢复主题。关键词只约束在线候选。
- 三个入口独立开关。混合模式轮流取图，无可用候选时尝试其他已启用入口。仅本地模式不会调用图库 API。全部关闭时停止取图并保留当前桌面，恢复后重新计时。
- 每张图最多 50 MiB、8000 万像素。校正方向后，照片必须覆盖全部目标屏幕且无需放大。使用文件标识和内容摘要去重，优先排除最近 30 天的作品。候选耗尽、离线或原图预算不足时，可重用符合条件的已保留照片。没有合适照片时保留当前壁纸。
- 图库服务的响应速度、可用配额和有效候选数会变化。遇到限流时遵循服务端的等待时间。每 15 分钟档正常运行一天有 96 个计划点，按每张 5 MiB 估算，独立模式每块屏幕约为 480 MiB，一致模式合计约为 480 MiB。实际下载次数和占用取决于可用照片与去重结果。

### 时间与显示器

| 选项 | 调度规则 |
| --- | --- |
| 15 分钟、30 分钟、1 小时、6 小时 | 按计划点推进。唤醒跨过多个计划点时最多补一次。 |
| 每天 | 使用本地日历时间，处理时区变化和夏令时重复或跳过的时刻。 |
| 手动 | 关闭自动调度。暂停会保留原频率，恢复后重新计时。 |

在「设置 → 显示器」选择以下模式，下一次换图时生效。旧版显示器选择升级后统一采用独立模式，保留图源、频率和暂停状态。

| 多屏模式 | 换图方式 |
| --- | --- |
| 多屏壁纸独立（默认） | 为每块屏幕分别选图，按图片内容去重。找不到足够多的合适照片时保留当前桌面，提示补充图片或切换模式。 |
| 多屏壁纸一致 | 选一张能覆盖所有屏幕的照片，共用一份原图，各屏分别裁切。 |

一次换图记录为一轮历史。部分屏幕失败时可仅重试失败屏幕，复用原先分配的照片。macOS 接受设置请求后，景序会多次回读。若回读仍有延迟，面板提示「已提交」，自动计时照常启动。全部写入失败时不会启动首次计时。景序只操作当前可见桌面，不监听或同步其他 Spaces。退出后停止调度。

## 文件、隐私和作品授权

在「设置 → 存储」中分别管理以下文件。路径相对于应用的沙盒容器。

| 内容 | 位置与保留方式 |
| --- | --- |
| 已应用原图 | `Library/Application Support/Jingxu/Originals`，内容去重，默认预算 2 GiB。不会随缓存清理自动删除。 |
| 历史、收藏和候选元数据 | `Library/Application Support/Jingxu` 下的版本化 JSON。历史按月保存，启动时整理超过 90 天的记录，收藏独立保留。 |
| 缩略图缓存 | 默认 `Library/Caches/JingxuCache`，软上限 500 MiB。可改选父目录，迁移时逐项复制、校验，再切换位置。 |
| 保存的副本 | 默认每次询问，也可设置独立的导出目录。重名时可另存，清理缓存不会移除导出的副本。 |

清理空间时可先点「清理缓存」。如需释放原图空间，在「设置 → 图库 → 已应用原图」中逐张核对，也可从「存储」点「整理已应用原图」进入。**其他 Space 可能仍引用这些原图**，请先确认再移除。景序不会扫描或清理系统 WallpaperAgent 的缓存。外接盘或授权失效时，请重新选择目录或恢复默认缓存位置。

应用启用 App Sandbox，按需使用出站网络、用户选择文件的权限和安全作用域书签。无需账号、API 密钥、完全磁盘访问或屏幕录制。在线服务可见请求地址及相关查询，关键词由 Openverse 接收。景序不上传本地照片、文件名、目录或屏幕内容，也不提供遥测服务。

「来源与许可」可复制署名并打开原始作品页。当前筛选接受元数据可核对的 CC0、CC BY 和 CC BY-SA 作品，跳过未知、冲突或附加限制不明确的条目。自动筛选无法代替逐张核验。转载前请查看[原作品的复用条件](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia)。

2026-12-30 核对了 [Commons 图片信息接口](https://www.mediawiki.org/wiki/API:Imageinfo)及 [Openverse 搜索接口](https://api.openverse.org/v1/)的样本响应。发布前请复查 [Wikimedia API 使用规范](https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_API_Usage_Guidelines/en)和 [Openverse 服务条款](https://github.com/WordPress/openverse/blob/main/documentation/terms_of_service.md)。

## 开发与验证

```sh
# 离线测试及代码格式检查
swift test
swift format lint --strict --recursive Sources Tests

# 可选的在线冒烟测试，分别访问两个图库及下载一张符合条件的原图
JINGXU_LIVE=1 swift test --filter onlineSample
JINGXU_ORIGINAL=1 swift test --filter firstOnlineWallpaper
```

离线测试使用自制 JPEG、固定时间、模拟桌面和独立临时目录。XCTest 通过 SwiftUI 宿主视图检查深浅色渲染。在线测试受网络和实时配额影响，默认跳过，不会设置真实桌面。

| 模块 | 责任 |
| --- | --- |
| [AppModel](Sources/Jingxu/AppModel.swift) 与 [RotationScheduler](Sources/Jingxu/RotationScheduler.swift) | 面板状态、单次在途操作、调度、暂停和恢复 |
| [RotationCoordinator](Sources/Jingxu/RotationCoordinator.swift) 与 [Galleries](Sources/Jingxu/Galleries.swift) | 入口轮换、候选队列、许可和网络请求 |
| [Photo](Sources/Jingxu/Photo.swift) 与 [Storage](Sources/Jingxu/Storage.swift) | 本地目录、图像校验、稳定路径、缓存及历史索引 |
| [DesktopService](Sources/Jingxu/DesktopService.swift) | 屏幕快照、逐屏写入和回读 |
| [Panel](Sources/Jingxu/Panel.swift)、[PreferencesView](Sources/Jingxu/PreferencesView.swift) 与 [LibraryViews](Sources/Jingxu/LibraryViews.swift) | 菜单栏面板、设置、主题、历史与收藏 |

### 当前验证范围

在 Apple Silicon、macOS 27.3、Xcode 27.3 上完成了通用包构建、签名检查、短时启动、离线测试及真实图库冒烟测试。模拟时钟下每 15 分钟档在 72 小时内产生 288 个计划点。

发布前还需在实体设备上确认多屏写入和断开恢复、不同 Spaces、登录项、VoiceOver、外接盘断连，以及 macOS 13 和 Intel 兼容性。尚未完成连续 72 小时实机运行，实际供图率、候选耗尽率、磁盘和网络用量仍待记录。

## 许可证

项目代码使用 [MIT License](LICENSE)。在线壁纸和用户本地照片由各自权利人授权，代码许可证不涵盖这些作品。
