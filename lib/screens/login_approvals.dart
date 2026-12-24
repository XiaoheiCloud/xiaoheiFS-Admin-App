import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../widgets/console.dart';
import '../services/api_client.dart';

const _endpoint = '/admin/api/v1/auth/approval';

// Never follow an address from a QR. Resolve the opaque ID only against the
// server selected at login, using the current administrator's App session.
String? approvalId(String? value) => RegExp(
  r'^xiaoheifs://admin-login/([a-fA-F0-9]{32})$',
).firstMatch(value ?? '')?.group(1)?.toLowerCase();

class ApprovalAction extends Notification {
  const ApprovalAction({required this.scan});
  final bool scan;
}

class LoginApprovals extends StatefulWidget {
  const LoginApprovals({super.key, required this.child});
  final Widget child;
  @override
  State<LoginApprovals> createState() => _LoginApprovalsState();
}

class _LoginApprovalsState extends State<LoginApprovals>
    with WidgetsBindingObserver {
  bool _foreground = false, _paused = false, _manual = false;
  int _syncRevision = 0, _generation = 0, _attempt = 0, _polls = 0;
  Timer? _next;
  http.Client? _connection;
  WebSocket? _socket;
  DialogRoute<String>? _dialog;
  String? _shown;
  String? _deciding;
  bool _scanDialog = false, _refreshedForClose = false;

  bool _active(int g) => mounted && _foreground && g == _generation;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _schedule();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final active = state == AppLifecycleState.resumed;
    if (_foreground == active) return;
    _foreground = active;
    _stop();
    if (active) {
      _schedule();
    } else {
      _dismiss();
    }
  }

  void _stop() {
    _generation++;
    _next?.cancel();
    _connection?.close();
    _connection = null;
    _socket?.close();
    _socket = null;
  }

  void _dismiss() {
    final route = _dialog;
    _dialog = null;
    _shown = null;
    _scanDialog = false;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    final route = _dialog;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    super.dispose();
  }

  void _schedule([int seconds = 0]) {
    if (!_foreground || _paused || _manual || !mounted) return;
    _next?.cancel();
    final g = _generation;
    _next = Timer(Duration(seconds: seconds), () {
      if (_active(g)) _listen(g);
    });
  }

  void _message(String value) {
    if (mounted && _foreground) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(value)));
    }
  }

  bool _handleError(Object error, {bool manual = false}) {
    if (error is ApiException) {
      switch (error.code) {
        case 'admin_app_login_required':
        case 'admin_session_required':
        case 'admin_app_mfa_required':
        case 'approval_refresh_required':
          _paused = true;
          _message(
            error.code == 'admin_app_mfa_required'
                ? '请用管理员密码重新登录并完成二次验证'
                : '请在管理端用账号密码重新登录一次，以启用登录和维护确认',
          );
          return true;
        case 'approval_resolved':
        case 'approval_inactive':
        case 'approval_mismatch':
          _message(error.message);
          return false;
      }
    }
    if (manual) {
      _message(
        error is ApiException && error.status == 403
            ? '账号不符、请求已过期或已处理。'
            : '连接失败，请回到网页核对请求状态。',
      );
    }
    return false;
  }

  void _backoff() {
    const delay = [1, 2, 4, 8, 16, 30];
    _schedule(delay[_attempt.clamp(0, 5)]);
    _attempt++;
  }

  Future<void> _listen(int g) async {
    final state = context.read<AppState>();
    final client = state.apiClient;
    if (client == null || state.session?.authType != 'password') return;
    if (!await state.ensureFresh()) {
      if (_active(g)) _backoff();
      return;
    }
    if (!_active(g)) return;
    final token = client.token;
    if (token == null || _polls > 0) {
      await _poll(client, g, true);
      return;
    }
    bool connected = false;
    try {
      final socket = await client.connectApproval();
      if (!_active(g)) {
        await socket.close();
        return;
      }
      connected = true;
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 25);
      await for (final event in socket) {
        if (!_active(g)) return;
        final sync = jsonDecode(event as String);
        if (sync is! Map ||
            sync['type'] != 'approval.sync' ||
            !sync.containsKey('pending')) {
          continue;
        }
        _attempt = 0;
        final pending = sync['pending'];
        _refreshedForClose = false;
        _syncRevision++;
        if (_scanDialog) {
          continue;
        }
        if (pending == null) {
          _dismiss();
          continue;
        }
        if (pending is! Map<String, dynamic> || pending['id'] == _shown) {
          continue;
        }
        _dismiss();
        unawaited(
          _present({...pending, 'server_time': sync['server_time']}, g),
        );
      }
      if (!_active(g)) return;
      if (socket.closeCode == 4401) {
        if (_refreshedForClose && client.token == token) {
          _paused = true;
          _message('登录确认凭证已失效，请重新登录管理员账号');
          return;
        }
        if (client.token == token && await state.refreshTokens() == null) {
          if (_active(g)) _backoff();
          return;
        }
        _refreshedForClose = true;
        if (_active(g)) _schedule();
        return;
      }
      if (socket.closeCode == 4403) {
        final error = ApiException(
          status: 403,
          code: socket.closeReason ?? '',
          message: '登录会话不可用',
        );
        if (!_handleError(error)) await _poll(client, g, false);
        return;
      }
    } catch (e) {
      if (!_active(g)) return;
      if (!connected) {
        await _poll(client, g, false);
        return;
      }
    } finally {
      if (_active(g)) {
        _socket?.close();
        _socket = null;
      }
    }
    if (_active(g)) _backoff();
  }

  Future<void> _poll(ApiClient client, int g, bool wait) async {
    final transport = http.Client();
    _connection = transport;
    final previous = client.token;
    try {
      final request = await client
          .postJson(
            '$_endpoint/pending',
            transport: transport,
            body: {'wait': wait},
          )
          .timeout(const Duration(seconds: 25));
      if (!_active(g)) return;
      _attempt = 0;
      _polls = wait ? (_polls - 1).clamp(0, 3) : 3;
      if (request['id'] != null) {
        if (!_scanDialog && _shown != request['id']) {
          _dismiss();
          unawaited(_present(request, g));
        }
      } else if (!_scanDialog) {
        _dismiss();
      }
      if (_active(g)) _schedule(client.token != previous ? 0 : 1);
      if (client.token != previous) _polls = 0;
    } catch (e) {
      if (_active(g) && !_handleError(e)) _backoff();
    } finally {
      transport.close();
      if (identical(_connection, transport)) _connection = null;
    }
  }

  Future<void> _present(
    Map<String, dynamic> request,
    int g, {
    bool scan = false,
  }) async {
    if (!_active(g) || request['id'] == null || request['id'] == _shown) return;
    final purpose = request.containsKey('purpose')
        ? request['purpose']
        : 'login';
    if (purpose != 'login' && purpose != 'maintenance') {
      _message('暂不支持此授权用途，请更新管理端。');
      return;
    }
    if (request['id'] == _deciding ||
        request['id'] is! String ||
        !RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(request['id']) ||
        request['number'] is! String ||
        !RegExp(r'^[0-9]{4}$').hasMatch(request['number'])) {
      return;
    }
    final state = context.read<AppState>();
    final client = state.apiClient;
    final user = state.session;
    if (client == null || user == null || request['expires_at'] is! int) return;
    if (request['expires_at'] <=
        (request['server_time'] is int
            ? request['server_time']
            : DateTime.now().millisecondsSinceEpoch ~/ 1000)) {
      return;
    }
    final route = DialogRoute<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LoginDecision(
        request: request,
        site: Uri.parse(user.apiUrl).authority,
        username: user.username,
      ),
    );
    _dialog = route;
    _shown = request['id'].toString();
    _scanDialog = scan;
    final decision = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    if (!_active(g) || !identical(route, _dialog)) return;
    _dialog = null;
    _shown = null;
    _scanDialog = false;
    if (decision == null ||
        user.username != state.session?.username ||
        user.apiUrl != state.session?.apiUrl) {
      return;
    }
    if (!identical(state.apiClient, client)) return;
    _deciding = request['id'];
    try {
      final result = await client
          .postJson(
            '$_endpoint/decision',
            body: {
              'id': request['id'],
              'decision': decision,
              if (purpose == 'maintenance') 'purpose': purpose,
            },
          )
          .timeout(const Duration(seconds: 10));
      if (!_active(g)) return;
      if (result['ok'] != true) {
        _message('主控未确认结果，请回到网页核对。');
        return;
      }
      _message(
        decision == 'approve'
            ? '已同意，请返回浏览器'
            : purpose == 'maintenance'
            ? '已拒绝授权'
            : '已拒绝登录',
      );
    } catch (e) {
      if (_active(g)) _handleError(e, manual: true);
    } finally {
      _deciding = null;
    }
  }

  Future<void> _check(ApprovalAction action) async {
    if (!_foreground || _manual || _dialog != null) return;
    final state = context.read<AppState>();
    final client = state.apiClient;
    if (client == null || state.session?.authType != 'password') {
      _message('请使用管理员账号和密码登录 App 后确认');
      return;
    }
    _manual = true;
    _paused = false;
    if (action.scan || _socket == null) _stop();
    final revision = _syncRevision;
    try {
      String? id;
      if (action.scan) {
        if (!Platform.isAndroid && !Platform.isIOS) {
          _message('请使用手机管理员 App 扫码');
          return;
        }
        id = await Navigator.of(
          context,
        ).push<String>(MaterialPageRoute(builder: (_) => const _Scanner()));
        if (id == null || !mounted || !_foreground) return;
      }
      final g = _generation;
      final request = await client
          .postJson(
            '$_endpoint/${action.scan ? 'scan' : 'pending'}',
            body: action.scan ? {'id': id} : {'wait': false},
          )
          .timeout(const Duration(seconds: 10));
      if (!_active(g) || revision != _syncRevision || _shown != null) return;
      if (action.scan && request['id'] != id) {
        _message('二维码与主控返回的请求不匹配');
        return;
      }
      if (request['id'] == null) {
        _message('暂无待确认的登录或维护请求');
        return;
      }
      await _present(request, g, scan: action.scan);
    } catch (e) {
      _handleError(e, manual: true);
    } finally {
      _manual = false;
      _polls = 0;
      if (_socket == null) _schedule();
    }
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ApprovalAction>(
    onNotification: (action) {
      _check(action);
      return true;
    },
    child: widget.child,
  );
}

