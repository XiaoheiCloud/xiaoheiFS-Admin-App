import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app_state.dart';
import '../../services/api_client.dart';
import '../../widgets/console.dart';
import '../../widgets/records.dart';
import '../../services/list_query.dart';
import '../audit_logs_screen.dart';

bool validUrl(String raw) {
  if (RegExp(r'[\\\s\x00-\x1f]').hasMatch(raw)) return false;
  if (raw.startsWith('/') && !raw.startsWith('//')) return true;
  final u = Uri.tryParse(raw);
  return u != null && ['https', 'http'].contains(u.scheme) && u.host.isNotEmpty;
}

String mediaUrl(BuildContext context, String raw) {
  if (!validUrl(raw)) return '';
  final client = context.read<AppState>().apiClient!;
  return Uri.parse(client.baseUrl).resolve(raw).toString();
}

void toast(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));
String failure(Object e) => e is ApiException
    ? e.message
    : e is FormatException
    ? e.message
    : '操作失败，请检查网络后重试';

Future<List<PlatformFile>> pickPhotos({bool multiple = false}) async {
  final selection = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
    allowMultiple: multiple,
  );
  return selection?.files ?? [];
}

Future<String> upload(ApiClient api, PlatformFile file) async {
  if (file.size > 20 * 1024 * 1024 || file.size == 0) {
    throw const FormatException('请选择 20 MB 以内的图片');
  }
  final data = file.bytes ?? await File(file.path!).readAsBytes();
  final row = await api.uploadImage(file.name, data);
  final url = '${row['url'] ?? ''}';
  if (!validUrl(url)) throw const FormatException('上传响应缺少有效图片地址');
  return url;
}

Future<String?> choosePhoto(BuildContext context) async {
  final api = context.read<AppState>().apiClient!;
  final local = await showModalBottomSheet<bool>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.upload_outlined, color: blue),
            title: const Text('从手机上传'),
            subtitle: const Text('PNG、JPG、GIF、WebP，最大 20 MB'),
            onTap: () => Navigator.pop(ctx, true),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: blue),
            title: const Text('从媒体库选择'),
            onTap: () => Navigator.pop(ctx, false),
          ),
        ],
      ),
    ),
  );
  if (local == null || !context.mounted) return null;
  if (!local) {
    return Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const MediaScreen(select: true)),
    );
  }
  final files = await pickPhotos();
  if (files.isEmpty) return null;
  return upload(api, files.first);
}

class MediaScreen extends StatefulWidget {
  const MediaScreen({super.key, this.select = false});
  final bool select;
  @override
  State<MediaScreen> createState() => _MediaState();
}

class _MediaState extends State<MediaScreen> {
  int page = 1, total = 0, request = 0;
  final search = TextEditingController();
  List<Map> rows = [];
  bool busy = false;
  String? error, progress;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final current = ++request, key = search.text.trim().toLowerCase();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await listQuery<Map>(
        context.read<AppState>().apiClient!,
        '/admin/api/v1/uploads',
        (m) => m,
        limit: 16,
        offset: (page - 1) * 16,
        cancelled: () => !mounted || request != current,
        matches: key.isEmpty
            ? null
            : (r) => '${r['name']}'.toLowerCase().contains(key),
      );
      if (!mounted || current != request) return;
      rows = result.items;
      total = result.total;
    } catch (e) {
      if (current == request) error = failure(e);
    } finally {
      if (mounted && current == request) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final api = context.read<AppState>().apiClient!;
    setState(() => progress = '选择图片…');
    try {
      final files = await pickPhotos(multiple: !widget.select);
      if (!mounted || files.isEmpty) return;
      final failed = <String>[];
      for (final (i, file) in files.indexed) {
        if (!mounted) return;
        setState(
          () => progress = '正在上传 ${i + 1} / ${files.length}　${file.name}',
        );
        try {
          final url = await upload(api, file);
          if (widget.select && mounted) {
            Navigator.pop(context, url);
            return;
          }
        } catch (e) {
          failed.add('${file.name} · ${failure(e)}');
        }
      }
      if (!mounted) return;
      toast(
        context,
        failed.isEmpty ? '已上传 ${files.length} 张图片' : '上传失败　${failed.join('、')}',
      );
      page = 1;
      search.clear();
      await load();
    } catch (e) {
      if (mounted) toast(context, failure(e));
    } finally {
      if (mounted) setState(() => progress = null);
    }
  }

  Future<void> preview(Map row) async {
    final raw = '${row['url']}';
    if (widget.select) {
      Navigator.pop(context, raw);
      return;
    }
    final url = mediaUrl(context, raw);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('${row['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InteractiveViewer(
              child: Image.network(
                url,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('预览失败'),
              ),
            ),
            InfoLine('上传时间', localTime(row['created_at'])),
            InfoLine('地址', url, copy: true),
            InfoLine('格式', '${row['mime']}'),
            InfoLine(
              '大小',
              '${((row['size'] ?? 0) / 1024).toStringAsFixed(1)} KB',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () =>
                launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
            child: const Text('打开原图'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.select ? '选择图片' : '媒体库')),
    body: Records(
      title: '图片管理',
      busy: busy,
      page: page,
      total: total,
      pageSize: 16,
      error: error,
      refresh: load,
      onPage: (v) {
        page = v;
        load();
      },
      create: FilledButton.icon(
        onPressed: progress == null ? add : null,
        icon: const Icon(Icons.upload_outlined),
        label: const Text('上传图片'),
      ),
      filters: Column(
        children: [
          TextField(
            controller: search,
            onSubmitted: (_) {
              page = 1;
              load();
            },
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: '搜索文件名',
              suffixIcon: IconButton(
                onPressed: () {
                  search.clear();
                  page = 1;
                  load();
                },
                icon: const Icon(Icons.close),
              ),
            ),
          ),
          if (progress != null) ...[
            const LinearProgressIndicator(),
            Text(progress!, style: secondary),
          ],
        ],
      ),
      children: [
        if (rows.isNotEmpty)
          LayoutBuilder(
            builder: (_, box) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final row in rows)
                  SizedBox(
                    width: (box.maxWidth - 10) / 2,
                    child: Material(
                      color: Colors.white,
                      child: InkWell(
                        onTap: () => preview(row),
                        child: Column(
                          children: [
                            AspectRatio(
                              aspectRatio: 1.4,
                              child: Image.network(
                                mediaUrl(context, '${row['url']}'),
                                fit: BoxFit.cover,
                                cacheWidth: 420,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.broken_image_outlined),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${row['name']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: secondary,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '复制链接',
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(
                                          text: mediaUrl(
                                            context,
                                            '${row['url']}',
                                          ),
                                        ),
                                      );
                                      if (context.mounted) {
                                        toast(context, '图片链接已复制');
                                      }
                                    },
                                    icon: const Icon(Icons.copy, size: 17),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}
