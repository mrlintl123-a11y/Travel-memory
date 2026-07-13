import 'package:flutter/material.dart';

import '../../../../core/services/place_search_service.dart';

/// User-triggered POI search. Results come from the replaceable shared place
/// search service; typing alone never performs network requests or selects a
/// candidate.
class PoiSearchSheet extends StatefulWidget {
  const PoiSearchSheet({
    super.key,
    this.service = const DefaultPlaceSearchService(),
    this.proximityHint,
    this.initialScope = PlaceSearchScope.global,
  });

  final PlaceSearchService service;
  final PlaceSearchProximity? proximityHint;
  final PlaceSearchScope initialScope;

  @override
  State<PoiSearchSheet> createState() => _PoiSearchSheetState();
}

class _PoiSearchSheetState extends State<PoiSearchSheet> {
  final _ctrl = TextEditingController();
  final _otherCountryCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  List<PoiSearchResult> _results = const [];
  late PlaceSearchScope _scope = widget.initialScope;
  bool _searching = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _otherCountryCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  PlaceSearchOptions get _options => PlaceSearchOptions(
        scope: _scope,
        proximity: widget.proximityHint?.isValid ?? false
            ? widget.proximityHint
            : null,
        otherCountryOrRegion: _otherCountryCtrl.text,
        cityHint: _cityCtrl.text,
      );

  Future<void> _search() async {
    final query = _ctrl.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
    });
    try {
      if (_scope == PlaceSearchScope.other &&
          _otherCountryCtrl.text.trim().isEmpty) {
        setState(() {
          _searching = false;
          _error = '请先输入要搜索的国家或地区';
        });
        return;
      }
      final places = await widget.service.search(query, options: _options);
      if (!mounted) return;
      setState(() {
        _results = [for (final place in places) PoiSearchResult(place)];
      });
    } on PlaceSearchServiceException catch (error) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _error = '地点搜索暂时不可用，请检查网络或改用手动选点';
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _finish(PoiSearchResult item, PoiSearchAction action) {
    Navigator.of(context).pop(
      PoiSearchSelection(result: item, action: action),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final modeLabel = switch (widget.service) {
      DefaultPlaceSearchService(:final modeLabel) => modeLabel,
      PlatformPlaceSearchService() => '系统在线地点搜索',
      LocalPlaceSearchService() => '离线有限目录；不能覆盖所有真实地点',
      _ => '已配置可替换地点搜索服务',
    };
    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.38,
      maxChildSize: 0.92,
      expand: false,
      builder: (_, controller) {
        return SafeArea(
          top: false,
          child: Material(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(top: 8, bottom: 12),
                  decoration: BoxDecoration(
                    color: colors.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DropdownButtonFormField<PlaceSearchScope>(
                    key: const ValueKey('poi-search-scope'),
                    initialValue: _scope,
                    decoration: const InputDecoration(
                      labelText: '搜索范围',
                      prefixIcon: Icon(Icons.public),
                    ),
                    items: [
                      for (final scope in PlaceSearchScope.values)
                        DropdownMenuItem(
                          value: scope,
                          child: Text(scope.label),
                        ),
                    ],
                    onChanged: _searching
                        ? null
                        : (scope) {
                            if (scope == null) return;
                            setState(() {
                              _scope = scope;
                              _results = const [];
                              _searched = false;
                              _error = null;
                            });
                          },
                  ),
                ),
                if (_scope == PlaceSearchScope.other)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: TextField(
                      key: const ValueKey('poi-search-other-country'),
                      controller: _otherCountryCtrl,
                      enabled: !_searching,
                      decoration: const InputDecoration(
                        labelText: '国家或地区',
                        hintText: '例如 英国、法国、新加坡',
                        prefixIcon: Icon(Icons.flag_outlined),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: TextField(
                    key: const ValueKey('poi-search-city'),
                    controller: _cityCtrl,
                    enabled: !_searching,
                    decoration: const InputDecoration(
                      labelText: '城市（可选）',
                      hintText: '例如 Sydney、Kensington、东京',
                      prefixIcon: Icon(Icons.location_city_outlined),
                    ),
                  ),
                ),
                if (widget.proximityHint?.isValid ?? false)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                    child: Row(
                      children: [
                        Icon(
                          Icons.near_me_outlined,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '已按当前 GPS / 地图位置优先排列附近候选，不使用 IP',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: TextField(
                    key: const ValueKey('poi-search-query'),
                    controller: _ctrl,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      hintText: '搜索城市、景点、地标…',
                      prefixIcon: const Icon(Icons.travel_explore),
                      suffixIcon: _searching
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox.square(
                                dimension: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : IconButton(
                              tooltip: '开始搜索',
                              onPressed:
                                  _ctrl.text.trim().isEmpty ? null : _search,
                              icon: const Icon(Icons.search),
                            ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          modeLabel,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 12),
                Expanded(
                  child: _results.isEmpty
                      ? _EmptyState(
                          searched: _searched,
                          error: _error,
                        )
                      : ListView.separated(
                          controller: controller,
                          itemCount: _results.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final item = _results[i];
                            final place = item.place;
                            final details = <String>[
                              if (place.areaLabel.isNotEmpty) place.areaLabel,
                              if (place.address?.trim().isNotEmpty ?? false)
                                place.address!.trim(),
                              '${place.lat.toStringAsFixed(6)}, '
                                  '${place.lng.toStringAsFixed(6)} · WGS84',
                              '来源：${place.providerLabel}',
                              if (place.attributionLabel case final value?)
                                value,
                            ];
                            return ListTile(
                              leading: Icon(
                                Icons.location_on_outlined,
                                color: colors.primary,
                              ),
                              title: Text(place.name),
                              subtitle: Text(details.join('\n')),
                              isThreeLine: true,
                              trailing: IconButton(
                                icon: const Icon(
                                  Icons.add_location_alt_outlined,
                                ),
                                color: colors.primary,
                                tooltip: '确认候选并创建足迹',
                                onPressed: () =>
                                    _finish(item, PoiSearchAction.create),
                              ),
                              onTap: () =>
                                  _finish(item, PoiSearchAction.locate),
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
  const _EmptyState({required this.searched, this.error});

  final bool searched;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final message = error ??
        (searched
            ? '没有找到候选地点。可换关键词或范围，返回地图手动选点；在照片编辑页也可手动输入 WGS84 经纬度。'
            : '默认搜索全球。可选国家 / 地区后再输入城市、景点或地标。');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              error == null ? Icons.travel_explore : Icons.cloud_off_outlined,
              size: 48,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '不会自动采用第一个结果；只有你选择候选后才会使用坐标。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

enum PoiSearchAction { locate, create }

class PoiSearchSelection {
  const PoiSearchSelection({required this.result, required this.action});

  final PoiSearchResult result;
  final PoiSearchAction action;
}

class PoiSearchResult {
  const PoiSearchResult(this.place);

  final PlaceSearchResult place;

  String get name => place.name;
  String get address => place.address ?? place.areaLabel;
  double get lat => place.lat;
  double get lng => place.lng;
}
