import 'package:flutter/material.dart';
import '../../services/api_client.dart';

typedef OptionsMap = Map<String, dynamic>;
OptionsMap optionsMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : {};
List<String> stringsOf(dynamic v) =>
    v is List ? v.whereType<String>().toList() : [];

Future<OptionsMap> readOptions(ApiClient? api, int? id) async {
  if (api != null && id != null && id > 0) {
    try {
      final result = await api.getJson(
        '/admin/api/v1/goods-types/$id/capabilities',
      );
      if (result['goods_type_id'] == null || result['goods_type_id'] == id) {
        return result;
      }
    } catch (_) {
      /* Older controllers may not expose this endpoint. */
    }
  }
  return {'provider_unavailable': true};
}

class PlanOptions {
  PlanOptions(this.caps, dynamic saved, {this.instance = false})
    : original = optionsMap(saved),
      values = optionsMap(saved);
  final OptionsMap caps, original, values;
  final bool instance;
  OptionsMap get schema => optionsMap(caps['provider']);
  bool get available =>
      caps['provider_unavailable'] != true && caps['provider'] is Map;
  List<OptionsMap> get fields => [
    if (schema['fields'] is List)
      for (final f in schema['fields'])
        if (f is Map && f['key'] is String) optionsMap(f),
  ];
  bool get shrink =>
      stringsOf(
        optionsMap(caps['automation'])['features'],
      ).contains('disk_shrink') &&
      !stringsOf(schema['disabled']).contains('disk_shrink');
  bool get fixed => schema['disk_fixed'] == true;
  bool get changed =>
      values.length != original.length ||
      values.keys.any(
        (key) => !original.containsKey(key) || original[key] != values[key],
      );
  OptionsMap get payload =>
      available && changed ? {'provider_values': Map.of(values)} : {};

  bool valid(OptionsMap f, dynamic value) {
    switch (f['type']) {
      case 'select':
        return stringsOf(f['options']).contains(value);
      case 'boolean':
        return value is bool;
      case 'string':
        return value is String && value.length <= 2048;
      case 'number':
      case 'integer':
        return value is num &&
            value.isFinite &&
            value.abs() <= 9007199254740991 &&
            (f['type'] != 'integer' || value == value.truncate()) &&
            (f['min'] == null || value >= f['min']) &&
            (f['max'] == null || value <= f['max']);
      default:
        return false;
    }
  }

  void edit(OptionsMap f, dynamic v) {
    final key = f['key'];
    if (v == null || v == '') {
      values.remove(key);
      return;
    }
    values[key] = switch (f['type']) {
      'integer' => int.tryParse('$v') ?? v,
      'number' => num.tryParse('$v') ?? v,
      _ => v,
    };
  }

  String? problem(int disk, {int? previous}) {
    if (!available) return null;
    if (instance && previous != null) {
      if (fixed && previous != disk) return '磁盘容量固定为 $previous GB';
      if (!shrink && previous > disk) return '该实例不允许缩小磁盘';
    }
    for (final f in fields) {
      final key = f['key'], name = f['name'] ?? key;
      final raw = values[key];
      if (raw != original[key] && raw != null && !valid(f, raw)) {
        return '请检查「$name」的格式与范围';
      }
      final v = valid(f, raw) ? raw : f['default'];
      if (key == 'system_disk_size' && v is num && v > disk) {
        return '系统盘不能大于总容量';
      }
      if (!instance) continue;
      final old = valid(f, original[key]) ? original[key] : f['default'];
      if (old == v) continue;
      if (old is num &&
          v is num &&
          v < old &&
          !shrink &&
          ['system_disk_size', 'data_disk_size'].contains(key)) {
        return '$name 不支持缩小';
      }
      if (f['change'] == 'free') continue;
      if (old is num &&
          v is num &&
          (f['change'] == 'increase_only' && v >= old ||
              f['change'] == 'decrease_only' && v <= old)) {
        continue;
      }
      return '「$name」${changeLabels[f['change']] ?? "不可修改"}';
    }
    return null;
  }
}

