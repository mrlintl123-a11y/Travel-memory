# Travel Mate 足迹

> 项目恢复入口：[当前项目状态与后续计划](PROJECT_STATUS.md)（2026-09-06）。稳定版与 v0.4 开发进展分开记录，以下功能介绍不代表 v0.4 已发布。

<p align="center">
  <img src="assets/icons/app_icon.svg" width="96" alt="Travel Mate app icon">
</p>

<p align="center">
  一款本地优先的旅行记忆应用：从照片出发，整理地点、足迹与行程，再回看属于自己的旅行地图。
</p>

<p align="center">
  <img alt="Flutter 3.27+" src="https://img.shields.io/badge/Flutter-3.27%2B-02569B?logo=flutter">
  <img alt="Dart 3.6+" src="https://img.shields.io/badge/Dart-3.6%2B-0175C2?logo=dart">
  <img alt="Stable v0.35" src="https://img.shields.io/badge/stable-v0.35-2F6B5F">
  <img alt="Platforms" src="https://img.shields.io/badge/platform-macOS%20%7C%20iOS%20%7C%20Android%20%7C%20Web-59636E">
</p>

## 项目简介

Travel Mate 围绕“照片 -> 地点 -> 足迹 -> 行程 -> 回忆”构建完整的本地旅行记录闭环。它不是攻略社区，也不是重型行程规划器；产品重点是帮助用户从已有照片中恢复旅行时间线，并在明确确认后形成可编辑、可回看的私人旅行档案。

当前稳定基线：

- 应用版本：`0.35.0+4`
- Git tag：`v0.35-travel-memory`
- 验证结果：历史 v0.35 文档曾记录 308 项测试；当前 v0.4 集成分支的重新验证记录见 [PROJECT_STATUS.md](PROJECT_STATUS.md)
- 主要运行目标：macOS；iOS、Android 与 Web 保留对应实现或降级入口

## 核心流程

1. 从系统相册、Finder 文件或文件夹导入照片。
2. 读取拍摄时间、EXIF GPS 和系统相册元数据，并保存 App 私有副本。
3. 检查重复内容，补充或修正地点、坐标和部分时间。
4. 将带有有效 GPS 的照片整理成足迹。
5. 按时间与地点聚合足迹，由用户确认后创建行程。
6. 在地图、足迹列表、行程详情和分享海报中回看旅行。

## 当前能力

### 照片导入可靠性

- 支持系统相册、本地文件和文件夹三类入口。
- 系统相册可以持续加载更早照片，不局限于“最近”列表。
- 本地照片与系统相册区域可以独立折叠，保留筛选、缩放和选择状态。
- 批量导入显示当前进度、当前文件和处理阶段。
- 能区分读取照片、下载 iCloud 原图、解析 EXIF、检查重复、复制私有文件、保存记录和准备足迹等阶段。
- 导入期间阻止重复点击，结束后汇总成功、重复、缺少 GPS、缺少时间和失败项目。
- iCloud 原图不可用、读取超时或单张解析失败时保留可理解的失败原因，不中断其余照片。

### 照片库与重复管理

- 按可用状态、地点状态和足迹关联状态浏览已导入照片。
- 支持照片详情查看与编辑，包括地点、GPS、拍摄时间、备注和足迹关系。
- 时间支持精确日期、年月、仅年份和未知，不使用伪造日期填补缺失部分。
- 强重复可由内容哈希、系统相册 asset ID、App 私有路径或稳定来源信息判断。
- 疑似重复综合文件名、时间、尺寸、文件大小和 GPS 接近度判断。
- 清理前由用户选择保留项，并同步解除相关足迹或行程引用。
- 物理删除仅针对没有其他引用的 App 私有副本；不会删除 Photos 系统相册或 Finder 原图。

### 地点搜索与 GPS 识别

- 默认提供全球地点搜索，不根据界面语言或 IP 地址强行限定地区。
- Apple 平台使用 MapKit / CLGeocoder，Android 使用系统 Geocoder。
- 可使用 Photon 全球地点服务（OpenStreetMap 数据），在线服务不可用时回退到有限离线目录。
- 支持照片原始 GPS 逆地理编码，以及国家、行政区、城市和区县等结构化字段。
- 支持地图选点、手动经纬度和用户明确选择搜索候选。
- 统一以 WGS84 保存坐标，并记录地点来源、Provider 和识别状态。
- 批量地区识别具备串行请求、缓存、限流、超时、重试和失败恢复。
- 海上或偏远坐标可保存“最近城市”近似地区，同时始终保留原始 GPS，不把地图点移动到城市中心。
- Provider 只提供候选；涉及照片或关联足迹的修改需要用户确认。

