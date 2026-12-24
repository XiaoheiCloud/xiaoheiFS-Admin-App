import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'protocol.dart';
export 'protocol.dart' show UpdateSpec;

const _platform = MethodChannel('xiaoheifs/app_update');
const _blue = Color(0xff006eff);
final _updates = _Updates();

class _Updates extends ChangeNotifier {
  late SharedPreferences prefs;
  late UpdateClient client;
  Channel channel = Channel.release;
  Feed source = Feed.auto;
  bool auto = true,
      wifi = false,
      checking = false,
      downloading = false,
      ready = false,
      visible = false,
      installedFile = false;
  int code = 0, received = 0;
  String version = '', status = '', mirror = '';
  Release? release;
  bool get forced => release != null && release!.minimum > code;
  bool get available =>
      release != null && (forced || prefs.getInt(key('skip')) != release!.code);
  bool get busy => checking || downloading;
  String key(String name) => 'updates.${channel.name}.$name';
  void preference(String setting, bool v) {
    if (setting == 'wifi') {
      wifi = v;
    } else {
      auto = v;
    }
    prefs.setBool('updates.$setting', v);
    notifyListeners();
  }

  Future<void> start(UpdateSpec spec) async {
    if (ready || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      code = int.parse(info.buildNumber);
      prefs = await SharedPreferences.getInstance();
      client = UpdateClient(spec, http.Client());
      auto = prefs.getBool('updates.auto') ?? true;
      wifi = prefs.getBool('updates.wifi') ?? false;
      channel = Channel.values.firstWhere(
        (v) => v.name == prefs.getString('updates.channel'),
        orElse: () =>
            version.contains('-beta.') ? Channel.beta : Channel.release,
      );
      source = Feed.values.firstWhere(
        (v) => v.name == prefs.getString('updates.source'),
        orElse: () => Feed.auto,
      );
      await restore();
      ready = true;
      notifyListeners();
      await check();
    } catch (_) {
      status = '暂时无法读取版本信息';
      notifyListeners();
    }
  }

  Future<void> restore() async {
    release = null;
    received = 0;
    installedFile = false;
    mirror = '';
    status = '';
    try {
      final pair = prefs.getStringList(key('manifest'));
      if (pair == null || pair.length != 2) return;
      final cached = await Release.verify(
        client.spec,
        channel,
        base64Decode(pair.first),
        pair.last,
      );
      if (cached.code > code &&
          cached.code >= (prefs.getInt(key('floor')) ?? 0)) {
        release = cached;
        visible = forced;
      }
    } catch (_) {
      /* A missing or invalid cache never authorizes installation. */
    }
  }

  Future<void> choose({Feed? feed, Channel? track}) async {
    if (!ready || busy || forced) return;
    if (feed != null) {
      source = feed;
      await prefs.setString('updates.source', feed.name);
    }
    if (track != null) {
      channel = track;
      await prefs.setString('updates.channel', track.name);
      await restore();
    }
    await check(manual: true);
  }