const changeLabels = {
  'free': '自由增减',
  'fixed': '固定',
  'increase_only': '只可增加',
  'decrease_only': '只可减少',
};

class ProviderFields extends StatefulWidget {
  const ProviderFields(
    this.plan, {
    super.key,
    required this.disk,
    required this.bandwidth,
    required this.ports,
  });
  final PlanOptions plan;
  final TextEditingController disk, bandwidth, ports;
  @override
  State<ProviderFields> createState() => _ProviderFieldsState();
}

class _ProviderFieldsState extends State<ProviderFields> {
  final revisions = <String, int>{};
  PlanOptions get plan => widget.plan;
  void clear(String key) => setState(() {
    plan.values.remove(key);
    revisions[key] = (revisions[key] ?? 0) + 1;
  });

  Widget field(OptionsMap f) {
    final String key = f['key'];
    final v = plan.values[key];
    final inherited =
        f['default'] ??
        switch (key) {
          'system_disk_size' => widget.disk.text,
          'inbound_mbps' || 'outbound_mbps' => widget.bandwidth.text,
          'port_count' => widget.ports.text,
          _ => null,
        };
    final hint = inherited == null || inherited == ''
        ? '上游默认'
        : '默认 $inherited';
    final locked = plan.instance && f['change'] == 'fixed';
    final type = f['type'];
    final numeric = ['integer', 'number'].contains(type);
    final limit = [
      if (f['min'] != null) "最小 ${f['min']}",
      if (f['max'] != null) "最大 ${f['max']}",
    ].join(' · ');
    void edit(dynamic next) => setState(() => plan.edit(f, next));
    final disk = num.tryParse(widget.disk.text);
    final size = num.tryParse('${v ?? inherited}');
    return Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  f['name'] ?? key,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                changeLabels[f['change']] ?? '',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (locked)
            Text('${v ?? f["default"] ?? "沿用原配置"}')
          else if (type == 'boolean')
            Align(
              alignment: Alignment.centerLeft,
              child: Switch(
                value: (v ?? f['default']) == true,
                onChanged: edit,
              ),
            )
          else if (type == 'select')
            DropdownButtonFormField<String>(
              key: ValueKey(revisions[key]),
              initialValue: plan.valid(f, v) ? v : null,
              isExpanded: true,
              hint: Text(hint),
              items: [
                for (final opt in stringsOf(f['options']).toSet())
                  DropdownMenuItem(
                    value: opt,
                    child: Text(opt, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: edit,
            )
          else
            TextFormField(
              key: ValueKey(revisions[key]),
              initialValue: v?.toString() ?? '',
              keyboardType: numeric
                  ? TextInputType.numberWithOptions(
                      decimal: type == 'number',
                      signed: true,
                    )
                  : null,
              onChanged: edit,
              decoration: InputDecoration(
                hintText: hint,
                helperText: limit.isEmpty ? null : limit,
                errorText:
                    v != null && !plan.valid(f, v) && v != plan.original[key]
                    ? '格式或范围不正确'
                    : null,
              ),
            ),
          if (f['description'] != null)
            Text(
              f['description'],
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (key == 'system_disk_size' && disk != null && size != null)
            Text(
              size > disk ? '系统盘超出总容量' : '数据盘 ${disk - size} GB',
              style: TextStyle(
                color: size > disk
                    ? Colors.red
                    : Theme.of(context).colorScheme.primary,
              ),
            ),
          if (v != null && !locked)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => clear(key),
                child: const Text('恢复默认'),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!plan.available) {
      return plan.caps['provider_unavailable'] == true
          ? const Text('无法读取插件声明，将保留原有高级参数。')
          : const SizedBox.shrink();
    }
    final fields = plan.fields;
    final retired = plan.original.keys.where(
      (k) =>
          plan.values.containsKey(k) &&
          plan.original[k] == plan.values[k] &&
          !fields.any((f) => f['key'] == k && plan.valid(f, plan.values[k])),
    );
    if (fields.isEmpty && retired.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.disk,
        widget.ports,
        widget.bandwidth,
      ]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 28),
          Text('高级设置', style: Theme.of(context).textTheme.titleMedium),
          Text(
            plan.instance ? '同步实例当前参数，固定项只读。' : '留空沿用默认值，已开通实例不受影响。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (final group
              in fields.map((f) => f['group'] ?? '其他').toSet()) ...[
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                group,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final f in fields.where((f) => (f['group'] ?? '其他') == group))
              field(f),
          ],
          if (retired.isNotEmpty) const Text('已失效的参数不会下发'),
          for (final k in retired)
            Row(
              children: [
                Expanded(child: Text('$k · ${plan.values[k]}')),
                TextButton(onPressed: () => clear(k), child: const Text('移除')),
              ],
            ),
        ],
      ),
    );
  }
}

