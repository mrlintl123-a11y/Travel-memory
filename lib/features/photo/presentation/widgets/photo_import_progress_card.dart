import 'package:flutter/material.dart';

import '../../../../core/services/photo_import_progress.dart';

class PhotoImportProgressCard extends StatelessWidget {
  const PhotoImportProgressCard({
    super.key,
    required this.progress,
    this.iCloudHint = false,
  });

  final PhotoImportProgress progress;
  final bool iCloudHint;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.downloading_outlined),
                const SizedBox(width: 8),
                const Expanded(child: Text('正在导入照片')),
                Text('${progress.current} / ${progress.total}'),
                const SizedBox(width: 8),
                Text('${progress.percentage}%'),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: progress.fraction),
            const SizedBox(height: 8),
            Text('${progress.stage.label}...'),
            if (progress.fileName?.trim().isNotEmpty ?? false)
              Text(
                progress.fileName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (iCloudHint) ...[
              const SizedBox(height: 6),
              Text(
                '部分照片可能需要从 iCloud 下载，耗时会更久；单张失败后会继续处理下一张。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 4),
            Text(
              '正在导入中，请稍候；已禁止重复提交。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showPhotoImportSummaryDialog(
  BuildContext context,
  PhotoImportSummary summary,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('照片导入完成'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _SummaryLine(label: '成功导入', value: '${summary.imported} 张'),
              _SummaryLine(label: '跳过重复', value: '${summary.duplicates} 张'),
              _SummaryLine(label: '缺少 GPS', value: '${summary.missingGps} 张'),
              _SummaryLine(
                label: '缺少拍摄时间',
                value: '${summary.missingTakenAt} 张',
              ),
              _SummaryLine(label: '失败', value: '${summary.failures.length} 张'),
              if (summary.failures.isNotEmpty) ...[
                const Divider(height: 24),
                Text('失败明细', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final failure in summary.failures.take(20))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('• ${failure.fileName}：${failure.reason}'),
                  ),
                if (summary.failures.length > 20)
                  Text('另有 ${summary.failures.length - 20} 张失败'),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    ),
  );
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value),
        ],
      ),
    );
  }
}
