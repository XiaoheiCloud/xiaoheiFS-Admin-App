import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_state.dart';
import '../models/auth_tokens.dart';
import '../services/admin_auth.dart';
import '../services/api_client.dart';
import '../services/app_storage.dart';
import '../services/update_service.dart';
import '../widgets/console.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _apiKeyFormKey = GlobalKey<FormState>();
  final _passwordFormKey = GlobalKey<FormState>();

  final _apiUrlController = TextEditingController();
  final _adminPathController = TextEditingController(text: 'admin');
  final _apiKeyController = TextEditingController();
  final _usernameController = TextEditingController(text: 'Admin');

  final _loginUserController = TextEditingController(text: 'admin');
  final _loginPasswordController = TextEditingController();

  late final TabController _tabController;
  bool _saving = false;
  bool _hidden = true;
  String? _error;
  static bool _hasCheckedUpdateInThisLaunch = false;
  final UpdateService _updateService = UpdateService();
  final AppStorage _storage = AppStorage();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(() {
        if (mounted) {
          setState(() {
            _hidden = true;
            _error = null;
          });
        }
      });
    _loadLastSession();
    _checkAppUpdateIfNeeded();
  }

  @override
  void dispose() {
    _apiUrlController.dispose();
    _apiKeyController.dispose();
    _adminPathController.dispose();
    _usernameController.dispose();
    _loginUserController.dispose();
    _loginPasswordController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadLastSession() async {
    final session = await _storage.loadSession();
    final savedApiUrl = await _storage.loadApiUrl();
    final adminPath = await _storage.loadAdminPath();
    if (!mounted) return;
    _adminPathController.text = adminPath;
    if (savedApiUrl != null && savedApiUrl.isNotEmpty) {
      _apiUrlController.text = savedApiUrl;
    }
    setState(() {});
    if (session == null) return;
    _apiUrlController.text = session.apiUrl;
    _usernameController.text = session.username;
    if (session.apiKey != null && session.apiKey!.isNotEmpty) {
      _apiKeyController.text = session.apiKey!;
    }
  }

  Future<void> _checkAppUpdateIfNeeded() async {
    if (_hasCheckedUpdateInThisLaunch) return;
    _hasCheckedUpdateInThisLaunch = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    try {
      final info = await PackageInfo.fromPlatform();
      final buildNumber = int.tryParse(info.buildNumber) ?? 0;
      final update = await _updateService.checkForUpdate(
        packageName: info.packageName,
        versionCode: buildNumber,
      );
      if (!mounted || update == null || !update.hasUpdate) return;
      await _showUpdateDialog(update);
    } catch (_) {
      // Keep login flow unaffected if update check fails.
    }
  }

  Future<void> _showUpdateDialog(AppUpdateInfo update) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: !update.forceUpdate,
      builder: (context) {
        return PopScope(
          canPop: !update.forceUpdate,
          child: AlertDialog(
            title: Text('发现新版本 V${update.latestVersion}'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('版本号: ${update.latestVersionCode}'),
                  const SizedBox(height: 10),
                  const Text('更新说明:'),
                  const SizedBox(height: 6),
                  Text(update.changelog.isEmpty ? '暂无更新说明' : update.changelog),
                ],
              ),
            ),
            actions: [
              if (!update.forceUpdate)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('稍后'),
                ),
              FilledButton(
                onPressed: () async {
                  await _updateService.openUpdateLink(update.apkUrl);
                },
                child: Text(update.forceUpdate ? '立即更新(必需)' : '立即更新'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _loginWithApiKey() async {
    if (!_apiKeyFormKey.currentState!.validate()) return;
    final apiUrl = _apiUrlController.text.trim();
    if (apiUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先在右上角设置 API 地址')));
      return;
    }
    final ok = await _confirmBeforeLogin(mode: 'API Key');
    if (ok != true) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final state = context.read<AppState>();
      await state.loginWithApiKey(
        apiUrl: apiUrl,
        apiKey: _apiKeyController.text.trim(),
        username: _usernameController.text.trim().isEmpty
            ? 'Admin'
            : _usernameController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      _error = _mapLoginError(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  Future<void> _loginWithPassword() async {
    if (!_passwordFormKey.currentState!.validate()) return;
    final apiUrl = _apiUrlController.text.trim();
    if (apiUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先在右上角设置 API 地址')));
      return;
    }
    final ok = await _confirmBeforeLogin(mode: '密码');
    if (ok != true) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final auth = AdminAuthService();
      final login = await auth.login(
        adminPath: _adminPathController.text.trim(),
        apiUrl: apiUrl,
        username: _loginUserController.text.trim(),
        password: _loginPasswordController.text.trim(),
      );
      final tokens = await _resolveMfaIfNeeded(
        auth: auth,
        apiUrl: apiUrl,
        login: login,
        password: _loginPasswordController.text.trim(),
      );
      if (tokens == null) {
        return;
      }
      String username = _loginUserController.text.trim();
      String? email;
      final client = ApiClient(baseUrl: apiUrl, token: tokens.accessToken);
      try {
        final profile = await client.getJson('/admin/api/v1/profile');
        final profileData = (profile['data'] is Map<String, dynamic>)
            ? profile['data'] as Map<String, dynamic>
            : profile;
        final u = (profileData['username'] as String?)?.trim();
        if (u != null && u.isNotEmpty) {
          username = u;
        }
        email = profileData['email'] as String?;
      } catch (_) {
        // Keep login successful even if profile endpoint is temporarily unavailable.
      } finally {
        client.close();
      }
      await context.read<AppState>().loginWithPassword(
        apiUrl: apiUrl,
        tokens: tokens,
        username: username.isNotEmpty ? username : 'Admin',
        email: email,
      );
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on AuthException catch (e) {
      _error = _mapLoginError(e.message);
    } catch (e) {
      _error = _mapLoginError(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  String _mapLoginError(String raw) {
    final message = raw.toLowerCase();
    if (message.contains('invalid credentials')) {
      return '无效登录凭据';
    }
    return '登录失败: $raw';
  }

  Future<bool?> _confirmBeforeLogin({required String mode}) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认登录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InfoLine('服务器', _apiUrlController.text.trim()),
            InfoLine('登录方式', mode),
            InfoLine(
              '账号',
              _tabController.index == 0
                  ? _loginUserController.text
                  : _usernameController.text,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  Future<void> _openApiUrlSettings() async {
    final ctl = TextEditingController(text: _apiUrlController.text.trim());
    var path = _adminPathController.text;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('API 地址设置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctl,
                decoration: const InputDecoration(
                  labelText: 'API 地址',
                  hintText: 'https://api.example.com',
                ),
              ),
              const SizedBox(height: 18),
              TextFormField(
                initialValue: path,
                onChanged: (value) => path = value,
                decoration: const InputDecoration(
                  labelText: '管理路径',
                  hintText: 'admin',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final url = ctl.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入完整的 HTTP 或 HTTPS 站点地址')));
      return;
    }
    setState(() => _apiUrlController.text = url);
    path = path.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    _adminPathController.text = path.isEmpty ? 'admin' : path;
    await _storage.saveAdminPath(_adminPathController.text);
    await _storage.saveApiUrl(url);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('API 地址已保存')));
  }

  Future<AuthTokens?> _resolveMfaIfNeeded({
    required AdminAuthService auth,
    required String apiUrl,
    required AdminLoginResult login,
    required String password,
  }) async {
    if (login.mfaUnlocked || (!login.mfaRequired && !login.mfaBindRequired)) {
      return login.tokens;
    }

    var accessToken = login.tokens.accessToken;
    if (login.mfaBindRequired) {
      final setup = await auth.setup2FA(
        apiUrl: apiUrl,
        accessToken: accessToken,
        password: password,
      );
      if (!mounted) return null;
      final bindCode = await _showTotpDialog(
        title: '绑定管理员 2FA',
        message: '请在身份验证器中添加账号后输入 6 位验证码',
        secret: setup.secret,
        otpauthUrl: setup.otpauthUrl,
      );
      if (bindCode == null) return null;
      await auth.confirm2FA(
        apiUrl: apiUrl,
        accessToken: accessToken,
        code: bindCode,
      );
      final unlocked = await auth.unlock2FA(
        apiUrl: apiUrl,
        accessToken: accessToken,
        totpCode: bindCode,
      );
      return unlocked;
    }

    final unlockCode = await _showTotpDialog(
      title: '管理员 2FA 验证',
      message: '请输入身份验证器中的 6 位动态验证码',
    );
    if (unlockCode == null) return null;
    final unlocked = await auth.unlock2FA(
      apiUrl: apiUrl,
      accessToken: accessToken,
      totpCode: unlockCode,
    );
    return unlocked;
  }

  Future<String?> _showTotpDialog({
    required String title,
    required String message,
    String? secret,
    String? otpauthUrl,
  }) async {
    if (!mounted) return null;
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _TotpInputScreen(
          title: title,
          message: message,
          secret: secret,
          otpauthUrl: otpauthUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final password = _tabController.index == 0;
    final submit = password ? _loginWithPassword : _loginWithApiKey;
    final address = _apiUrlController.text.trim();
    final selected = Uri.tryParse(address)?.authority ?? '';
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          bottom: false,
          child: ColoredBox(
            color: const Color(0xffe3efff),
            child: LayoutBuilder(
              builder: (context, c) {
                final gap = (c.maxWidth * .46).clamp(125.0, 208.0);
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 54 - gap * .44,
                        left: 0,
                        right: 0,
                        height: gap * 1.92,
                        child: ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                            stops: [0, .65, 1],
                          ).createShader(rect),
                          child: Image.asset(
                            'assets/console/access.webp',
                            fit: BoxFit.cover,
                            alignment: const Alignment(-.95, 0),
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(minHeight: c.maxHeight),
                        child: Column(
                          children: [
                            Container(
                              height: 54,
                              color: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Row(
                                children: [
                                  SvgPicture.asset(
                                    'assets/app.svg',
                                    width: 33,
                                  ),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      '管理控制台',
                                      style: titleStyle,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: _saving
                                        ? null
                                        : _openApiUrlSettings,
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      size: 17,
                                    ),
                                    label: const Text('服务器设置'),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: gap),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 440,
                                ),
                                child: Panel(
                                  padding: const EdgeInsets.all(21),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const Text(
                                        '管理员登录',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 22,
                                          color: ink,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      InkWell(
                                        onTap: _saving
                                            ? null
                                            : _openApiUrlSettings,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.dns_outlined,
                                              size: 16,
                                              color: muted,
                                            ),
                                            const SizedBox(width: 7),
                                            Expanded(
                                              child: Text(
                                                selected.isEmpty
                                                    ? '请先设置服务器地址'
                                                    : selected,
                                                style: secondary,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const Icon(
                                              Icons.chevron_right,
                                              size: 16,
                                              color: muted,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      IgnorePointer(
                                        ignoring: _saving,
                                        child: TabBar(
                                          controller: _tabController,
                                          tabs: const [
                                            Tab(text: '密码登录'),
                                            Tab(text: 'API Key'),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 22),
                                      Form(
                                        key: password
                                            ? _passwordFormKey
                                            : _apiKeyFormKey,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            TextFormField(
                                              controller: password
                                                  ? _loginUserController
                                                  : _usernameController,
                                              autocorrect: false,
                                              textInputAction:
                                                  TextInputAction.next,
                                              decoration: InputDecoration(
                                                labelText: password
                                                    ? '用户名'
                                                    : '展示名称',
                                                prefixIcon: const Icon(
                                                  Icons.person_outline,
                                                  size: 20,
                                                ),
                                              ),
                                              validator: (s) =>
                                                  password &&
                                                      (s ?? '').trim().isEmpty
                                                  ? '请输入用户名'
                                                  : null,
                                            ),
                                            const SizedBox(height: 17),
                                            TextFormField(
                                              controller: password
                                                  ? _loginPasswordController
                                                  : _apiKeyController,
                                              enableSuggestions: false,
                                              autocorrect: false,
                                              obscureText: _hidden,
                                              decoration: InputDecoration(
                                                labelText: password
                                                    ? '密码'
                                                    : 'API Key',
                                                prefixIcon: Icon(
                                                  password
                                                      ? Icons.lock_outline
                                                      : Icons.key,
                                                  size: 20,
                                                ),
                                                suffixIcon: IconButton(
                                                  tooltip: _hidden
                                                      ? '显示'
                                                      : '隐藏',
                                                  onPressed: () => setState(
                                                    () => _hidden = !_hidden,
                                                  ),
                                                  icon: Icon(
                                                    _hidden
                                                        ? Icons
                                                              .visibility_outlined
                                                        : Icons
                                                              .visibility_off_outlined,
                                                    size: 19,
                                                  ),
                                                ),
                                              ),
                                              onFieldSubmitted: (_) {
                                                if (!_saving) submit();
                                              },
                                              validator: (s) =>
                                                  (s ?? '').trim().isEmpty
                                                  ? password
                                                        ? '请输入密码'
                                                        : '请输入 API Key'
                                                  : null,
                                            ),
                                            const SizedBox(height: 15),
                                            if (_error != null) ...[
                                              Notice(_error!, warning: true),
                                              const SizedBox(height: 12),
                                            ],
                                            SizedBox(
                                              height: 45,
                                              child: FilledButton(
                                                onPressed: _saving
                                                    ? null
                                                    : address.isEmpty
                                                    ? _openApiUrlSettings
                                                    : submit,
                                                child: _saving
                                                    ? const SizedBox.square(
                                                        dimension: 18,
                                                        child:
                                                            CircularProgressIndicator(
                                                              strokeWidth: 2,
                                                            ),
                                                      )
                                                    : Text(
                                                        address.isEmpty
                                                            ? '设置服务器'
                                                            : '登录',
                                                        style: const TextStyle(
                                                          fontSize: 16,
                                                        ),
                                                      ),
                                              ),
                                            ),
                                            const SizedBox(height: 14),
                                            Text(
                                              password
                                                  ? '登录后可扫码或确认网页登录和维护请求。'
                                                  : 'API Key 仅用于管理操作，确认网页登录请使用密码登录。',
                                              style: caption,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 26),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _TotpInputScreen extends StatefulWidget {
  final String title;
  final String message;
  final String? secret;
  final String? otpauthUrl;

  const _TotpInputScreen({
    required this.title,
    required this.message,
    this.secret,
    this.otpauthUrl,
  });

  @override
  State<_TotpInputScreen> createState() => _TotpInputScreenState();
}

class _TotpInputScreenState extends State<_TotpInputScreen> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _controller.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = '请输入 6 位数字验证码');
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final hasSecret = widget.secret != null && widget.secret!.isNotEmpty;
    final hasOtpUrl =
        widget.otpauthUrl != null && widget.otpauthUrl!.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.message),
              if (hasSecret) ...[
                const SizedBox(height: 16),
                if (hasOtpUrl) ...[
                  const Text('扫码绑定'),
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(8),
                      child: QrImageView(
                        data: widget.otpauthUrl!,
                        version: QrVersions.auto,
                        size: 200,
                        gapless: false,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                const Text('手动密钥'),
                const SizedBox(height: 6),
                SelectableText(widget.secret!),
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: widget.secret!),
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(const SnackBar(content: Text('密钥已复制')));
                  },
                  child: const Text('复制密钥'),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                keyboardType: TextInputType.number,
                maxLength: 6,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '2FA 验证码',
                  errorText: _error,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _submit,
                  child: const Text('确认'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
