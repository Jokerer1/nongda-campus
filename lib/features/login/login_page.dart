import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/chaoxing_auth.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _passFocus = FocusNode();
  final _cx = ChaoxingAuth();
  bool _obscure = true;
  bool _prefilled = false;
  bool _agreed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_prefilled) return;
    _prefilled = true;
    final saved = CampusScope.of(context).username;
    if (saved.isNotEmpty) _user.text = saved;
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final controller = CampusScope.of(context);

    // 1) 学校统一身份认证（教务、一卡通那套）
    await controller.login(_user.text, _pass.text);
    final ok =
        controller.stage != AuthStage.signedOut && controller.error == null;
    if (!ok) {
      _pass.clear();
      return;
    }

    // 2) 顺手拿超星会话，塞进共享的 cookie jar。
    //    只走 CAS 换票：用学校 TGC 换超星会话，用户只需要记住一个密码。
    //    机构登录（/unitlogin）要「学习通密码」，那和学生自己的学校密码是
    //    两码事，不能作为产品路径。
    //    换不到只留日志，不影响登录结果。
    try {
      final api = controller.api;
      final cookies = await _cx.casssoLogin(api.sessionDio.dio);
      await const FlutterSecureStorage()
          .write(key: 'nongda.chaoxing.cookies', value: cookies.join('; '));
      if (kDebugMode) debugPrint('[nongda] chaoxing ok, cookies=${cookies.length}');
    } catch (e, st) {
      if (kDebugMode) debugPrint('[nongda] chaoxing failed: $e');
      if (kDebugMode) debugPrint('[nongda] chaoxing stack: $st');
    }
    _pass.clear();
  }

  void _showDocDialog(String title, String content) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final scheme = theme.colorScheme;
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Text(
                content,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openExternal(String url) async {
    try {
      final ok = await const MethodChannel('nongda/open').invokeMethod<bool>(
        'openUrl',
        <String, dynamic>{'url': url},
      );
      if (ok == false && mounted) {
        _showOpenFailed();
      }
    } catch (_) {
      if (mounted) _showOpenFailed();
    }
  }

  void _showOpenFailed() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('无法打开浏览器，请手动访问 sso.hunau.edu.cn')),
    );
  }

  void _showForgotPasswordDialog() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          title: const Text('忘记密码？'),
          content: SingleChildScrollView(
            child: Text(
              '请到学校统一身份认证平台 sso.hunau.edu.cn 的登录页点击「忘记密码」，'
              '按提示完成重置，然后回到本应用用新密码重新登录。\n\n'
              '网址：https://sso.hunau.edu.cn/cas/login',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _openExternal('https://sso.hunau.edu.cn/cas/login');
              },
              child: const Text('打开'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final busy = controller.stage == AuthStage.signingIn;
    final error = controller.error;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.75),
              theme.scaffoldBackgroundColor,
            ],
            stops: const [0, 0.45],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Brand(),
                    const SizedBox(height: 28),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _user,
                              enabled: !busy,
                              keyboardType: TextInputType.number,
                              textInputAction: TextInputAction.next,
                              onSubmitted: (_) => _passFocus.requestFocus(),
                              decoration: const InputDecoration(
                                labelText: '学号',
                                prefixIcon: Icon(Icons.badge_outlined),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _pass,
                              focusNode: _passFocus,
                              enabled: !busy,
                              obscureText: _obscure,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) {
                                if (!busy && _agreed) _submit();
                              },
                              decoration: InputDecoration(
                                labelText: '统一身份认证密码',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscure
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                  ),
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed:
                                    busy ? null : _showForgotPasswordDialog,
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  minimumSize: const Size(0, 32),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  foregroundColor: scheme.primary,
                                ),
                                child: Text(
                                  '忘记密码？',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ),
                            if (error != null) ...[
                              const SizedBox(height: 14),
                              _ErrorBanner(message: error),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: Checkbox(
                                    value: _agreed,
                                    onChanged: busy
                                        ? null
                                        : (v) => setState(
                                              () => _agreed = v ?? false,
                                            ),
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        '我已阅读并同意',
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                      _AgreementLink(
                                        text: '《用户协议》',
                                        onTap: () => _showDocDialog(
                                          '用户协议',
                                          _userAgreementText,
                                        ),
                                      ),
                                      Text(
                                        '和',
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                      _AgreementLink(
                                        text: '《隐私政策》',
                                        onTap: () => _showDocDialog(
                                          '隐私政策',
                                          _privacyPolicyText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed:
                                  (busy || !_agreed) ? null : _submit,
                              child: busy
                                  ? const SizedBox(
                                      height: 22,
                                      width: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.4,
                                      ),
                                    )
                                  : const Text('登录'),
                            ),
                            if (busy) ...[
                              const SizedBox(height: 14),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.sync,
                                    size: 14,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      controller.progress.isEmpty
                                          ? '正在登录…'
                                          : controller.progress,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '密码只在本机加密后直连 sso.hunau.edu.cn 完成校验，\n不经过任何第三方服务器。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: scheme.primary.withValues(alpha: 0.28),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Icon(Icons.school_rounded, size: 40, color: scheme.onPrimary),
        ),
        const SizedBox(height: 18),
        Text(
          '湖南农业大学',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '校园助手 · 个人版',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

class _AgreementLink extends StatelessWidget {
  const _AgreementLink({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          text,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

const _userAgreementText = '''
本应用「农大校园」是非官方的校园信息工具，与湖南农业大学官方无关。

1. 登录通过学校统一身份认证平台 sso.hunau.edu.cn 完成，账号仅限本人使用。请妥善保管学号和密码，你对本人账号的使用行为负责。

2. 本应用不提供代刷、作弊、违规查询等任何违规服务，也不破解或篡改学校系统。

3. 课表、成绩、校园卡、图书馆等信息仅供参考，一切以学校官方系统为准。

4. 因学校系统调整、网络故障等不可抗力造成的服务中断或数据延迟，本应用不承担责任。
''';

const _privacyPolicyText = '''
我们重视你的隐私，仅处理为提供服务所必需的最少信息。

1. 学号与密码只在本机完成与学校统一身份认证的校验，不上传任何第三方服务器，也不保存明文密码。

2. 课表、待办等数据保存在本机，你可以随时在应用内清除。

3. 更新检查与手动提交的问题反馈会直连作者自建服务 fufubot.xyz；匿名统计与崩溃上报默认关闭，仅在「我的」设置中主动开启后才会上报脱敏数据，不包含学号、姓名、密码。

4. 我们不会向任何第三方出售、出租或共享你的个人信息。
''';