### 足迹整理

- 从有效 GPS 照片生成足迹，包括缺少精确日期但仍有年份、年月或未知时间的照片。
- 支持景点、餐厅、酒店、交通和其他类型。
- 足迹列表支持关键词、年份、月份、国家/地区和城市筛选。
- 支持按旅行时间排序和按结构化地点分组。
- 未命名足迹使用稳定 fallback 标题，不暴露内部 ID。
- 详情页在宽窗口使用双栏布局，在窄窗口使用纵向布局。
- 图片预览限制合理尺寸，并提供可缩放的高清查看器。
- 已有 GPS 足迹可以批量补充结构化地区，失败时保留原始数据并允许重试。

### 行程与建议

- 行程支持标题、日期、目的地、封面、足迹关联和独立回忆调色盘。
- 行程建议根据旅行时间、GPS 距离和结构化地点在本地生成。
- 未知时间或只有年份、年月的记录会按保守规则处理，不被强行归入错误日期。
- 建议阶段为只读，不会创建或修改正式行程。
- 用户可以查看建议、调整足迹、修改名称、忽略建议或恢复已忽略建议。
- 只有在用户明确确认后才创建正式 Trip，并更新已选足迹的关联关系。

### 地图、分享与界面

- 使用 `flutter_map` 展示开放在线底图、足迹点和旅行路线。
- 支持定位、地图选点、POI 搜索和足迹信息卡片。
- 在线瓦片失败时可切换备用源；已有本地记录不会因地图网络失败而丢失。
- 行程可使用预设或自定义回忆颜色，并应用于卡片、路线、详情和海报。
- 提供旅行海报预览及平台允许范围内的保存/分享入口。
- 明暗主题覆盖地图弹层、行程卡片、发现页、足迹卡片、Dialog、Chip、TextField 和菜单等常用控件。
- 紧凑窗口与桌面宽窗口均有响应式布局和对比度测试。

### 本地数据生命周期

- 全局 Schema Version 和启动迁移门禁负责顺序升级本地数据；失败时停止进入业务页面，避免以不兼容结构继续写入。
- 本地备份包含可恢复的 Hive 业务数据、manifest、Schema/格式版本、checksum 和 App 私有照片。
- Restore Preview 会先校验格式、版本、checksum 与内容范围，不会在预览阶段修改当前数据。
- Confirm Restore 使用独立 operation workspace 和 rollback snapshot；Hive 或私有照片恢复失败时会尝试回滚两侧状态。
- 备份中的外部 Finder/Photos 照片不会复制进 archive；恢复后以“原照片不可用”安全占位，等待用户重新关联或导入。
- Data Reset 在执行前列出 Hive、私有照片、restore operations、staged 文件、rollback snapshots 和关联 artifact。
- Reset 只清理 App 管理的数据，不删除用户导出的备份、Finder 原图或 Photos 系统相册原图。
- Restore、Reset 和 Repository 写入共用协调器，避免活跃恢复目录被并发清理或恢复期间出现业务写入。

## 隐私与数据安全

Travel Mate 是本地优先应用，但“本地优先”不等于所有功能都完全离线。

### 默认保存在设备上的内容

- 照片索引、足迹、行程、私人攻略、设置和本地账号会话。
- Hive 数据库与 SharedPreferences 状态。
- 从系统相册或 Finder 导入后创建的 App 私有照片副本。
- 重复检测使用的内容哈希、文件大小和来源元数据。
- 用户主动执行 Restore 时创建的受管 operation workspace 和 rollback snapshot；成功清理或 Data Reset 后移除。

### 不会执行的操作

- 当前版本没有把用户照片、足迹或行程上传到 Travel Mate 后端。
- 删除照片记录时不会删除 Photos 系统相册或 Finder 原图。
- Backup、Restore 和 Data Reset 不会修改用户在 App 容器之外保存的备份或原始照片。
- 行程建议在用户确认前不会写入 Trip 或修改 Footprint。
- 管理员页面不提供用户私人记录浏览入口。

### 可能产生网络请求的功能

- 在线地图会向配置的瓦片服务请求当前视野中的地图瓦片。
- 地点搜索和逆地理编码可能向 Apple、Android 系统 Provider 或 Photon 发送查询文字、坐标和地区偏好。
- 精选攻略中的外部链接会在用户主动打开时访问第三方网站。

