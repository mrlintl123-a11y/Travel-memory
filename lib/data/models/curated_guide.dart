enum GuideSource {
  editor,
  xiaohongshu,
  douyin,
  tiktok,
  ctrip,
  trip,
  klook,
}

extension GuideSourceText on GuideSource {
  String get label => switch (this) {
        GuideSource.editor => '编辑精选',
        GuideSource.xiaohongshu => '小红书',
        GuideSource.douyin => '抖音',
        GuideSource.tiktok => 'TikTok',
        GuideSource.ctrip => '携程',
        GuideSource.trip => 'Trip.com',
        GuideSource.klook => 'Klook',
      };
}

class CuratedGuide {
  const CuratedGuide({
    required this.id,
    required this.title,
    required this.destination,
    required this.summary,
    required this.source,
    required this.sourceUrl,
    required this.heatLabel,
    required this.tags,
    required this.routeHint,
    required this.season,
    required this.budgetHint,
    required this.coverColorValue,
  });

  final String id;
  final String title;
  final String destination;
  final String summary;
  final GuideSource source;
  final String sourceUrl;
  final String heatLabel;
  final List<String> tags;
  final String routeHint;
  final String season;
  final String budgetHint;
  final int coverColorValue;
}
