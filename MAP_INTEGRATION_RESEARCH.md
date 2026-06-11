# 《足迹》地图接入与离线方案调研

更新时间：2026-06-05

## 1. 当前实施状态

2026-06-05 已完成第一阶段：

- Web、桌面和移动端已接入 `flutter_map` 在线开放底图。
- 足迹点、时间路线、选中照片卡片、缩放、视野复位和当前位置已接入。
- 移动端长按、桌面右键地图可带坐标创建打卡地点。
- 在线瓦片失败、离线模式或手动切换时仍保留自绘足迹预览。

仍需继续完成：

1. Android/iOS 的高德原生地图。
2. MBTiles 真实读取与渲染。
3. 高德城市离线包 Platform Channel。
4. 天气、景点 POI 和照片聚合信息层。

## 2. 推荐的地图架构

不建议让一个地图供应商承担全部平台和离线需求。初版采用三层结构：

| 场景 | 推荐实现 | 用途 |
| --- | --- | --- |
| Web 在线地图 | `flutter_map` 或 `flutter-maplibre` | 让当前浏览器预览先显示真实可缩放底图 |
| 国内 Android/iOS 在线地图 | 高德地图 SDK | 国内坐标、POI、定位和路线体验更稳定 |
| Android/iOS/macOS 离线地图 | MBTiles，后续可升级 PMTiles/MapLibre | 用户出发前下载目的地区域地图包 |
| 所有平台兜底 | 当前足迹预览地图 | 无 Key、无网络、无离线包时仍能查看足迹 |

建议的地图模式：

- `在线地图：中国`：Android/iOS 使用高德。
- `在线地图：全球`：使用授权的开放地图服务。
- `离线地图包`：从本地 MBTiles/PMTiles 包加载。
- `足迹预览`：只显示足迹点、路线和照片，不依赖底图。

## 3. 离线地图方案对比

### 3.1 高德原生离线地图

高德 Android/iOS 3D 地图 SDK 支持按城市下载、暂停、更新和删除离线地图。
设备存在离线数据时，SDK 会优先加载本地数据。

适合：

- 中国大陆 Android/iOS 用户。
- 城市级下载和出发前准备。
- 与高德在线地图共用一套地图体验。

当前障碍：

- 现有 `amap_flutter_map 3.0.0` 没有暴露高德离线地图管理接口。
- 需要新增 Android/iOS 原生 Platform Channel，分别调用
  `OfflineMapManager` 和 `MAOfflineMap`。
- 不能用于 Flutter Web。

官方文档：