  Future<void> check({bool manual = false}) async {
    if (!ready || busy || (!manual && !auto)) return;
    final last = prefs.getInt(key('last')) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!manual &&
        now >= last &&
        now - last < const Duration(hours: 6).inMilliseconds) {
      if (wifi && available && !installedFile) await download(background: true);
      return;
    }
    checking = true;
    status = '正在检查更新…';
    notifyListeners();
    var found = false;
    try {
      final latest = await client.latest(
        channel,
        source,
        floor: prefs.getInt(key('floor')) ?? 0,
      );
      await prefs.setStringList(key('manifest'), [
        base64Encode(latest.raw),
        latest.signature,
      ]);
      await prefs.setInt(key('floor'), latest.code);
      await prefs.setInt(key('last'), now);
      if (release?.digest != latest.digest) {
        installedFile = false;
        received = 0;
        mirror = '';
      }
      release = latest.code > code ? latest : null;
      status = release == null ? '已是最新版本' : '';
      found = release != null && (manual || available);
      visible = found;
    } catch (_) {
      status = '暂时无法获取有效的签名清单，请检查网络后重试。';
    } finally {
      checking = false;
      notifyListeners();
    }
    if (found && wifi) await download(background: true);
  }

  void dismiss({bool ignore = false}) {
    if (forced) return;
    if (ignore && release != null) prefs.setInt(key('skip'), release!.code);
    visible = false;
    notifyListeners();
  }

  void show() {
    if (release != null) {
      visible = true;
      notifyListeners();
    }
  }

  Future<bool> onWifi() async =>
      wifi && await _platform.invokeMethod<bool>('wifi') == true;
  Future<void> download({bool background = false}) async {
    final r = release;
    if (!ready || busy || r == null) return;
    downloading = true;
    status = '';
    notifyListeners();
    try {
      if (background && !await onWifi()) return;
      final dir = await Directory(
        '${(await getTemporaryDirectory()).path}/updates',
      ).create(recursive: true);
      await for (final f in dir.list(followLinks: false)) {
        if (f is File && !f.path.contains(r.digest)) await f.delete();
      }
      final file = await client.download(r, source, dir, (n, s) {
        received = n;
        mirror = s == Feed.cnb ? 'CNB' : 'GitHub';
        notifyListeners();
      }, allowed: background ? onWifi : null);
      received = r.size;
      installedFile = true;
      status = '校验通过，可安装';
      if (!background) {
        final result = await _platform.invokeMethod<String>('install', {
          'path': file.path,
          'sha256': r.digest,
          'code': r.code,
        });
        status = result == 'permission' ? '请允许安装应用，返回后再次点击安装。' : '请在系统页面确认安装。';
      }
    } on WifiPaused {
      status = '已暂停，连接 Wi-Fi 后可续传。';
    } on PlatformException catch (e) {
      status = e.code == 'signature'
          ? '安装包签名与当前版本不同，已阻止安装。'
          : '无法启动安装，请检查安装权限或稍后再试。';
    } catch (_) {
      installedFile = false;
      status = '下载中断或完整性校验失败，可重试。';
    } finally {
      downloading = false;
      notifyListeners();
    }
  }
}

class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.spec, required this.child});
  final UpdateSpec spec;
  final Widget child;
  @override
  State<UpdateGate> createState() => _GateState();
}

