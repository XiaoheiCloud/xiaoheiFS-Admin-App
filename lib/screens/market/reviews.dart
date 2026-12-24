part of 'market.dart';

// Drafts live only for the lifetime of the plugin details and are scoped by version.
class _ReviewDraft {
  final pictures = <String, List<ReviewPicture>>{};
  int stars = 0;
  bool rating = false;
  Data? reply;
  int revision = 0;
  final messages = <String, String>{};
}

class _Reviews extends StatefulWidget {
  const _Reviews(
    this.item,
    this.list,
    this.version,
    this.failed,
    this.refresh,
    this.input,
    this.published,
  );
  final _ReviewDraft input;
  final ValueChanged<List<Data>> published;
  final Data item;
  final List<Data> list;
  final String version;
  final bool failed;
  final Future<void> Function() refresh;
  @override
  State<_Reviews> createState() => _ReviewsState();
}

class _ReviewsState extends State<_Reviews> {
  String filter = '', order = 'new', version = '';
  int limit = 8;
  Timer? timer;
  late final ApiClient api;
  ReviewVault? vault;
  String account = '', repository = '';
  bool preview = false, refreshing = false;
  List<ReviewPicture> get files =>
      widget.input.pictures.putIfAbsent(draftKey, () => []);
  String get origin => Uri.parse(api.baseUrl).origin;

  Future<void> loadAccount() async {
    if (topic <= 0) return;
    try {
      final store = await ReviewVault.forClient(api);
      final login = await store.read();
      if (mounted) {
        setState(() {
          vault = store;
          account = login?.user ?? '';
          repository = login?.repository ?? '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          vault = null;
          account = '';
        });
      }
    }
  }

  Future<void> reload() async {
    if (!mounted || busy || refreshing) return;
    setState(() => refreshing = true);
    try {
      await widget.refresh();
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  bool showImages = false;
  bool get hasUploads => files.any((f) => f.attachment == null);

  void addAttachment(String url) {
    if (files.any((f) => f.attachment == url)) {
      _message(context, '这张图片已经添加');
    } else if (files.length >= 4) {
      _message(context, '每条最多 4 张图片');
    } else {
      setState(() => files.add(ReviewPicture.attachment(url)));
    }
  }

  Future<void> pasteAttachment() async {
    final key = draftKey;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || key != draftKey || busy) return;
      final url = attachmentUrl(data?.text ?? '');
      if (url == null) {
        _message(context, '请先复制 GitHub 附件链接、Markdown 或 <img> 代码。');
        return;
      }
      addAttachment(url);
    } catch (_) {
      if (mounted) _message(context, '无法读取剪贴板，请直接粘贴到正文。');
    }
  }

  TextEditingValue detectPaste(TextEditingValue old, TextEditingValue next) {
    if (busy || topic <= 0 || next.text == old.text) return next;
    final selection = old.selection;
    final start = selection.isValid ? selection.start : old.text.length;
    final end = selection.isValid ? selection.end : old.text.length;
    final suffix = old.text.substring(end);
    if (next.text.length < start + suffix.length + 60 ||
        !next.text.startsWith(old.text.substring(0, start)) ||
        !next.text.endsWith(suffix)) {
      return next;
    }
    final url = attachmentUrl(
      next.text.substring(start, next.text.length - suffix.length),
    );
    if (url == null) return next;
    addAttachment(url);
    return old;
  }

