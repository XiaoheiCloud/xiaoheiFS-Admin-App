import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import '../../services/api_client.dart';

typedef Data = Map<String, dynamic>;
Data object(dynamic value) => value is Data ? value : {};
List<Data> rows(dynamic value) =>
    value is List ? value.whereType<Data>().toList() : [];
int number(dynamic value) => value is int ? value : 0;
String str(dynamic value) => value?.toString() ?? '';
int get now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
const marketBase = '/admin/api/v1/plugin-market';
const categories = {
  'automation': '自动化',
  'payment': '支付',
  'sms': '短信',
  'kyc': '实名认证',
};
const modes = {'auto': '自动选源', 'prefer': '优先指定，失败切换', 'only': '仅使用指定源'};
const builtin = {'github': 'GitHub', 'cnb': '腾讯 CNB'};
bool needsSource(String mode) => mode == 'prefer' || mode == 'only';
Map<String, String> sources(List<Data> list) => {
  for (final s in list)
    if (s['enabled'] == true)
      str(s['source_id']): builtin[s['source_id']] ?? str(s['source_id']),
};
String reason(Object e) {
  if (e is ApiException &&
      [400, 403, 409].contains(e.status) &&
      e.message.isNotEmpty) {
    return e.message;
  }
  if (e is FormatException) return e.message;
  return readFailure(e, '请求未完成，请稍后重试。');
}

String versionOf(Data item) {
  for (final v in [
    item['Latest'],
    item['Newest'],
    rows(item['Versions']).lastOrNull?['Version'],
  ]) {
    if (str(v).isNotEmpty) return str(v);
  }
  return '';
}

Data releaseOf(Data item, String version) =>
    rows(item['Versions']).where((v) => v['Version'] == version).firstOrNull ??
    {};
Data assetOf(Data release, String platform) =>
    object(object(release['Platforms'])[platform]);
int displayedStars(Data row) =>
    (number(row['stars']) > 0
            ? number(row['stars'])
            : number(row['owner_stars']))
        .clamp(0, 5);

(num, int) score(List<Data> reviews) {
  final stars = reviews
      .map((r) => number(r['stars']))
      .where((n) => n > 0 && n <= 5);
  return stars.isEmpty
      ? (0, 0)
      : (stars.reduce((a, b) => a + b) / stars.length, stars.length);
}

// The cache belongs to one logged-in API client. No plugin data is persisted.
class PluginCache {
  PluginCache._(this._token);
  final String? _token;
  static final _sessions = Expando<PluginCache>();
  static PluginCache of(ApiClient api) {
    final cache = _sessions[api];
    if (cache != null && cache._token == api.token) return cache;
    return _sessions[api] = PluginCache._(api.token);
  }

  Data view = {}, reviews = {};
  List<Data>? installed;
  int checked = 0, listed = 0;
  void invalidate() {
    checked = listed = 0;
  }
}

class MarketController extends ChangeNotifier with WidgetsBindingObserver {
  MarketController(this.api) {
    WidgetsBinding.instance.addObserver(this);
  }
  final ApiClient api;
  PluginCache get cache => PluginCache.of(api);
  void start() {
    final saved = cache;
    view = saved.view;
    reviews = saved.reviews;
    jobs = rows(view['Jobs']);
    checking = view['Checking'] == true;
    offline = view['CheckFailed'] == true;
    if (view.isEmpty || now - saved.checked >= 60) {
      unawaited(load());
    } else {
      _schedule();
    }
  }

  // The registry may lag behind a successful GitHub mutation for a few minutes.
  final _pending = <String, Map<String, ({Data row, int until})>>{};
  void published(String id, List<Data> updated) {
    for (final row in updated) {
      final url = str(row['url']);
      if (url.isNotEmpty && !rows(reviews[id]).contains(row)) {
        (_pending[id] ??= {})[url] = (row: row, until: now + 180);
      }
    }
    if (_closed) return;
    ++_reviewsGeneration;
    reviews = {...reviews, id: updated};
    cache.reviews = reviews;
    reviewError = false;
    notifyListeners();
  }