class FeaturePolicy {
  FeaturePolicy(this.caps)
    : disabled = stringsOf(caps['disabled']).toSet(),
      protocols = stringsOf(caps['disabled_protocols']).toSet(),
      resize = caps['goods_type_resize_enabled'],
      refund = caps['goods_type_refund_enabled'];
  final OptionsMap caps;
  final Set<String> disabled, protocols;
  bool? resize, refund;
  bool edited = false;
  OptionsMap get automation => optionsMap(caps['automation']);
  OptionsMap get provider => optionsMap(caps['provider']);
  bool blocked(String key) =>
      disabled.contains(key) || stringsOf(provider['disabled']).contains(key);
  bool locked(String p) {
    final limits = stringsOf(provider['disabled_protocols']);
    return blocked('port_mapping') ||
        limits.contains(p) ||
        p == 'tcp+udp' &&
            [
              'tcp',
              'udp',
            ].any((v) => limits.contains(v) || protocols.contains(v));
  }

  OptionsMap get payload => {
    'resize_enabled': resize,
    'refund_enabled': refund,
    if (caps.containsKey('disabled')) 'disabled': disabled.toList(),
    if (caps.containsKey('disabled_protocols'))
      'disabled_protocols': protocols.toList(),
  };
}

class ProviderGates extends StatefulWidget {
  const ProviderGates(this.policy, {super.key});
  final FeaturePolicy policy;
  @override
  State<ProviderGates> createState() => _ProviderGatesState();
}

