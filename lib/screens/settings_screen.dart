import 'package:app_updater/app_updater.dart';
import 'market/market.dart';
import 'cms/content.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/avatar.dart';
import 'api_keys_screen.dart';
import 'audit_logs_screen.dart';
import 'catalog/catalog_hub_screen.dart';

import 'settings_kv_screen.dart';
import 'settings_extra_screens.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final groups = _buildGroups();
    final showProfile = '个人资料设置 密码 安全'.contains(query);
    final showUpdates =
        UpdateTile.isSupported && '关于与更新 检查更新 版本'.contains(query);
    final state = context.watch<AppState>();
    final matches = [
      for (final g in groups)
        for (final i in g.items)
          if (('${g.title} ${i.title} ${i.subtitle}').toLowerCase().contains(
            query,
          ))
            i,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('管理设置')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(12),
        children: [
          _ProfileCard(username: state.session?.username ?? '管理员'),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              hintText: '搜索设置项',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.white,
            child: Column(
              children: [
                if (showProfile)
                  ListTile(
                    leading: const Icon(Icons.person_outline, color: blue),
                    title: const Text('个人资料设置'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AdminProfileSettingsScreen(),
                      ),
                    ),
                  ),
                if (query.isEmpty)
                  for (final g in groups) ...[
                    const Divider(height: 1, indent: 16),
                    ListTile(
                      leading: Icon(g.icon, color: blue),
                      title: Text(g.title),
                      subtitle: Text(
                        g.items.map((item) => item.title).join('、'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: caption,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _SettingsGroupScreen(group: g),
                        ),
                      ),
                    ),
                  ]
                else if (matches.isEmpty && !showProfile && !showUpdates)
                  const Padding(
                    padding: EdgeInsets.all(28),
                    child: Text('未找到设置项', style: secondary),
                  )
                else
                  for (final item in matches) _SettingTile(item),
                if (showUpdates) ...[
                  if (query.isEmpty) const Divider(height: 1, indent: 16),
                  const UpdateTile(),
                ],
              ],
            ),
          ),
          if (query.isEmpty) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: danger),
              onPressed: () async {
                if (!await confirmAction(
                  context,
                  '退出登录',
                  '确认退出当前账号并返回登录页吗？',
                  destructive: true,
                )) {
                  return;
                }
                await state.logout();
                if (context.mounted) {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                }
              },
              child: const Text('退出登录'),
            ),
          ],
        ],
      ),
    );
  }

  List<_SettingsGroup> _buildGroups() {
    return [
      _SettingsGroup(
        title: '商品与业务',
        icon: Icons.shopping_bag_outlined,
        items: [
          _SettingsItem(
            title: '商品设置同步',
            subtitle: '地区/线路/套餐/计费同步与维护',
            icon: Icons.sync_alt_rounded,
            builder: (_) => const CatalogHubScreen(),
          ),
          _SettingsItem(
            title: '用户等级设置',
            subtitle: '管理用户等级组',
            icon: Icons.workspace_premium_outlined,
            builder: (_) => const UserTierSettingsAdvancedScreen(),
          ),
          _SettingsItem(
            title: '优惠码设置',
            subtitle: '新增/编辑/删除优惠码',
            icon: Icons.discount_outlined,
            builder: (_) => const CouponSettingsAdvancedScreen(),
          ),
        ],
      ),
      _SettingsGroup(
        title: '安全与认证',
        icon: Icons.verified_user_outlined,
        items: [
          _SettingsItem(
            title: '注册设置',
            subtitle: '注册开关、必填项、验证策略',
            icon: Icons.app_registration_rounded,
            builder: (_) => const AuthSettingsScreen(),
          ),
          _SettingsItem(
            title: '验证码设置',
            subtitle: '图形验证码与极验配置',
            icon: Icons.verified_outlined,
            builder: (_) => const CaptchaSettingsScreen(),
          ),
          _SettingsItem(
            title: '实名设置',
            subtitle: '实名开关、服务商、拦截动作',
            icon: Icons.badge_outlined,
            builder: (_) => const RealnameConfigScreen(),
          ),
        ],
      ),
      _SettingsGroup(
        title: '站点与生命周期',
        icon: Icons.public_outlined,
        items: [
          _SettingsItem(
            title: '站点设置',
            subtitle: '站点名称、URL、SEO 信息',
            icon: Icons.language_outlined,
            builder: (_) => const SiteSettingsScreen(),
          ),
          _SettingsItem(
            title: '生命周期设置',
            subtitle: '订单/VPS 生命周期策略',
            icon: Icons.timelapse_outlined,
            builder: (_) => const LifecycleSettingsScreen(),
          ),
        ],
      ),
      _SettingsGroup(
        title: '消息与模板',
        icon: Icons.mark_email_unread_outlined,
        items: [
          _SettingsItem(
            title: '邮箱模板设置',
            subtitle: '邮件模板增删改',
            icon: Icons.email_outlined,
            builder: (_) => const EmailSettingsAdvancedScreen(),
          ),
          _SettingsItem(
            title: '短信设置',
            subtitle: '短信插件配置与模板管理',
            icon: Icons.sms_outlined,
            builder: (_) => const SmsSettingsScreen(),
          ),
        ],
      ),
      _SettingsGroup(
        title: '账号与审计',
        icon: Icons.account_circle_outlined,
        items: [
          _SettingsItem(
            title: '审计日志',
            subtitle: '管理员操作日志查询',
            icon: Icons.history,
            builder: (_) => const AuditLogsScreen(),
          ),
          _SettingsItem(
            title: 'API 密钥管理',
            subtitle: '创建与停用 API Key',
            icon: Icons.vpn_key_outlined,
            builder: (_) => const ApiKeysScreen(),
          ),
        ],
      ),
      _SettingsGroup(
        title: '内容运营',
        icon: Icons.campaign_outlined,
        items: [
          for (final k in ContentKind.values)
            _SettingsItem(
              title: k.title,
              subtitle: const [
                '编辑、预览与发布文章',
                '管理分类与显示顺序',
                '编辑页面模块',
                '导航链接与顺序',
                '上传和预览图片',
              ][k.index],
              icon: k.icon,
              builder: (_) => k.screen(),
            ),
        ],
      ),
      _SettingsGroup(
        title: '管理与权限',
        icon: Icons.admin_panel_settings_outlined,
        items: [
          _SettingsItem(
            title: '管理员列表',
            subtitle: '管理员账号与状态',
            icon: Icons.manage_accounts_outlined,
            builder: (_) => const AdminSettingsAdvancedScreen(),
          ),
          _SettingsItem(
            title: '权限组设置',
            subtitle: '权限组增删改',
            icon: Icons.shield_outlined,
            builder: (_) => const PermissionGroupSettingsAdvancedScreen(),
          ),
          _SettingsItem(
            title: '插件中心',
            subtitle: '插件市场、实例管理与更新',
            icon: Icons.extension_outlined,
            builder: (_) => const PluginCenter(),
          ),
          _SettingsItem(
            title: '系统更新',
            subtitle: '主控版本、更新设置与回滚',
            icon: Icons.system_update_alt,
            builder: (_) => const SystemUpdateScreen(),
          ),
          _SettingsItem(
            title: '调试中心',
            subtitle: '调试开关与日志概览',
            icon: Icons.bug_report_outlined,
            builder: (_) => const DebugCenterScreen(),
          ),
        ],
      ),
    ];
  }
}

