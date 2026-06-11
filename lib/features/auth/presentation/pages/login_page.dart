import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/repositories/auth_repository.dart';

enum _LoginMode { password, code }

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  _LoginMode _mode = _LoginMode.password;
  bool _loading = false;

  @override
  void dispose() {
    _accountController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() => _loading = true);
    try {
      final repo = ref.read(authRepositoryProvider);
      if (_mode == _LoginMode.password) {
        await repo.loginWithPassword(
          account: _accountController.text,
          password: _passwordController.text,
        );
      } else {
        await repo.loginWithCode(
          account: _accountController.text,
          code: _codeController.text,
        );
      }
      if (!mounted) return;
      context.go(RouteNames.map);
    } on AuthException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendCode() async {
    try {
      final code = await ref
          .read(authRepositoryProvider)
          .createVerificationCode(_accountController.text);
      _showMessage('演示验证码：$code');
    } on AuthException catch (error) {
      _showMessage(error.message);
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _BrandHeader(
                    title: '登录足迹',
                    subtitle: '本地账号用于保护你的旅行记录，后续可接入云同步。',
                  ),
                  const SizedBox(height: 28),
                  SegmentedButton<_LoginMode>(
                    segments: const [
                      ButtonSegment(
                        value: _LoginMode.password,
                        icon: Icon(Icons.lock_outline),
                        label: Text('密码'),
                      ),
                      ButtonSegment(
                        value: _LoginMode.code,
                        icon: Icon(Icons.sms_outlined),
                        label: Text('验证码'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (value) {
                      setState(() => _mode = value.first);
                    },
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _accountController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '手机号 / 邮箱 / 用户名',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _LoginMode.password)
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      onSubmitted: (_) => _login(),
                      decoration: const InputDecoration(
                        labelText: '密码',
                        prefixIcon: Icon(Icons.lock_outline),
                      ),
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _codeController,
                            keyboardType: TextInputType.number,
                            onSubmitted: (_) => _login(),
                            decoration: const InputDecoration(
                              labelText: '验证码',
                              prefixIcon: Icon(Icons.pin_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 56,
                          child: OutlinedButton(
                            onPressed: _sendCode,
                            child: const Text('获取'),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _loading ? null : _login,
                    child: Text(_loading ? '登录中...' : '登录'),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => context.go(RouteNames.authRegister),
                    child: const Text('还没有账号？注册本地账号'),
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

class _BrandHeader extends StatelessWidget {
  const _BrandHeader({
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: AppColors.memoryMapTint,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.divider, width: 0.5),
          ),
          child: const Icon(
            Icons.travel_explore,
            color: AppColors.primary,
            size: 34,
          ),
        ),
        const SizedBox(height: 18),
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}