class _GateState extends State<UpdateGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updates.start(widget.spec);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _updates.check();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _updates,
    child: widget.child,
    builder: (context, child) {
      final u = _updates, r = u.release;
      final open = u.visible && r != null;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(excluding: open, child: child!),
          if (open) ...[
            ModalBarrier(
              color: Colors.black54,
              dismissible: !u.forced,
              onDismiss: () => u.dismiss(),
            ),
            SafeArea(
              child: Center(
                child: Card(
                  color: Colors.white,
                  surfaceTintColor: Colors.white,
                  margin: const EdgeInsets.all(22),
                  shape: const RoundedRectangleBorder(),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 450),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${u.forced ? "需要更新" : "发现新版本"}  v${r.version}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: Color(0xff172334),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${u.channel == Channel.beta ? "Beta" : "Release"}  ·  ${(r.size / 1048576).toStringAsFixed(1)} MB',
                            style: const TextStyle(color: Colors.blueGrey),
                          ),
                          const Divider(height: 28),
                          Theme(
                            data: ThemeData.light(),
                            child: MarkdownBody(
                              data: r.notes.isEmpty ? '修复问题并提升稳定性' : r.notes,
                              imageBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                          const SizedBox(height: 20),
                          if (u.downloading) ...[
                            LinearProgressIndicator(
                              value: u.received / r.size,
                              color: _blue,
                            ),
                            Text(
                              '${u.mirror}  ${(100 * u.received / r.size).toStringAsFixed(0)}%',
                            ),
                          ],
                          if (u.status.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                u.status,
                                style: const TextStyle(color: Colors.blueGrey),
                              ),
                            ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: _blue,
                              shape: const RoundedRectangleBorder(),
                              minimumSize: const Size(0, 46),
                            ),
                            onPressed: u.busy ? null : () => u.download(),
                            child: Text(
                              u.downloading
                                  ? '正在处理…'
                                  : u.installedFile
                                  ? '确认安装'
                                  : u.received > 0
                                  ? '继续下载'
                                  : '下载并安装',
                            ),
                          ),
                          if (!u.forced)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                TextButton(
                                  onPressed: () => u.dismiss(ignore: true),
                                  child: const Text('忽略此版本'),
                                ),
                                TextButton(
                                  onPressed: () => u.dismiss(),
                                  child: Text(u.downloading ? '后台下载' : '稍后再说'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
}

class UpdateIcon extends StatelessWidget {
  const UpdateIcon(this.icon, {super.key, this.color});
  final Color? color;
  final IconData icon;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _updates,
    builder: (_, _) => Badge(
      isLabelVisible: _updates.available,
      child: Icon(icon, color: color),
    ),
  );
}

class UpdateTile extends StatelessWidget {
  const UpdateTile({super.key});
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Widget build(BuildContext context) => !isSupported
      ? const SizedBox.shrink()
      : ListTile(
          tileColor: Theme.of(context).cardColor,
          leading: UpdateIcon(
            Icons.info_outline,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: const Text('关于与更新'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const _About())),
        );
}

class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _updates,
    builder: (context, _) {
      final u = _updates;
      return Scaffold(
        appBar: AppBar(title: const Text('关于与更新')),
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Card(
              shape: const RoundedRectangleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.cloud_queue, size: 45, color: _blue),
                    const SizedBox(height: 8),
                    Text(
                      '当前版本  v${u.version} (${u.code})',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (u.release != null)
                      TextButton(
                        onPressed: u.show,
                        child: Text('查看 v${u.release!.version} 更新内容'),
                      ),
                    if (u.status.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(u.status, textAlign: TextAlign.center),
                      ),
                    const SizedBox(height: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _blue,
                        shape: const RoundedRectangleBorder(),
                      ),
                      onPressed: u.ready && !u.busy
                          ? () => u.check(manual: true)
                          : null,
                      child: Text(
                        u.checking
                            ? '检查中…'
                            : u.downloading
                            ? '正在下载'
                            : '检查更新',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              shape: const RoundedRectangleBorder(),
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('自动检查更新'),
                    subtitle: const Text('启动或返回前台时，每 6 小时检查一次'),
                    value: u.auto,
                    onChanged: !u.ready
                        ? null
                        : (v) {
                            u.preference('auto', v);
                          },
                  ),
                  SwitchListTile(
                    title: const Text('仅在 Wi-Fi 下自动下载'),
                    subtitle: const Text('安装前仍需你确认'),
                    value: u.wifi,
                    onChanged: !u.ready
                        ? null
                        : (v) {
                            u.preference('wifi', v);
                          },
                  ),
                  ListTile(
                    title: const Text('更新通道'),
                    trailing: DropdownButton<Channel>(
                      value: u.channel,
                      onChanged: u.busy ? null : (v) => u.choose(track: v),
                      items: const [
                        DropdownMenuItem(
                          value: Channel.release,
                          child: Text('Release'),
                        ),
                        DropdownMenuItem(
                          value: Channel.beta,
                          child: Text('Beta'),
                        ),
                      ],
                    ),
                  ),
                  ListTile(
                    title: const Text('下载源'),
                    trailing: DropdownButton<Feed>(
                      value: u.source,
                      onChanged: u.busy ? null : (v) => u.choose(feed: v),
                      items: const [
                        DropdownMenuItem(value: Feed.auto, child: Text('自动选择')),
                        DropdownMenuItem(value: Feed.cnb, child: Text('CNB')),
                        DropdownMenuItem(
                          value: Feed.github,
                          child: Text('GitHub'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
