import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';

/// POI 搜索弹窗
/// 入口：地图顶部搜索按钮
/// 行为：输入关键词 → 联想结果列表 → 点击后地图飞过去
class PoiSearchSheet extends ConsumerStatefulWidget {
  const PoiSearchSheet({super.key});

  @override
  ConsumerState<PoiSearchSheet> createState() => _PoiSearchSheetState();
}

class _PoiSearchSheetState extends ConsumerState<PoiSearchSheet> {
  final _ctrl = TextEditingController();
  List<PoiSearchResult> _results = [];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    setState(() => _results = _mockSearch(q));
  }

  void _onLocate(PoiSearchResult item) {
    Navigator.of(context).pop(
      PoiSearchSelection(
        result: item,
        action: PoiSearchAction.locate,
      ),
    );
  }

  void _onCreate(PoiSearchResult item) {
    Navigator.of(context).pop(
      PoiSearchSelection(
        result: item,
        action: PoiSearchAction.create,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.3,
      maxChildSize: 0.9,
      expand: false,
      builder: (_, controller) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                // 顶部把手
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(top: 8, bottom: 12),
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),

                // 搜索框
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _ctrl,
                    autofocus: true,
                    onChanged: _onChanged,
                    decoration: InputDecoration(
                      hintText: '搜索城市、景点、地标…',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _ctrl.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _ctrl.clear();
                                _onChanged('');
                              },
                            ),
                    ),
                  ),
                ),

                const SizedBox(height: 12),

                // 结果列表
                Expanded(
                  child: _results.isEmpty
                      ? _EmptyState(query: _ctrl.text)
                      : ListView.separated(
                          controller: controller,
                          itemCount: _results.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final item = _results[i];
                            return ListTile(
                              leading: const Icon(
                                Icons.location_on_outlined,
                                color: AppColors.primary,
                              ),
                              title: Text(item.name),
                              subtitle: Text(
                                item.address,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              trailing: IconButton(
                                icon: const Icon(
                                  Icons.add_location_alt_outlined,
                                ),
                                color: AppColors.primary,
                                tooltip: '创建足迹',
                                onPressed: () => _onCreate(item),
                              ),
                              onTap: () => _onLocate(item),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final hasQuery = query.trim().isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasQuery ? Icons.search_off : Icons.travel_explore,
              size: 48,
              color: AppColors.textTertiary,
            ),
            const SizedBox(height: 12),
            Text(
              hasQuery ? '没有找到相关地点' : '试试搜索「杭州」「西湖」「故宫」',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (!hasQuery) ...[
              const SizedBox(height: 8),
              Text(
                '当前为本地示例数据，v0.4 将接入高德 POI 搜索',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum PoiSearchAction {
  locate,
  create,
}

class PoiSearchSelection {
  const PoiSearchSelection({
    required this.result,
    required this.action,
  });

  final PoiSearchResult result;
  final PoiSearchAction action;
}

/// 搜索结果项
class PoiSearchResult {
  const PoiSearchResult({
    required this.name,
    required this.address,
    required this.lat,
    required this.lng,
  });
  final String name;
  final String address;
  final double lat;
  final double lng;
}

/// Mock 搜索数据
/// TODO: v0.4 替换为高德 POI 搜索 API
List<PoiSearchResult> _mockSearch(String q) {
  if (q.trim().isEmpty) return [];
  final all = <PoiSearchResult>[
    const PoiSearchResult(
      name: '西湖',
      address: '浙江省杭州市西湖区龙井路1号',
      lat: 30.242842,
      lng: 120.151506,
    ),
    const PoiSearchResult(
      name: '灵隐寺',
      address: '浙江省杭州市西湖区灵隐路法云弄1号',
      lat: 30.240867,
      lng: 120.099758,
    ),
    const PoiSearchResult(
      name: '故宫博物院',
      address: '北京市东城区景山前街4号',
      lat: 39.916345,
      lng: 116.397155,
    ),
    const PoiSearchResult(
      name: '外滩',
      address: '上海市黄浦区中山东一路',
      lat: 31.240357,
      lng: 121.490592,
    ),
    const PoiSearchResult(
      name: '东方明珠',
      address: '上海市浦东新区世纪大道1号',
      lat: 31.239673,
      lng: 121.499763,
    ),
    const PoiSearchResult(
      name: '成都大熊猫繁育研究基地',
      address: '四川省成都市成华区熊猫大道1375号',
      lat: 30.735358,
      lng: 104.143875,
    ),
    const PoiSearchResult(
      name: '宽窄巷子',
      address: '四川省成都市青羊区金河路口',
      lat: 30.674263,
      lng: 104.061377,
    ),
    const PoiSearchResult(
      name: '大理古城',
      address: '云南省大理白族自治州大理市',
      lat: 25.694767,
      lng: 100.165867,
    ),
    const PoiSearchResult(
      name: '丽江古城',
      address: '云南省丽江市古城区光义街',
      lat: 26.872108,
      lng: 100.233025,
    ),
    const PoiSearchResult(
      name: '鼓浪屿',
      address: '福建省厦门市思明区鼓浪屿',
      lat: 24.448433,
      lng: 118.067017,
    ),
  ];

  final lower = q.toLowerCase();
  return all
      .where(
        (p) => p.name.contains(q) || p.address.toLowerCase().contains(lower),
      )
      .toList();
}
