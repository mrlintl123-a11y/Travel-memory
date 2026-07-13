import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/features/photo/presentation/widgets/photo_import_collapsible_section.dart';

void main() {
  testWidgets('local and system import sections expand independently', (
    tester,
  ) async {
    var localExpanded = false;
    var systemExpanded = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                PhotoImportCollapsibleSection(
                  title: '本地照片',
                  summary: '文件或文件夹',
                  icon: Icons.folder_outlined,
                  expanded: localExpanded,
                  onToggle: () => setState(
                    () => localExpanded = !localExpanded,
                  ),
                  child: const Text('本地导入操作'),
                ),
                PhotoImportCollapsibleSection(
                  title: '系统照片',
                  summary: '全部照片',
                  icon: Icons.photo_library_outlined,
                  expanded: systemExpanded,
                  onToggle: () => setState(
                    () => systemExpanded = !systemExpanded,
                  ),
                  child: const Text('系统相册筛选'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('本地导入操作'), findsNothing);
    expect(find.text('系统相册筛选'), findsOneWidget);
    expect(find.byTooltip('展开本地照片'), findsOneWidget);
    expect(find.byTooltip('收起系统照片'), findsOneWidget);

    await tester.tap(find.text('本地照片'));
    await tester.pump();

    expect(find.text('本地导入操作'), findsOneWidget);
    expect(find.text('系统相册筛选'), findsOneWidget);

    await tester.tap(find.text('系统照片'));
    await tester.pump();

    expect(find.text('本地导入操作'), findsOneWidget);
    expect(find.text('系统相册筛选'), findsNothing);
  });

  testWidgets('collapsing a section releases its content height', (
    tester,
  ) async {
    var expanded = true;
    const availableSpaceKey = ValueKey('available-space-under-section');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                PhotoImportCollapsibleSection(
                  title: '系统照片',
                  icon: Icons.photo_library_outlined,
                  expanded: expanded,
                  onToggle: () => setState(() => expanded = !expanded),
                  child: const SizedBox(height: 240),
                ),
                const Expanded(
                  child: SizedBox.expand(key: availableSpaceKey),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final spaceWhileExpanded =
        tester.getSize(find.byKey(availableSpaceKey)).height;
    await tester.tap(find.text('系统照片'));
    await tester.pump();
    final spaceWhileCollapsed =
        tester.getSize(find.byKey(availableSpaceKey)).height;

    expect(spaceWhileCollapsed, greaterThan(spaceWhileExpanded + 200));
  });
}
