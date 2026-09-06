# Travel Mate 项目状态

更新日期：2026-09-06。本文件是恢复项目上下文的入口；旧讨论、产品指南和后端计划不能替代当前里程碑状态。

## 一句话结论

稳定版仍为 v0.35；v0.4 的 M1 足迹导航与 M2 行程回放已完成，并已合入本地 v0.4 集成分支。尚未发布 v0.4，也未开始 M3 开发。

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
