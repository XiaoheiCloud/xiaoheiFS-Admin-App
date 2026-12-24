import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:opensource_adminapp/screens/cms/editor.dart';
import 'package:opensource_adminapp/screens/cms/content.dart';
import 'package:opensource_adminapp/screens/payment_providers_screen.dart';
import 'package:opensource_adminapp/screens/audit_logs_screen.dart';
import 'package:opensource_adminapp/services/avatar.dart';
import 'widget_test.dart' as mock;

Future<void> open(WidgetTester t, Widget page) async {
  t
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute(builder: (_) => page));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'image picker returns to an editable paragraph and accepts typing',
    (t) async {
      await mock.boot(t, width: 375);
      await open(t, const ArticleEditor(initial: '<p>前文后文</p>'));
      final editor = t.widget<q.QuillEditor>(find.byType(q.QuillEditor));
      final controller = editor.controller;
      editor.focusNode.requestFocus();
      controller.updateSelection(
        const TextSelection.collapsed(offset: 2),
        q.ChangeSource.local,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('插入图片'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      await t.tap(find.text('从媒体库选择'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      await t.pump(const Duration(milliseconds: 450));
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .pop('/uploads/example.jpg');
      await t.pumpAndSettle();
      expect(
        t.widget<q.QuillEditor>(find.byType(q.QuillEditor)).focusNode.hasFocus,
        isTrue,
      );
      expect(controller.document.toPlainText(), '前文\n\uFFFC\n后文\n');
      final pos = controller.selection.extentOffset;
      expect(pos, 5);
      expect(t.testTextInput.isVisible, isTrue);
      final value = controller.plainTextEditingValue;
      t.testTextInput.updateEditingValue(
        value.copyWith(
          text: value.text.replaceRange(pos, pos, '接着写'),
          selection: TextSelection.collapsed(offset: pos + 3),
        ),
      );
      await t.pumpAndSettle();
      expect(controller.document.toPlainText(), contains('接着写后文'));
      expect(
        encodeArticle(controller.document),
        contains('/uploads/example.jpg'),
      );
      await mock.finish(t);
    },
  );
  test('adjacent article paragraphs remain separate', () {
    final doc = decodeArticle('<h2>标题</h2><p>第一段</p><p>第二段</p>');
    expect(doc.toPlainText().trim(), '标题\n第一段\n第二段');
  });

  test('HTML round trip keeps uploaded images and mail variables', () {
    final doc = decodeArticle(
      '<h2>公告</h2><p>{{username}}</p><img src="/uploads/a.png">',
    );
    final result = cleanArticle(encodeArticle(doc));
    expect(result, contains('/uploads/a.png'));
    expect(result, contains('{{username}}'));
    expect(
      cleanArticle(
        '<script>bad</script><p onclick="bad">ok</p><img src="javascript:bad">',
      ),
      '<p>ok</p>',
    );
  });
  test('QQ and uploaded portraits; second and millisecond audit times', () {
    const base = 'https://example.com';
    expect(userPhoto(base, {'email': '123456@qq.com'}), contains('nk=123456'));
    expect(
      userPhoto(base, {'qq': '123456', 'avatar_url': '/uploads/photo.jpg'}),
      '$base/uploads/photo.jpg',
    );
    expect(localTime(1797632100), localTime('1797632100000'));
  });
  testWidgets('native form saves the edited payment parameters', (t) async {
    final state = await mock.boot(t);
    await open(t, const ParameterScreen(provider: mock.bank));
    await t.enterText(find.byType(TextFormField).first, '20042');
    await mock.tap(t, '保存配置');
    await mock.tap(t, '保存');
    final submitted = state.client.paymentPatch as Map;
    expect(jsonDecode(submitted['config_json'])['merchant'], '20042');
    await mock.finish(t);
  });
  testWidgets('editing draft preserves body, category and state', (t) async {
    await mock.boot(t);
    Item? submitted;
    await open(
      t,
      ContentForm(
        kind: ContentKind.posts,
        categories: const [
          {'id': 3, 'name': '公告', 'lang': 'zh-CN'},
        ],
        initial: const {
          'id': 11,
          'category_id': 3,
          'title': '旧标题',
          'slug': 'news',
          'content_html': '<p>内容</p>',
        },
        submit: (row) async {
          submitted = row;
        },
      ),
    );
    await t.enterText(find.byKey(const ValueKey('title')), '新标题');
    await mock.tap(t, '保存草稿');
    expect(submitted?['title'], '新标题');
    expect(submitted?['content_html'], '<p>内容</p>');
    expect(submitted?['category_id'], 3);
    expect(submitted?['status'], 'draft');
    await mock.finish(t);
  });
}
