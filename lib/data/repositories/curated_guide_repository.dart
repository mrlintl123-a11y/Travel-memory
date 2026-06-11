import '../models/admin_settings.dart';
import '../models/curated_guide.dart';

class CuratedGuideRepository {
  const CuratedGuideRepository();

  List<CuratedGuide> getFeatured(AdminSettings settings) {
    if (!settings.curatedGuideFeedEnabled) return const [];
    return _items;
  }

  static const _items = <CuratedGuide>[
    CuratedGuide(
      id: 'dali-slow-life',
      title: '大理 3 日慢旅行：古城、洱海和日落路线',
      destination: '大理',
      summary: '整理热门平台常见路线偏好，适合把古城散步、环海骑行和咖啡店停留放进同一趟轻旅行。',
      source: GuideSource.xiaohongshu,
      sourceUrl: 'https://www.xiaohongshu.com/search_result?keyword=%E5%A4%A7%E7%90%86%E6%97%85%E8%A1%8C',
      heatLabel: '热门目的地',
      tags: ['环洱海', '古城', '日落'],
      routeHint: '大理古城 - 喜洲 - 双廊 - 洱海东岸',
      season: '3-6 月 / 9-11 月',
      budgetHint: '轻预算',
      coverColorValue: 0xFF7DA9C4,
    ),
    CuratedGuide(
      id: 'kyoto-first-time',
      title: '京都初访路线：寺社、街巷和季节色',
      destination: '京都',
      summary: '将海外旅行平台高频目的地拆成可记录的足迹线索，适合第一次去京都时做行程相册。',
      source: GuideSource.trip,
      sourceUrl: 'https://www.trip.com/travel-guide/destination/kyoto-430/',
      heatLabel: '海外热门',
      tags: ['寺社', '街巷', '赏樱/红叶'],
      routeHint: '清水寺 - 祇园 - 鸭川 - 岚山',
      season: '春季 / 秋季',
      budgetHint: '中预算',
      coverColorValue: 0xFFE07A5F,
    ),
    CuratedGuide(
      id: 'chiangmai-weekend',
      title: '清迈周末灵感：市集、寺庙和近郊自然',
      destination: '清迈',
      summary: '参考活动平台的热门体验类别，提炼为可收藏的地点和体验标签，不复制平台攻略正文。',
      source: GuideSource.klook,
      sourceUrl: 'https://www.klook.com/city/57-chiang-mai-things-to-do/',
      heatLabel: '活动灵感',
      tags: ['夜市', '寺庙', '近郊'],
      routeHint: '古城寺庙 - 宁曼路 - 夜市 - 素贴山',
      season: '11-2 月',
      budgetHint: '轻预算',
      coverColorValue: 0xFF6B9080,
    ),
    CuratedGuide(
      id: 'shanghai-citywalk',
      title: '上海 Citywalk：街区照片和城市记忆点',
      destination: '上海',
      summary: '把社交平台常见的城市漫步热词转成足迹记录建议，适合用照片生成一条城市路线。',
      source: GuideSource.douyin,
      sourceUrl: 'https://www.douyin.com/search/%E4%B8%8A%E6%B5%B7%20citywalk',
      heatLabel: '城市漫步',
      tags: ['Citywalk', '街区', '咖啡'],
      routeHint: '武康路 - 安福路 - 衡山路 - 徐家汇公园',
      season: '全年',
      budgetHint: '低预算',
      coverColorValue: 0xFFE2C275,
    ),
  ];
}