  int _reviewsGeneration = 0;
  Data view = {}, reviews = {};
  List<Data> jobs = [];
  bool checking = false;
  int installedRevision = 0;
  bool loading = false, offline = false, legacy = false, reviewError = false;
  String error = '', progressError = '';
  Timer? _timer;
  bool _active = true, _closed = false, _polling = false;
  int _generation = 0;
  Data get config => object(view['Config']);
  Data pref(Data item) => object(object(config['Preferences'])[item['ID']]);
  String get platform => str(view['Platform']);
  List<Data> get items => rows(view['Items']);
  List<Data> comments(Data item) => rows(reviews[item['ID']]);
  Data? get running => jobs.where((j) => number(j['Ended']) == 0).firstOrNull;
  int get remaining => jobs.where((j) => number(j['Ended']) == 0).length;
  bool queued(String id) =>
      jobs.any((j) => number(j['Ended']) == 0 && j['Plugin'] == id);
  bool get expired => number(view['Expires']) <= now;
  Data? find(String id) => items.where((p) => p['ID'] == id).firstOrNull;

  String blocked(Data p, String version) {
    if (remaining >= 20) {
      return '任务队列已满，请稍后重试';
    }
    if (queued(str(p['ID']))) return '该插件正在处理，请查看任务记录';
    if (expired) return '安全信息已过期，请检查更新';
    if (p['Withdrawn'] == true) return '插件已下架';
    if (pref(p)['Locked'] == true) return '版本已锁定，请先在版本管理中解锁';
    if (object(p['Revoked']).containsKey(version)) {
      return '版本已撤销，${p['Revoked'][version]}';
    }
    if (version.contains('-') && config['Channel'] != 'beta') {
      return '请先开启 Beta 渠道';
    }
    if (str(p['Latest']).isEmpty ||
        assetOf(releaseOf(p, version), platform).isEmpty) {
      return '没有兼容当前主控的安装包';
    }
    return '';
  }

  Future<Data> post(String operation, Data body) async {
    if (legacy) throw const FormatException('当前主控未开放插件市场');
    final transport = http.Client();
    try {
      return await api
          .postJson('$marketBase/$operation', body: body, transport: transport)
          .timeout(const Duration(seconds: 30));
    } finally {
      transport.close();
    }
  }

  Future<void> load({bool check = false}) async {
    if (loading || _closed || check && checking) return;
    final generation = ++_generation;
    _timer?.cancel();
    loading = true;
    error = '';
    notifyListeners();
    try {
      if (check) {
        final result = await api.postJson(
          '$marketBase/check',
          query: {'async': '1'},
          body: <String, dynamic>{},
        );
        if (_closed || generation != _generation) return;
        if (result['accepted'] == true) {
          checking = true;
          cache.view = view = {...view, 'Checking': true};
          return;
        }
        offline = result['fresh'] != true;
      }
      final response = await api.getJson('$marketBase/status');
      if (_closed || generation != _generation) return;
      if (response['Items'] is! List ||
          response['Config'] is! Data ||
          str(response['Platform']).isEmpty) {
        cache.invalidate();
        cache.view = {};
        cache.reviews = {};
        checking = false;
        legacy = true;
        view = {};
        jobs = [];
        reviews = {};
        return;
      }
      checking = response['Checking'] == true;
      if (response.containsKey('CheckFailed')) {
        offline = response['CheckFailed'] == true;
      }
      cache.view = response;
      cache.checked = now;
      if (check) cache.listed = 0;
      view = response;
      legacy = false;
      jobs = rows(view['Jobs']);
      progressError = '';
      unawaited(_loadReviews(generation));
    } catch (e) {
      if (_closed || generation != _generation) return;
      if ((e is ApiException && [403, 404, 405].contains(e.status)) ||
          e is FormatException) {
        cache.invalidate();
        cache.view = {};
        cache.reviews = {};
        checking = false;
        legacy = true;
        view = {};
        jobs = [];
        reviews = {};
      } else {
        error = reason(e);
      }
    } finally {
      if (!_closed && generation == _generation) {
        loading = false;
        notifyListeners();
        _schedule();
      }
    }
  }

