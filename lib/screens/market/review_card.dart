part of 'market.dart';

class _ReviewAuthor extends StatelessWidget {
  const _ReviewAuthor(this.row, {this.compact = false});
  final Data row;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final user = str(row['user']);
    final stars = displayedStars(row);
    final date = DateTime.tryParse(str(row['time']))?.toLocal();
    final size = compact ? 24.0 : 34.0;
    Widget initials() => ColoredBox(
      color: tint,
      child: Center(
        child: Text(
          user.isEmpty ? '?' : user.characters.first.toUpperCase(),
          style: const TextStyle(color: blue, fontWeight: FontWeight.bold),
        ),
      ),
    );
    return Row(
      children: [
        ClipOval(
          child: SizedBox.square(
            dimension: size,
            child: RegExp(r'^[a-zA-Z0-9][\w-]{0,38}$').hasMatch(user)
                ? Image.network(
                    'https://avatars.githubusercontent.com/$user?s=72',
                    cacheWidth: 72,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => initials(),
                  )
                : initials(),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    user,
                    style: TextStyle(
                      fontSize: compact ? 13 : 15,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  if (number(row['owner_stars']) > 0)
                    const Text(
                      '维护者 · 不计入均分',
                      style: TextStyle(fontSize: 12, color: blue),
                    ),
                ],
              ),
              if (!compact)
                Wrap(
                  spacing: 7,
                  children: [
                    if (stars > 0)
                      Text(
                        '$stars 星',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xffb76200),
                        ),
                      ),
                    if (str(row['version']).isNotEmpty)
                      Text('v${row['version']}', style: caption),
                    if (date != null)
                      Text(date.toString().split('.').first, style: caption),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard(this.row, this.origin, this.topic, this.onReply);
  final Data row;
  final String origin;
  final int topic;
  final VoidCallback onReply;
  @override
  Widget build(BuildContext context) {
    final url = str(row['url']);
    final valid =
        topic > 0 &&
        url.startsWith(
          'https://github.com/XiaoheiCloud/xiaoheiFS-Registry/discussions/$topic#discussioncomment-',
        );
    return Panel(
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReviewAuthor(row),
          _gap,
          ReviewBody(str(row['body']), origin),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (number(row['upvotes']) > 0)
                Text('赞同 ${row['upvotes']}', style: secondary),
              if (valid)
                TextButton(onPressed: onReply, child: const Text('回复')),
              if (valid) _link('GitHub 原帖', url),
            ],
          ),
          for (final reply in rows(row['replies']))
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(10),
              color: canvas,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ReviewAuthor(reply, compact: true),
                  const SizedBox(height: 6),
                  ReviewBody(str(reply['body']), origin),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
