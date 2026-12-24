import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_quill/quill_delta.dart' show Delta;
import 'package:flutter_quill_delta_from_html/flutter_quill_delta_from_html.dart';
import 'package:vsc_quill_delta_to_html/vsc_quill_delta_to_html.dart';
import 'package:html/parser.dart' as html;
import '../../widgets/console.dart';
import 'media.dart';

q.DefaultTextBlockStyle _block(double size, {bool heading = false}) =>
    q.DefaultTextBlockStyle(
      TextStyle(
        fontFamily: 'Roboto',
        fontSize: size,
        height: heading ? 1.38 : 1.65,
        fontWeight: heading ? FontWeight.w600 : FontWeight.normal,
        color: const Color(0xff182235),
      ),
      q.HorizontalSpacing.zero,
      q.VerticalSpacing(heading ? 8 : 0, heading ? 10 : 6),
      q.VerticalSpacing.zero,
      null,
    );
String cleanArticle(String input) {
  final doc = html.parseFragment(input);
  const tags =
      'p div br span strong em b u i s del code pre blockquote h1 h2 h3 h4 h5 h6 ul ol li hr a img table thead tbody th tr td sub sup';
  for (final node in doc.querySelectorAll('*').reversed) {
    final tag = node.localName;
    if (!tags.split(' ').contains(tag)) {
      if (!const [
        'script',
        'style',
        'iframe',
        'object',
        'embed',
      ].contains(tag)) {
        for (final child in node.nodes.toList()) {
          node.parentNode?.insertBefore(child, node);
        }
      }
      node.remove();
      continue;
    }
    final align = RegExp(
      r'text-align:\s*(center|left|right|justify)',
    ).firstMatch(node.attributes['style'] ?? '')?.group(1);
    node.attributes.removeWhere(
      (k, v) => !const [
        'src',
        'href',
        'alt',
        'title',
        'start',
        'colspan',
        'rowspan',
      ].contains(k),
    );
    if (align != null) node.attributes['style'] = 'text-align: $align';
    if (tag == 'a' &&
        !validUrl(node.attributes['href'] ?? '') &&
        !(node.attributes['href'] ?? '').startsWith('#/')) {
      node.attributes.remove('href');
    }
    if (tag == 'img' &&
        !validUrl(node.attributes['src'] ?? '') &&
        !RegExp(
          r'^data:image/(jpeg|png|webp|gif);base64,',
          caseSensitive: false,
        ).hasMatch(node.attributes['src'] ?? '')) {
      node.remove();
    }
  }
  return doc.outerHtml;
}

q.Document decodeArticle(String value) {
  if (value.trim().isEmpty) return q.Document();
  // The converter treats <p> as inline by default, merging adjacent paragraphs.
  final delta = HtmlToDelta(
    isBlockValidator: (tag) => const {
      'p',
      'div',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'blockquote',
      'pre',
      'li',
      'ul',
      'ol',
      'table',
    }.contains(tag),
  ).convert(value, transformTableAsEmbed: false);
  if (delta.isEmpty) return q.Document();
  if (!(delta.last.data?.toString().endsWith('\n') ?? false)) {
    delta.insert('\n');
  }
  return q.Document.fromDelta(delta);
}

String encodeArticle(q.Document document) => QuillDeltaToHtmlConverter(
  document.toDelta().toJson(),
  ConverterOptions.forEmail(),
).convert();

class _PhotoEmbed extends q.EmbedBuilder {
  @override
  String get key => 'image';
  @override
  Widget build(BuildContext context, q.EmbedContext embedContext) {
    final src = embedContext.node.value.data.toString();
    if (src.startsWith('data:image/')) {
      try {
        return Image.memory(
          base64Decode(src.split(',').last),
          cacheWidth: 900,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
        );
      } catch (_) {
        return const Icon(Icons.broken_image);
      }
    }
    final url = mediaUrl(context, src);
    if (url.isEmpty) return const Text('图片地址无效');
    return Image.network(
      url,
      fit: BoxFit.contain,
      cacheWidth: 960,
      errorBuilder: (_, _, _) => const Notice('图片暂时无法显示'),
    );
  }
}

class ArticleEditor extends StatefulWidget {
  const ArticleEditor({
    super.key,
    required this.initial,
    this.mail = false,
    this.preview = false,
  });
  final String initial;
  final bool mail, preview;
  @override
  State<ArticleEditor> createState() => _EditorState();
}

class _EditorState extends State<ArticleEditor> {
  late final source = TextEditingController(text: widget.initial);
  late final q.QuillController controller;
  final editorFocus = FocusNode();
  final sourceFocus = FocusNode();
  final editorScroll = ScrollController();
  late String baseline;
  bool raw = false, busy = false;
  late bool preview = widget.preview;
  @override
  void initState() {
    super.initState();
    q.Document doc;
    try {
      doc = decodeArticle(widget.initial);
    } catch (_) {
      doc = q.Document();
      raw = true;
    }
    raw =
        raw ||
        (!preview &&
            RegExp(
              '<(table|style|html|head|body|video|iframe)[ >]',
              caseSensitive: false,
            ).hasMatch(widget.initial));
    controller = q.QuillController(
      document: doc,
      selection: const TextSelection.collapsed(offset: 0),
      readOnly: preview,
    );
    baseline = encodeArticle(doc);
  }

