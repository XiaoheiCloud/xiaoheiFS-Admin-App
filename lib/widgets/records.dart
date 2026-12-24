import 'live_refresh.dart';
import 'package:flutter/material.dart';
import 'console.dart';

class Records extends StatelessWidget {
  const Records({
    super.key,
    required this.title,
    required this.page,
    required this.total,
    required this.pageSize,
    required this.busy,
    required this.refresh,
    required this.onPage,
    required this.children,
    this.filters,
    this.create,
    this.live = false,
    this.error,
    this.empty = '暂无记录',
  });
  final String title, empty;
  final int page, total, pageSize;
  final bool busy, live;
  final Widget? filters, create;
  final String? error;
  final Future<void> Function() refresh;
  final ValueChanged<int> onPage;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    return LiveRefresh(
      refresh: live && !busy ? refresh : null,
      child: RefreshIndicator(
        onRefresh: busy ? () async {} : refresh,
        child: ListView(
          key: PageStorageKey(title),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 20),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '刷新$title',
                  onPressed: busy ? null : refresh,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
                ?create,
              ],
            ),
            if (filters != null) ...[filters!, const SizedBox(height: 10)],
            SizedBox(
              height: 2,
              child: busy ? const LinearProgressIndicator(minHeight: 2) : null,
            ),
            if (error != null)
              Panel(
                child: Column(
                  children: [
                    Notice(error!, warning: true),
                    TextButton(onPressed: refresh, child: const Text('重新加载')),
                  ],
                ),
              ),
            if (children.isEmpty && error == null && !busy)
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 52),
                child: Column(
                  children: [
                    const Icon(
                      Icons.inbox_outlined,
                      color: Color(0xffa9bdd8),
                      size: 42,
                    ),
                    const SizedBox(height: 10),
                    Text(empty, style: secondary),
                    if (page > 1)
                      TextButton(
                        onPressed: () => onPage(1),
                        child: const Text('返回首页'),
                      ),
                  ],
                ),
              ),
            if (children.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 9, left: 2),
                child: Text('共 $total 条记录', style: caption),
              ),
              for (final row in children) ...[row, const SizedBox(height: 10)],
            ],
            if (total > pageSize)
              Pager(
                page: page,
                total: total,
                pageSize: pageSize,
                onPage: onPage,
              ),
          ],
        ),
      ),
    );
  }
}

class Pager extends StatelessWidget {
  const Pager({
    super.key,
    required this.page,
    required this.pageSize,
    required this.total,
    required this.onPage,
  });
  final int page, total, pageSize;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    child: Row(
      children: [
        const SizedBox(width: 14),
        Expanded(child: Text('共 $total 条', style: secondary)),
        IconButton(
          tooltip: '上一页',
          onPressed: page > 1 ? () => onPage(page - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text('$page / ${(total / pageSize).ceil()}', style: secondary),
        IconButton(
          tooltip: '下一页',
          onPressed: page * pageSize < total ? () => onPage(page + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );
}

class Filters extends StatefulWidget {
  const Filters({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSearch,
    required this.status,
    required this.choices,
    required this.onStatus,
    required this.reset,
    this.userId,
  });
  final TextEditingController controller;
  final TextEditingController? userId;
  final String hint, status;
  final Map<String, String> choices;
  final VoidCallback onSearch, reset;
  final ValueChanged<String> onStatus;
  @override
  State<Filters> createState() => _FiltersState();
}

class _FiltersState extends State<Filters> {
  bool expanded = false;
  void submit() {
    FocusScope.of(context).unfocus();
    widget.onSearch();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Panel(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: w.controller,
                  onSubmitted: (_) => submit(),
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: w.hint,
                    prefixIcon: const Icon(Icons.search, size: 18),
                    prefixIconConstraints: const BoxConstraints(minWidth: 34),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      maxHeight: 38,
                    ),
                    suffixIcon: ValueListenableBuilder(
                      valueListenable: w.controller,
                      builder: (_, v, _) => v.text.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              tooltip: '清除搜索',
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () {
                                w.controller.clear();
                                submit();
                              },
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              FilledButton(onPressed: submit, child: const Text('搜索')),
              if (w.userId != null)
                IconButton(
                  tooltip: '筛选用户',
                  onPressed: () => setState(() => expanded = !expanded),
                  icon: Icon(
                    Icons.filter_alt_outlined,
                    color: expanded || w.userId!.text.isNotEmpty ? blue : muted,
                  ),
                ),
            ],
          ),
          if (expanded && w.userId != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: w.userId,
                      keyboardType: TextInputType.number,
                      onSubmitted: (_) => submit(),
                      decoration: const InputDecoration(hintText: '用户 ID'),
                    ),
                  ),
                  TextButton(onPressed: w.reset, child: const Text('重置')),
                ],
              ),
            ),
          StatusTabs(
            choices: w.choices,
            status: w.status,
            onStatus: w.onStatus,
          ),
        ],
      ),
    );
  }
}

class StatusTabs extends StatelessWidget {
  const StatusTabs({
    super.key,
    required this.status,
    required this.choices,
    required this.onStatus,
  });
  final String status;
  final Map<String, String> choices;
  final ValueChanged<String> onStatus;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final e in choices.entries)
          Semantics(
            selected: e.key == status,
            button: true,
            child: InkWell(
              onTap: () {
                if (status != e.key) onStatus(e.key);
              },
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 2,
                      color: status == e.key ? blue : Colors.transparent,
                    ),
                  ),
                ),
                child: Text(
                  e.value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: status == e.key
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: status == e.key ? blue : muted,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class RecordCard extends StatelessWidget {
  const RecordCard({
    super.key,
    required this.title,
    required this.status,
    required this.tap,
    required this.content,
    this.leading,
    this.actions = const [],
  });
  final String title;
  final Widget status, content;
  final Widget? leading;
  final VoidCallback tap;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (leading != null) ...[
                      leading!,
                      const SizedBox(width: 9),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: titleStyle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    status,
                  ],
                ),
                const SizedBox(height: 10),
                content,
              ],
            ),
          ),
        ),
        if (actions.isNotEmpty) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 5,
              children: actions,
            ),
          ),
        ],
      ],
    ),
  );
}