在使用在线地点服务前，请结合目标平台和发布地区补充隐私政策、Provider 条款及应用商店隐私声明。清除应用数据或卸载应用前，应先确认重要记录已有独立备份；当前版本尚未提供云端自动恢复。

## 平台差异

| 平台 | 照片导入 | 地点能力 | 构建与定位 |
|---|---|---|---|
| macOS | Photos、Finder 文件与文件夹；支持 App 私有副本 | MapKit、CLGeocoder、Photon、离线有限目录 | 当前主要完整体验；Release 已验证 |
| iOS | `photo_manager` 系统相册入口 | MapKit、CLGeocoder、Photon、离线有限目录 | 已包含原生 MethodChannel；需在目标设备继续发布验证 |
| Android | `photo_manager` 与系统文件能力 | Android Geocoder、Photon、离线有限目录 | 已包含原生 MethodChannel；需配置 Android 工具链验证 |
| Web | 不直接枚举原生系统相册，使用平台降级页面 | Photon/离线能力按浏览器环境降级 | Release 已验证，主要用于界面与基础流程预览 |

macOS Release 具备以下 Sandbox entitlement：

- `com.apple.security.network.client`
- `com.apple.security.files.user-selected.read-only`
- `com.apple.security.personal-information.location`
- `com.apple.security.personal-information.photos-library`

## 技术架构

```mermaid
flowchart LR
    UI["Feature pages and widgets"] --> State["Riverpod providers"]
    State --> Services["Import, location, backup, restore and reset services"]
    Services --> Repositories["Local repositories"]
    Repositories --> Storage["Hive and SharedPreferences"]
    Services --> Files["App private photo storage"]
    Services --> Channels["Flutter MethodChannel"]
    Channels --> Native["MapKit / CLGeocoder / Android Geocoder / Photos"]
    Services --> Online["Photon and map tile providers"]
```

主要技术栈：

- Flutter / Dart
- Riverpod 状态管理
- go_router 路由
- Hive + SharedPreferences 本地持久化
- flutter_map + latlong2 地图渲染
- photo_manager + image_picker + file_selector 照片与文件入口
- geolocator + permission_handler 定位与权限
- MapKit / CLGeocoder / Android Geocoder 原生地点能力
- Photon + OpenStreetMap 全球地点候选
- archive + crypto 本地备份封装、checksum 和恢复校验
- crypto 内容哈希与本地密码 salted hash
- share_plus + gal 分享与保存

## 项目结构

```text
lib/
├── app/                 # 应用入口、路由、主题与设计 token
├── core/
│   ├── providers/       # Riverpod Provider
│   └── services/        # 导入、地点、备份、恢复、清理和迁移等服务
├── data/
│   ├── models/          # Photo、Footprint、Trip、FlexibleTime 等模型
│   └── repositories/    # Hive 本地 Repository
├── features/            # 按业务域组织的页面与交互
│   ├── photo/           # 导入、照片库、详情、重复清理、足迹草稿
│   ├── footprint/       # 足迹列表、详情、创建和地区维护
│   ├── trip/            # 行程、编辑、详情和行程建议
│   ├── map/             # 地图、POI 搜索和地图整备
│   ├── guide/           # 私人攻略
│   ├── discover/        # 精选内容入口
│   ├── share/           # 海报与分享预览
│   ├── auth/            # 本地账号体验
│   └── settings/        # 设置与维护入口
└── shared/              # 跨模块共享组件

android/                 # Android 原生工程与地点 MethodChannel
ios/                     # iOS 原生工程与 Apple 地点服务
macos/                   # macOS 原生工程、Photos 元数据和 entitlements
web/                     # Flutter Web 入口
assets/                  # 图标、图片和静态数据
native_config/           # 原生权限与配置参考
test/                    # 单元、组件、响应式和安全边界测试
```

## 本地开发

### 环境要求

- Flutter `>=3.27.0`
- Dart `>=3.6.0 <4.0.0`
- macOS / iOS：Xcode 15 或更高版本、CocoaPods
- Android：Android Studio、Android SDK、JDK 17

当前稳定基线使用 Flutter 3.44.1、Dart 3.12.1 验证。

### 获取代码与依赖

```bash
git clone git@github.com:mrlintl123-a11y/Travel-memory.git
cd Travel-memory
flutter pub get
flutter doctor -v
```

国内网络环境可按需使用 Flutter 官方社区镜像：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
flutter pub get
```

### 启动应用

```bash
# macOS
flutter run -d macos

# Web
flutter run -d chrome