- [高德 Android 使用离线地图](https://lbs.amap.com/api/android-sdk/guide/create-map/offline-map)
- [高德 iOS 使用离线地图](https://lbs.amap.com/api/ios-sdk/guide/create-map/use-offlinemap?type=spa)

### 3.2 MBTiles

MBTiles 是 SQLite 单文件地图包，适合作为第一版开放离线底图格式。用户可以导入一个
城市、国家或旅行区域的 `.mbtiles` 文件，应用读取其中的栅格或矢量瓦片。

适合：

- 第一版先完成“选择文件 -> 校验 -> 显示覆盖范围 -> 离线渲染”闭环。
- Android、iOS、macOS、Windows、Linux。
- 按旅行目的地管理地图包。

Flutter 候选：

- [`flutter_map`](https://github.com/fleaflet/flutter_map)
- [`flutter_map_mbtiles`](https://pub.dev/packages/flutter_map_mbtiles)
- [`mbtiles`](https://pub.dev/packages/mbtiles)

限制：

- 浏览器不能直接按原生文件路径长期读取 SQLite 文件，Web 离线需要单独设计
  IndexedDB、Service Worker 或本地 HTTP 服务。
- 地图包必须来自允许离线分发的数据源。

### 3.3 PMTiles / MapLibre

PMTiles 将瓦片和索引放入单个归档文件，可通过 HTTP Range Request 按需读取，
适合较大的全球或国家级矢量地图。MapLibre 更适合实现自定义地图配色、景点图层、
路线、热力图和后续天气覆盖层。

适合：

- 第二阶段统一全球地图风格。
- 需要矢量地图、动态配色和丰富图层。
- 自托管或使用明确授权的地图数据。

候选：

- [`josxha/flutter-maplibre`](https://github.com/josxha/flutter-maplibre)
- [`protomaps/PMTiles`](https://github.com/protomaps/PMTiles)
- [`flutter_map_pmtiles`](https://pub.dev/packages/flutter_map_pmtiles)
- [`StrikeLines/flutter-maplibre-gl-mbtiles`](https://github.com/StrikeLines/flutter-maplibre-gl-mbtiles)
  仅作为原型参考，不作为核心依赖。

注意：

- `flutter_map_pmtiles` 当前发布平台不包含 Web。
- MapLibre 的离线区域下载在 Android/iOS 有现成能力，Web 端缓存仍需单独实现。
- PMTiles 更适合第二阶段，不建议阻塞第一版真实地图上线。

## 4. 地图数据许可边界

- 不直接下载或重新打包 Google Maps 瓦片。Google Map Tiles API 明确限制未授权缓存、
  数据提取和离线使用。
- 不把 Apple Maps 数据导出为 App 自有离线包。Apple Maps 应通过 MapKit 等官方接口
  使用，不能自行抓取或缓存其地图数据。
- OpenStreetMap 数据是开放的，但 `tile.openstreetmap.org` 公共瓦片服务器禁止批量
  下载和离线预取。离线包应使用自托管数据、允许离线下载的商业供应商，或合法生成的
  OSM 衍生数据。
- 无论在线还是离线，都要在地图界面保留数据来源和许可署名。

参考：

- [OpenStreetMap Tile Usage Policy](https://operations.osmfoundation.org/policies/tiles/)
- [Google Map Tiles API Policies](https://developers.google.com/maps/documentation/tile/policies)
- [Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

## 5. GitHub 可参考项目

### 地图渲染与离线基础

- [`fleaflet/flutter_map`](https://github.com/fleaflet/flutter_map)：
  Flutter 跨平台栅格地图，适合当前 Web 预览快速接入。
- [`JaffaKetchup/flutter_map_tile_caching`](https://github.com/JaffaKetchup/flutter_map_tile_caching)：
  `flutter_map` 的缓存和区域下载扩展。只能对许可允许的瓦片源启用。
- [`josxha/flutter-maplibre`](https://github.com/josxha/flutter-maplibre)：
  较新的 MapLibre Flutter 实现，支持 Web、Android、iOS、macOS 和 Windows。
- [`protomaps/PMTiles`](https://github.com/protomaps/PMTiles)：
  单文件地图归档规范和工具链。
- [`organicmaps/organicmaps`](https://github.com/organicmaps/organicmaps)：
  成熟的全球离线地图产品，可重点参考“国家/地区下载、更新、存储管理”交互。

### 旅行足迹和地图交互参考

- [`Freika/dawarich`](https://github.com/Freika/dawarich)：
  可参考位置历史、地图时间线和隐私优先的数据组织。
- [`umap-project/umap`](https://github.com/umap-project/umap)：
  可参考自定义地点图层、标记、路线和地图分享。
- [`SajithAnuradha/Mango-Map`](https://github.com/SajithAnuradha/Mango-Map)：
  Flutter 旅行地图原型，可参考页面交互，不建议直接作为依赖。

这些项目用于学习架构和交互。正式采用代码前仍需逐项检查许可证、维护活跃度和平台
兼容性。

## 6. 高德 API Key 申请指引

控制台：[高德开放平台控制台](https://console.amap.com/)

### Android Key

1. 注册并完成高德开发者认证。
2. 在控制台创建应用，名称可填写“足迹”。
3. 点击“添加新 Key”，服务选择“Android 平台 SDK”。
4. 当前项目 Package Name 填写：

   ```text
   com.travel.mate.travel_mate
   ```

5. 分别填写调试版和发布版证书 SHA1。

   在安装好 Android Studio/JDK 后，可在项目根目录运行：

   ```bash
   cd android
   ./gradlew signingReport
   ```

   或使用：

   ```bash
   keytool -list -v \
     -alias androiddebugkey \
     -keystore "$HOME/.android/debug.keystore" \
     -storepass android \
     -keypass android
   ```

6. 当前电脑命令行暂未找到 Java Runtime，因此现在无法自动读取 SHA1。安装 Android
   Studio 后可以直接使用其内置 JDK 执行上述命令。

官方指引：

- [Android 地图 SDK 获取 Key](https://lbs.amap.com/api/android-sdk/guide/create-project/get-key)
- [Android Key、权限和 Manifest 配置](https://lbs.amap.com/api/android-sdk/guide/create-project/dev-attention)

### iOS Key

1. 在同一应用下添加新 Key，服务选择“iOS 平台 SDK”。
2. 当前项目 Bundle ID 填写：

   ```text
   com.travel.mate.travelMate
   ```

3. 一个 Key 只绑定一个应用标识；正式发布前再确认 Bundle ID 是否需要调整为最终品牌
   域名。

官方指引：

- [iOS 地图 SDK 获取 Key](https://lbs.amap.com/api/ios-sdk/guide/create-project/get-key)

### Web Key

高德 Flutter 插件不能直接在 Web 中渲染地图。若未来 Web 也使用高德，需要单独申请
Web 端 Key，并接入高德 JavaScript API 2.0 及安全密钥。第一版更建议 Web 使用
`flutter_map` 或 `flutter-maplibre`，避免同时维护 Flutter Widget 和 JavaScript
桥接。

## 7. 拿到 Key 后还要完成的代码工作

仅提供 `--dart-define=AMAP_KEY=...` 不足以显示地图，还需要：

1. Android `AndroidManifest.xml` 加入网络、定位权限和高德 Key。
2. iOS `Info.plist` 加入定位用途说明，并在原生初始化阶段设置高德 Key。
3. 在调用任何高德 SDK 接口前完成隐私合规初始化和用户同意流程。
4. `MapPage` 根据平台创建真实地图组件，而不是始终返回 `_MapPreviewScaffold`。
5. 将足迹坐标转换为 Marker，将行程路线转换为 Polyline。
6. 原生地图失败时自动回退足迹预览，并显示可操作的错误原因。
7. 高德离线能力需要另写 Android/iOS Platform Channel。

Key 不应提交到公开仓库。开发时使用本地构建变量或未纳入版本控制的配置文件。

## 8. 推荐实施顺序

### 第一阶段：先让当前 Web 预览出现真实地图

- [x] 接入 `flutter_map`。
- [x] 使用允许在线展示的测试瓦片服务，并正确显示来源署名。
- [x] 将现有足迹点、路线和底部照片卡片叠加到真实地图上。
- [x] 保留自绘地图作为离线模式和无网络兜底。

### 第二阶段：开放离线地图包

- 第一版只支持区域级 `.mbtiles`。
- 导入时读取元数据、边界、缩放级别、格式、大小和来源。
- 地图整备页增加下载状态、可用区域、删除、更新和剩余空间。
- Web 先显示“不支持浏览器离线包”，移动端/macOS 完成真实离线渲染。

### 第三阶段：接入高德移动端

- 用户提供 Android/iOS Key。
- 完成原生权限、隐私合规和真实高德地图。
- 使用 Platform Channel 接入高德城市离线包管理。

### 第四阶段：全球矢量地图和旅行图层

- 评估迁移到 MapLibre + PMTiles。
- 增加景点、天气快照、路线和照片聚合图层。
- 地图颜色可跟随每趟旅行的照片调色盘，但道路、文字和定位信息必须保持可读性。

结论：在线开放地图已跑通。下一步优先完成 MBTiles 元数据读取和移动端/macOS 离线
渲染；高德 Key 到位后，再补 Android/iOS 原生地图和城市离线下载。
