import 'dart:convert';
import 'package:http/http.dart' as http;

typedef DiscussionThread = ({
  String id,
  String viewer,
  bool owner,
  String? parent,
});

// Intentionally separate from ApiClient. Never send the site session to GitHub
// or a GitHub credential to the site, follow redirects, or retry mutations.
class GitHubDiscussion {
  GitHubDiscussion(this.client);
  final http.Client client;
  static final _endpoint = Uri.https('api.github.com', '/graphql');
  static const _read = r'''query($number:Int!, $cursor:String){
    viewer{login databaseId}
    repository(owner:"XiaoheiCloud",name:"xiaoheiFS-Registry"){
      discussion(number:$number){id locked comments(first:50,after:$cursor){
        pageInfo{hasNextPage endCursor} nodes{id url author{login} body isMinimized}
      }}
    }
  }''';
  static const _edit = r'''mutation($input:UpdateDiscussionCommentInput!){
    updateDiscussionComment(input:$input){comment{url author{login} updatedAt}}
  }''';
  static const _add = r'''mutation($input:AddDiscussionCommentInput!){
    addDiscussionComment(input:$input){comment{url author{login} updatedAt}}
  }''';

  Future<Map<String, dynamic>> _request(
    String token,
    String query,
    Map<String, dynamic> variables,
  ) async {
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请输入有效的 GitHub 个人令牌。');
    }
    final req = http.Request('POST', _endpoint)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'no-store',
      })
      ..body = jsonEncode({'query': query, 'variables': variables});
    final response = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 18));
    if (response.statusCode != 200) {
      if (response.statusCode >= 500) {
        throw http.ClientException('GitHub unavailable');
      }
      throw const FormatException('请检查 GitHub 令牌和讨论区读写权限。');
    }
    final result = jsonDecode(utf8.decode(response.bodyBytes));
    if (result is! Map ||
        result['errors'] != null ||
        result['data'] is! Map<String, dynamic>) {
      throw const FormatException('GitHub 未接受请求，请检查讨论权限与话题状态。');
    }
    return result['data'];
  }

  Future<DiscussionThread> find(
    String token,
    int topic, {
    bool rating = false,
    String? replyTo,
  }) async {
    if (topic <= 0 || rating && replyTo != null) {
      throw const FormatException('未找到对应话题。');
    }
    String? cursor;
    do {
      final data = await _request(token, _read, {
        'number': topic,
        'cursor': cursor,
      });
      final viewer = data['viewer']?['login'];
      final thread = data['repository']?['discussion'];
      if (viewer is! String ||
          viewer.isEmpty ||
          thread?['id'] is! String ||
          thread['locked'] != false) {
        throw const FormatException('话题不可用或已锁定。');
      }
      final owner = data['viewer']['databaseId'] == 122994609;
      if (!rating && replyTo == null) {
        return (
          id: thread['id'] as String,
          viewer: viewer,
          owner: owner,
          parent: null,
        );
      }
      final comments = thread['comments'];
      for (final row in comments['nodes'] as List) {
        if (row == null || row['isMinimized'] == true || row['id'] is! String) {
          continue;
        }
        if (replyTo != null
            ? row['url'] == replyTo
            : row['author']?['login'] == viewer &&
                  RegExp(
                    r'^/rate [1-5](?:\r?\n|$)',
                  ).hasMatch(row['body'] ?? '')) {
          return (
            id: thread['id'] as String,
            viewer: viewer,
            owner: owner,
            parent: row['id'] as String,
          );
        }
      }
      final page = comments['pageInfo'];
      if (page['hasNextPage'] == false) {
        if (replyTo != null) throw const FormatException('原评论已删除或不可见。');
        return (
          id: thread['id'] as String,
          viewer: viewer,
          owner: owner,
          parent: null,
        );
      }
      final next = page['endCursor'];
      if (next is! String || next.isEmpty || next == cursor) {
        throw const FormatException('无法核对历史评价，请稍后重试。');
      }
      cursor = next;
    } while (true);
  }

  Future<Map<String, dynamic>> publish(
    String token,
    DiscussionThread thread,
    String text, {
    required bool reply,
  }) async {
    if (reply && thread.parent == null) throw const FormatException('原评论不可用。');
    final edit = !reply && thread.parent != null;
    final response = await _request(token, edit ? _edit : _add, {
      'input': {
        if (edit) 'commentId': thread.parent else 'discussionId': thread.id,
        if (reply) 'replyToId': thread.parent,
        'body': text,
      },
    });
    final result =
        response[edit
            ? 'updateDiscussionComment'
            : 'addDiscussionComment']?['comment'];
    if (result is! Map<String, dynamic> ||
        result['author']?['login'] != thread.viewer ||
        result['url'] is! String) {
      throw const FormatException('发布结果未确认，请先核对原帖。');
    }
    return result;
  }
}
