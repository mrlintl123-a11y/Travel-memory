# 足迹 Travel Mate

一款本地优先的旅行记录应用。它以照片为入口、以地图为线索，将带有 GPS 信息的旅行照片整理为足迹、行程和可分享的回忆卡片。

> 当前版本为 Flutter 多端体验稿，重点验证“导入照片 -> 生成足迹 -> 归入行程 -> 回看与分享”的完整记录闭环。

![Flutter](https://img.shields.io/badge/Flutter-3.27%2B-02569B?logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.6%2B-0175C2?logo=dart)
![Version](https://img.shields.io/badge/version-0.1.1-6B9080)
![Platform](https://img.shields.io/badge/platform-Web%20%7C%20macOS%20%7C%20iOS%20%7C%20Android-7DA9C4)

## 产品方向

足迹不是攻略社区，也不是重型行程规划工具。应用围绕私人旅行记录设计：

1. 从相册导入旅行照片。
2. 读取照片时间与 EXIF GPS 信息。
3. 确认地点名称并生成地图足迹。
4. 将足迹整理为一趟行程。
5. 为行程选择专属回忆调色盘。
6. 生成旅行海报或回看照片路线。

设计研究参考了“圆圆旅行”的轻盈地图气质，但产品结构、代码与视觉实现均为独立设计。整体采用“地图记忆感”：地图负责串联线索，照片负责承载内容，每趟旅行可以拥有不同的颜色记忆。

## 核心能力

| 模块 | 当前能力 | 状态 |
|---|---|---|
| 相册导入 | 多选照片、读取拍摄时间与 GPS、生成待确认足迹 | 移动端与桌面端可用；Web 提供限制说明与示例流程 |
| 地图 | 在线开放底图、足迹点、路线、定位、长按或右键创建足迹 | 已实现 |
| 行程 | 封面、日期、地点标签、足迹数量和回忆调色盘 | 已实现 |
| 足迹 | 景点、美食、住宿、交通等分类记录，照片优先展示 | 已实现 |
| 分享 | 使用行程颜色生成旅行海报预览 | 已实现初版 |
| 账号 | 本地注册、密码登录和一次性演示验证码 | 已实现体验稿 |
| 管理员模式 | 功能开关、地图模式、离线包登记与调试状态 | 已实现；不读取用户私人记录 |
| 精选攻略 | 自有摘要、目的地标签、来源平台和外链 | 已实现初版 |
| 离线地图 | 选择并登记 MBTiles、PMTiles 或合规瓦片包 | 仅完成管理流程，真实离线渲染待接入 |
| 云同步 | 跨设备账号、照片和行程同步 | 尚未接入后端 |

## 回忆调色盘

应用不强制所有旅行使用同一颜色。每趟行程都可以使用独立调色盘，并将颜色应用到行程卡片、路线、详情页和分享海报。

当前版本支持：

- 多组预设回忆色。
- 用户自定义行程主色。
- 全局导航、文字和状态颜色保持稳定，避免可用性随行程颜色变化。

后续计划从一张代表照片提取主色、辅助色与路线色，让一趟旅程的视觉基调来自用户真实的照片记忆。

## 隐私原则

- 旅行照片、足迹、行程、攻略和登录会话默认保存在当前设备。
- 当前版本没有上传用户照片或旅行记录的后端服务。
- 管理员模式是维护入口，不提供用户列表，也不读取照片、足迹、行程或私人攻略。
- 精选攻略采用自有摘要与来源外链，不复制第三方平台用户正文。
- 清除应用数据或卸载应用前，请确认重要内容已经另行备份。

## 地图说明

当前地图使用 `flutter_map` 加载开放在线瓦片，并配置主、备两个瓦片源。无网络或瓦片加载失败时，应用会回退到本地足迹预览，已有足迹数据仍保留在设备中。

离线地图目前只完成文件选择、格式识别和状态登记，尚未在地图组件中真实渲染。计划优先支持区域级 MBTiles，随后评估 PMTiles 或 MapLibre。Google、Apple 和高德地图的商业瓦片不会被直接下载并打包为跨平台离线地图。

生产环境应使用获得授权并满足服务条款的地图供应商。可通过编译参数替换在线瓦片源：

```bash
flutter run \
  --dart-define=OPEN_MAP_TILE_URL=https://your.tile.server/{z}/{x}/{y}.png \
  --dart-define=OPEN_MAP_FALLBACK_TILE_URL=https://your.backup.server/{z}/{x}/{y}.png
```

高德地图仍是国内 Android/iOS 在线地图的候选方案。申请步骤：

1. 在[高德开放平台](https://lbs.amap.com/)创建应用。
2. 分别创建 Android 与 iOS Key，并配置正确的包名、SHA1 或 Bundle ID。
3. 按平台写入原生配置，同时完成高德隐私合规初始化。
4. 接入兼容当前 Flutter 构建链路的高德插件或原生封装。

仅设置 `--dart-define=AMAP_KEY=...` 不会自动接入高德 SDK，也不会替代 Android/iOS 原生 Key 配置。完整调研见 [MAP_INTEGRATION_RESEARCH.md](MAP_INTEGRATION_RESEARCH.md)。

## 平台差异

| 平台 | 地图 | 相册导入 | 海报分享 |
|---|---|---|---|
| Web | 在线开放底图 | 浏览器不能直接列出系统相册，当前使用说明页与示例流程 | 预览 |
| macOS | 在线开放底图 | 系统文件与相册能力 | 预览与系统分享 |
| iOS | 在线开放底图 | `photo_manager` 系统授权 | 预览、保存与系统分享 |
| Android | 在线开放底图 | `photo_manager` 系统授权 | 预览、保存与系统分享 |

## 技术栈

- Flutter / Dart
- Riverpod 状态管理
- go_router 路由
- Hive + SharedPreferences 本地存储
- flutter_map + latlong2 地图渲染
- photo_manager + image_picker 相册与图片选择
- geolocator + permission_handler 定位与权限
- share_plus + gal 分享与保存
- crypto 本地密码 salted hash

## 项目结构

```text
lib/
├── app/                 # 应用入口、路由与主题
├── core/                # 常量、服务、Provider 和工具
├── data/                # 模型与本地 Repository
├── features/            # 按业务拆分的页面与交互
│   ├── auth/            # 登录与注册
│   ├── admin/           # 维护控制台
│   ├── map/             # 地图与地图整备
│   ├── photo/           # 相册导入与足迹确认
│   ├── footprint/       # 足迹列表、创建与详情
│   ├── trip/            # 行程列表、编辑与详情
│   ├── guide/           # 私人攻略
│   ├── discover/        # 精选攻略
│   ├── share/           # 分享预览与海报
│   └── settings/        # 设置
└── shared/              # 跨模块共享组件

assets/                  # 图标、图片与静态数据
native_config/           # 原生权限与配置参考
test/                    # Flutter 测试
```

## 本地运行

### 环境要求

- Flutter 3.27 或更高版本
- Dart 3.6 或更高版本
- iOS/macOS：Xcode 15 或更高版本
- Android：Android Studio 与 Android SDK
- iOS 首次构建需要 CocoaPods

当前版本已使用 Flutter 3.44.1、Dart 3.12.1 完成 Web、macOS 和 Android 构建验证。

### 安装依赖

```bash
flutter pub get
flutter doctor
```

### 启动

```bash
# Web
flutter run -d chrome

# macOS
flutter run -d macos

# 查看可用的 iOS / Android 设备
flutter devices
flutter run -d <device-id>
```

项目已包含 Flutter 平台目录，正常克隆后不需要再次执行 `flutter create .`。

### 质量检查

```bash
flutter analyze
flutter test
```

## 原生权限

iOS 与 Android 需要根据目标能力配置以下权限：

- 相册读取与照片位置信息
- 使用期间定位
- 相机
- 网络状态与网络访问

参考片段位于 [native_config](native_config)。实际发布前应再次核对 iOS `Info.plist`、Android `AndroidManifest.xml`、系统最低版本和应用商店隐私声明。

## 设计语言

- 背景使用浅雾白，保留充足留白，但不做大面积复古奶油色。
- 全局主色为莫兰迪绿，用于导航、主操作和稳定状态。
- 圆形足迹点、细路线、照片角标和轻标签贯穿地图、行程、详情与海报。
- 卡片以轻边线和层级为主，阴影克制，圆角约 `8px`。
- 行程级回忆色只影响与该行程相关的内容，不覆盖全局交互语义。

详细产品与页面规范见 [PRODUCT_GUIDE.md](PRODUCT_GUIDE.md)。

## 文档

- [产品与页面指南](PRODUCT_GUIDE.md)
- [地图接入调研](MAP_INTEGRATION_RESEARCH.md)
- [后端规划](BACKEND_PLAN.md)
- [运行检查清单](RUN_CHECKLIST.md)
- [打开应用说明](OPEN_APP.md)

## 路线图

### v0.2 地图闭环

- [x] 在线开放底图、足迹点与路线
- [x] 定位、地图选点和足迹信息卡片
- [x] 瓦片加载失败后的备用源与预览回退
- [ ] MBTiles 离线底图真实渲染
- [ ] Android/iOS 高德地图专项接入
- [ ] POI 搜索与足迹聚合

### v0.3 旅行回忆

- [x] 行程级预设与自定义调色盘
- [x] 照片导入后的足迹确认流程
- [x] 行程海报初版
- [ ] 从代表照片自动提取回忆色
- [ ] 更多照片拼贴与海报模板

### v0.4 云端能力

- [ ] 真实手机号或邮箱验证码
- [ ] 跨设备账号与数据同步
- [ ] 加密备份与恢复

## 已知限制

- 本地账号只用于当前设备的体验门禁，不等同于云端身份系统。
- 演示验证码会直接显示在应用中，不接真实短信或邮箱服务。
- Web 端不复用原生照片路径模型，因此暂不提供完整系统相册读取。
- 登记离线地图文件不代表地图已经能够读取该文件。
- 精选攻略为演示数据与外链结构，尚未接入第三方官方 API。

## 许可证

当前仓库未附带开源许可证。未经版权所有者明确许可，不得复制、修改或分发项目代码与设计资源。
