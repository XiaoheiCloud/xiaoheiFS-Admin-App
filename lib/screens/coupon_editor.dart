import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../widgets/console.dart';

/// A fresh editor per operation prevents dates and limits leaking across drafts.
class CouponEditor extends StatefulWidget {
  const CouponEditor({
    super.key,
    required this.client,
    required this.groups,
    this.row,
    this.batch = false,
  });
  final ApiClient client;
  final Map<int, String> groups;
  final Map<String, dynamic>? row;
  final bool batch;
  @override
  State<CouponEditor> createState() => _CouponEditorState();
}

class _CouponEditorState extends State<CouponEditor> {
  late final Map<String, dynamic> draft;
  String error = '';
  bool saving = false;
  @override
  void initState() {
    super.initState();
    final r = widget.row;
    draft = {
      if (widget.batch) ...{
        'prefix': 'CP',
        'count': 20,
        'length': 8,
      } else
        'code': r?['code'] ?? '',
      'product_group_id':
          r?['product_group_id'] ??
          (widget.groups.length == 1 || widget.batch
              ? widget.groups.keys.firstOrNull
              : null),
      'discount_permille': r?['discount_permille'] ?? 100,
      'total_limit': r?['total_limit'] ?? -1,
      'per_user_limit': r?['per_user_limit'] ?? -1,
      'active': r?['active'] ?? true,
      'new_user_only': r?['new_user_only'] ?? false,
      'starts_at': r?['starts_at'],
      'ends_at': r?['ends_at'],
      'note': r?['note'] ?? '',
    };
  }

  DateTime? time(String key) =>
      DateTime.tryParse(draft[key]?.toString() ?? '')?.toLocal();
  Future<void> choose(String key) async {
    final initial = time(key) ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted || date == null) return;
    final clock = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted || clock == null) return;
    setState(
      () => draft[key] = DateTime(
        date.year,
        date.month,
        date.day,
        clock.hour,
        clock.minute,
      ).toUtc().toIso8601String(),
    );
  }

  Widget dateField(String key, String label) {
    final d = time(key);
    return Row(
      children: [
        Expanded(
          child: TextButton(
            onPressed: () => choose(key),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
            child: Text(
              '$label　${d == null ? '不限' : d.toString().substring(0, 16)}',
            ),
          ),
        ),
        if (d != null)
          IconButton(
            tooltip: '清除$label',
            onPressed: () => setState(() => draft[key] = null),
            icon: const Icon(Icons.clear, size: 17),
          ),
      ],
    );
  }

  Widget field(String key, String label, {bool numeric = false}) =>
      TextFormField(
        initialValue: draft[key].toString(),
        decoration: InputDecoration(labelText: label),
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(signed: true)
            : TextInputType.text,
        onChanged: (v) => draft[key] = v.trim(),
      );
  String? validate(Map<String, dynamic> body) {
    int number(String k) => int.tryParse('${draft[k]}') ?? -2;
    if (!widget.groups.containsKey(draft['product_group_id'])) return '请先选择商品组';
    if (widget.batch) {
      body['count'] = number('count');
      body['length'] = number('length');
      if (body['count'] < 1 || body['count'] > 1000) return '生成数量应为 1 到 1000';
      if (body['length'] < 4 || body['length'] > 16) return '随机长度应为 4 到 16';
      if (utf8.encode(body['prefix']).length + number('length') > 128) {
        return '前缀过长';
      }
    } else if (body['code'].isEmpty || utf8.encode(body['code']).length > 128) {
      return '请填写不超过 128 字节的优惠码';
    }
    for (final k in ['discount_permille', 'total_limit', 'per_user_limit']) {
      body[k] = number(k);
    }
    if (body['discount_permille'] < 1 || body['discount_permille'] > 1000) {
      return '减免请填 1 到 1000 的整数';
    }
    if (body['total_limit'] < -1 || body['per_user_limit'] < -1) {
      return '次数请填 -1 或非负整数';
    }
    final start = time('starts_at'), end = time('ends_at');
    if (start != null && end != null && start.isAfter(end)) {
      return '结束时间不能早于开始时间';
    }
    return null;
  }

  Future<void> submit({bool remove = false}) async {
    if (saving) return;
    final id = widget.row?['id'];
    final data = Map<String, dynamic>.of(draft);
    if (remove) {
      if (!await confirmAction(
            context,
            '删除优惠码',
            '确认删除 ${widget.row?['code']}？',
            destructive: true,
          ) ||
          !mounted) {
        return;
      }
    } else {
      final message = validate(data);
      if (message != null) {
        setState(() => error = message);
        return;
      }
    }
    setState(() {
      saving = true;
      error = '';
    });
    const path = '/admin/api/v1/coupons';
    try {
      if (remove) {
        await widget.client.deleteJson('$path/$id');
      } else if (id != null) {
        await widget.client.patchJson('$path/$id', body: data);
      } else {
        await widget.client.postJson(
          widget.batch ? '$path/batch-generate' : path,
          body: data,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '未能确认操作结果，请核对优惠码和网络，刷新后再试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(14),
      title: Text(
        widget.batch
            ? '批量生成优惠码'
            : widget.row == null
            ? '新增优惠码'
            : '编辑优惠码',
      ),
      content: SizedBox(
        width: 430,
        child: AbsorbPointer(
          absorbing: saving,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.batch) ...[
                field('prefix', '前缀'),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: field('count', '数量', numeric: true)),
                    const SizedBox(width: 8),
                    Expanded(child: field('length', '随机长度', numeric: true)),
                  ],
                ),
              ] else
                field('code', '优惠码'),
              const SizedBox(height: 14),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue:
                    widget.groups.containsKey(draft['product_group_id'])
                    ? draft['product_group_id']
                    : null,
                decoration: const InputDecoration(labelText: '商品组'),
                items: [
                  for (final e in widget.groups.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => draft['product_group_id'] = v,
              ),
              const SizedBox(height: 14),
              field('discount_permille', '减免（‰，100 即九折）', numeric: true),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: field('total_limit', '总次数', numeric: true)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: field('per_user_limit', '每人次数', numeric: true),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text('-1 表示不限次数，0 表示不可使用。', style: caption),
              dateField('starts_at', '开始时间'),
              dateField('ends_at', '结束时间'),
              field('note', '备注'),
              for (final pair in [('new_user_only', '仅新用户'), ('active', '启用')])
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(pair.$2),
                  value: draft[pair.$1] == true,
                  onChanged: (v) => setState(() => draft[pair.$1] = v),
                ),
              if (error.isNotEmpty)
                Text(error, style: const TextStyle(color: danger)),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.row != null)
          TextButton(
            onPressed: saving ? null : () => submit(remove: true),
            child: const Text('删除', style: TextStyle(color: danger)),
          ),
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: saving ? null : () => submit(),
          child: Text(
            saving
                ? '提交中…'
                : widget.batch
                ? '生成'
                : '保存',
          ),
        ),
      ],
    ),
  );
}