  Future<void> attach() async {
    if (busy || files.length >= 4) return;
    final target = files;
    setState(() => busy = true);
    try {
      final chosen = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'gif', 'webp'],
        allowMultiple: true,
        withData: false,
      );
      if (chosen == null || !mounted) return;
      for (final f in chosen.files) {
        if (target.length >= 4) {
          _message(context, '每条最多 4 张图片');
          break;
        }
        final ext = f.extension?.toLowerCase();
        if (f.size <= 0 ||
            f.size > 5 * 1024 * 1024 ||
            !['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(ext)) {
          _message(context, '请选择 5 MB 以内的 PNG、JPEG、GIF 或 WebP 图片');
          continue;
        }
        final data = f.bytes ?? await f.xFile.readAsBytes();
        if (!mounted) return;
        if (data.isEmpty || data.length > 5 * 1024 * 1024) continue;
        target.add(ReviewPicture(data, 'review.$ext'));
      }
    } catch (_) {
      if (mounted) _message(context, '无法读取图片，请重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int get stars => widget.input.stars;
  String get draftKey =>
      str(widget.input.reply?['url'] ?? (rating ? 'rate' : 'comment'));
  String get body => widget.input.messages[draftKey] ?? '';
  bool busy = false;
  late final AppLifecycleListener lifecycle;
  int get topic => number(widget.item['Discussion']);
  String get path =>
      '/XiaoheiCloud/xiaoheiFS-Registry/discussions${topic > 0 ? '/$topic' : ''}';
  Uri get login => Uri.https('github.com', '/login', {'return_to': path});
  final _editor = GlobalKey();
  bool get rating =>
      widget.input.reply == null && (topic <= 0 || widget.input.rating);
  String get draft => [
    rating
        ? '/rate $stars\nversion: ${widget.version}\n${body.trim()}${topic > 0 ? '' : '\n\n插件 · ${widget.item['Title']} (${widget.item['ID']})'}'
        : body.trim(),
    for (final f in files)
      if (f.attachment != null) '![图片](${f.attachment})',
  ].where((s) => s.isNotEmpty).join('\n\n');
  bool get ready =>
      !busy &&
      (body.trim().isNotEmpty || files.isNotEmpty) &&
      (!rating || stars > 0);
  void respond(Data? reply) {
    setState(() {
      preview = false;
      widget.input.reply = reply;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_editor.currentContext != null) {
        Scrollable.ensureVisible(
          _editor.currentContext!,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  Future<void> publish({bool settings = false}) async {
    if (busy || (!settings && !ready) || topic <= 0) return;
    if (!settings && !rating && body.trim().startsWith('/rate')) {
      _message(context, '请切换到评价模式后再评分。');
      return;
    }
    final reply = widget.input.reply;
    setState(() => busy = true);
    if (settings && vault == null) await loadAccount();
    if (!mounted) return;
    if (settings && vault == null) {
      setState(() => busy = false);
      _message(context, '暂时无法读取管理员身份或安全存储，请稍后再试。');
      return;
    }
    final result = await showDialog<Data>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PublishReview(
        api: api,
        vault: vault,
        account: account,
        repository: repository,
        topic: topic,
        title: str(widget.item['Title']),
        settings: settings,
        message: body.trim(),
        prefix: !settings && rating
            ? '/rate $stars\nversion: ${widget.version}\n'
            : '',
        reply: settings ? null : reply,
        files: files,
      ),
    );
    if (!mounted) return;
    setState(() => busy = false);
    unawaited(loadAccount());
    if (result == null) return;
    if (settings) {
      _message(context, str(result['notice']));
      return;
    }
    final text = result['text'] as String;
    final next = [...widget.list];
    final user = result['author']['login'];
    if (reply != null) {
      final i = next.indexWhere((r) => r['url'] == reply['url']);
      if (i >= 0) {
        next[i] = {
          ...next[i],
          'replies': [
            ...rows(next[i]['replies']),
            <String, dynamic>{'user': user, 'body': text},
          ],
        };
      }
    } else {
      final i = next.indexWhere((r) => r['url'] == result['url']);
      final replies = i < 0 ? [] : rows(next.removeAt(i)['replies']);
      next.insert(0, {
        'user': user,
        'body': text,
        'time': result['updatedAt'],
        'url': result['url'],
        'stars': rating && result['owner'] != true ? stars : 0,
        'owner_stars': rating && result['owner'] == true ? stars : 0,
        'version': rating ? widget.version : '',
        'replies': replies,
      });
    }
    widget.published(next);
    update(() {
      preview = false;
      widget.input.pictures.remove(draftKey);
      widget.input.messages.remove(draftKey);
      widget.input.reply = null;
      widget.input.stars = 0;
      widget.input.revision++;
      filter = version = '';
      order = 'new';
    });
    _message(context, '已公开发布。其他站点会在同步后显示。${result['warning']}');
  }

  @override
  void initState() {
    super.initState();
    api = context.read<AppState>().apiClient!;
    unawaited(loadAccount());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reload();
    });
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent == true) {
        reload();
      }
    });
    lifecycle = AppLifecycleListener(onResume: reload);
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  void update(VoidCallback fn) => setState(() {
    fn();
    limit = 8;
  });

  Future<void> open({bool copy = false, bool loginFirst = true}) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    final destination = loginFirst ? login : Uri.https('github.com', path);
    try {
      if (copy) {
        try {
          await Clipboard.setData(ClipboardData(text: draft));
        } catch (_) {
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('请手动复制评价'),
                scrollable: true,
                content: SelectableText(draft),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            );
          }
          return;
        }
      }
      if (!mounted) return;

