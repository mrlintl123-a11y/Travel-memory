import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../data/models/footprint.dart';
import '../../../../shared/widgets/empty_view.dart';

enum _FootprintMaintenanceAction { identifyLocations, tripSuggestions }

class FootprintListPage extends ConsumerStatefulWidget {
  const FootprintListPage({super.key});

  @override
  ConsumerState<FootprintListPage> createState() => _FootprintListPageState();
}

class _FootprintListPageState extends ConsumerState<FootprintListPage> {
  static const _catalog = FootprintCatalogService();

  final _searchController = TextEditingController();
  FootprintSortMode _sortMode = FootprintSortMode.travelNewest;
  FootprintGroupMode _groupMode = FootprintGroupMode.time;
  FootprintTimeFilter _timeFilter = const FootprintTimeFilter();
  String? _countryFilter;
  String? _cityFilter;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final photos = ref.watch(photoRepositoryProvider).getAll();
    final allItems = _catalog.buildItems(footprints, photos: photos);
    final filter = FootprintCatalogFilter(
      query: _searchController.text,
      time: _timeFilter,
      country: _countryFilter,
      city: _cityFilter,
    );
    final visible = _catalog.filterAndSort(
      allItems,
      filter: filter,
      sort: _sortMode,
    );
    final groups = _catalog.group(
      visible,
      mode: _groupMode,
      sort: _sortMode,
    );
    final rows = _flatten(groups, _groupMode);