class LoginDecision extends StatefulWidget {
  const LoginDecision({
    super.key,
    required this.request,
    required this.site,
    required this.username,
  });
  final Map<String, dynamic> request;
  final String site, username;
  @override
  State<LoginDecision> createState() => _LoginDecisionState();
}

class _LoginDecisionState extends State<LoginDecision> {
  late final Timer _timer;
  late final int _duration =
      (widget.request['expires_at'] as int) -
      ((widget.request['server_time'] as int?) ??
          DateTime.now().millisecondsSinceEpoch ~/ 1000);
  final _elapsed = Stopwatch()..start();
  int get _seconds => _duration - _elapsed.elapsed.inSeconds;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_seconds <= 0 && ModalRoute.of(context)?.isCurrent == true) {
        _timer.cancel();
        Navigator.pop(context);
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final maintenance = r['purpose'] == 'maintenance';
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      title: Row(
        children: [
          Icon(Icons.verified_user_outlined, color: blue),
          SizedBox(width: 9),
          Expanded(
            child: Text(
              maintenance ? '授权插件与系统更新' : '确认管理后台登录',
              style: titleStyle,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (maintenance) ...[
              Notice(
                r['message'] is String && r['message'].trim() != ''
                    ? r['message']
                    : '授权当前网页管理插件和系统更新。每次成功操作后，30 分钟内可继续操作。',
                warning: true,
              ),
              const SizedBox(height: 10),
            ],
            InfoLine('站点', widget.site),
            InfoLine('账号', widget.username),
            InfoLine('浏览器', '${r['browser'] ?? '—'}'),
            InfoLine('来源 IP', '${r['ip'] ?? '—'}'),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              color: tint,
              child: Column(
                children: [
                  const Text('请核对网页上的数字', style: secondary),
                  Text(
                    r['number'].toString(),
                    style: const TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 6,
                      color: blue,
                    ),
                  ),
                  Text(_seconds > 0 ? '剩余 $_seconds 秒' : '已过期', style: caption),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '如非本人操作或数字不一致，请拒绝。',
              style: TextStyle(fontSize: 13, color: danger),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, 'deny'),
          child: const Text('拒绝'),
        ),
        FilledButton(
          onPressed: _seconds <= 0
              ? null
              : () {
                  if (_seconds > 0) Navigator.pop(context, 'approve');
                },
          child: Text(maintenance ? '同意授权' : '同意登录'),
        ),
      ],
    );
  }
}

