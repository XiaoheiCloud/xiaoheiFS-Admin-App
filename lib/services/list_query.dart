import 'api_client.dart';

/// The admin endpoints accept different filters. For missing server filters,
/// page through raw rows and count matches before slicing the requested page.
Future<({List<T> items, int total})> listQuery<T>(
  ApiClient client,
  String endpoint,
  T Function(Map<String, dynamic>) decode, {
  required int limit,
  required int offset,
  Map<String, String> query = const {},
  bool Function(T)? matches,
  bool Function()? cancelled,
}) async {
  final result = <T>[];
  int start = matches == null ? offset : 0;
  int count = 0;
  while (true) {
    final response = await client.getJson(
      endpoint,
      query: {
        ...query,
        'limit': '${matches == null ? limit : 100}',
        'offset': '$start',
      },
    );
    if (cancelled?.call() == true) return (items: <T>[], total: 0);
    final rows = (response['items'] as List? ?? const [])
        .whereType<Map<String, dynamic>>();
    final total = int.tryParse('${response['total']}') ?? rows.length;
    if (matches == null) {
      return (items: rows.map(decode).toList(), total: total);
    }
    for (final item in rows.map(decode)) {
      if (!matches(item)) continue;
      if (count >= offset && result.length < limit) result.add(item);
      count++;
    }
    start += rows.length;
    if (rows.isEmpty || start >= total) break;
  }
  return (items: result, total: count);
}

/// Short-lived, session-scoped display data. Never retain full user records.
final _labels =
    Expando<Map<int, ({DateTime until, Map<String, dynamic> user})>>();

Future<Map<int, Map<String, dynamic>>> identities(
  ApiClient client,
  Iterable<int> ids,
) async {
  final cache = _labels[client] ??= {};
  final now = DateTime.now();
  cache.removeWhere((_, entry) => !entry.until.isAfter(now));
  final requested = ids.where((id) => id > 0).toSet();
  final missing = requested.where((id) => !cache.containsKey(id));
  if (missing.isNotEmpty) {
    final found = await _fetchIdentities(client, missing);
    for (final entry in found.entries) {
      final user = entry.value;
      cache[entry.key] = (
        until: now.add(const Duration(minutes: 1)),
        user: {
          for (final key in ['username', 'avatar_url', 'avatar', 'qq', 'email'])
            if (user[key] != null) key: user[key],
        },
      );
    }
  }
  return {
    for (final id in requested)
      if (cache.containsKey(id)) id: cache[id]!.user,
  };
}

/// Bound the concurrency of the legacy profile fallback.
Future<void> loadIdentities(
  Iterable<int> ids,
  Future<void> Function(int) fetch,
) async {
  final unique = ids.where((id) => id > 0).toSet().toList();
  for (int i = 0; i < unique.length; i += 4) {
    await Future.wait(unique.skip(i).take(4).map(fetch));
  }
}

/// Fetch the display names and portraits for a whole page without requesting
/// full customer profiles. Older controllers may ignore identity_id.
Future<Map<int, Map<String, dynamic>>> _fetchIdentities(
  ApiClient client,
  Iterable<int> ids,
) async {
  final result = <int, Map<String, dynamic>>{};
  final unique = ids.where((id) => id > 0).toSet().toList();
  for (var i = 0; i < unique.length; i += 100) {
    final batch = unique.skip(i).take(100).toSet();
    final query = Uri(
      queryParameters: {'identity_id': batch.map((id) => '$id').toList()},
    ).query;
    try {
      final response = await client.getJson('/admin/api/v1/users?$query');
      for (final row
          in (response['items'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()) {
        final id = int.tryParse('${row["id"]}');
        if (id != null && batch.contains(id)) result[id] = row;
      }
    } on ApiException catch (e) {
      if (e.status != 400 && e.status != 404) continue;
    } catch (_) {
      continue;
    }
    await loadIdentities(batch.difference(result.keys.toSet()), (id) async {
      try {
        final r = await client.getJson('/admin/api/v1/users/$id');
        final data = r['user'] ?? r['data'] ?? r;
        if (data is Map<String, dynamic> && data['id'] == id) result[id] = data;
      } catch (_) {
        /* The account may have been removed. */
      }
    });
  }
  return result;
}
