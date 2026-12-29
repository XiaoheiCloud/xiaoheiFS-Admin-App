import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../widgets/console.dart';
import 'controller.dart';

const _labels = {
  'provider_schema': '套餐高级参数',
  'disk_shrink': '允许磁盘缩容',
  'disk_fixed': '固定磁盘容量',
  'catalog_sync': '同步商品目录',
  'lifecycle': '实例生命周期管理',
  'panel_login': '登录管理面板',
  'vnc': 'VNC 远程控制',
  'reinstall': '重装系统',
  'reset_password': '重置密码',
  'resize': '变更配置',
  'refund': '退款',
  'port_mapping': '端口映射',
  'backup': '备份管理',
  'snapshot': '快照管理',
  'firewall': '防火墙',
  'query': '查询订单',
  'close': '关闭订单',
  'send': '发送短信',
  'start': '发起实名认证',
  'query_result': '查询认证结果',
  'alipay': '支付宝',
  'wxpay': '微信支付',
  'qqpay': 'QQ 钱包',
  'alipay_wap': '支付宝手机网站支付',
  'alipay_page': '支付宝电脑网站支付',
  'alipay_precreate': '支付宝当面付',
  'wechat_native': '微信扫码支付',
  'wechat_jsapi': '微信 JSAPI 支付',
  'wechat_h5': '微信 H5 支付',
  'mock': '模拟支付',
  'features': '功能',
  'methods': '支付方式',
};

class PermissionList extends StatelessWidget {
  const PermissionList(this.permissions, {super.key});
  final List permissions;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (permissions.isEmpty) const Text('该插件未声明权限', style: secondary),
      for (final (i, name) in permissions.indexed) ...[
        if (i > 0) const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            children: [
              Icon(
                switch (name) {
                  '网络访问' => Icons.language,
                  '读取本实例配置' => Icons.tune,
                  '本机原生执行' => Icons.terminal,
                  _ => Icons.shield_outlined,
                },
                color: blue,
                size: 19,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(str(name))),
            ],
          ),
        ),
      ],
      const SizedBox(height: 6),
      const Notice('插件以主控系统账号的权限运行，以上声明不提供沙箱隔离。', warning: true),
    ],
  );
}

typedef _Feature = ({String label, bool available, String detail});

// Different plugin types report lists, boolean flags or a reason for a missing feature.
Iterable<_Feature> _features(dynamic data, {String parent = ''}) sync* {
  if (data is Map) {
    final reasons = object(data['not_supported_reasons']);
    for (final entry in data.entries) {
      final key = str(entry.key);
      if (key == 'not_supported_reasons' || reasons.containsKey(key)) continue;
      final value = entry.value;
      if (key == 'port_mapping_protocols' && value is List) {
        final names = ['tcp', 'udp', 'tcp+udp']
            .where(value.contains)
            .map((v) => v.toUpperCase().replaceAll('+', ' + '));
        if (names.isNotEmpty) {
          yield (label: '端口映射协议', available: true, detail: names.join('、'));
        }
        continue;
      }
      final label = _labels[key] ?? key;
      if (value is Map || value is List) {
        yield* _features(value, parent: label);
      } else if (value != null) {
        yield (
          label: label,
          available: value != false,
          detail: value is bool ? '' : str(value),
        );
      }
    }
    for (final e in reasons.entries) {
      yield (
        label: _labels[e.key] ?? e.key,
        available: false,
        detail: str(e.value).startsWith('mofang openapi has no unified')
            ? '魔方财务未提供统一接口'
            : str(e.value),
      );
    }
  } else if (data is List) {
    for (final value in data) {
      if (value is String) {
        yield (
          label: _labels[value] ?? value.replaceAll('_', ' '),
          available: true,
          detail: '',
        );
      } else if (value is Map) {
        yield* _features(value);
      }
    }
  } else if (data != null) {
    yield (
      label: parent,
      available: data != false,
      detail: data is bool ? '' : str(data),
    );
  }
}

class PluginCapabilities extends StatelessWidget {
  const PluginCapabilities(this.capabilities, {super.key});
  final dynamic capabilities;
  @override
  Widget build(BuildContext context) {
    final groups = <String, List<_Feature>>{};
    for (final entry in object(capabilities).entries) {
      final label = categories[entry.key] ?? entry.key;
      final list = _features(entry.value, parent: label).toList();
      if (list.isNotEmpty) groups[label] = list;
    }
    if (groups.isEmpty) return const Text('此版本未提供功能清单', style: secondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups.entries) ...[
          ColoredBox(
            color: tint,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${group.key}功能',
                      style: const TextStyle(
                        color: blue,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    '支持 ${group.value.where((e) => e.available).length} 项',
                    style: caption,
                  ),
                ],
              ),
            ),
          ),
          for (final (index, f) in group.value.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 28),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    f.available
                        ? Icons.check_circle_outline
                        : Icons.remove_circle_outline,
                    size: 18,
                    color: f.available ? success : muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          f.label,
                          style: TextStyle(
                            color: f.available ? ink : muted,
                            fontSize: 14,
                          ),
                        ),
                        if (f.detail != '')
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(f.detail, style: secondary),
                          ),
                      ],
                    ),
                  ),
                  if (!f.available) const Text('不支持', style: caption),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

final _icons = Expando<Uint8List>();
Widget pluginIcon(Data item) {
  const fallback = Icon(Icons.extension_outlined, color: blue, size: 34);
  final raw = str(item['Icon']);
  if (raw.isEmpty || raw.length > 500000) return fallback;
  try {
    return Image.memory(
      _icons[item] ??= base64Decode(raw),
      cacheWidth: 144,
      errorBuilder: (_, _, _) => fallback,
    );
  } on FormatException {
    return fallback;
  }
}
