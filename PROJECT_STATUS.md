# Travel Mate 项目状态

更新日期：2026-09-06。本文件是恢复项目上下文的入口；旧讨论、产品指南和后端计划不能替代当前里程碑状态。

## 一句话结论

稳定版仍为 v0.35；v0.4 的 M1 足迹导航与 M2 行程回放已完成，并已合入 v0.4 集成分支。集成分支与 M2 功能分支均已推送到 `origin`。尚未发布 v0.4，也未开始 M3 开发。

## 版本与分支

| 层级 | 分支 / 位置 | 已确认状态 |
| --- | --- | --- |
| 稳定代码 | `main` | `219640d04beada14bb230315a77611102c5d59c9`，版本 `0.35.0+4` |
| 已安装应用 | `/Applications/TravelMate_Latest.app` | Info.plist 为 `0.35.0` / build `4`；本轮未启动或替换 |
| v0.4 集成 | `feat/v040-dynamic-travel-map` | M2 合并提交 `b1f2618677ae8ab8767f014b02654207e3837ddc` |
| M2 功能分支 | `feat/v040-travel-playback` | `383c8d99e93ab2c0d6fed6fe245920d21c94617c`，保留已验收代码 |

集成 worktree：`/Users/lin/Documents/Travel-worktrees/v040-dynamic-travel-map`。
稳定 tag `v0.35-travel-memory` 属于稳定版本线；不要据此推断 v0.4 已发布。

## 已完成的开发

- M1 — Footprint Navigation：地图、足迹卡片和当前选中项之间的导航基础。集成基线 `1cd1d0321d6cf9cc891c48a8bc456207a56738bc`。
- M2 — Travel Playback：单一行程内按记录时间顺序逐项展示地点，包含启停、暂停/继续、重新回放、速度、相机/预览协调、数据变化保护和无障碍交互。
- M2 的四个开发提交依次为 `47ecce6`（纯逻辑）、`31f621c`（桥接）、`a3ce137`（地图协调）、`383c8d9`（UI）。
- 2026-09-06 使用非快进 merge 合入集成分支，无冲突；合并树与 M2 已验收 HEAD 相同。没有重新设计或修改 M2 生产实现。

回放不是 GPS 轨迹、实际驾车/飞行/步行路线，也不模拟真实停留时长。仅日期或精确时间的合格足迹参与；部分时间和未知时间不会被补造日期。

## 验证记录

历史 M2 Final QA：targeted 273 项、全量 782 项、skipped 0、analyze 无问题、macOS/Web Release 构建通过。

本轮合并后重新执行（不是沿用历史结果）：

- `flutter --no-version-check analyze --no-pub`：无问题。
- `flutter --no-version-check test --no-pub --reporter expanded`：782 项通过，无跳过。
- `flutter --no-version-check build macos --release --no-pub`：通过；只有既有 `photo_manager` 的 `PrivacyInfo.xcprivacy` 构建 warning。
- `flutter --no-version-check build web --release --no-pub`：通过。

这些验证不代表 v0.4 已发布，也不代表已经完成用户真实使用验收。

随后新增独立体验入口（不修改 `lib/`）：5 项体验入口测试通过；含新增测试的全量回归为 787 项通过、无跳过。演示栏对比度调整后另复跑体验入口测试与 analyze。标准 macOS/Web 构建仍指向未改变的 `lib/main.dart`；体验入口单独执行 Web Release 构建。

## 隔离体验入口

入口代码：[`tool/playback_demo.dart`](tool/playback_demo.dart)。只允许浏览器启动；使用真实 `ProviderScope + MapPage`、生产选择流程、默认回放计时器与相机协调。没有调用生产启动流程。

