import 'package:flutter/material.dart';

import '../../../../core/services/place_search_service.dart';

Future<PlaceSearchResult?> showPlaceSearchDialog(
  BuildContext context, {
  PlaceSearchService service = const DefaultPlaceSearchService(),
  PlaceSearchProximity? proximityHint,
  PlaceSearchScope initialScope = PlaceSearchScope.global,
}) {
  return showDialog<PlaceSearchResult>(
    context: context,
    builder: (_) => _PlaceSearchDialog(
      service: service,
      proximityHint: proximityHint,
      initialScope: initialScope,
    ),
  );
}

class _PlaceSearchDialog extends StatefulWidget {
  const _PlaceSearchDialog({
    required this.service,
    required this.initialScope,
    this.proximityHint,
  });

  final PlaceSearchService service;
  final PlaceSearchProximity? proximityHint;
  final PlaceSearchScope initialScope;

  @override
  State<_PlaceSearchDialog> createState() => _PlaceSearchDialogState();
}

class _PlaceSearchDialogState extends State<_PlaceSearchDialog> {
  final _controller = TextEditingController();
  final _otherCountryController = TextEditingController();
  final _cityController = TextEditingController();
  List<PlaceSearchResult> _results = const [];
  late PlaceSearchScope _scope = widget.initialScope;
  bool _searching = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _otherCountryController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  PlaceSearchOptions get _options => PlaceSearchOptions(
        scope: _scope,
        proximity: widget.proximityHint?.isValid ?? false
            ? widget.proximityHint
            : null,
        otherCountryOrRegion: _otherCountryController.text,
        cityHint: _cityController.text,
      );

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
    });
    try {
      if (_scope == PlaceSearchScope.other &&
          _otherCountryController.text.trim().isEmpty) {
        setState(() {
          _searching = false;
          _error = '请先输入要搜索的国家或地区。';
        });
        return;
      }
      final results = await widget.service.search(query, options: _options);
      if (!mounted) return;
      final normalized = <PlaceSearchResult>[];
      for (final result in results) {
        try {
          normalized.add(result.normalizedForDatabase());
        } on ArgumentError {
          // Ignore malformed candidates without hiding valid provider results.
        }
      }
      setState(() => _results = normalized);
    } on PlaceSearchServiceException catch (error) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _error = '${error.message}，或返回手动输入 WGS84 经纬度。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _error = '地点搜索暂时不可用，请检查网络后重试，或返回手动输入 WGS84 经纬度。';
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('搜索并确认地点'),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(context).height - 180)
            .clamp(400.0, 560.0)
            .toDouble(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '结果不会自动应用。请核对区域和经纬度后，手动选择一个候选地点。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            _SearchModeBanner(service: widget.service),
            const SizedBox(height: 12),
            DropdownButtonFormField<PlaceSearchScope>(
              key: const ValueKey('place-search-scope'),
              initialValue: _scope,
              decoration: const InputDecoration(
                labelText: '搜索范围',
                prefixIcon: Icon(Icons.public),
              ),
              items: [
                for (final scope in PlaceSearchScope.values)
                  DropdownMenuItem(value: scope, child: Text(scope.label)),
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
            if (_scope == PlaceSearchScope.other) ...[
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('place-search-other-country'),
                controller: _otherCountryController,
                enabled: !_searching,
                decoration: const InputDecoration(
                  labelText: '国家或地区',
                  hintText: '例如 英国、法国、新加坡',
                  prefixIcon: Icon(Icons.flag_outlined),
                ),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('place-search-city'),
              controller: _cityController,
              enabled: !_searching,
              decoration: const InputDecoration(
                labelText: '城市（可选）',
                hintText: '例如 Sydney、Kensington、东京',
                prefixIcon: Icon(Icons.location_city_outlined),
              ),
            ),
            if (widget.proximityHint?.isValid ?? false) ...[
              const SizedBox(height: 8),
              Text(
                '已使用照片 GPS 优先排列附近候选（不使用 IP 定位）。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('place-search-query'),
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: '地点名称',
                hintText: '例如 东京塔、香港中环、悉尼歌剧院',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: '搜索',
                  onPressed: _searching ? null : _search,
                  icon: const Icon(Icons.arrow_forward),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_searching) const LinearProgressIndicator(minHeight: 2),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 6),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        _searched
                            ? '在线和离线有限目录中没有匹配结果。可返回后手动输入地点名称和 WGS84 经纬度。'
                            : '输入地点名称后搜索',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        final place = _results[index];
                        final area = place.areaLabel;
                        return ListTile(
                          leading: const Icon(Icons.location_on_outlined),
                          title: Text(place.name),
                          subtitle: Text(
                            [
                              if (area.isNotEmpty) area,
                              if (place.address?.isNotEmpty ?? false)
                                place.address!,
                              '${place.lat.toStringAsFixed(6)}, '
                                  '${place.lng.toStringAsFixed(6)} · WGS84',
                              '来源：${place.providerLabel}',
                              if (place.attributionLabel case final value?)
                                value,
                            ].join('\n'),
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.check_circle_outline),
                          onTap: () => Navigator.of(
                            context,
                          ).pop(place.normalizedForDatabase()),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

class _SearchModeBanner extends StatelessWidget {
  const _SearchModeBanner({required this.service});

  final PlaceSearchService service;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final mode = switch (service) {
      DefaultPlaceSearchService(:final modeLabel) => modeLabel,
      PlatformPlaceSearchService() => '系统在线地点搜索；搜索失败时可返回手动输入',
      LocalPlaceSearchService() => '离线有限目录；不能覆盖所有真实地点',
      _ => '已配置地点搜索服务；找不到时可切换手动模式',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '当前模式：$mode\n手动模式：取消搜索后填写地点名称和 WGS84 经纬度。',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSecondaryContainer,
            ),
      ),
    );
  }
}
