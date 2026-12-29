part of 'market.dart';

Future<bool> _preview(
  BuildContext context,
  MarketController market,
  Data p,
  String version, {
  String mode = '',
  String source = '',
  String backup = '',
}) async {
  final block = market.blocked(p, version);
  if (block != '') {
    _message(context, block);
    return false;
  }
  return _confirm(
    context,
    market,
    'install',
    backup.isEmpty ? '核对安装计划' : '核对回滚计划',
    {
      'id': p['ID'],
      'version': version,
      'mode': backup == '' ? mode : '',
      'source': backup == '' ? source : '',
      'backup': backup,
    },
    str(p['Title']),
  );
}

Future<bool> _confirm(
  BuildContext context,
  MarketController market,
  String action,
  String title,
  Data values,
  String description,
) async {
  final result = await showDialog<Data>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Approval(market, action, title, values, description),
  );
  if (result == null) return false;
  market.cache.invalidate();
  if (action == 'install') {
    market.accepted(object(result['job']));
  } else {
    if (context.mounted) _message(context, '操作已受理');
    await market.load();
  }
  return true;
}

class _Approval extends StatefulWidget {
  const _Approval(
    this.market,
    this.action,
    this.title,
    this.values,
    this.description, {
    this.systemApi,
  });
  final ApiClient? systemApi;
  final MarketController? market;
  final String action, title, description;
  final Data values;
  @override
  State<_Approval> createState() => _ApprovalState();
}

class _ApprovalState extends State<_Approval> {
  static const phrase = '我接受运行此未签名插件的风险';
  final code = TextEditingController();
  String typed = '', error = '';
  bool pending = false, invalid = false;
  Data plan = {};
  bool checking = true, verified = false, native = false;
  ApiClient get api => widget.systemApi ?? widget.market!.api;
  bool get install => widget.market != null && widget.action == 'install';
  bool get trust => widget.action == 'trust';
  bool get enabled =>
      !pending &&
      !invalid &&
      (!install || plan.isNotEmpty) &&
      !checking &&
      (verified || code.text.length == 6) &&
      (!trust || typed == phrase);
  @override
  void initState() {
    super.initState();
    if (install) _plan();
    _verification();
  }

  Future<void> _verification() async {
    // Do not infer the exemption from the device type or keep an App-side grant.
    // Every sensitive dialog checks the exact active server session.
    try {
      final status = await api.getJson('/admin/api/v1/operation-auth/status');
      native = status['native'] == true;
      verified =
          native ||
          (status['verified'] == true && number(status['expires_at']) > now);
    } catch (_) {
      // Older controllers require TOTP on each action.
      verified = false;
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _plan() async {
    try {
      final p = await widget.market!.post('plan', widget.values);
      final item = widget.market!.find(widget.values['id']);
      final asset = assetOf(
        releaseOf(item ?? {}, widget.values['version']),
        widget.market!.platform,
      );
      final digest = str(asset['SHA256']);
      if (item == null ||
          (digest.isNotEmpty && digest != p['Digest']) ||
          p['ID'] != widget.values['id'] ||
          p['Version'] != widget.values['version'] ||
          str(p['Backup']) != widget.values['backup'] ||
          (str(widget.values['backup']).isNotEmpty && p['Action'] != '回滚') ||
          p['Platform'] != widget.market!.platform ||
          !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(str(p['Token'])) ||
          !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(str(p['Digest'])) ||
          number(p['Until']) <= now ||
          str(p['Action']).isEmpty) {
        throw const FormatException('计划信息不匹配或已过期，请返回后重新预览。');
      }
      if (mounted) setState(() => plan = p);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = reason(e);
          invalid = true;
        });
      }
    }
  }

  Future<void> submit() async {
    if (!enabled) return;
    if (install && widget.market!.queued(str(plan['ID']))) {
      setState(() {
        invalid = true;
        error = '该插件正在处理，请查看任务记录';
      });
      return;
    }
    if (install && number(plan['Until']) <= now) {
      setState(() {
        invalid = true;
        error = '计划已过期，请重新预览。';
      });
      return;
    }
    setState(() {
      pending = true;
      error = '';
    });
    try {
      final body = <String, dynamic>{
        'action': widget.action,
        if (!verified) 'code': code.text,
        if (install) 'token': plan['Token'] else ...widget.values,
        if (trust) 'confirmation': typed,
      };
      final response = widget.systemApi != null
          ? await api
                .postJson('/admin/api/v1/system-update/action', body: body)
                .timeout(const Duration(seconds: 30))
          : await widget.market!.post('action', body);
      if (mounted) _completeDialog(context, response);
    } catch (e) {
      if (!mounted) return;
      final ambiguous = e is! ApiException || e.status >= 500;
      setState(() {
        pending = false;
        code.clear();
        if (e is ApiException && e.status == 403) verified = false;
        invalid = ambiguous || (install && e.status == 409);
        error = ambiguous ? '未能确认提交结果，请关闭后刷新核对，避免重复操作。' : reason(e);
      });
      if (ambiguous) unawaited(widget.market?.load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final order = rows(
      p['Sources'],
    ).map((s) => builtin[s['source_id']] ?? str(s['source_id'])).join(' → ');
    return PopScope(
      canPop: !pending,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(12),
        titlePadding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        title: Text(widget.title, style: titleStyle),
        content: SizedBox(
          width: 430,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.description),
              if (install && p.isEmpty && !invalid) ...[
                _gap,
                const LinearProgressIndicator(),
              ],
              if (p.isNotEmpty) ...[
                InfoLine('插件 ID', p['ID']),
                InfoLine(
                  str(p['Action']),
                  '${str(p['Current']) == '' ? '未安装' : p['Current']} → ${p['Version']}',
                ),
                InfoLine('运行平台', '${p['Platform']} · ${_size(p['Size'])}'),
                InfoLine('下载顺序', order == '' ? '本地备份' : order),
                InfoLine('签名密钥', str(p['Signature'])),
                InfoLine('SHA-256', str(p['Digest']), copy: true),
                InfoLine('有效期至', _date(p['Until'])),
                Notice(
                  '涉及 ${number(p['Instances'])} 个实例，其中 ${number(p['Active'])} 个已启用。升级或回滚将保留原有启用状态，切换期间可能短暂中断。新安装默认停用。',
                  warning: true,
                ),
              ],
              if (trust) ...[
                InfoLine('文件摘要', widget.values['hash'], copy: true),
                const Notice('该插件将以主控权限运行。请核对文件摘要，完整输入下方文字。', warning: true),
                const Text(phrase),
                _gap,
                TextField(
                  key: const Key('risk'),
                  onChanged: (s) => setState(() => typed = s),
                  decoration: const InputDecoration(labelText: '风险确认文字'),
                ),
              ],
              if (!invalid && (!install || p.isNotEmpty)) ...[
                _gap,
                if (checking)
                  const LinearProgressIndicator()
                else if (verified)
                  Notice(
                    native
                        ? '本机管理员身份已验证，请核对操作内容。'
                        : '当前会话已验证，本次操作成功后有效期延长至 30 分钟。',
                  )
                else
                  TextField(
                    controller: code,
                    key: const Key('market-code'),
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '身份验证器 6 位动态验证码',
                    ),
                  ),
              ],
              if (error != '') ...[
                _gap,
                Text(error, style: const TextStyle(color: danger)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: pending ? null : () => Navigator.pop(context),
            child: Text(invalid ? '关闭' : '取消'),
          ),
          if (!invalid)
            FilledButton(
              onPressed: enabled ? submit : null,
              child: Text(
                pending
                    ? '提交中…'
                    : install
                    ? '确认${p['Action'] ?? ''}'
                    : '确认提交',
              ),
            ),
        ],
      ),
    );
  }
}

