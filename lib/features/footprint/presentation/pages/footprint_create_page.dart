import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/location_service.dart';
import '../../../../data/models/footprint.dart';

/// 创建足迹
class FootprintCreatePage extends ConsumerStatefulWidget {
  const FootprintCreatePage({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialName,
  });

  /// 地图长按选点时预填
  final double? initialLat;
  final double? initialLng;
  final String? initialName;

  @override
  ConsumerState<FootprintCreatePage> createState() =>
      _FootprintCreatePageState();
}

class _FootprintCreatePageState extends ConsumerState<FootprintCreatePage> {
  final _nameCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  FootprintType _type = FootprintType.attraction;
  double? _lat;
  double? _lng;
  String? _city;
  String? _address;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    _lat = widget.initialLat;
    _lng = widget.initialLng;
    if (widget.initialName != null) {
      _nameCtrl.text = widget.initialName!;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    setState(() => _locating = true);
    try {
      final pos = await LocationService.instance.getCurrentPosition();
      if (pos != null) {
        setState(() {
          _lat = pos.latitude;
          _lng = pos.longitude;
        });
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入地点名称')),
      );
      return;
    }
    if (_lat == null || _lng == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先点「使用当前位置」获取经纬度')),
      );
      return;
    }
    final repo = ref.read(footprintRepositoryProvider);
    await repo.create(
      Footprint(
        id: '',
        name: _nameCtrl.text.trim(),
        lat: _lat!,
        lng: _lng!,
        address: _address,
        city: _city,
        type: _type,
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
        visitedAt: DateTime.now(),
      ),
    );
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('新建足迹'),
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text('保存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: '地点名称',
              hintText: '如：西湖',
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              for (final type in FootprintType.values)
                ChoiceChip(
                  label: Text(_typeName(type)),
                  selected: _type == type,
                  onSelected: (_) => setState(() => _type = type),
                  selectedColor: AppColors.primaryLight,
                ),
            ],
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _locating ? null : _useCurrentLocation,
            icon: _locating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.my_location),
            label: Text(
              _lat != null
                  ? '已定位: ${_lat!.toStringAsFixed(4)}, '
                      '${_lng!.toStringAsFixed(4)}'
                  : '使用当前位置',
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _noteCtrl,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: '笔记',
              hintText: '记录下此刻的心情...',
            ),
          ),
        ],
      ),
    );
  }

  String _typeName(FootprintType t) => switch (t) {
        FootprintType.attraction => '景点',
        FootprintType.restaurant => '美食',
        FootprintType.hotel => '住宿',
        FootprintType.transport => '交通',
        FootprintType.other => '其他',
      };
}

// (无 photo 模型依赖占位)