class _Scanner extends StatefulWidget {
  const _Scanner();
  @override
  State<_Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<_Scanner> {
  bool done = false;
  String hint = '请扫描本人发起的登录或维护授权二维码';
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bar,
    appBar: AppBar(title: const Text('扫一扫')),
    body: Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.biggest.shortestSide * .72;
              final window = Rect.fromCenter(
                center: box.biggest.center(Offset.zero),
                width: side,
                height: side,
              );
              return MobileScanner(
                scanWindow: window,
                overlayBuilder: (_, _) => IgnorePointer(
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: window,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(width: 2, color: Colors.white),
                            borderRadius: BorderRadius.circular(3),
                            boxShadow: const [
                              BoxShadow(
                                spreadRadius: 1500,
                                color: Colors.black45,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                errorBuilder: (_, _) => const Center(
                  child: Text(
                    '无法使用摄像头，请检查相机权限',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
                onDetect: (capture) {
                  if (done || !mounted) return;
                  for (final code in capture.barcodes) {
                    final id = approvalId(code.rawValue);
                    if (id == null) continue;
                    done = true;
                    Navigator.pop(context, id);
                    return;
                  }
                  setState(() => hint = '未识别授权码，请在管理后台选择扫码确认');
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(hint, style: const TextStyle(color: Colors.white)),
          ),
        ),
      ],
    ),
  );
}
