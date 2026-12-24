import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../widgets/console.dart';

String resolveAvatarUrl({
  required String baseUrl,
  String? qq,
  String? avatarUrl,
}) {
  final raw = (avatarUrl ?? '').trim();
  final id = (qq ?? '').trim().split('@').first;
  if (RegExp(r'^\d+$').hasMatch(id) &&
      (raw.isEmpty ||
          raw.contains('dicebear.com') ||
          raw.contains('avatar/qq/') ||
          raw.contains('qlogo.cn'))) {
    return 'https://q1.qlogo.cn/g?b=qq&nk=$id&s=100';
  }
  if (raw.isEmpty) return '';
  final parsed = Uri.tryParse(raw);
  if (parsed == null) return '';
  final url = Uri.tryParse(baseUrl)?.resolveUri(parsed);
  return url != null && ['https', 'http'].contains(url.scheme)
      ? url.toString()
      : '';
}

String userPhoto(String base, Map user) => resolveAvatarUrl(
  baseUrl: base,
  qq:
      (user['qq']?.toString().trim().isNotEmpty == true
          ? user['qq'].toString()
          : null) ??
      (user['email']?.toString().toLowerCase().endsWith('@qq.com') == true
          ? user['email'].toString()
          : null),
  avatarUrl: (user['avatar_url'] ?? user['avatar'])?.toString(),
);

class AccountPhoto extends StatelessWidget {
  const AccountPhoto({
    super.key,
    required this.url,
    this.radius = 17,
    this.name = '',
  });
  final String url, name;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final session = context.read<AppState>().session;
    final base = Uri.tryParse(session?.apiUrl ?? '');
    final u = Uri.tryParse(url);
    final id =
        u?.queryParameters['nk'] ??
        (url.contains('/avatar/qq/') ? u?.pathSegments.lastOrNull : null);
    final links = <String>{
      if (url.isNotEmpty) url,
      if (id != null && RegExp(r'^\d+$').hasMatch(id)) ...[
        'https://q2.qlogo.cn/headimg_dl?dst_uin=$id&spec=100',
        if (base != null)
          base.resolve('/admin/api/v1/avatar/qq/$id').toString(),
      ],
    }.toList();
    Widget fallback() => Center(
      child: name.trim().isEmpty
          ? Icon(Icons.person, color: blue, size: radius * 1.3)
          : Text(
              name.trim().characters.first,
              style: TextStyle(color: blue, fontSize: radius),
            ),
    );
    Widget show(int i) {
      if (i >= links.length) return fallback();
      final link = links[i];
      final uri = Uri.tryParse(link);
      if (uri == null ||
          uri.host.isEmpty ||
          !['https', 'http'].contains(uri.scheme)) {
        return fallback();
      }
      final token = session?.token ?? session?.apiKey;
      final headers =
          base?.hasAuthority == true &&
              uri.origin == base?.origin &&
              uri.path.startsWith('/admin/api/') &&
              token != null
          ? {'Authorization': 'Bearer $token'}
          : null;
      if (uri.path.endsWith('/svg') || uri.path.endsWith('.svg')) {
        return SvgPicture.network(
          link,
          headers: headers,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => show(i + 1),
        );
      }
      return Image.network(
        link,
        fit: BoxFit.cover,
        headers: headers,
        gaplessPlayback: false,
        cacheWidth: 144,
        errorBuilder: (_, _, _) => show(i + 1),
      );
    }

    return ClipOval(
      child: SizedBox.square(
        dimension: radius * 2,
        child: ColoredBox(color: tint, child: show(0)),
      ),
    );
  }
}
