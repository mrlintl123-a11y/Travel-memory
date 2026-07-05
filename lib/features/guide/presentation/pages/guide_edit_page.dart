import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/guide.dart';

/// 攻略编辑
class GuideEditPage extends ConsumerStatefulWidget {
  const GuideEditPage({super.key, this.guideId});
  final String? guideId;

  @override
  ConsumerState<GuideEditPage> createState() => _GuideEditPageState();
}

class _GuideEditPageState extends ConsumerState<GuideEditPage> {
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  final _destCtrl = TextEditingController();
  final _tagCtrl = TextEditingController();
  Guide? _existingGuide;
  final List<String> _tags = [];
  bool _isPublic = false;

  bool get _isEditing => _existingGuide != null;

  @override
  void initState() {
    super.initState();
    final guideId = widget.guideId;
    if (guideId == null) return;
    final guide = ref.read(guideRepositoryProvider).getById(guideId);
    if (guide == null) return;
    _existingGuide = guide;
    _titleCtrl.text = guide.title;
    _contentCtrl.text = guide.content;
    _destCtrl.text = guide.destination ?? '';
    _tags.addAll(guide.tags);
    _isPublic = guide.isPublic;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _destCtrl.dispose();
    _tagCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_titleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入标题')),
      );
      return;
    }
    final repo = ref.read(guideRepositoryProvider);
    final base = _existingGuide;
    final guide = Guide(
      id: base?.id ?? '',
      title: _titleCtrl.text.trim(),
      content: _contentCtrl.text,
      cover: base?.cover,
      destination: _destCtrl.text.trim().isEmpty ? null : _destCtrl.text.trim(),
      tags: List<String>.from(_tags),
      author: base?.author,
      likeCount: base?.likeCount ?? 0,
      viewCount: base?.viewCount ?? 0,
      isPublic: _isPublic,
      createdAt: base?.createdAt,
      updatedAt: DateTime.now(),
    );
    if (base == null) {
      await repo.create(guide);
    } else {
      await repo.update(guide);
    }
    ref.invalidate(guideRepositoryProvider);
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? '编辑攻略' : '写攻略'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(labelText: '标题'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _destCtrl,
            decoration: const InputDecoration(labelText: '目的地'),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _tagCtrl,
                  decoration: const InputDecoration(
                    labelText: '添加标签',
                    hintText: '按回车添加',
                  ),
                  onSubmitted: (_) => _addTag(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _addTag,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          if (_tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (var i = 0; i < _tags.length; i++)
                  InputChip(
                    label: Text(_tags[i]),
                    onDeleted: () => setState(() => _tags.removeAt(i)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('可生成分享'),
            subtitle: const Text('仅用于海报和链接分享标记，不会自动发布到社区'),
            value: _isPublic,
            onChanged: (v) => setState(() => _isPublic = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _contentCtrl,
            minLines: 8,
            maxLines: 20,
            decoration: const InputDecoration(
              labelText: '正文',
              alignLabelWithHint: true,
              hintText: '记录交通、住宿、美食、tips...',
            ),
          ),
        ],
      ),
    );
  }

  void _addTag() {
    final v = _tagCtrl.text.trim();
    if (v.isEmpty) return;
    setState(() {
      _tags.add(v);
      _tagCtrl.clear();
    });
  }
}