class _Job extends StatelessWidget {
  const _Job(this.market, this.job, this.open);
  final MarketController market;
  final Data job;
  final void Function(Data, {String? version}) open;
  @override
  Widget build(BuildContext context) {
    final j = job;
    final active = number(j['Ended']) == 0,
        error = str(j['Error']),
        size = number(j['Size']);
    final item = market.find(str(j['Plugin']));
    final progress = size == 0 || j['Phase'] != '下载'
        ? null
        : (number(j['Bytes']) / size).clamp(0.0, 1.0);
    return Panel(
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${item?['Title'] ?? j['Plugin']} · v${j['Version']}',
                  style: titleStyle,
                ),
              ),
              Tag(
                str(j['Phase']),
                color: active
                    ? blue
                    : error != ''
                    ? danger
                    : success,
              ),
            ],
          ),
          _gap,
          Text(
            '${str(j['Source']) == '' ? '本机' : j['Source']} · ${_date(j['Started'])}',
            style: secondary,
          ),
          if (active) ...[
            _gap,
            LinearProgressIndicator(value: progress),
            Row(
              children: [
                Expanded(
                  child: Text(
                    progress == null
                        ? switch (j['Phase']) {
                            '排队' => '等待其他任务完成',
                            '预热' => '验证新版本，原服务继续运行',
                            '切换' => '正在切换，暂不可取消',
                            _ => '处理中',
                          }
                        : '${(progress * 100).toStringAsFixed(0)}% · ${_size(size)}',
                    style: caption,
                  ),
                ),
                TextButton(
                  onPressed: j['Phase'] == '切换'
                      ? null
                      : () => _confirm(
                          context,
                          market,
                          'cancel',
                          '取消任务',
                          {'token': j['ID']},
                          '停止 ${j['Plugin']} v${j['Version']} 的安装任务？',
                        ),
                  child: const Text('取消任务'),
                ),
              ],
            ),
          ] else
            Text('结束于 ${_date(j['Ended'])}', style: caption),
          if (j['Failures'] is List)
            for (final msg in j['Failures'])
              Text(str(msg), style: const TextStyle(color: amber)),
          if (error != '') ...[
            _gap,
            Notice(error, warning: true),
            if (item != null && !market.queued(str(j['Plugin'])))
              TextButton(
                onPressed: () => open(item, version: str(j['Version'])),
                child: const Text('重新预览'),
              ),
          ] else if (!active && j['Phase'] != '已取消')
            const Text('已完成。新插件请前往「已安装」配置并启用。', style: secondary),
        ],
      ),
    );
  }
}
