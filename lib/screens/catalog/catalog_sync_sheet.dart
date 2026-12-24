import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../services/api_client.dart';
import '../../widgets/console.dart';
import 'catalog_review.dart';

Future<String?> showCatalogSync(
  BuildContext context, {
  required ApiClient client,
  required int id,
  required String name,
  int lineId = 0,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: false,
  enableDrag: false,
  backgroundColor: Colors.white,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
  ),
  constraints: const BoxConstraints(maxWidth: 720),
  builder: (_) => FractionallySizedBox(
    heightFactor: .95,
    child: _SyncSheet(client: client, id: id, name: name, lineId: lineId),
  ),
);

class _SyncSheet extends StatefulWidget {
  const _SyncSheet({
    required this.client,
    required this.id,
    required this.name,
    required this.lineId,
  });
  final ApiClient client;
  final int id, lineId;
  final String name;
  @override
  State<_SyncSheet> createState() => _SyncState();
}

class _SyncState extends State<_SyncSheet> {
  static const labels = {
    'regions': '地区',
    'lines': '线路',
    'images': '系统镜像',
    'products': '套餐',
    'prices': '跟价',
    'stock': '库存',
  };
  static const modes = {'merge': '智能合并', 'new': '只新增', 'force': '优先上游'};
  late final scopes = widget.lineId > 0
      ? {'images'}
      : {'regions', 'lines', 'images'};
  final folded = <CatalogGroup>{};
  final scroll = ScrollController();
  String mode = 'merge';
  CatalogReview? review;
  String? error;
  bool busy = false, writing = false, forceConfirmed = false;
  http.Client? transport;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    transport?.close();
    scroll.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> request(String action) async {
    final snapshot = review;
    final connection = http.Client();
    transport = connection;
    try {
      return await widget.client
          .postJson(
            '/admin/api/v1/goods-types/${widget.id}/sync-automation',
            // Older controllers ignore review=1 but reject this query mode before
            // reaching the legacy sync. The new handler reads mode from JSON.
            query: const {'review': '1', 'mode': 'review'},
            transport: connection,
            body: {
              'action': action,
              'mode': mode,
              'scopes': scopes.toList(),
              'line_id': widget.lineId,
              if (action != 'preview') ...{
                'revision': action == 'undo'
                    ? snapshot!.undo
                    : snapshot!.revision,
                'selected': action == 'undo'
                    ? <String>[]
                    : snapshot!.selected.toList(),
                'confirm': action == 'undo' || forceConfirmed,
              },
            },
          )
          .timeout(const Duration(minutes: 2));
    } finally {
      connection.close();
      if (identical(transport, connection)) transport = null;
    }
  }

