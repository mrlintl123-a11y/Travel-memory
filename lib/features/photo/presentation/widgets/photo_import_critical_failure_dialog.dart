import 'package:flutter/material.dart';

import '../../../../core/services/private_photo_import_service.dart';

Future<void> showPhotoImportCriticalFailureDialog(
  BuildContext context,
  PrivatePhotoImportException failure,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('photo-import-critical-failure-dialog'),
      icon: const Icon(Icons.report_problem_outlined),
      title: const Text('导入已停止：数据一致性需要检查'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '数据一致性恢复未能完全确认。请停止继续导入，建议重启 App 后检查 Trip、Footprint 和照片数据。',
            ),
            if (failure.residualPath case final String path) ...[
              const SizedBox(height: 12),
              const Text('为避免记录指向缺失文件，以下 App 受管文件已保留：'),
              const SizedBox(height: 4),
              SelectableText(path),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('photo-import-critical-diagnostics'),
          onPressed: () => showDialog<void>(
            context: dialogContext,
            builder: (diagnosticContext) => AlertDialog(
              title: const Text('诊断信息'),
              content: SelectableText(failure.safeDiagnosticSummary),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(diagnosticContext).pop(),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ),
          child: const Text('查看诊断信息'),
        ),
        FilledButton(
          key: const ValueKey('photo-import-critical-close'),
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('关闭并返回'),
        ),
      ],
    ),
  );
}
