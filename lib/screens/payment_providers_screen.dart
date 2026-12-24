import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../services/api_client.dart';
import '../widgets/console.dart';

typedef JsonMap = Map<String, dynamic>;
const _base = '/admin/api/v1';
const _providers = '$_base/payments/providers';
String _configPath(JsonMap p) {
  final instance = '${p['instance_id'] ?? ''}'.trim();
  return '$_base/plugins/${Uri.encodeComponent(p['category'])}/${Uri.encodeComponent(p['plugin_id'])}/${Uri.encodeComponent(instance.isEmpty ? 'default' : instance)}/config';
}

JsonMap _object(dynamic raw) {
  if (raw == null || raw == '') return {};
  return Map<String, dynamic>.from(raw is String ? jsonDecode(raw) : raw);
}

class PaymentProvidersScreen extends StatefulWidget {
  const PaymentProvidersScreen({super.key});
  @override
  State<PaymentProvidersScreen> createState() => _Providers();
}

class _Providers extends State<PaymentProvidersScreen> {
  ApiClient get api => context.read<AppState>().apiClient!;
  bool loading = false, partial = false;
  String? error;
  List<String> unavailable = [];
  final pending = <String>{};
  List<JsonMap> rows = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading || pending.isNotEmpty) return;
    setState(() {
      loading = true;
      error = null;
      partial = false;
    });
    final client = api;
    try {
      final result = await client.getJson(
        _providers,
        query: {'include_disabled': 'true', 'include_legacy': 'false'},
      );
      final providers = (result['items'] as List? ?? []).cast<JsonMap>();
      // Only the checkout registry can determine which instances are routable.
      // Installed manifests also contain disabled or unsupported payment instances.
      final plugins = <String, JsonMap>{};
      try {
        final data = await client.getJson('$_base/plugins');
        for (final p in (data['items'] as List? ?? []).cast<JsonMap>()) {
          if (p['category'] != 'payment') continue;
          final instance = '${p['instance_id'] ?? ''}'.trim();
          plugins['${p['plugin_id']}/${instance.isEmpty ? 'default' : instance}'] =
              p;
        }
      } catch (_) {
        partial = true;
      }
      final next = <JsonMap>[];
      for (final original in providers) {
        final key = '${original['key'] ?? ''}'.trim();
        if (key.isEmpty || ['custom', 'yipay'].contains(key)) continue;
        final parts = key.split('.');
        final pluginId = original['plugin_id'] ?? parts.first;
        final instance =
            original['instance_id'] ??
            (parts.length > 2 ? parts[1] : 'default');
        final plugin = parts.length > 1 ? plugins['$pluginId/$instance'] : null;
        final channel = original['channel_enabled'] ?? original['enabled'];
        final label = '${original['name'] ?? ''}'.trim();
        next.add({
          ...original,
          'key': key,
          'name':
              const {
                'balance': '余额支付',
                'approval': '人工审核',
                'ezpay.alipay': '支付宝（易支付）',
                'ezpay.wxpay': '微信支付（易支付）',
                'ezpay.qqpay': 'QQ 钱包（易支付）',
              }[key] ??
              (label.isEmpty ? key : label),
          'channel_enabled': channel == true,
          'order_enabled': original['order_enabled'] == true,
          'wallet_enabled':
              key != 'balance' && original['wallet_enabled'] == true,
          if (parts.length > 1) 'instance': instance,
          if (plugin != null) 'plugin': plugin,
        });
      }
      if (mounted) {
        rows = next;
        unavailable = [
          for (final entry in plugins.entries)
            if (entry.value['enabled'] == true &&
                !entry.key.endsWith('/default') &&
                !next.any((row) => identical(row['plugin'], entry.value)))
              entry.key,
        ];
      }
    } catch (_) {
      error = '支付渠道加载失败，请检查权限后重试。';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> change(JsonMap row, String scene, bool value) async {
    final key = row['key'].toString();
    final channel = scene == 'channel';
    final label = channel
        ? '渠道总开关'
        : scene == 'wallet'
        ? '钱包充值'
        : '订单支付';
    final note = channel
        ? '\n关闭渠道会保留订单支付和钱包充值设置。'
        : row['channel_enabled'] != true
        ? '\n渠道总开关已关闭，开启后此场景才会生效。'
        : '';
    if (!await confirmAction(
          context,
          '变更支付渠道',
          '确认${value ? '启用' : '停用'}「${row['name']}」的$label吗？$note',
          destructive: !value,
        ) ||
        !mounted) {
      return;
    }
    if (loading || pending.isNotEmpty || !rows.contains(row)) return;
    pending.add(key);
    setState(() {});
    try {
      final config = row['config_json'];
      final result = await api.patchJson(
        '$_providers/${Uri.encodeComponent(key)}',
        body: {
          if (!channel) 'scene': scene,
          'enabled': value,
          // Built-in channels replace their config if it is omitted.
          if (channel && !key.contains('.') && config != null && config != '')
            'config_json': config is String ? config : jsonEncode(config),
        },
      );
      if (result['ok'] == false) throw const FormatException();
      row['${scene}_enabled'] = value;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('渠道状态更新失败')));
      }
    } finally {
      if (mounted) setState(() => pending.remove(key));
    }
  }

  String _status(JsonMap row) {
    if (row['channel_enabled'] != true) return '渠道已关闭';
    if (row['order_enabled'] == true && row['wallet_enabled'] == true) {
      return '订单、充值';
    }
    if (row['order_enabled'] == true) return '仅订单';
    if (row['wallet_enabled'] == true) return '仅充值';
    return '未启用场景';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('支付渠道'),
      actions: [
        IconButton(
          tooltip: '刷新',
          icon: const Icon(Icons.refresh),
          onPressed: loading || pending.isNotEmpty ? null : load,
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          if (loading) const LinearProgressIndicator(),
          if (error != null) Notice(error!, warning: true),
          if (unavailable.isNotEmpty)
            Notice(
              '主控未返回以下实例的支付渠道，当前无法用于收款：${unavailable.join('、')}',
              warning: true,
            ),
          if (partial) const Notice('部分插件参数不可用，渠道开关仍可单独管理。', warning: true),
          if (rows.isEmpty && !loading && error == null)
            const Notice('暂无支付渠道，请先启用支付插件。'),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Panel(
                title: r['name'] ?? r['key'],
                action: Tag(
                  _status(r),
                  color: r['channel_enabled'] != true
                      ? muted
                      : r['order_enabled'] == true ||
                            r['wallet_enabled'] == true
                      ? success
                      : amber,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      [
                        r['key'],
                        if (r['instance'] != null) r['instance'],
                      ].join('  ·  '),
                      style: caption,
                    ),
                    for (final scene in [
                      'channel',
                      'order',
                      if (r['key'] != 'balance') 'wallet',
                    ]) ...[
                      SwitchListTile(
                        key: ValueKey('${r['key']}:$scene'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          scene == 'channel'
                              ? '渠道总开关'
                              : scene == 'order'
                              ? '订单支付'
                              : '钱包充值',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: scene == 'channel'
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                        value: r['${scene}_enabled'] == true,
                        onChanged: loading || pending.isNotEmpty
                            ? null
                            : (v) => change(r, scene, v),
                      ),
                      if (scene == 'channel') const Divider(height: 1),
                    ],
                    if (r['channel_enabled'] != true &&
                        (r['order_enabled'] == true ||
                            r['wallet_enabled'] == true))
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('已保留场景设置，打开渠道总开关后生效。', style: caption),
                      ),
                    if (r['plugin'] != null ||
                        !r['key'].toString().contains('.'))
                      OutlinedButton.icon(
                        icon: const Icon(Icons.tune),
                        label: const Text('配置参数'),
                        onPressed: loading || pending.isNotEmpty
                            ? null
                            : () async {
                                final saved = await Navigator.push<bool>(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => ParameterScreen(
                                      provider: r,
                                      plugin: r['plugin'],
                                    ),
                                  ),
                                );
                                if (saved == true && mounted) load();
                              },
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class ParameterScreen extends StatefulWidget {
  const ParameterScreen({super.key, this.provider, this.plugin})
    : assert(provider != null || plugin != null);
  final JsonMap? provider, plugin;
  @override
  State<ParameterScreen> createState() => _Parameters();
}

class _Parameters extends State<ParameterScreen> {
  final key = GlobalKey<FormState>();
  JsonMap schema = {}, model = {}, properties = {};
  bool loading = true, saving = false;
  String? error;
  final reveal = <String>{};
  ApiClient get api => context.read<AppState>().apiClient!;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      error = null;
      loading = true;
    });
    try {
      final plugin = widget.plugin;
      if (plugin != null) {
        final path = _configPath(plugin);
        final (meta, data) = await (
          api.getJson('$path/schema'),
          api.getJson(path),
        ).wait;
        schema = _object(meta['json_schema']);
        model = _object(data['config_json']);
      } else {
        schema = _object(widget.provider!['schema_json']);
        model = _object(widget.provider!['config_json']);
      }
      properties = _object(schema['properties']);
      if (properties.isEmpty) {
        for (final e in model.entries) {
          properties[e.key] = {
            'type': e.value is bool
                ? 'boolean'
                : e.value is int
                ? 'integer'
                : e.value is num
                ? 'number'
                : 'string',
          };
        }
      }
      for (final entry in properties.entries) {
        if (entry.value['x-confirm-for'] != null) model.remove(entry.key);
        if (entry.value['default'] != null) {
          model.putIfAbsent(entry.key, () => entry.value['default']);
        }
      }
    } catch (_) {
      error = '未能读取参数定义或现有配置。请检查插件状态与权限。';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget field(String k, JsonMap f) {
    final type = f['type'];
    final required = (schema['required'] as List? ?? []).contains(k);
    final label = '${f['title'] ?? k}${required ? ' *' : ''}';
    final desc = f['description']?.toString();
    final choices = f['enum'] as List?;
    final secret =
        f['format'] == 'password' ||
        RegExp(
          'secret|private|password|token|api_v3_key|merchant_key',
          caseSensitive: false,
        ).hasMatch(k);
    final confirm = f['x-confirm-for'];
    if (confirm != null && model[confirm] != true) return const SizedBox();
    if (type == 'boolean') {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: desc == null ? null : Text(desc, style: caption),
        value: model[k] == true,
        onChanged: (v) => setState(() => model[k] = v),
      );
    }
    if (model[k] is Map ||
        model[k] is List ||
        type == 'object' ||
        type == 'array') {
      return Notice('$label 为复合参数，保留原配置。');
    }
    final numeric = type == 'integer' || type == 'number';
    final dec = InputDecoration(
      labelText: label,
      helperText: desc,
      helperMaxLines: 6,
      errorMaxLines: 3,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      suffixIcon: secret
          ? IconButton(
              tooltip: '切换可见性',
              icon: Icon(
                reveal.contains(k)
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(() {
                if (!reveal.add(k)) reveal.remove(k);
              }),
            )
          : null,
    );
    if (choices != null) {
      return DropdownButtonFormField<dynamic>(
        decoration: dec,
        isExpanded: true,
        initialValue: choices.contains(model[k]) ? model[k] : null,
        items: [
          for (final v in choices)
            DropdownMenuItem(value: v, child: Text('$v')),
        ],
        onChanged: (v) => model[k] = v,
        validator: (v) => required && v == null ? '请选择参数' : null,
      );
    }
    return TextFormField(
      initialValue: model[k]?.toString(),
      obscureText: secret && !reveal.contains(k),
      autocorrect: false,
      enableSuggestions: !secret,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      decoration: dec,
      validator: (v) {
        final text = v ?? '';
        if (required && text.trim().isEmpty) return '请填写必填参数';
        if (confirm != null && text != f['x-confirm-text']) {
          return '请输入 ${f['x-confirm-text']}';
        }
        if (numeric && text.isNotEmpty) {
          final n = type == 'integer'
              ? int.tryParse(text)
              : double.tryParse(text);
          if (n == null || !n.isFinite) {
            return type == 'integer' ? '请输入整数' : '请输入数字';
          }
          if (f['minimum'] != null && n < f['minimum']) {
            return '最小值为 ${f['minimum']}';
          }
          if (f['maximum'] != null && n > f['maximum']) {
            return '最大值为 ${f['maximum']}';
          }
        }
        return null;
      },
      onChanged: (v) {
        if (numeric && v.isEmpty) {
          model.remove(k);
          return;
        }
        model[k] = type == 'integer'
            ? int.tryParse(v)
            : type == 'number'
            ? double.tryParse(v)
            : v;
      },
    );
  }

  Future<void> save() async {
    if (saving || !key.currentState!.validate()) return;
    if (!await confirmAction(
          context,
          '保存参数',
          '配置变更会影响此实例下的支付方式，确认提交吗？',
          confirm: '保存',
        ) ||
        !mounted) {
      return;
    }
    setState(() => saving = true);
    try {
      final plugin = widget.plugin;
      final payload = jsonEncode(model);
      if (plugin != null) {
        await api.putJson(_configPath(plugin), body: {'config_json': payload});
      } else {
        final p = widget.provider!;
        await api.patchJson(
          '$_providers/${Uri.encodeComponent(p['key'])}',
          body: {
            'config_json': payload,
            'enabled': (p['channel_enabled'] ?? p['enabled']) == true,
          },
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('保存失败，请核对参数或插件权限')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('配置参数')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(
            child: TextButton(onPressed: load, child: Text('$error 点击重试')),
          )
        : SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Panel(
              title:
                  schema['title'] ??
                  widget.plugin?['name'] ??
                  widget.provider?['name'] ??
                  '参数',
              child: Form(
                key: key,
                child: Column(
                  children: [
                    if (properties.isEmpty) const Notice('该渠道没有可编辑的参数。'),
                    for (final e in properties.entries)
                      Padding(
                        key: ValueKey(e.key),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: field(e.key, _object(e.value)),
                      ),
                  ],
                ),
              ),
            ),
          ),
    bottomNavigationBar: properties.isEmpty || error != null
        ? null
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: saving ? null : save,
                child: Text(saving ? '保存中…' : '保存配置'),
              ),
            ),
          ),
  );
}