class _ProviderGatesState extends State<ProviderGates> {
  static const labels = {
    'port_mapping': '端口映射',
    'firewall': '防火墙',
    'snapshot': '快照',
    'backup': '备份',
    'vnc': 'VNC 控制台',
    'panel_login': '面板登录',
    'reset_password': '重置密码',
    'reinstall': '重装系统',
  };
  FeaturePolicy get policy => widget.policy;
  void toggle(Set<String> list, String key, bool enabled) => setState(() {
    policy.edited = true;
    if (enabled) {
      list.remove(key);
    } else {
      list.add(key);
    }
  });
  Widget choice(
    String title,
    bool? current,
    bool inherited,
    ValueChanged<bool?> save,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: DropdownButtonFormField<int>(
      decoration: InputDecoration(labelText: title),
      initialValue: current == null
          ? 0
          : current
          ? 1
          : 2,
      isExpanded: true,
      items: [
        DropdownMenuItem(
          value: 0,
          child: Text(
            current == null ? '继承（${inherited ? "开启" : "关闭"}）' : '继承',
          ),
        ),
        const DropdownMenuItem(value: 1, child: Text('开启')),
        const DropdownMenuItem(value: 2, child: Text('关闭')),
      ],
      onChanged: (v) {
        policy.edited = true;
        save(v == 0 ? null : v == 1);
      },
    ),
  );
  @override
  Widget build(BuildContext context) {
    final p = policy;
    final caps = p.caps;
    if (!caps.containsKey('resize_enabled') && !caps.containsKey('automation')) {
      return const Text('当前主控未返回功能设置，已有配置将保留。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        Text('用户可用功能', style: Theme.of(context).textTheme.titleMedium),
        const Text('仅作用于这个商品类型，关闭功能会保留已有规则。'),
        choice(
          '资源变更',
          p.resize,
          caps['resize_enabled'] == true,
          (v) => p.resize = v,
        ),
        choice(
          '退款',
          p.refund,
          caps['refund_enabled'] == true,
          (v) => p.refund = v,
        ),
        if (caps['provider_unavailable'] == true)
          const Text('插件声明暂不可用，功能限制保持不变。')
        else if (caps.containsKey('disabled'))
          for (final key in stringsOf(
            p.automation['features'],
          ).where(labels.containsKey)) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(labels[key]!),
              value: !p.blocked(key),
              onChanged: stringsOf(p.provider['disabled']).contains(key)
                  ? null
                  : (v) => toggle(p.disabled, key, v),
            ),
            if (key == 'port_mapping')
              Wrap(
                spacing: 6,
                children: [
                  for (final v in stringsOf(
                    p.automation['port_mapping_protocols'],
                  ))
                    FilterChip(
                      label: Text(v.toUpperCase()),
                      selected: !p.locked(v) && !p.protocols.contains(v),
                      onSelected: p.locked(v)
                          ? null
                          : (b) => toggle(p.protocols, v, b),
                    ),
                ],
              ),
          ],
      ],
    );
  }
}

bool validNodes(String value) {
  if (value.isEmpty) return true;
  final seen = <String>{};
  final pattern = RegExp(r'^[1-9]\d*$');
  for (final row in value.split(';')) {
    final parts = row.split('=');
    if (parts.length != 2 ||
        !pattern.hasMatch(parts.first.trim()) ||
        !seen.add(parts.first.trim())) {
      return false;
    }
    final nodes = parts.last.split(',').map((n) => n.trim()).toList();
    if (nodes.toSet().length != nodes.length || !nodes.every(pattern.hasMatch)) {
      return false;
    }
  }
  return true;
}

class NodeFilter extends StatefulWidget {
  const NodeFilter(this.initial, this.save, {super.key});
  final String initial;
  final ValueChanged<String> save;
  @override
  State<NodeFilter> createState() => _NodeFilterState();
}

class _NodeFilterState extends State<NodeFilter> {
  late final rows = widget.initial.isEmpty
      ? <List<String>>[]
      : widget.initial
            .split(';')
            .map((v) => [v.split('=').first, v.split('=').skip(1).join('=')])
            .toList();
  String get encoded =>
      rows.map((r) => '${r.first.trim()}=${r.last.trim()}').join(';');
  void update(VoidCallback f) {
    setState(f);
    widget.save(encoded);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 14),
      const Text('按节点筛选系统镜像'),
      if (rows.isEmpty) const Text('自动匹配各线路的可用镜像'),
      for (final r in rows)
        Padding(
          key: ObjectKey(r),
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: r.first,
                  decoration: const InputDecoration(labelText: '区域 ID'),
                  onChanged: (v) => update(() => r[0] = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: r.last,
                  decoration: const InputDecoration(labelText: '节点 ID，如 7,9'),
                  onChanged: (v) => update(() => r[1] = v),
                ),
              ),
              IconButton(
                onPressed: () => update(() => rows.remove(r)),
                tooltip: '移除',
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ],
          ),
        ),
      if (!validNodes(encoded))
        const Text(
          '区域和节点须为正整数，区域和组内节点不可重复。',
          style: TextStyle(color: Colors.red),
        ),
      TextButton.icon(
        onPressed: () => update(() => rows.add(['', ''])),
        icon: const Icon(Icons.add),
        label: const Text('添加区域筛选'),
      ),
    ],
  );
}