  @override
  void dispose() {
    editorFocus.dispose();
    sourceFocus.dispose();
    editorScroll.dispose();
    controller.dispose();
    source.dispose();
    super.dispose();
  }

  String value() {
    if (raw) return source.text;
    final formatted = encodeArticle(controller.document);
    return formatted == baseline ? source.text : formatted;
  }

  void mode() {
    FocusScope.of(context).unfocus();
    try {
      if (raw) {
        controller.document = decodeArticle(source.text);
        baseline = encodeArticle(controller.document);
      } else {
        source.text = value();
      }
      setState(() => raw = !raw);
    } catch (_) {
      toast(context, '当前模板包含不支持的格式，请保留源码编辑');
    }
  }

  Future<void> insert() async {
    final selection = raw ? source.selection : controller.selection;
    final focus = raw ? sourceFocus : editorFocus;
    final hadFocus = focus.hasFocus;
    var inserted = false;
    focus.unfocus();
    setState(() => busy = true);
    try {
      final url = await choosePhoto(context);
      if (!mounted || url == null) return;
      final src = widget.mail ? mediaUrl(context, url) : url;
      if (raw) {
        final pos = selection.isValid ? selection.start : source.text.length;
        final image = '<img src="${const HtmlEscape().convert(src)}" alt="">';
        source.value = TextEditingValue(
          text: source.text.replaceRange(pos, pos, image),
          selection: TextSelection.collapsed(offset: pos + image.length),
        );
      } else {
        // Images occupy one Quill offset. Put the image on its own line,
        // keeping any following text in the editable paragraph below it.
        final doc = controller.document;
        final end = doc.length - 1;
        final pos = selection.isValid ? selection.start.clamp(0, end) : end;
        final split = pos > 0 && doc.toPlainText()[pos - 1] != '\n';
        final change = Delta()..retain(pos);
        if (split) change.insert('\n');
        change
          ..insert(q.BlockEmbed.image(src).toJson())
          ..insert('\n');
        final caret = TextSelection.collapsed(offset: pos + (split ? 3 : 2));
        controller.compose(change, caret, q.ChangeSource.local);
        controller.updateSelection(caret, q.ChangeSource.local);
      }
      inserted = true;
    } catch (e) {
      if (mounted) toast(context, failure(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (inserted || hadFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                !preview &&
                !busy &&
                ModalRoute.of(context)?.isCurrent == true) {
              focus.requestFocus();
            }
          });
        }
      }
    }
  }

  Future<void> leave() async {
    if (!busy &&
        (value() == widget.initial ||
            await confirmAction(
              context,
              '放弃编辑',
              '未保存的修改将丢失。',
              destructive: true,
            )) &&
        mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.preview,
    onPopInvokedWithResult: (did, _) {
      if (!did) leave();
    },
    child: Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        leading: BackButton(onPressed: leave),
        title: Text(
          preview
              ? '预览'
              : widget.mail
              ? '邮件正文'
              : '文章正文',
        ),
        actions: [
          if (!widget.preview)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: busy
                  ? null
                  : () {
                      final text = value();
                      Navigator.pop(
                        context,
                        widget.mail ? text : cleanArticle(text),
                      );
                    },
              child: const Text('完成'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!widget.preview)
              Row(
                children: [
                  TextButton.icon(
                    onPressed: busy || preview ? null : insert,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('插入图片'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: busy || preview ? null : mode,
                    child: Text(raw ? '可视化' : '源码'),
                  ),
                  TextButton(
                    onPressed: busy || raw
                        ? null
                        : () {
                            FocusScope.of(context).unfocus();
                            setState(() {
                              preview = !preview;
                              controller.readOnly = preview;
                            });
                          },
                    child: Text(preview ? '编辑' : '预览'),
                  ),
                ],
              ),
            if (busy) const LinearProgressIndicator(),
            if (raw && !preview) const Notice('复杂模板可直接编辑源码。可视化修改可能简化表格和自定义样式。'),
            if (!raw && !preview)
              q.QuillSimpleToolbar(
                controller: controller,
                config: const q.QuillSimpleToolbarConfig(
                  multiRowsDisplay: false,
                  showFontFamily: false,
                  showFontSize: false,
                  showSearchButton: false,
                  showListCheck: false,
                  showAlignmentButtons: true,
                  showColorButton: false,
                  showBackgroundColorButton: false,
                ),
              ),
            const Divider(),
            Expanded(
              child: AbsorbPointer(
                absorbing: busy,
                child: raw
                    ? TextField(
                        controller: source,
                        focusNode: sourceFocus,
                        readOnly: preview,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                      )
                    : q.QuillEditor.basic(
                        focusNode: editorFocus,
                        scrollController: editorScroll,
                        controller: controller,
                        config: q.QuillEditorConfig(
                          expands: true,
                          customStyles: q.DefaultStyles(
                            h1: _block(24, heading: true),
                            h2: _block(20, heading: true),
                            h3: _block(18, heading: true),
                            paragraph: _block(16),
                          ),
                          padding: const EdgeInsets.all(16),
                          placeholder: preview ? '暂无内容' : '请输入正文…',
                          embedBuilders: [_PhotoEmbed()],
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
