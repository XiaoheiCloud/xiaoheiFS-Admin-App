part of 'market.dart';

class _Versions extends StatelessWidget {
  const _Versions({
    required this.market,
    required this.item,
    required this.target,
    required this.options,
    required this.choose,
    required this.rollback,
  });
  final MarketController market;
  final Data item;
  final String target;
  final Map<String, String> options;
  final ValueChanged<String> choose;
  final ValueChanged<Data> rollback;

  @override
  Widget build(BuildContext context) {
    final releases = rows(item['Versions']).reversed;
    final backups = rows(item['Backups']);
    final pref = market.pref(item);
    final policy = str(pref['Mode']);
    final skipped = str(pref['Skip']);
    final prefs = [
      if (pref['Locked'] == true) '已锁定',
      if (skipped != '') '跳过 v$skipped',
      modes[policy] ?? '沿用全局策略',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: '版本记录',
          action: Text('共 ${releases.length} 个版本', style: caption),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, release) in releases.indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                _entry(release),
              ],
              if (releases.isEmpty) const Text('暂无版本记录', style: secondary),
            ],
          ),
        ),
        _gap,
        Panel(
          padding: EdgeInsets.zero,
          child: ExpansionTile(
            title: const Text('更新偏好', style: titleStyle),
            subtitle: Text(prefs.join(' · '), style: caption),
            leading: const Icon(Icons.tune, color: blue, size: 21),
            shape: const Border(),
            collapsedShape: const Border(),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              _Preferences(
                market,
                item,
                target,
                options,
                key: ObjectKey(market.config),
              ),
            ],
          ),
        ),
        _gap,
        if (backups.isEmpty)
          const Panel(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.restore, color: blue, size: 21),
              title: Text('本地备份', style: titleStyle),
              subtitle: Text('暂无可回滚的备份', style: caption),
            ),
          )
        else
          Panel(
            title: '本地备份',
            action: Text('共 ${backups.length} 份', style: caption),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                for (final (i, b) in backups.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'v${b['Version']}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(_date(b['Date']), style: caption),
                              if (market.blocked(item, str(b['Version'])) != '')
                                Text(
                                  market.blocked(item, str(b['Version'])),
                                  style: const TextStyle(
                                    color: amber,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          onPressed:
                              market.loading ||
                                  market.blocked(item, str(b['Version'])) !=
                                      '' ||
                                  str(b['ID']) == ''
                              ? null
                              : () => rollback(b),
                          child: const Text('回滚'),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _entry(Data release) {
    final version = str(release['Version']);
    final selected = version == target;
    final date = str(release['Published']).split('T').first;
    final notes = str(release['Notes']).trim();
    final revoked = object(item['Revoked']).containsKey(version);
    final skipped = market.pref(item)['Skip'] == version;
    return Semantics(
      selected: selected,
      button: true,
      label: '选择版本 $version',
      child: Material(
        color: selected ? tint : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: BorderSide(color: selected ? blue : rule),
        ),
        child: InkWell(
          onTap: () => choose(version),
          child: Padding(
            padding: _pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: selected ? blue : muted,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'v$version',
                        style: titleStyle.copyWith(
                          color: selected ? blue : ink,
                        ),
                      ),
                    ),
                    if (date != '') Text(date, style: caption),
                  ],
                ),
                if (item['Current'] == version ||
                    item['Latest'] == version ||
                    skipped ||
                    revoked)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (item['Current'] == version)
                          const Tag('已安装', color: success),
                        if (item['Latest'] == version && !revoked)
                          const Tag('最新兼容'),
                        if (skipped) const Tag('已跳过', color: amber),
                        if (revoked) const Tag('已撤销', color: danger),
                      ],
                    ),
                  ),
                if (notes != '')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(notes, style: secondary),
                  ),
                if (revoked)
                  Text(
                    str(item['Revoked'][version]),
                    style: const TextStyle(color: danger),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
