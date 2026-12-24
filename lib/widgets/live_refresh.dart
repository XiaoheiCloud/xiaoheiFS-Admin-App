import 'dart:async';
import 'package:flutter/material.dart';

/// Keep the mounted route and scroll position while updating visible data.
class LiveRefresh extends StatefulWidget {
  const LiveRefresh({
    super.key,
    required this.child,
    required this.refresh,
    this.interval = const Duration(seconds: 30),
  });
  final Widget child;
  final Future<void> Function()? refresh;
  final Duration interval;
  @override
  State<LiveRefresh> createState() => _LiveRefreshState();
}

class _LiveRefreshState extends State<LiveRefresh> with WidgetsBindingObserver {
  Timer? timer;
  bool running = false;
  bool visible = false;
  DateTime last = DateTime.now();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(widget.interval, (_) => tick());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active =
        TickerMode.of(context) && (ModalRoute.isCurrentOf(context) ?? true);
    if (active && !visible && DateTime.now().difference(last).inSeconds > 4) {
      WidgetsBinding.instance.addPostFrameCallback((_) => tick());
    }
    visible = active;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) tick();
  }

  Future<void> tick() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        MediaQuery.viewInsetsOf(context).bottom > 0 ||
        running ||
        !visible ||
        widget.refresh == null ||
        state != null && state != AppLifecycleState.resumed) {
      return;
    }
    running = true;
    try {
      await widget.refresh!();
      last = DateTime.now();
    } finally {
      running = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