  Future<void> refreshReviews() => _loadReviews(_generation, sync: true);
  Data _mergeReviews(Data incoming) {
    final result = {...incoming};
    for (final plugin in _pending.entries) {
      final list = rows(incoming[plugin.key]);
      plugin.value.removeWhere((url, local) {
        final i = list.indexWhere((r) => r['url'] == url);
        if (now >= local.until) return true;
        if (i < 0) {
          list.insert(0, local.row);
        } else {
          final remote = list[i];
          if (str(remote['time']).compareTo(str(local.row['time'])) >= 0 &&
              rows(remote['replies']).length >=
                  rows(local.row['replies']).length) {
            return true;
          }
          list[i] = local.row;
        }
        return false;
      });
      result[plugin.key] = list;
    }
    return result;
  }

  Future<void> _loadReviews(int generation, {bool sync = false}) async {
    final revision = ++_reviewsGeneration;
    try {
      Data? result;
      bool stale = false;
      if (sync) {
        try {
          final response = await post('reviews/refresh', {});
          if (response['reviews'] is! Data) throw const FormatException();
          stale = response['fresh'] != true;
          result = response['reviews'];
        } on ApiException catch (e) {
          if (![404, 405].contains(e.status)) rethrow;
        }
      }
      result ??= await api.getJson('$marketBase/reviews');
      if (_closed ||
          generation != _generation ||
          revision != _reviewsGeneration) {
        return;
      }
      if (!stale || reviews.isEmpty) {
        cache.reviews = reviews = _mergeReviews(result);
      }
      reviewError = stale;
    } catch (_) {
      if (_closed ||
          generation != _generation ||
          revision != _reviewsGeneration) {
        return;
      }
      reviewError = true;
    }
    notifyListeners();
  }

  void accepted(Data job) {
    cache.invalidate();
    if (_closed) return;
    if (str(job['ID']).isEmpty || number(job['Ended']) > 0) {
      unawaited(load());
      return;
    }
    ++_generation;
    loading = false;
    jobs = [job, ...jobs.where((j) => j['ID'] != job['ID'])];
    cache.view = view = {...view, 'Jobs': jobs};
    notifyListeners();
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_closed && _active && !loading && (running != null || checking)) {
      _timer = Timer(const Duration(milliseconds: 1500), _poll);
    }
  }

  Future<void> _poll() async {
    if (_polling || _closed || !_active) return;
    _polling = true;
    final generation = _generation;
    try {
      final result = await api.getJson('$marketBase/jobs');
      if (_closed || generation != _generation) return;
      progressError = '';
      final pending = {
        for (final j in jobs)
          if (number(j['Ended']) == 0) j['ID'],
      };
      final checked = checking && result['checking'] != true;
      checking = result['checking'] == true;
      if (result.containsKey('failed')) offline = result['failed'] == true;
      jobs = rows(result['jobs']);
      cache.view = view = {
        ...view,
        'Jobs': jobs,
        'Checking': checking,
        'CheckFailed': offline,
      };
      final finished = pending.any(
        (id) => !jobs.any((j) => j['ID'] == id && number(j['Ended']) == 0),
      );
      if (checked || finished) {
        cache.invalidate();
        if (finished) installedRevision++;
        await load();
      } else {
        notifyListeners();
      }
    } catch (_) {
      if (_closed || generation != _generation) return;
      progressError = '读取任务进度失败，将自动重试';
      notifyListeners();
    } finally {
      _polling = false;
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _schedule();
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
