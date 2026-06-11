# 「足迹」后端方案选型 v1.0

> 目标：当用户量增长、需要在多设备间同步数据、为公开攻略提供浏览能力时，
> 选择最合适的后端方案。
>
> 文档版本：v1.0  ·  适用项目：travel_mate  ·  维护：技术选型小组

---

## 目录

- [当前现状](#当前现状)
- [业务诉求梳理](#业务诉求梳理)
- [候选方案](#候选方案)
  - [方案 A：Supabase](#方案-a-supabase)
  - [方案 B：Firebase](#方案-b-firebase)
  - [方案 C：自建后端（Node.js + PostgreSQL）](#方案-c-自建后端nodejs--postgresql)
  - [方案 D：混合（自建 + 第三方）](#方案-d-混合自建--第三方)
- [对比矩阵](#对比矩阵)
- [推荐方案](#推荐方案)
- [迁移路径](#迁移路径)
- [数据模型参考](#数据模型参考)
- [成本估算](#成本估算)

---

## 当前现状

| 项 | 状态 |
|---|---|
| 本地存储 | ✅ Hive（已实现） |
| 同步能力 | ❌ 无 |
| 登录 | ❌ 无 |
| 公开内容 | ❌ 无 |
| 后端 | ❌ 未选型 |

**数据规模估算（v1 上线 1 年内）**：
- 注册用户：5,000 - 50,000
- 日活：500 - 5,000
- 行程 / 足迹 / 攻略：人均 30 条，合计 15 万 - 150 万条
- 照片：原文件在客户端，**后端不存图床**（必要时再用 OSS / S3）

---

## 业务诉求梳理

把「后端要做什么」翻译成 7 件事：

1. **账号体系** —— 用户注册 / 登录 / 找回密码
2. **数据同步** —— 多设备看到同一份数据
3. **公开内容** —— 攻略可分享、可被陌生人浏览
4. **离线优先** —— 没网也能用，联网后增量同步
5. **隐私保护** —— 私有 / 公开 / 仅好友 三档可见性
6. **数据导出** —— 用户随时导出 / 删除自己全部数据
7. **扩展性** —— 后续要加评论、点赞、关注等社交能力

---

## 候选方案

### 方案 A：Supabase

**定位**：开源 Firebase 替代品，基于 PostgreSQL。

| 维度 | 详情 |
|---|---|
| 数据库 | PostgreSQL 15（关系型 + JSONB） |
| 认证 | 内置（邮箱、OAuth、手机 OTP） |
| 实时 | Realtime（基于 WebSocket 的订阅） |
| 存储 | S3 兼容（Supabase Storage） |
| 函数 | Edge Functions（Deno） |
| SDK | 官方 Flutter SDK `supabase_flutter` |
| 部署 | 云托管 / 自托管均可 |
| 价格 | 免费 500MB DB + 1GB 存储；Pro $25/月 起 |

**优点**：
- ✅ 开源、可自托管（不被绑定）
- ✅ 直接用 SQL，对熟悉关系型数据库的开发者友好
- ✅ 实时订阅能力对「多设备同步」天然适配
- ✅ Row Level Security（RLS）做隐私控制优雅

**缺点**：
- ❌ 国内访问 Supabase 云服务需科学上网
- ❌ 自托管需要运维（Docker / K8s）
- ❌ 函数冷启动慢（Edge Functions 限制）
- ❌ 中文文档/社区相对 Firebase 少

---

### 方案 B：Firebase

**定位**：Google 的一站式 BaaS，老牌稳定。

| 维度 | 详情 |
|---|---|
| 数据库 | Firestore（NoSQL 文档） |
| 认证 | 内置（Google / Apple / 邮箱 / 手机） |
| 实时 | Firestore 实时同步 |
| 存储 | Cloud Storage |
| 函数 | Cloud Functions |
| SDK | `firebase_core` + 各模块 |
| 部署 | 仅 Google Cloud |
| 价格 | Spark 免费；Blaze 按量 |

**优点**：
- ✅ 文档丰富，社区最广
- ✅ 移动端 SDK 体验最好
- ✅ 实时 + 离线原生支持（`enableIndexedDbPersistence`）
- ✅ 苹果登录、Google 登录开箱即用

**缺点**：
- ❌ **国内访问几乎不可用**（强依赖 Google 服务）
- ❌ NoSQL 数据迁移痛苦（一旦结构变了很难回退）
- ❌ 出口成本不可控（按读次数计费可能爆账单）
- ❌ 锁定 Google 生态

---

### 方案 C：自建后端（Node.js + PostgreSQL）

**定位**：完全自主，从头搭建。

| 维度 | 详情 |
|---|---|
| 数据库 | PostgreSQL（自建 / RDS） |
| 认证 | 自实现（JWT / Session） |
| 实时 | Socket.io / SSE |
| 存储 | 阿里云 OSS / 腾讯云 COS |
| 函数 | 不需要，全在主服务 |
| SDK | 自己写 / 用 Retrofit / Dio |
| 部署 | 云服务器 / 容器服务 |
| 价格 | 服务器 ¥200-500/月，OSS ¥0.12/GB/月 |

**优点**：
- ✅ 国内访问速度最优（部署在阿里云/腾讯云）
- ✅ 完全自主可控，业务定制灵活
- ✅ 数据在自己的服务器，**最合规**（适合未来做商业化）
- ✅ 长期成本可控

**缺点**：
- ❌ 工作量最大（认证、同步、文件上传、推送……全要做）
- ❌ 运维成本高（监控、备份、扩容、灾备）
- ❌ 上线时间晚 2-3 个月
- ❌ 需要专职后端 / DevOps

---

### 方案 D：混合（自建 + 第三方）

**定位**：用第三方 BaaS 解决 80% 工作，剩下 20% 自己写。

**典型组合**：
- 认证 + 实时：Supabase（自托管或海外）
- 静态资源：阿里云 OSS / 腾讯云 COS
- 推送：极光 / 个推
- 数据分析：自建 + 友盟
- 关键 API：自建（部署在阿里云）

**优点**：
- ✅ 取长补短
- ✅ 国内访问快 + 国外 BaaS 的便利
- ✅ 关键业务数据自主

**缺点**：
- ❌ 复杂度高，多套系统协调
- ❌ 数据一致性挑战
- ❌ 团队需要熟悉多套技术栈

---

## 对比矩阵

| 维度 | Supabase | Firebase | 自建 | 混合 |
|---|---|---|---|---|
| **国内访问速度** | ⚠️ 需自托管 | ❌ 不可用 | ✅ 优 | ✅ 优 |
| **上手速度** | ⭐⭐⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐ | ⭐⭐⭐ |
| **数据自主性** | ⭐⭐⭐⭐ | ⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐⭐⭐ |
| **长期成本** | ⭐⭐⭐⭐ | ⭐⭐ | ⭐⭐⭐⭐ | ⭐⭐⭐ |
| **可扩展性** | ⭐⭐⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐⭐⭐ | ⭐⭐⭐⭐⭐ |
| **离线/同步** | ⭐⭐⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐⭐ | ⭐⭐⭐⭐ |
| **合规友好** | ⭐⭐⭐ | ⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐⭐⭐ |
| **运维负担** | ⭐⭐⭐ | ⭐⭐⭐⭐⭐ | ⭐⭐ | ⭐⭐⭐ |
| **适合阶段** | MVP → 增长 | 早期 MVP | 中后期 | 全阶段 |

---

## 推荐方案

### 阶段性推荐

```
┌─────────────┐    ┌──────────────┐    ┌─────────────────┐
│  v0.3-v0.4  │ →  │   v0.5-v1.0  │ →  │     v1.0+       │
│  纯本地      │    │  混合方案     │    │  自建后端为主    │
│  (Hive)     │    │  (Supabase+OSS)│    │  (Node + PG)    │
└─────────────┘    └──────────────┘    └─────────────────┘
   立刻上线         6 个月内             1 年后用户量起来
```

### 当前阶段（v0.3 前后）—— **不接后端**

理由：
- 当前所有功能本地 Hive 完全够用
- 没用户时接 BaaS 是浪费钱
- 「云同步」是 nice-to-have，不是 MVP 必须

### 增长期（用户 > 1000）—— **方案 D 混合**

**推荐组合**：
| 组件 | 选型 | 理由 |
|---|---|---|
| 认证 | **自建 JWT** | 完全可控，方便接入手机号 |
| 行程/足迹/攻略数据 | **自建 REST API** | 关键业务数据，不放第三方 |
| 文件存储 | **阿里云 OSS** | 国内快、便宜 |
| 实时同步 | **自建 WebSocket**（Socket.io） | 长连接稳定 |
| 推送 | **极光推送** | 国内最佳 |
| 数据分析 | **友盟 + 自建** | 用户行为 + 业务数据 |

**架构图**：
```
┌──────────────┐
│  Flutter App │
└──────┬───────┘
       │ HTTPS / WSS
       ▼
┌──────────────────────────┐
│  Nginx (阿里云 SLB)       │
└──────┬───────────────────┘
       │
       ▼
┌──────────────────────────┐
│  Node.js API (ECS × 2)   │  ← JWT 认证 / 业务 CRUD / 同步协议
│  + Socket.io              │
└──────┬───────────────────┘
       │
       ├─→ PostgreSQL (RDS)
       ├─→ Redis (会话/缓存)
       └─→ 阿里云 OSS (照片)
```

**为什么不全用 Supabase**：
- 国内访问慢 → 用户体验差
- 数据在境外 → 监管风险
- 长期成本高（流量计费 + Pro 订阅）

**为什么不全用 Firebase**：
- 国内完全不可用

### 长期（v1.0+ 用户 > 5 万）—— **自建为主 + 第三方辅助**

按需自建：
- 推荐系统
- 搜索（Elasticsearch）
- 数据仓库（ClickHouse）
- 监控（Prometheus + Grafana）

---

## 迁移路径

### 从「纯本地」到「混合方案」的关键步骤

1. **数据模型先抽象**（✅ 已完成）
   - 现状：Model 在 `lib/data/models/`，带 `toJson/fromJson`
   - 行动：保持不变，后端用同构表

2. **本地 UUID 改成全局长 ID**（v0.4）
   - 现状：`uuid.v4()` 本地生成
   - 行动：客户端继续生成，上传时由服务端覆盖为全局 ID（或保留 UUID + 加 server_id 字段）

3. **同步协议设计**（v0.4）
   ```
   POST /sync/trips
   {
     "last_sync_at": "2024-04-01T00:00:00Z",
     "ops": [
       {"type": "create", "table": "trips", "data": {...}},
       {"type": "update", "table": "trips", "id": "...", "data": {...}},
       {"type": "delete", "table": "trips", "id": "..."}
     ]
   }

   ← Response:
   {
     "server_time": "2024-04-02T00:00:00Z",
     "ops": [
       {"type": "create", "table": "trips", "data": {...}},
       ...
     ]
   }
   ```
   - 客户端按 `last_sync_at` 推增量，服务端推这段时间内服务端的变化
   - 冲突解决：LWW（Last Write Wins），用 `updated_at`

4. **登录态注入**（v0.4）
   - Hive 中加 `auth_token` 字段
   - 启动时检查 token，过期则跳登录

5. **逐步迁移**
   - v0.4：先加登录 + 行程同步（最小可用同步）
   - v0.5：加足迹 + 攻略同步
   - v0.6：加公开攻略浏览 + 照片 OSS
   - v1.0：全量数据 + 离线优先 + WebSocket 实时

---

## 数据模型参考

```sql
-- 用户
CREATE TABLE users (
  id            UUID PRIMARY KEY,
  email         TEXT UNIQUE,
  phone         TEXT UNIQUE,
  nickname      TEXT,
  avatar_url    TEXT,
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

-- 行程
CREATE TABLE trips (
  id            UUID PRIMARY KEY,
  user_id       UUID REFERENCES users(id) ON DELETE CASCADE,
  title         TEXT NOT NULL,
  start_date    DATE NOT NULL,
  end_date      DATE NOT NULL,
  cover         TEXT,
  description   TEXT,
  status        TEXT,  -- planning / ongoing / finished
  destinations  TEXT[],
  guide_id      UUID,
  budget        NUMERIC,
  currency      TEXT DEFAULT 'CNY',
  created_at    TIMESTAMPTZ DEFAULT NOW(),
  updated_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_trips_user_updated ON trips(user_id, updated_at);

-- 足迹
CREATE TABLE footprints (
  id            UUID PRIMARY KEY,
  user_id       UUID REFERENCES users(id) ON DELETE CASCADE,
  trip_id       UUID REFERENCES trips(id) ON DELETE SET NULL,
  name          TEXT NOT NULL,
  lat           DOUBLE PRECISION NOT NULL,
  lng           DOUBLE PRECISION NOT NULL,
  address       TEXT,
  city          TEXT,
  country       TEXT,
  type          TEXT,  -- attraction / restaurant / hotel / transport / other
  note          TEXT,
  rating        NUMERIC,
  visited_at    TIMESTAMPTZ,
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_footprints_user ON footprints(user_id);
CREATE INDEX idx_footprints_geo ON footprints USING GIST (point(lng, lat));

-- 照片
CREATE TABLE photos (
  id            UUID PRIMARY KEY,
  user_id       UUID REFERENCES users(id) ON DELETE CASCADE,
  footprint_id  UUID REFERENCES footprints(id) ON DELETE SET NULL,
  trip_id       UUID REFERENCES trips(id) ON DELETE SET NULL,
  oss_key       TEXT NOT NULL,        -- 阿里云 OSS 路径
  width         INT,
  height        INT,
  size_bytes    BIGINT,
  lat           DOUBLE PRECISION,
  lng           DOUBLE PRECISION,
  taken_at      TIMESTAMPTZ,
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

-- 攻略
CREATE TABLE guides (
  id            UUID PRIMARY KEY,
  user_id       UUID REFERENCES users(id) ON DELETE CASCADE,
  title         TEXT NOT NULL,
  content       TEXT,
  cover         TEXT,
  tags          TEXT[],
  destination   TEXT,
  is_public     BOOLEAN DEFAULT FALSE,
  view_count    INT DEFAULT 0,
  like_count    INT DEFAULT 0,
  created_at    TIMESTAMPTZ DEFAULT NOW(),
  updated_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_guides_public_updated ON guides(is_public, updated_at DESC)
  WHERE is_public = TRUE;
```

---

## 成本估算

**假设 1 万月活、5 万注册用户**：

| 项目 | Supabase Pro | Firebase Blaze | 自建（阿里云） |
|---|---|---|---|
| 数据库 | $25/月 | ~$30/月 | ECS 2 核 4G × 2 ≈ ¥400/月<br>RDS PG 1 核 2G ≈ ¥300/月 |
| 文件存储 | 含 100GB | 含 10GB | OSS 100GB ≈ ¥35/月 + 流量 ¥50/月 |
| 函数调用 | 含 500K | 按量 $0.40/M | — |
| 推送 | — | 含 FCM | 极光推送 免费额度内 |
| 实时连接 | 含 200 并发 | 按量 $1/100K | Socket.io 1 核 2G ≈ ¥200/月 |
| 域名/SSL/CDN | — | — | ≈ ¥50/月 |
| **月度小计** | **~$50-200** | **~$100-500** | **¥1000-1500** |
| **年度小计** | **$600-2400** | **$1200-6000** | **¥12000-18000** |

**结论**：
- Supabase 海外用户最划算
- 自建国内用户最划算
- Firebase 在国内基本不可用，不推荐

---

## 决策建议

| 项目阶段 | 推荐 |
|---|---|
| 当前（v0.2 已发布） | 继续纯本地，**不接后端** |
| 6 个月内 | 评估用户量再决定 |
| 用户 > 1000 | **方案 D**：自建 API + 阿里云 OSS + 极光推送 |
| 用户 > 5 万 | 自建为主，考虑微服务拆分 |

**不推荐**：
- ❌ Firebase（国内不可用）
- ❌ Supabase 海外云（国内访问慢、监管风险）

---

## 附录：选型 Checklist

在最终选型前再问一遍：

- [ ] 主要用户在国内吗？→ 倾向自建 / 混合
- [ ] 团队有后端 / DevOps 吗？→ 没有就 Supabase 海外
- [ ] 数据合规要求高吗？→ 必须自建
- [ ] 上线时间紧吗？→ Supabase
- [ ] 预算有限吗？→ Supabase 免费层
- [ ] 需要复杂查询（地理空间、全文搜索）？→ 自建 + PG / ES
- [ ] 未来要做商业化、要拿投资？→ 自建（数据是资产）
- [ ] 永远只是个人小项目？→ 任意，看心情

---

## 参考链接

- [Supabase 官方](https://supabase.com/) · [Flutter SDK](https://pub.dev/packages/supabase_flutter)
- [Firebase 官方](https://firebase.google.com/) · [FlutterFire](https://firebase.flutter.dev/)
- [阿里云 OSS Flutter SDK](https://help.aliyun.com/document_detail/32068.html)
- [PostgreSQL 地理空间索引](https://postgis.net/)
- [Node.js 后端脚手架（推荐 NestJS）](https://nestjs.com/)

---

> 选型不求最先进，只求**最匹配当下阶段**。
> 6 个月后再复盘一次。