      try {
        if (await launchUrl(
          destination,
          mode: LaunchMode.externalApplication,
        )) {
          return;
        }
      } catch (_) {}

      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('未能打开浏览器'),
            scrollable: true,
            content: SelectableText(
              '${copy ? '评价已复制。' : ''}请在浏览器中打开以下链接\n$destination',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('关闭'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.list;
    final (average, n) = score(list);
    final matching = list
        .where((r) => version.isEmpty || r['version'] == version)
        .toList();
    final total = matching.where((r) => displayedStars(r) > 0).length;
    final results =
        matching.where((r) {
          final s = displayedStars(r);
          return filter == '' ||
              filter == '$s' ||
              (filter == 'low' && s > 0 && s <= 2);
        }).toList()..sort((a, b) {
          final cmp = displayedStars(a).compareTo(displayedStars(b));
          if (cmp == 0 || order == 'new') {
            return str(b['time']).compareTo(str(a['time']));
          }
          return order == 'high' ? -cmp : cmp;
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.failed) const Notice('同步失败，正在显示缓存。', warning: true),
        Panel(
          padding: _pad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${n == 0 ? (list.any((r) => number(r['owner_stars']) > 0) ? '暂无社区评分' : '暂无评分') : '${average.toStringAsFixed(1)} 分 · $n 人'} · ${list.length} 条讨论',
                      style: titleStyle,
                    ),
                  ),
                  IconButton(
                    onPressed: refreshing ? null : reload,
                    tooltip: '刷新评论',
                    icon: const Icon(Icons.sync, size: 19, color: blue),
                  ),
                ],
              ),
              if (list.any((r) => displayedStars(r) > 0))
                for (int i = 5; i > 0; i--)
                  Builder(
                    builder: (_) {
                      final count = matching
                          .where((r) => displayedStars(r) == i)
                          .length;
                      return InkWell(
                        onTap: () =>
                            update(() => filter = filter == '$i' ? '' : '$i'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Text('$i 星   ', style: secondary),
                              Expanded(
                                child: LinearProgressIndicator(
                                  value: total == 0 ? 0 : count / total,
                                  color: filter == '$i' ? blue : amber,
                                ),
                              ),
                              Text('   $count 人', style: caption),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              if (list.isNotEmpty) ...[
                _gap,
                Row(
                  children: [
                    Expanded(
                      child: _choice(null, filter, {
                        '': '全部评价',
                        'low': '低分',
                        '0': '未评分',
                        for (int i = 5; i > 0; i--) '$i': '$i 星',
                      }, (s) => update(() => filter = s)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _choice(null, order, const {
                        'new': '最新',
                        'high': '高分优先',
                        'low': '低分优先',
                      }, (s) => update(() => order = s)),
                    ),
                  ],
                ),
                if (list.any((r) => str(r['version']) != '')) ...[
                  _gap,
                  _choice(null, version, {
                    '': '全部版本',
                    for (final r in list)
                      if (str(r['version']) != '')
                        str(r['version']): str(r['version']),
                  }, (s) => update(() => version = s)),
                ],
              ],
              if (topic <= 0) const Notice('此插件尚未绑定专属话题。登录后将打开总讨论区，评分暂不计入市场。'),
            ],
          ),
        ),
        _gap,
        if (list.isNotEmpty && results.isEmpty)
          const Padding(
            padding: _pad,
            child: Center(child: Text('没有匹配的评价', style: caption)),
          ),
        for (final r in results.take(limit)) ...[
          _ReviewCard(r, origin, topic, () => respond(r)),
          _gap,
        ],
        if (results.length > limit)
          TextButton(
            onPressed: () => setState(() => limit += 8),
            child: Text('加载更多（剩余 ${results.length - limit} 条）'),
          ),
        Panel(
          key: _editor,
          title: widget.input.reply != null
              ? '回复 ${widget.input.reply!['user']}'
              : topic > 0
              ? '参与讨论'
              : '评价 v${widget.version}',
          action: widget.input.reply == null
              ? null
              : TextButton(
                  onPressed: () => respond(null),
                  child: const Text('取消回复'),
                ),
          padding: _pad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.input.reply == null && topic > 0)
                _tabs(
                  ['评论', '评价 v${widget.version}'],
                  rating ? 1 : 0,
                  (i) => setState(() => widget.input.rating = i == 1),
                ),
              if (widget.input.reply != null)
                Text(
                  str(widget.input.reply!['body']),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: caption,
                ),
              if (rating)
                Row(
                  children: [
                    for (int i = 1; i <= 5; i++)
                      Expanded(
                        child: IconButton(
                          tooltip: '$i 星',
                          onPressed: () =>
                              setState(() => widget.input.stars = i),
                          icon: Icon(
                            i <= stars
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            color: i <= stars ? const Color(0xffed8900) : muted,
                            size: 30,
                          ),
                        ),
                      ),
                  ],
                ),
              _gap,
              if (topic > 0)
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => setState(() => preview = false),
                      child: Text(
                        '撰写',
                        style: TextStyle(color: preview ? muted : blue),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => preview = true),
                      child: Text(
                        '预览',
                        style: TextStyle(color: preview ? blue : muted),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => setState(() => showImages = !showImages),
                      icon: const Icon(Icons.image_outlined, size: 17),
                      label: const Text('添加图片'),
                    ),
                  ],
                ),
              if (topic > 0 && showImages)
                Container(
                  padding: _pad,
                  margin: const EdgeInsets.only(bottom: 10),
                  color: const Color(0xfff2f7ff),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('GitHub 附件', style: titleStyle),
                      const SizedBox(height: 6),
                      const Text(
                        '在 GitHub 原帖点 Add files，选图后复制图片代码，直接粘贴到正文即可，无需先发布。',
                        style: secondary,
                      ),
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton.icon(
                            onPressed: busy || files.length >= 4
                                ? null
                                : pasteAttachment,
                            icon: const Icon(Icons.content_paste, size: 16),
                            label: const Text('粘贴 GitHub 附件'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => open(loginFirst: false),
                            child: const Text('打开原帖 ↗'),
                          ),
                        ],
                      ),
                      const Divider(height: 1),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: busy || files.length >= 4 ? null : attach,
                          icon: const Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 17,
                          ),
                          label: const Text('从设备选图'),
                        ),
                      ),
                      const Text(
                        '设备图片直传个人 GitHub 公开仓库，每张不超过 5 MB。',
                        style: caption,
                      ),
                    ],
                  ),
                ),
              if (preview)
                Padding(
                  padding: _pad,
                  child: ReviewBody(
                    body.isEmpty && files.isEmpty ? '暂无内容' : body,
                    origin,
                  ),
                )
              else
                KeyedSubtree(
                  key: ValueKey('$draftKey-${widget.input.revision}'),
                  child: TextFormField(
                    initialValue: body,
                    key: const Key('review-body'),
                    inputFormatters: [
                      TextInputFormatter.withFunction(detectPaste),
                    ],
                    minLines: 3,
                    maxLines: 6,
                    maxLength: widget.input.reply == null ? 1500 : 1200,
                    onChanged: (v) =>
                        setState(() => widget.input.messages[draftKey] = v),
                    decoration: const InputDecoration(
                      hintText: '可粘贴 GitHub 附件链接或图片代码，请勿包含敏感信息。',
                    ),
                  ),
                ),
              if (files.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final file in files)
                      Stack(
                        children: [
                          if (file.attachment != null)
                            SizedBox(
                              width: 104,
                              child: MarketImage(
                                file.attachment!,
                                thumbnail: true,
                              ),
                            )
                          else
                            Image.memory(
                              file.bytes!,
                              width: 76,
                              height: 76,
                              fit: preview ? BoxFit.contain : BoxFit.cover,
                              cacheWidth: 228,
                              errorBuilder: (_, _, _) => const SizedBox.square(
                                dimension: 76,
                                child: Icon(Icons.broken_image),
                              ),
                            ),
                          if (!preview)
                            Positioned(
                              right: 0,
                              top: 0,
                              child: Material(
                                color: Colors.black54,
                                child: Tooltip(
                                  message: '移除图片',
                                  child: InkWell(
                                    onTap: busy
                                        ? null
                                        : () => setState(
                                            () => files.remove(file),
                                          ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(
                                        Icons.close,
                                        size: 17,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
                Text(
                  hasUploads
                      ? '确认后设备图片将上传到个人 GitHub 公开仓库。'
                      : '已添加 GitHub 附件，无需再次上传。',
                  style: caption,
                ),
                _gap,
              ],
              if (topic > 0) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: busy ? null : () => publish(settings: true),
                    icon: const Icon(Icons.key, size: 17),
                    label: Text(
                      account.isEmpty
                          ? '设置 GitHub 令牌'
                          : 'GitHub · $account · 管理令牌',
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: ready ? () => publish() : null,
                  child: Text(
                    widget.input.reply != null
                        ? '发布回复'
                        : rating
                        ? '发布或修改评分'
                        : '发表评论',
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'App 内发布需要个人 GitHub 讨论读写权限。也可在浏览器打开原帖，直接使用 GitHub 登录。',
                  style: caption,
                ),
              ],
              OutlinedButton.icon(
                onPressed: ready && !hasUploads ? () => open(copy: true) : null,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('复制并前往 GitHub'),
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => open(),
                    child: const Text('登录 GitHub'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => open(loginFirst: false),
                    child: Text(topic > 0 ? '在 GitHub 直接评论' : '查看总讨论区'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
