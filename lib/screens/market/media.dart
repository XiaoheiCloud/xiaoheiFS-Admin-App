import 'dart:typed_data';
import '../../services/review_images.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../widgets/console.dart';

final _attachment = RegExp(
  r'^https://github\.com/user-attachments/assets/[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$',
);
final _githubReview = RegExp(
  r'^https://raw\.githubusercontent\.com/[a-zA-Z0-9-]{1,39}/[a-zA-Z0-9_.-]{1,100}/[a-f0-9]{40}/reviews/[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\.(?:png|jpeg|gif|webp)$',
  caseSensitive: false,
);
final _upload = RegExp(
  r'^/uploads/\d{8}/\d{6}_[a-f0-9]{12}\.(?:jpe?g|png|webp|gif)$',
);
final _images = RegExp(
  r'''<img(?:\s[^<>]*?)?\s+src\s*=\s*["'](https://[^"'<>\s]+)["'][^<>]*>|!\[[^\]\n]*\]\((https?://[^\s()<>]+)\)''',
  caseSensitive: false,
);

String? attachmentUrl(String text) {
  final value = text.trim();
  final match = _images.matchAsPrefix(value);
  final src = match != null && match.end == value.length
      ? match[1] ?? match[2]!
      : value;
  return _attachment.hasMatch(src) ? src : null;
}

typedef ReviewPart = ({String? text, String? image, String? external});
Iterable<ReviewPart> reviewParts(String body, String origin) sync* {
  int last = 0;
  for (final match in _images.allMatches(body)) {
    final src = match[1] ?? match[2]!;
    final uri = Uri.tryParse(src);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !['https', 'http'].contains(uri.scheme)) {
      continue;
    }
    final upload = _upload.hasMatch(uri.path);
    if (!upload && !_attachment.hasMatch(src) && !_githubReview.hasMatch(src)) {
      continue;
    }
    if (last < match.start) {
      yield (
        text: body.substring(last, match.start),
        image: null,
        external: null,
      );
    }
    final external = upload && uri.origin != origin;
    yield (
      text: null,
      image: external ? null : src,
      external: external ? src : null,
    );
    last = match.end;
  }
  if (last < body.length) {
    yield (text: body.substring(last), image: null, external: null);
  }
}

String? readmeImage(
  String src,
  String repo,
  String commit,
  String category,
  String id,
) {
  src = src.trim();
  if (_attachment.hasMatch(src)) return src;
  final project = RegExp(
    r'^https://github\.com/([\w.-]+/[\w.-]+)$',
  ).firstMatch(repo)?[1];
  if (project == null ||
      project.split('/').any((p) => p == '.' || p == '..') ||
      !RegExp(r'^[a-f0-9]{40}$', caseSensitive: false).hasMatch(commit) ||
      ![category, id].every(RegExp(r'^[\w-]+$').hasMatch) ||
      src.startsWith('//') ||
      RegExp(r'[\x00-\x1f\\]|%2f|%5c', caseSensitive: false).hasMatch(src)) {
    return null;
  }
  final raw = 'https://raw.githubusercontent.com/$project/';
  final root = '$raw$commit/';
  if (src.startsWith('$repo/blob/')) src = src.replaceFirst('$repo/blob/', raw);
  final base = src.startsWith('/') ? root : '${root}plugins/$category/$id/';
  try {
    final uri = Uri.parse(base).resolve(src.replaceFirst(RegExp('^/'), ''));
    final url = uri.toString().split(RegExp('[?#]')).first;
    if (!url.startsWith(raw) ||
        (!url.startsWith(root) && !src.startsWith(raw)) ||
        !RegExp(
          r'\.(png|jpe?g|webp|gif|avif)$',
          caseSensitive: false,
        ).hasMatch(uri.path)) {
      return null;
    }
    return url;
  } on FormatException {
    return null;
  }
}

class ReviewPicture {
  ReviewPicture(Uint8List data, String name)
    : bytes = data,
      attachment = null,
      name = ReviewImages.imageName(name.split('.').last);
  ReviewPicture.attachment(String url)
    : bytes = null,
      name = '',
      attachment = url {
    if (!_attachment.hasMatch(url)) {
      throw const FormatException('无效的 GitHub 附件。');
    }
  }
  final String? attachment;
  final Uint8List? bytes;
  String link(String repo) =>
      attachment ??
      'https://raw.githubusercontent.com/$repo/${'0' * 40}/reviews/$name';

  final String name;
  String? _repo, _url;

  // A failed multi-image publish can reuse uploads only in the same repository.
  Future<String> upload(ReviewImages host, String token, String repo) async {
    if (attachment != null) return attachment!;
    if (_repo == repo && _url != null) return _url!;
    final url = await host.put(token, repo, name, bytes!);
    _repo = repo;
    _url = url;
    return url;
  }
}

class ReviewBody extends StatelessWidget {
  const ReviewBody(this.body, this.origin, {super.key});
  final String body, origin;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final part in reviewParts(body, origin))
        if (part.image != null)
          MarketImage(part.image!, thumbnail: true)
        else if (part.external != null)
          TextButton.icon(
            onPressed: () async {
              try {
                if (await launchUrl(
                  Uri.parse(part.external!),
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {}
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('无法打开外部图片')));
              }
            },
            icon: const Icon(Icons.open_in_new, size: 14),
            label: const Text('查看外部图片'),
          )
        else if (part.text!.trim().isNotEmpty)
          Text(part.text!.trim(), style: const TextStyle(height: 1.55)),
    ],
  );
}

// Public media never uses the authenticated admin client.
class MarketImage extends StatelessWidget {
  const MarketImage(
    this.url, {
    this.thumbnail = false,
    this.alt = '',
    super.key,
  });
  final String url, alt;
  final bool thumbnail;
  @override
  Widget build(BuildContext context) {
    final label = alt.isNotEmpty
        ? alt
        : thumbnail
        ? '评论图片'
        : '插件介绍图片';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Align(
        alignment: thumbnail ? Alignment.centerLeft : Alignment.center,
        child: InkWell(
          onTap: () => showDialog<void>(
            context: context,
            builder: (ctx) => Dialog.fullscreen(
              backgroundColor: Colors.black,
              child: SafeArea(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: InteractiveViewer(
                        maxScale: 6,
                        child: Center(
                          child: Image.network(
                            url,
                            semanticLabel: label,
                            fit: BoxFit.contain,
                            cacheWidth: 2048,
                            errorBuilder: (_, _, _) => const Text(
                              '原图加载失败',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭预览',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: thumbnail ? 104 : double.infinity,
              maxHeight: thumbnail ? 96 : 560,
            ),
            child: Image.network(
              url,
              fit: BoxFit.contain,
              semanticLabel: label,
              cacheWidth: thumbnail ? 312 : 1100,
              errorBuilder: (_, _, _) => Text('$label · 点击重试', style: caption),
              frameBuilder: (_, child, frame, sync) => frame != null || sync
                  ? child
                  : ColoredBox(
                      color: canvas,
                      child: SizedBox(
                        height: thumbnail ? 96 : 125,
                        child: const Center(
                          child: Icon(Icons.image_outlined, color: muted),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
