import 'package:app_updater/app_updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'home_screen.dart';
import 'login_approvals.dart';
import 'orders_screen.dart';
import 'root_tab_switch_notification.dart';
import 'servers_screen.dart';
import 'settings_screen.dart';
import 'tickets_screen.dart';
import 'users_screen.dart';

class RootScaffold extends StatefulWidget {
  const RootScaffold({super.key});
  @override
  State<RootScaffold> createState() => _RootScaffoldState();
}

class _RootScaffoldState extends State<RootScaffold> {
  int index = 0;
  final visited = {0};
  String? orderStatus;
  String serverStatus = '';
  int serverRevision = 0;
  int filterRevision = 0;
  static const tabs = [
    ('工作台', 'Dashboard'),
    ('订单', 'Wallet'),
    ('用户', 'User'),
    ('云服务器', 'Server'),
    ('工单', 'Ticket'),
  ];

  void select(int next, {String? status}) {
    if (next < 0 || next >= tabs.length) return;
    setState(() {
      if (next == 1 && status != null) {
        orderStatus = status;
        filterRevision++;
      }
      if (next == 3 && status != null) {
        serverStatus = status;
        serverRevision++;
      }
      visited.add(next);
      index = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const HomeScreen(),
      OrdersScreen(
        key: ValueKey(filterRevision),
        initialStatus: orderStatus ?? '',
      ),
      const UsersScreen(),
      ServersScreen(
        key: ValueKey("server-$serverRevision"),
        initialStatus: serverStatus,
      ),
      const TicketsScreen(),
    ];
    return LoginApprovals(
      child: NotificationListener<RootTabSwitchNotification>(
        onNotification: (event) {
          select(event.tabIndex, status: event.status);
          return true;
        },
        child: PopScope(
          canPop: index == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && index != 0) select(0);
          },
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: false,
              title: Row(
                children: [
                  SvgPicture.asset('assets/app.svg', width: 29),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('管理控制台', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
              actions: [
                Builder(
                  builder: (context) => IconButton(
                    tooltip: '扫一扫',
                    onPressed: () =>
                        const ApprovalAction(scan: true).dispatch(context),
                    icon: const Icon(Icons.qr_code_scanner),
                  ),
                ),
                Builder(
                  builder: (context) => IconButton(
                    tooltip: '登录与维护确认',
                    onPressed: () =>
                        const ApprovalAction(scan: false).dispatch(context),
                    icon: const Icon(Icons.verified_user_outlined),
                  ),
                ),
                IconButton(
                  tooltip: '管理设置',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                  icon: const UpdateIcon(Icons.settings_outlined),
                ),
                const SizedBox(width: 4),
              ],
            ),
            body: IndexedStack(
              index: index,
              children: [
                for (int i = 0; i < tabs.length; i++)
                  visited.contains(i)
                      ? TickerMode(enabled: index == i, child: pages[i])
                      : const SizedBox.shrink(),
              ],
            ),
            bottomNavigationBar: DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xffdfe5ef))),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    for (final (i, t) in tabs.indexed)
                      Expanded(
                        child: Semantics(
                          selected: index == i,
                          button: true,
                          child: InkWell(
                            onTap: () => select(i),
                            child: Builder(
                              builder: (ctx) {
                                final color = index == i
                                    ? Theme.of(ctx).colorScheme.primary
                                    : Theme.of(
                                        ctx,
                                      ).colorScheme.onSurfaceVariant;
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SvgPicture.asset(
                                        'assets/console/${t.$2}.svg',
                                        width: 23,
                                        height: 23,
                                        colorFilter: ColorFilter.mode(
                                          color,
                                          BlendMode.srcIn,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        t.$1,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: color,
                                          fontSize: 12,
                                          fontWeight: index == i
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
