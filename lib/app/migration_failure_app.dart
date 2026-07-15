import 'package:flutter/material.dart';

import '../core/services/migration_service.dart';
import 'theme/app_theme.dart';

class MigrationFailureApp extends StatelessWidget {
  const MigrationFailureApp({required this.result, super.key});

  final MigrationResult result;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '足迹 · 数据升级',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: MigrationFailurePage(result: result),
    );
  }
}

class MigrationFailurePage extends StatelessWidget {
  const MigrationFailurePage({required this.result, super.key});

  final MigrationResult result;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.storage_rounded,
                    size: 64,
                    color: colorScheme.error,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    '数据升级未完成',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '为保护现有旅行数据，应用已暂停进入正常功能。'
                    '请保留应用数据并重新启动后再试。',
                    style: Theme.of(context).textTheme.bodyLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      result.errorDescription ?? '迁移状态无法读取。',
                      style: TextStyle(color: colorScheme.onErrorContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
