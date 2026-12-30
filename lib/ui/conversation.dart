part of '../chat_view.dart';

class HermesLogo extends StatelessWidget {
  const HermesLogo(this.size, {super.key});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .22),
    child: Image.asset(
      'assets/hermes_go.png',
      width: size,
      height: size,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    ),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.demo, required this.onPrompt});
  final bool demo;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final prompts = demo
        ? const [
            (Icons.explore_outlined, '介绍一下 Hermes Go'),
            (Icons.event_note_rounded, '帮我安排今天的工作'),
            (Icons.code_rounded, '写一段 Dart 代码'),
          ]
        : const [
            (Icons.event_note_rounded, '帮我安排今天的工作'),
            (Icons.tips_and_updates_outlined, '和我一起构思一个新项目'),
            (Icons.edit_note_rounded, '帮我润色一段文字'),
          ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const HermesLogo(58),
              const SizedBox(height: 18),
              const Text(
                '今天想做点什么？',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
              ),
              if (demo) ...[
                const SizedBox(height: 8),
                Text(
                  '演示使用预设回复。连接服务器后即可真实对话。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 26),
              for (final (icon, text) in prompts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: OutlinedButton(
                    onPressed: () => onPrompt(text),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.onSurface,
                      side: BorderSide(color: colors.outlineVariant),
                      minimumSize: const Size(0, 52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(17),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 17,
                        vertical: 10,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(icon, color: colors.primary, size: 21),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            text,
                            textAlign: TextAlign.start,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.north_west_rounded,
                          size: 16,
                          color: colors.outline,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _copy(BuildContext context, String text) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text('已复制'),
        duration: Duration(milliseconds: 1100),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

class _Turn extends StatelessWidget {
  const _Turn({
    required this.chat,
    required this.snapshots,
    required this.text,
    required this.user,
    required this.streaming,
  });
  final ChatController chat;
  final Json snapshots;
  final String text;
  final bool user;
  final bool streaming;

  void _showLink(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('链接地址'),
        scrollable: true,
        content: SelectableText(url),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _copy(context, url);
            },
            child: const Text('复制链接'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = TextStyle(fontSize: 16, height: 1.6, color: colors.onSurface);
    if (user) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 22),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width * 0.8)
                  .clamp(96, 600)
                  .toDouble(),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: SelectableText(text, style: body),
              ),
            ),
          ),
        ),
      );
    }
    final heading = body.copyWith(fontWeight: FontWeight.w700, height: 1.42);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text.isNotEmpty)
            SelectionArea(
              child: MarkdownBody(
                // The final server snapshot may arrive after identical stream text.
                key: ValueKey((
                  chat.identityRevision,
                  chat.activeId,
                  streaming,
                  jsonEncode(snapshots),
                )),
                data: text,
                inlineSyntaxes: [_MediaSyntax()],
                selectable: false,
                softLineBreak: true,
                // A model reply must not trigger automatic third-party requests.
                imageBuilder: (uri, title, alt) {
                  final path = _imagePath(uri);
                  final id = chat.activeId;
                  if (path != null && id != null && !chat.demo) {
                    final raw = snapshots[path];
                    final snap =
                        raw is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(raw)
                        ? raw
                        : null;
                    return _ImagePreview(
                      pending: streaming,
                      key: ValueKey((
                        chat,
                        chat.identityRevision,
                        id,
                        path,
                        snap,
                      )),
                      load: () => chat.loadImage(id, path, snap),
                    );
                  }
                  return TextButton.icon(
                    onPressed: () => _showLink(context, uri.toString()),
                    icon: const Icon(Icons.image_outlined),
                    label: Text(alt == null || alt.isEmpty ? '查看图片链接' : alt),
                  );
                },
                onTapLink: (label, url, title) {
                  if (url != null && url.isNotEmpty) _showLink(context, url);
                },
                styleSheet: MarkdownStyleSheet(
                  p: body,
                  h1: heading.copyWith(fontSize: 22),
                  h2: heading.copyWith(fontSize: 20),
                  h3: heading.copyWith(fontSize: 18),
                  listBullet: body,
                  blockSpacing: 12,
                  listIndent: 24,
                  code: TextStyle(
                    fontSize: 14,
                    fontFamily: 'monospace',
                    color: colors.onSurface,
                    backgroundColor: colors.surfaceContainer,
                  ),
                  codeblockPadding: const EdgeInsets.all(15),
                  codeblockDecoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  blockquoteDecoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(width: 3, color: colors.primary),
                    ),
                  ),
                ),
              ),
            ),
          if (streaming && chat.demo)
            const LinearProgressIndicator(minHeight: 2)
          else if (!streaming && text.isNotEmpty)
            IconButton(
              tooltip: '复制回复',
              onPressed: () => _copy(context, text),
              icon: const Icon(Icons.copy_rounded, size: 17),
              color: colors.onSurfaceVariant,
            ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.onVoice,
    required this.input,
    required this.focus,
    required this.streaming,
    required this.busy,
    required this.onSend,
    required this.onStop,
  });
  final VoidCallback? onVoice;
  final TextEditingController input;
  final FocusNode focus;
  final bool streaming;
  final bool busy;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      padding: const EdgeInsets.fromLTRB(18, 5, 5, 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(29),
        border: Border.all(color: colors.outlineVariant),
        color: colors.surfaceContainerLow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: input,
              focusNode: focus,
              minLines: 1,
              maxLines: height < 365 ? 2 : 5,
              textInputAction: TextInputAction.newline,
              keyboardType: TextInputType.multiline,
              style: TextStyle(
                fontSize: 16,
                height: 1.5,
                color: colors.onSurface,
              ),
              decoration:
                  InputDecoration.collapsed(
                    hintText: '发消息给 Hermes',
                    hintStyle: TextStyle(
                      fontSize: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ).copyWith(
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
            ),
          ),
          if (onVoice != null && !streaming)
            IconButton(
              tooltip: '语音输入',
              onPressed: busy ? null : onVoice,
              icon: const Icon(Icons.mic_none_rounded),
            ),
          ValueListenableBuilder(
            valueListenable: input,
            builder: (context, value, _) {
              final canSend = !busy && value.text.trim().isNotEmpty;
              return IconButton.filled(
                tooltip: streaming ? '停止生成' : '发送',
                onPressed: streaming ? onStop : (canSend ? onSend : null),
                style: IconButton.styleFrom(
                  backgroundColor: colors.onSurface,
                  foregroundColor: colors.surface,
                  fixedSize: const Size.square(42),
                ),
                icon: busy && !streaming
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        streaming
                            ? Icons.stop_rounded
                            : Icons.arrow_upward_rounded,
                        size: 24,
                      ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({
    required this.message,
    required this.onDismiss,
    required this.onRefresh,
  });
  final String message;
  final VoidCallback onDismiss;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.only(left: 14),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Tooltip(
                message: message,
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onErrorContainer,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
          if (onRefresh != null)
            IconButton(
              tooltip: '刷新会话',
              color: colors.onErrorContainer,
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          IconButton(
            tooltip: '关闭提示',
            color: colors.onErrorContainer,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _Timeline extends StatefulWidget {
  const _Timeline({
    super.key,
    required this.trace,
    required this.live,
    required this.status,
  });
  final TurnTrace trace;
  final bool live;
  final String? status;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  Timer? tick;
  bool open = false;
  @override
  void initState() {
    super.initState();
    if (widget.live) {
      tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    }
  }

  @override
  void didUpdateWidget(_Timeline old) {
    super.didUpdateWidget(old);
    if (!widget.live && old.live) {
      open = false;
      tick?.cancel();
    }
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.trace;
    final c = Theme.of(context).colorScheme;
    final active = t.steps.where((s) => !s.done).lastOrNull;
    final elapsed = t.started == null
        ? ''
        : ' · ${(t.ended ?? DateTime.now()).difference(t.started!).inSeconds}s';
    final title = widget.live
        ? (widget.status ??
              (active != null
                  ? '正在${active.label}'
                  : t.steps.isEmpty
                  ? '正在生成…'
                  : '正在整理回复…'))
        : '执行记录';
    final count = t.steps.isEmpty ? '' : ' · ${t.steps.length} 步';
    final bad = t.steps.any((s) => s.failed);
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 12),
      color: c.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: t.steps.isEmpty ? null : () => setState(() => open = !open),
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(
                children: [
                  Icon(
                    bad ? Icons.error_outline : Icons.account_tree_outlined,
                    size: 18,
                    color: bad ? c.error : c.primary,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      '$title$count$elapsed',
                      style: TextStyle(
                        color: c.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (t.steps.isNotEmpty)
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
          if (widget.live) const LinearProgressIndicator(minHeight: 2),
          if (open)
            for (final s in t.steps)
              ExpansionTile(
                key: ObjectKey(s),
                dense: true,
                leading: Icon(
                  s.failed
                      ? Icons.error_outline
                      : s.done
                      ? Icons.check_circle_outline
                      : widget.live
                      ? Icons.timelapse
                      : Icons.remove_circle_outline,
                  color: s.failed ? c.error : c.primary,
                  size: 19,
                ),
                title: Text(s.label),
                subtitle: Text(
                  [
                    if (s.label != s.name) s.name,
                    if (s.failed)
                      '失败'
                    else if (s.done)
                      '已结束'
                    else if (widget.live)
                      '执行中'
                    else
                      '结果未知',
                    if (s.seconds != null) '${s.seconds!.toStringAsFixed(1)}s',
                  ].join(' · '),
                ),
                children: [
                  for (final entry in {'详情': s.args, '输出': s.output}.entries)
                    if (entry.value.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 16, bottom: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: SelectableText(
                                entry.value,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '复制${entry.key}',
                              onPressed: () => _copy(context, entry.value),
                              icon: const Icon(Icons.copy, size: 17),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
        ],
      ),
    );
  }
}