# 查看 iOS / Android 设备
flutter devices
flutter run -d <device-id>
```

项目已包含 Flutter 平台目录，正常克隆后不需要再次执行 `flutter create .`。

## 验证与构建

### 质量检查

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
git diff --check
```

当前稳定基线包含 308 项通过的测试，覆盖：

- 照片导入、EXIF 和 iCloud 失败处理
- 内容哈希与重复照片清理安全边界
- 照片元数据、部分时间和足迹同步
- 地点搜索、坐标转换、逆地理编码和批量恢复
- 行程建议的只读阶段、确认创建和忽略状态
- 足迹详情响应式布局和主题对比度
- macOS 地点服务及 network entitlement 配置
- Schema Migration、Backup manifest/checksum 和 Restore Preview
- Restore Execution、双侧 rollback、重复恢复与重启恢复
- Data Reset 的 operations/snapshots 分类、路径安全、失败语义和幂等性
- External Photo unavailable 在 Gallery、Photo Detail 和 Footprint Detail 的安全占位
- Restore、Reset 与 Repository 写入的共享协调和并发保护

### Release 构建

```bash
flutter build macos --release --no-pub
flutter build web --release --no-pub
```

macOS 产物：

```text
build/macos/Build/Products/Release/travel_mate.app
```

Web 产物：

```text
build/web/
```

Flutter Web 不建议直接双击 `index.html` 运行；开发阶段优先使用 `flutter run -d chrome`，部署时使用静态 Web Server。

## 地图与地点服务配置

默认地图使用开放在线瓦片，并支持主、备瓦片源。生产环境应使用已获授权且符合服务条款的地图供应商：

```bash
flutter run -d macos \
  --dart-define=OPEN_MAP_TILE_URL=https://your.tile.server/{z}/{x}/{y}.png \
  --dart-define=OPEN_MAP_FALLBACK_TILE_URL=https://your.backup.server/{z}/{x}/{y}.png
```

Photon 搜索使用 OpenStreetMap 数据，界面会展示相应 attribution。Apple 与 Android 系统地点服务不需要在 Dart 层写入 API Key，但仍受平台权限、网络状态、服务配额和发布条款约束。

高德地图仍属于后续专项接入候选。仅设置 `AMAP_KEY` 不会自动完成 SDK、包名、签名、隐私初始化和原生配置。详细调研见 [MAP_INTEGRATION_RESEARCH.md](MAP_INTEGRATION_RESEARCH.md)。

## 数据兼容与升级

- 当前稳定版本通过全局 Schema Version 和 Migration Service 兼容已有本地 Hive 记录。
- 启动迁移按版本顺序执行并持久化状态；失败时进入保护页面，不继续打开业务数据。
- 备份服务可生成本地备份；设置页在校验预览后执行 Restore，并在恢复前自动创建 rollback snapshot。
- 升级到当前版本不要求清空 Hive，也不要求重新导入照片。
- 旧记录缺少结构化地点、内容哈希或时间精度时，会按可空字段和维护流程逐步补全。
- Data Reset 只清理 App 管理的 Hive、私有照片、缓存和恢复工作目录，不删除外部备份或原图。

## 已知限制

- 当前没有真实云端账号、跨设备同步或自动云端备份；备份与恢复由用户在本地手动执行。
- 本地账号与演示验证码只用于设备内体验，不等同于生产身份系统。
- Web 不具备与 macOS/iOS/Android 相同的系统相册和本地文件语义。
- 离线地图目前完成文件登记与状态管理，尚未接入 MBTiles/PMTiles 的真实底图渲染。
- 在线地图与地点 Provider 可能因网络、系统服务或第三方限流暂时不可用。
- 最近城市属于地区近似说明，不代表照片实际拍摄点被修改。
- 精选攻略仍以演示数据和外部链接结构为主，未接入第三方官方内容 API。

## 相关文档

- [产品与页面指南](PRODUCT_GUIDE.md)
- [地图接入调研](MAP_INTEGRATION_RESEARCH.md)
- [后端规划](BACKEND_PLAN.md)
- [运行检查清单](RUN_CHECKLIST.md)
- [打开应用说明](OPEN_APP.md)

## 后续方向

- 本地备份、校验与恢复
- 可审计的数据导出
- MBTiles / PMTiles 离线地图真实渲染
- iOS 与 Android 完整发布验证
- 照片自动调色和更多海报模板
- 可选的端到端加密跨设备同步

## 许可证

当前仓库未附带开源许可证。未经版权所有者明确许可，不得复制、修改或分发项目代码与设计资源。
