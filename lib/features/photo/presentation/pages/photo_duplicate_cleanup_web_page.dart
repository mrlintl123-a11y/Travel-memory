import 'package:flutter/material.dart';

import '../../../../shared/widgets/empty_view.dart';

class PhotoDuplicateCleanupPage extends StatelessWidget {
  const PhotoDuplicateCleanupPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('清理重复照片')),
      body: const EmptyView(
        icon: Icons.desktop_mac_outlined,
        title: '请在桌面 App 中清理重复照片',
        subtitle: 'Web 降级模式不会读取或删除本机照片文件',
      ),
    );
  }
}