- 四个可回放地点、一个仅月份记录、一个不满足最低地点数的行程，均为合成样例。
- 仓库仅实现演示所需读取；未实现操作直接报错，不继承数据库访问实现。数据库 provider 明确拒绝访问；照片列表为空。
- 生产导入/编辑/详情页面不注册，只显示体验范围说明，不打开真实文件或相册。
- 不创建在线 TileLayer。相机模式使用真实 FlutterMap，但没有网络底图；页面的“正在加载在线开放底图”提示是生产页的现有文字，不表示演示稍后会下载地图。
- 顶部可切换到预览模式；此演示切换会重置整个会话，不用于验证生产中的动态模式切换竞态。
- 地点搜索和定位控件仍属于真实 MapPage；演示验证不使用这些外部服务或申请定位权限。此入口不是完整离线发行版。
- 数据仅在内存中，刷新/重置即重新开始。体验服务只绑定 `127.0.0.1`，不对局域网开放。

重新启动体验（在集成 worktree 执行）：

```bash
flutter --no-version-check build web --release --no-pub --no-web-resources-cdn \
  --target tool/playback_demo.dart \
  --output /Users/lin/Documents/Travel-worktrees/v040-dynamic-travel-map/build/playback-demo
python3 -m http.server 8765 --bind 127.0.0.1 \
  --directory /Users/lin/Documents/Travel-worktrees/v040-dynamic-travel-map/build/playback-demo
```

浏览器打开 `http://127.0.0.1:8765`。该地址依赖本机服务运行；重启电脑后需重新启动服务。在服务终端按 Ctrl+C 可关闭。

体验顺序：点击右侧“行程回放” → 选择“杭州慢游” → 看自动推进 → 暂停/继续 → 结束时检查 4/4 与重新回放 → 重置后体验预览模式。

浏览器实测已确认选择器的 4 个可回放/1 个不参与计数、自动推进、完成停在 4/4、Replay 从 1/4 开始、暂停后持续保持 2/4；活跃卡片上方的“景点”工具可点击，Escape 关闭其面板后仍保持暂停。最终体验说明栏已修正对比度并重新检查。入口测试另覆盖数据库拒绝、无 TileLayer、生产导入路由不可达、Preview 完整闭环和 800×600 无 overflow。

## 后续里程碑与边界

| 项目 | 当前状态 | 下一步 |
| --- | --- | --- |
| M3 — Visited Places | 未开始本轮开发；已有打卡地点页面可复用 | 先确认范围与验收标准，再实施 |
| M4 — Travel Highlights | 尚未开始 | 等待 M3 或重新排序后的产品决定 |
| M5 — Advanced Map Research | 尚未开始 | 研究任务，不承诺完整离线地图实现 |
| 当前阶段交付 | 待用户体验与决策 | 可选择先交付 M1+M2，或继续 M3 |

云同步、后端、完整离线地图渲染、移动端正式发布不自动成为本轮前置任务。旧后端文档中的版本号属于历史规划，不能直接视为当前 v0.4 的承诺。

无法仅凭里程碑个数给出可信完成百分比或工期。对 M1+M2 而言主要剩余体验确认和发布收尾；若目标包含 M3–M5，则仍有新的产品定义、开发与验收工作。

## 安全边界

- 不修改或替换稳定应用，不启动生产入口读取用户数据。
- 不访问 macOS 生产容器、真实 Hive 数据或真实照片。
- 演示只使用合成行程/足迹和内存 provider，禁用在线 TileLayer。
- 本轮允许合并及推送开发分支，但不合并到 `main`、不发布 tag、不自动开始 M3。

## 下次从哪里继续

先读本文件，再确认分支 HEAD 和 clean 状态。先体验 M1+M2，随后由用户选择：先做当前阶段发布收尾，或定义并启动 M3。

推荐先做当前阶段体验确认，再决定是否扩展。两条路径都不能省略最终发布确认：

1. **先交付 M1+M2**：收集体验反馈 → 修复有证据的问题（如有）→ 确认发布范围/版本 → 更新变更说明与发布验证 → 经授权合入 main、打 tag、安装或分发。当前没有执行这些发布动作。
2. **继续 M3**：先定义 Visited Places 相对现有打卡地点页要新增什么、哪些不做、如何验收，再分阶段实现和独立 QA。M4/M5 不顺带开工。