    return Scaffold(
      appBar: AppBar(
        title: const Text('足迹'),
        actions: [
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            tooltip: '导入照片',
            onPressed: () => context.push(RouteNames.photoImport),
          ),
          PopupMenuButton<_FootprintMaintenanceAction>(
            tooltip: '足迹整理',
            onSelected: (value) {
              switch (value) {
                case _FootprintMaintenanceAction.identifyLocations:
                  context.push(RouteNames.footprintLocationMaintenance);
                  break;
                case _FootprintMaintenanceAction.tripSuggestions:
                  context.push(RouteNames.tripSuggestions);
                  break;
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _FootprintMaintenanceAction.identifyLocations,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.public_outlined),
                  title: Text('补全地点信息'),
                  subtitle: Text('识别已有 GPS 足迹的国家和城市'),
                ),
              ),
              PopupMenuItem(
                value: _FootprintMaintenanceAction.tripSuggestions,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.auto_awesome_outlined),
                  title: Text('查看旅行建议'),
                  subtitle: Text('按真实时间和 GPS 距离整理'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: footprints.isEmpty
          ? EmptyView(
              icon: Icons.add_location_alt_outlined,
              title: '还没有照片足迹',
              subtitle: '先导入带定位的照片，系统会帮你把地点串成可回看的路线。',
              accentColor: AppColors.memoryRoute,
              action: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.push(RouteNames.photoImport),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('导入照片生成足迹'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => context.push(RouteNames.footprintCreate),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('手动添加地点'),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                _buildControls(context, allItems, visible.length),
                const Divider(height: 1),
                Expanded(
                  child: visible.isEmpty
                      ? _EmptySearchResult(onReset: _resetFilters)
                      : ListView.builder(
                          key: const ValueKey('footprint-catalog-list'),
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final header = row.header;
                            if (header != null) {
                              return _GroupHeader(
                                label: header,
                                count: row.count,
                              );
                            }
                            return _FootprintTile(
                              item: row.item!,
                              showImportedAt: _sortMode ==
                                  FootprintSortMode.recentlyImported,
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: footprints.isEmpty
          ? null
          : FloatingActionButton(
              onPressed: () => context.push(RouteNames.footprintCreate),
              tooltip: '添加足迹',
              child: const Icon(Icons.add),
            ),
    );
  }

  Widget _buildControls(
    BuildContext context,
    List<FootprintCatalogItem> allItems,
    int visibleCount,
  ) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('footprint-search'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '搜索地点、城市、国家或年份',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜索',
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                PopupMenuButton<FootprintSortMode>(
                  key: const ValueKey('footprint-sort'),
                  tooltip: '排序：${_sortMode.label}',
                  icon: const Icon(Icons.sort),
                  onSelected: (value) => setState(() {
                    _sortMode = value;
                    if (value == FootprintSortMode.recentlyImported) {
                      // "最近导入" is a global record-order view. Time or
                      // region grouping would reorder its sections and hide the
                      // newest record below an older travel-time group.
                      _groupMode = FootprintGroupMode.none;
                    } else if ((value == FootprintSortMode.country ||
                            value == FootprintSortMode.city) &&
                        _groupMode == FootprintGroupMode.time) {
                      _groupMode = FootprintGroupMode.region;
                    }
                  }),
                  itemBuilder: (context) => [
                    for (final mode in FootprintSortMode.values)
                      PopupMenuItem(
                        value: mode,
                        child: Row(
                          children: [
                            Icon(
                              mode == _sortMode
                                  ? Icons.check
                                  : Icons.sort_outlined,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Text(mode.label),
                          ],
                        ),
                      ),
                  ],
                ),
                IconButton(
                  key: const ValueKey('footprint-filter'),
                  tooltip: '筛选时间和地区',
                  onPressed: () => _showFilterSheet(allItems),
                  icon: Badge(
                    isLabelVisible: _hasFilters,
                    child: const Icon(Icons.tune),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<FootprintGroupMode>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  minimumSize: WidgetStatePropertyAll(Size(88, 40)),
                  padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 14),
                  ),
                ),
                segments: [
                  for (final mode in FootprintGroupMode.values)
                    ButtonSegment(
                      value: mode,
                      enabled: _isGroupModeEnabled(mode),
                      label: Text(mode.label, softWrap: false),
                    ),
                ],
                selected: {_groupMode},
                onSelectionChanged: (selection) {
                  setState(() => _groupMode = selection.single);
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.swap_vert, size: 16, color: colors.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '排序：${_sortMode.label}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Text(
                  '$visibleCount / ${allItems.length}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ],
            ),
            if (_hasFilters) ...[
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (_timeFilter.isActive)
                      _FilterChip(
                        label: _timeFilter.label,
                        onDeleted: () => setState(
                          () => _timeFilter = const FootprintTimeFilter(),
                        ),
                      ),
                    if (_countryFilter != null)
                      _FilterChip(
                        label: _countryFilter!,
                        onDeleted: () => setState(() {
                          _countryFilter = null;
                          _cityFilter = null;
                        }),
                      ),
                    if (_cityFilter != null)
                      _FilterChip(
                        label: _cityFilter!,
                        onDeleted: () => setState(() => _cityFilter = null),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool get _hasFilters =>
      _timeFilter.isActive || _countryFilter != null || _cityFilter != null;

  bool _isGroupModeEnabled(FootprintGroupMode mode) {
    return switch (_sortMode) {
      FootprintSortMode.recentlyImported => mode == FootprintGroupMode.none,
      FootprintSortMode.country ||
      FootprintSortMode.city =>
        mode != FootprintGroupMode.time,
      FootprintSortMode.travelNewest || FootprintSortMode.travelOldest => true,
    };
  }

  Future<void> _showFilterSheet(List<FootprintCatalogItem> allItems) async {
    var selectedTime = _timeFilter;
    var selectedCountry = _countryFilter;
    var selectedCity = _cityFilter;
    final years = _catalog.availableYears(allItems);
    final countries = _catalog.availableCountries(allItems);

    final result = await showModalBottomSheet<_FilterSelection>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          final cities = _catalog.availableCities(
            allItems,
            country: selectedCountry,
          );
          if (selectedCity != null && !cities.contains(selectedCity)) {
            selectedCity = null;
          }
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.82,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  Text('筛选足迹', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 18),
                  Text('旅行时间', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: !selectedTime.isActive,
                        onSelected: (_) => setSheetState(
                          () => selectedTime = const FootprintTimeFilter(),
                        ),
                      ),
                      for (final year in years)
                        ChoiceChip(
                          label: Text('$year'),
                          selected: !selectedTime.unknownOnly &&
                              selectedTime.year == year,
                          onSelected: (_) => setSheetState(
                            () =>
                                selectedTime = FootprintTimeFilter(year: year),
                          ),
                        ),
                      ChoiceChip(
                        label: const Text('时间未知'),
                        selected: selectedTime.unknownOnly,
                        onSelected: (_) => setSheetState(
                          () => selectedTime = const FootprintTimeFilter(
                            unknownOnly: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (selectedTime.year != null &&
                      !selectedTime.unknownOnly) ...[
                    const SizedBox(height: 14),
                    Text('月份', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('全年'),
                          selected: selectedTime.month == null &&
                              !selectedTime.monthUnknownOnly,
                          onSelected: (_) => setSheetState(
                            () => selectedTime = FootprintTimeFilter(
                              year: selectedTime.year,
                            ),
                          ),
                        ),
                        for (var month = 1; month <= 12; month++)
                          ChoiceChip(
                            label: Text('$month月'),
                            selected: selectedTime.month == month,
                            onSelected: (_) => setSheetState(
                              () => selectedTime = FootprintTimeFilter(
                                year: selectedTime.year,
                                month: month,
                              ),
                            ),
                          ),
                        ChoiceChip(
                          label: const Text('月份未知'),
                          selected: selectedTime.monthUnknownOnly,
                          onSelected: (_) => setSheetState(
                            () => selectedTime = FootprintTimeFilter(
                              year: selectedTime.year,
                              monthUnknownOnly: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 20),
                  Text(
                    '国家 / 地区',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey('country-$selectedCountry'),
                    initialValue: selectedCountry ?? '',
                    decoration: const InputDecoration(labelText: '国家 / 地区'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部地区')),
                      for (final country in countries)
                        DropdownMenuItem(value: country, child: Text(country)),
                    ],
                    onChanged: (value) => setSheetState(() {
                      selectedCountry =
                          value == null || value.isEmpty ? null : value;
                      selectedCity = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: ValueKey('city-$selectedCountry-$selectedCity'),
                    initialValue: selectedCity ?? '',
                    decoration: const InputDecoration(labelText: '城市'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部城市')),
                      for (final city in cities)
                        DropdownMenuItem(value: city, child: Text(city)),
                    ],
                    onChanged: (value) => setSheetState(
                      () => selectedCity =
                          value == null || value.isEmpty ? null : value,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => setSheetState(() {
                            selectedTime = const FootprintTimeFilter();
                            selectedCountry = null;
                            selectedCity = null;
                          }),
                          child: const Text('重置'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop(
                            _FilterSelection(
                              time: selectedTime,
                              country: selectedCountry,
                              city: selectedCity,
                            ),
                          ),
                          child: const Text('应用筛选'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _timeFilter = result.time;
      _countryFilter = result.country;
      _cityFilter = result.city;
    });
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _timeFilter = const FootprintTimeFilter();
      _countryFilter = null;
      _cityFilter = null;
    });
  }

  List<_CatalogRow> _flatten(
    List<FootprintCatalogGroup> groups,
    FootprintGroupMode mode,
  ) {
    return [
      for (final group in groups) ...[
        if (mode != FootprintGroupMode.none)
          _CatalogRow.header(group.label, group.items.length),
        for (final item in group.items) _CatalogRow.item(item),
      ],
    ];
  }
}

class _FilterSelection {
  const _FilterSelection({
    required this.time,
    this.country,
    this.city,
  });

  final FootprintTimeFilter time;
  final String? country;
  final String? city;
}

class _CatalogRow {
  const _CatalogRow.header(this.header, this.count) : item = null;
  const _CatalogRow.item(this.item)
      : header = null,
        count = 0;

  final String? header;
  final int count;
  final FootprintCatalogItem? item;
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          Text('$count 个足迹', style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}

class _FootprintTile extends StatelessWidget {
  const _FootprintTile({required this.item, required this.showImportedAt});

  final FootprintCatalogItem item;
  final bool showImportedAt;

  @override
  Widget build(BuildContext context) {
    final footprint = item.footprint;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final locationLabel = item.location.pathLabel;
    final subtitle = <String>[
      locationLabel,
      if (item.location.isApproximate) '近似地区',
      footprint.visitTime.label,
      if (showImportedAt) _importedLabel(footprint.createdAt),
    ].where((part) => part.isNotEmpty).join(' · ');
    return ListTile(
      key: ValueKey('footprint-tile-${footprint.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: CircleAvatar(
        backgroundColor: Color.alphaBlend(
          colors.primary.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.22 : 0.13,
          ),
          colors.surface,
        ),
        foregroundColor: colors.primary,
        child: Icon(_iconOf(footprint.type)),
      ),
      title: Text(
        item.displayTitle,
        style: theme.textTheme.titleMedium?.copyWith(
          color: colors.onSurface,
          fontWeight: FontWeight.w600,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        subtitle,
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
      onTap: () => context.push(
        '${RouteNames.footprintDetail}/${footprint.id}',
      ),
    );
  }

  String _importedLabel(DateTime? value) {
    if (value == null) return '导入时间未知';
    String twoDigits(int part) => part.toString().padLeft(2, '0');
    return '导入 ${value.year}-${twoDigits(value.month)}-${twoDigits(value.day)}';
  }

  IconData _iconOf(FootprintType type) => switch (type) {
        FootprintType.attraction => Icons.place_outlined,
        FootprintType.restaurant => Icons.restaurant_outlined,
        FootprintType.hotel => Icons.hotel_outlined,
        FootprintType.transport => Icons.directions_bus_outlined,
        FootprintType.other => Icons.bookmark_outline,
      };
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.onDeleted});

  final String label;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InputChip(
        label: Text(label),
        onDeleted: onDeleted,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _EmptySearchResult extends StatelessWidget {
  const _EmptySearchResult({required this.onReset});

  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_outlined,
              size: 42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('没有符合条件的足迹', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '试试其他关键词，或恢复全部时间和地区。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onReset, child: const Text('恢复全部')),
          ],
        ),
      ),
    );
  }
}