  String failureMessage(Object e) {
    if (e is ApiException) {
      if (e.status == 409) return e.message;
      if (e.status == 400 &&
              (e.message == 'invalid input' || e.message == 'invalid_input') ||
          e.status == 404) {
        return '当前主控不支持差异预览，请先更新主控。';
      }
      if (e.status == 400) return e.message;
    }
    if (e is FormatException) return '主控未返回有效差异，请检查版本后重新计算。';
    return readFailure(e, '读取差异失败，请检查自动化插件后重试。');
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      error = null;
      review = null;
      folded.clear();
      forceConfirmed = false;
      busy = scopes.isNotEmpty;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    if (!busy) return;
    try {
      final data = await request('preview');
      if (mounted) review = CatalogReview.fromJson(data);
    } catch (e) {
      if (mounted) error = failureMessage(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit({bool undo = false}) async {
    final current = review;
    if (busy || current == null) return;
    final count = current.selected.length;
    if (undo
        ? current.undo.isEmpty || widget.lineId != 0
        : count == 0 || mode == 'force' && !forceConfirmed) {
      return;
    }
    final manual = current.selected
        .where((key) => !current.rows[key]!.recommended)
        .length;
    final confirmed = await confirmAction(
      context,
      undo ? '撤销上次同步？' : '确认应用 $count 项变更？',
      undo
          ? '将撤销「${widget.name}」整个商品类型最近一次同步。新增条目保留并停用，新增镜像仅解除关联。'
          : '${widget.name} · ${modes[mode]}\n'
                '仅应用已勾选的变更，手动售价保持不变。'
                '${manual == 0 ? '' : '\n含 $manual 项非推荐变更，请确认允许覆盖本地设置。'}',
      confirm: undo ? '确认撤销' : '确认应用',
      destructive: undo || mode == 'force',
    );
    if (!mounted || !confirmed || busy || current != review) return;
    setState(() {
      busy = writing = true;
    });
    try {
      final result = await request(undo ? 'undo' : 'apply');
      if (!mounted) return;
      final applied = result['applied'];
      if (applied is! int) throw const FormatException();
      Navigator.pop(context, '${undo ? '已撤销' : '已同步'} $applied 项变更');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = writing = false;
        review = null;
        forceConfirmed = false;
        error = e is ApiException && e.status == 409
            ? e.message
            : '${failureMessage(e)}\n未确认执行结果，请重新计算后核对。';
      });
      if (scroll.hasClients) scroll.jumpTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = review;
    final count = data?.selected.length ?? 0;
    final available = data?.root.keys.length ?? 0;
    final nodes = data?.root.visible(folded).toList() ?? [];
    final canApply = !busy && count > 0 && (mode != 'force' || forceConfirmed);
    return PopScope(
      canPop: !writing,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '同步差异 · ${widget.name}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                  ),
                  IconButton(
                    tooltip: '重新计算',
                    onPressed: busy || scopes.isEmpty ? null : refresh,
                    icon: const Icon(Icons.refresh, color: blue),
                  ),
                  TextButton(
                    onPressed: writing ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: 1 + nodes.length,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        controls(),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              children: [
                                Text(
                                  error!,
                                  style: const TextStyle(color: danger),
                                ),
                                OutlinedButton(
                                  onPressed: refresh,
                                  child: const Text('重新计算'),
                                ),
                              ],
                            ),
                          )
                        else if (busy && !writing)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Column(
                              children: [
                                LinearProgressIndicator(),
                                SizedBox(height: 12),
                                Text('正在比对本地和上游目录', style: secondary),
                              ],
                            ),
                          )
                        else if (nodes.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(26),
                            child: Text(
                              scopes.isEmpty ? '请至少选择一个同步范围' : '所选范围内没有差异',
                              textAlign: TextAlign.center,
                              style: secondary,
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '已选 $count / $available 项${data!.rows.length > available ? ' · 跳过 ${data.rows.length - available} 项' : ''}',
                                    style: secondary,
                                  ),
                                ),
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                          forceConfirmed = false;
                                          data.reset();
                                        }),
                                  child: const Text('恢复推荐'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  }
                  final node = nodes[index - 1];
                  if (node is CatalogGroup) return group(node, data!);
                  return field(node as CatalogChange, data!);
                },
              ),
            ),
            const Divider(),
            if (mode == 'force' && count > 0)
              CheckboxListTile(
                value: forceConfirmed,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: busy
                    ? null
                    : (v) => setState(() => forceConfirmed = v == true),
                title: const Text(
                  '确认用所选上游值替换本地设置',
                  style: TextStyle(color: amber, fontSize: 13),
                ),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  if (widget.lineId == 0 && data?.undo.length == 64) ...[
                    TextButton(
                      onPressed: busy ? null : () => submit(undo: true),
                      child: const Text(
                        '撤销上次',
                        style: TextStyle(color: danger),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: canApply ? submit : null,
                      child: Text(writing ? '正在提交…' : '应用所选 ($count)'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget controls() => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final entry in modes.entries)
              Expanded(
                child: Material(
                  color: mode == entry.key ? blue : canvas,
                  child: InkWell(
                    onTap: busy || mode == entry.key
                        ? null
                        : () {
                            mode = entry.key;
                            refresh();
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: Text(
                        entry.value,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: mode == entry.key ? Colors.white : ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.lineId == 0)
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 560
                  ? 6
                  : MediaQuery.textScalerOf(context).scale(13) > 15
                  ? 2
                  : 3;
              return Wrap(
                children: [
                  for (final entry in labels.entries)
                    SizedBox(
                      width: box.maxWidth / columns,
                      child: check(
                        scopes.contains(entry.key),
                        busy
                            ? null
                            : () {
                                if (!scopes.remove(entry.key)) {
                                  scopes.add(entry.key);
                                }
                                refresh();
                              },
                        Text(entry.value, style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                ],
              );
            },
          )
        else
          Text('仅比对线路 #${widget.lineId} 的系统镜像', style: secondary),
        const SizedBox(height: 5),
        const Text('手动售价保留，零价套餐跳过。勾选本地修改过的字段将恢复跟随上游。', style: caption),
      ],
    ),
  );

  Widget check(bool? value, VoidCallback? onTap, Widget label) => InkWell(
    onTap: onTap,
    child: Row(
      children: [
        SizedBox(
          width: 34,
          height: 40,
          child: Checkbox(
            tristate: true,
            value: value,
            onChanged: onTap == null ? null : (_) => onTap(),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        Expanded(child: label),
      ],
    ),
  );

  void toggle(Iterable<String> keys, bool checked) => setState(() {
    forceConfirmed = false;
    review!.toggle(keys, checked);
  });

  Widget group(CatalogGroup node, CatalogReview data) {
    final total = node.keys.length;
    final n = node.keys.where(data.selected.contains).length;
    final full = n == total && total > 0;
    final closed = folded.contains(node);
    return Material(
      color: node.depth == 1 ? tint : canvas,
      child: Padding(
        padding: EdgeInsets.only(left: 8.0 * node.depth),
        child: Row(
          children: [
            Expanded(
              child: check(
                n == 0
                    ? false
                    : full
                    ? true
                    : null,
                busy || total == 0 ? null : () => toggle(node.keys, !full),
                Text(
                  node.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: node.depth == 1 ? blue : ink,
                  ),
                ),
              ),
            ),
            Text('$n/$total', style: caption),
            IconButton(
              tooltip: closed ? '展开' : '收起',
              onPressed: () => setState(() {
                if (!folded.remove(node)) folded.add(node);
              }),
              icon: Icon(closed ? Icons.expand_more : Icons.expand_less),
            ),
          ],
        ),
      ),
    );
  }

  Widget field(CatalogChange row, CatalogReview data) {
    final selected = data.selected.contains(row.key);
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: rule)),
      ),
      padding: EdgeInsets.fromLTRB(8.0 + row.labels.length * 8, 8, 14, 8),
      child: check(
        selected,
        busy || row.disabled ? null : () => toggle([row.key], !selected),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              row.field,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: row.disabled ? muted : ink,
              ),
            ),
            if (row.before.isNotEmpty || row.after.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      row.before.isEmpty ? '—' : row.before,
                      style: secondary,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward, size: 16, color: muted),
                  ),
                  Expanded(
                    child: Text(
                      row.after.isEmpty ? '—' : row.after,
                      style: TextStyle(
                        fontSize: 13,
                        color: row.disabled ? muted : blue,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (row.reason.isNotEmpty)
              Text(
                row.reason,
                style: TextStyle(
                  fontSize: 12,
                  color: row.disabled || row.recommended ? muted : amber,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
