part of 'market.dart';

class _PublishReview extends StatefulWidget {
  const _PublishReview({
    required this.api,
    required this.vault,
    required this.account,
    required this.repository,
    required this.topic,
    required this.title,
    this.message = '',
    this.prefix = '',
    this.reply,
    this.files = const [],
    this.settings = false,
  });
  final ApiClient api;
  final ReviewVault? vault;
  final String title, account, message, prefix, repository;
  final int topic;
  final Data? reply;
  final List<ReviewPicture> files;
  final bool settings;
  @override
  State<_PublishReview> createState() => _PublishReviewState();
}

class _PublishReviewState extends State<_PublishReview> {
  final token = TextEditingController();
  final imageToken = TextEditingController();
  bool get hasUploads =>
      !widget.settings && widget.files.any((f) => f.attachment == null);
  Future<void> newRepo() async {
    final name = repository.text.trim();
    try {
      if (await launchUrl(
        Uri.https('github.com', '/new', {
          'name': name.isEmpty ? ReviewImages.defaultName : name,
        }),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => error = '无法打开 GitHub，请在浏览器中创建公开仓库。');
  }

  late final repository = TextEditingController(
    text: widget.repository.isEmpty
        ? ReviewImages.defaultName
        : widget.repository,
  );
  final github = GitHubDiscussion(http.Client());
  String error = '', progress = '';
  bool busy = false, uncertain = false, remember = true;
  bool get active =>
      mounted && identical(context.read<AppState>().apiClient, widget.api);
  @override
  void initState() {
    super.initState();
    remember = widget.vault != null;
    if (widget.account.isNotEmpty && !widget.settings && !hasUploads) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) submit(saved: true);
      });
    }
  }

  @override
  void dispose() {
    imageToken.dispose();
    repository.dispose();
    token.dispose();
    github.client.close();
    super.dispose();
  }

  Future<void> forget() async {
    if (busy || !active) return;
    setState(() => busy = true);
    try {
      await widget.vault!.clear();
      if (mounted) _completeDialog(context, {'notice': '已清除本机保存的 GitHub 令牌。'});
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '清除失败，请稍后重试。';
        });
      }
    }
  }

  Future<void> submit({bool saved = false}) async {
    if (busy || uncertain || !active) return;
    var secret = token.text.trim();
    token.clear();
    setState(() {
      busy = true;
      error = '';
      progress = '正在核对 GitHub 身份…';
    });
    bool sending = false;
    String warning = '';
    try {
      if (saved) {
        final login = await widget.vault?.read();
        if (login == null || login.user != widget.account) {
          throw const FormatException('请重新设置 GitHub 令牌。');
        }
        secret = login.token;
      }
      if (!active) return;
      final thread = await github.find(
        secret,
        widget.topic,
        rating: widget.prefix.isNotEmpty,
        replyTo: widget.reply?['url'],
      );
      if (!active) return;
      if (saved && thread.viewer != widget.account) {
        throw const FormatException('GitHub 账号已变化，请清除后重新验证。');
      }
      final images = widget.files;
      final repo = ReviewImages.repository(thread.viewer, repository.text);
      final name = repo.split('/').last;
      if (widget.settings) {
        await widget.vault!.save(thread.viewer, secret, repository: name);
        if (mounted) {
          _completeDialog(context, {
            'notice': '已保存 ${thread.viewer} 的 GitHub 发布设置。',
          });
        }
        return;
      }
      final action = widget.reply != null
          ? '回复 ${widget.reply!['user']}'
          : thread.parent != null
          ? '更新已有评分'
          : widget.prefix.isNotEmpty
          ? '发布评分'
          : '发表评论';
      final host = ReviewImages(github.client);
      final galleryKey = imageToken.text.trim().isEmpty
          ? secret
          : imageToken.text.trim();
      final length = ([
        widget.message,
        for (final f in images) '![图片](${f.link(repo)})',
      ].join('\n\n').trim()).length;
      if (length > (widget.reply == null ? 3500 : 1200)) {
        throw const FormatException('图片链接和正文过长，请减少图片或缩短正文。');
      }
      final media = hasUploads
          ? '\n\n设备图片将公开保存到 $repo/reviews。删除评论不会删除图片。'
          : '';
      if (!mounted) return;
      final ok = await confirmAction(
        context,
        action,
        '以 GitHub 用户 ${thread.viewer} 的身份公开发布到「${widget.title}」话题 #${widget.topic}。请确认没有敏感信息。$media\n\n${widget.prefix}${widget.message}',
        confirm: '确认公开发布',
      );
      if (!active) return;
      if (!ok) {
        if (saved && mounted) Navigator.pop(context);
        return;
      }
      if (hasUploads) {
        setState(() => progress = '正在检查 GitHub 图库…');
        await host.check(galleryKey, repo);
        if (!active) return;
      }
      if (remember &&
          widget.vault != null &&
          (!saved || hasUploads && name != widget.repository)) {
        try {
          await widget.vault!.save(thread.viewer, secret, repository: name);
        } catch (_) {
          warning = ' 本机未能保存令牌。';
        }
      }
      if (!active) return;
      var text = widget.message;
      for (final (i, file) in images.indexed) {
        if (!active) return;
        if (file.attachment == null) {
          setState(() => progress = '正在上传到 GitHub ${i + 1} / ${images.length}');
        }
        final url = await file.upload(host, galleryKey, repo);
        text += '\n\n![图片]($url)';
      }
      text = text.trim();
      if (text.length > (widget.reply == null ? 3500 : 1200)) {
        throw const FormatException('图片链接和正文过长，请减少图片或缩短正文。');
      }
      if (!active) return;
      sending = true;
      setState(() => progress = '正在发布…');
      final comment = await github.publish(
        secret,
        thread,
        widget.prefix + text,
        reply: widget.reply != null,
      );
      if (mounted && active) {
        _completeDialog(context, {
          ...comment,
          'text': text,
          'owner': thread.owner,
          'warning': warning,
        });
      }
    } catch (e) {
      if (!mounted) return;
      uncertain = sending;
      error = sending
          ? '发布结果未确认，请在 GitHub 原帖核对，避免重复提交。'
          : e is FormatException && e.source == null
          ? e.message
          : widget.settings
          ? '无法验证或保存令牌，请检查 GitHub 权限、网络及本机存储。'
          : progress.startsWith('正在上传')
          ? 'GitHub 上传未完成，请检查网络和仓库写入权限。'
          : '无法连接 GitHub，请检查网络和讨论区权限。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(
        widget.settings ? 'GitHub 令牌设置' : '使用 GitHub 身份发布',
        style: titleStyle,
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (busy) ...[
            Text(progress),
            _gap,
            const LinearProgressIndicator(),
          ] else if (!uncertain) ...[
            if (widget.account.isNotEmpty)
              Text('已保存账号 · ${widget.account}', style: titleStyle),
            const Text(
              '请使用有讨论读写权限的个人令牌。令牌只发送给 GitHub，不会交给主控。',
              style: secondary,
            ),
            _gap,
            TextField(
              key: const Key('github-token'),
              controller: token,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: widget.account.isEmpty
                    ? 'GitHub 个人令牌'
                    : '更换 GitHub 令牌',
              ),
            ),
            if (widget.settings || hasUploads) ...[
              _gap,
              TextField(
                key: const Key('github-review-repository'),
                controller: repository,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'GitHub 图库仓库名',
                  prefixIcon: Icon(Icons.photo_library_outlined, size: 18),
                ),
              ),
              if (hasUploads) ...[
                _gap,
                TextField(
                  key: const Key('github-image-token'),
                  controller: imageToken,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  decoration: const InputDecoration(
                    labelText: '图床专用令牌（可选）',
                    helperText: '仅本次使用，留空使用讨论令牌',
                  ),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: newRepo,
                  child: const Text('在 GitHub 新建仓库 ↗'),
                ),
              ),
              const Text(
                '设备配图需要本人公开仓库的 Contents 读写权限。使用 GitHub 附件无需图床权限。',
                style: caption,
              ),
            ],
            if (widget.vault == null)
              const Text('暂时无法安全保存，仅本次使用。', style: caption)
            else if (!widget.settings)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('在本机自动保存令牌'),
                value: remember,
                onChanged: (v) => setState(() => remember = v == true),
              )
            else ...[
              _gap,
              const Text('加密保存在本机，仅当前站点的此管理员账号可用。', style: caption),
              if (widget.account.isNotEmpty)
                TextButton(
                  onPressed: forget,
                  child: const Text('忘记令牌', style: TextStyle(color: danger)),
                ),
            ],
          ],
          if (error.isNotEmpty) ...[_gap, Notice(error, warning: true)],
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(uncertain ? '关闭' : '取消'),
        ),
        if (!busy && !uncertain)
          FilledButton(
            onPressed: token.text.trim().isEmpty && widget.account.isEmpty
                ? null
                : () => submit(saved: token.text.trim().isEmpty),
            child: Text(widget.settings ? '验证并保存' : '核对身份'),
          ),
      ],
    ),
  );
}