class _SettingsGroupScreen extends StatelessWidget {
  final _SettingsGroup group;
  const _SettingsGroupScreen({required this.group});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(group.title)),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [for (final item in group.items) _SettingTile(item)],
    ),
  );
}

class _SettingTile extends StatelessWidget {
  final _SettingsItem item;
  const _SettingTile(this.item);
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    child: Column(
      children: [
        ListTile(
          leading: Icon(item.icon, color: blue),
          title: Text(item.title),
          subtitle: Text(item.subtitle, style: caption),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              Navigator.push(context, MaterialPageRoute(builder: item.builder)),
        ),
        const Divider(height: 1, indent: 16),
      ],
    ),
  );
}

class _ProfileCard extends StatefulWidget {
  final String username;
  const _ProfileCard({required this.username});

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  Future<Map<String, dynamic>>? _future;
  String _baseUrl = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.read<AppState>();
    final client = app.apiClient;
    if (client != null) {
      _baseUrl = client.baseUrl;
      _future ??= client.getJson('/admin/api/v1/profile');
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data ?? {};
        final username = (data['username'] ?? widget.username).toString();
        final email = (data['email'] ?? '').toString();
        final avatarUrl = userPhoto(_baseUrl, data);
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0052D9), Color(0xFF1677FF)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Row(
            children: [
              AccountPhoto(radius: 24, url: avatarUrl, name: username),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      username,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      email.isEmpty ? '管理员设置中心' : email,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SettingsGroup {
  final String title;
  final IconData icon;
  final List<_SettingsItem> items;
  _SettingsGroup({
    required this.title,
    required this.icon,
    required this.items,
  });
}

class _SettingsItem {
  final String title;
  final String subtitle;
  final IconData icon;
  final WidgetBuilder builder;

  _SettingsItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.builder,
  });
}
