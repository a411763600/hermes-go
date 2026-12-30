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
    required this.input,
    required this.focus,
    required this.onVoice,
    required this.busy,
    required this.streaming,
    required this.onSend,
    required this.onStop,
    required this.pick,
    required this.toggle,
    required this.hold,
    required this.release,
    required this.move,
    required this.raw,
    required this.hasFiles,
  });
  final TextEditingController input;
  final FocusNode focus;
  final VoidCallback? onVoice;
  final bool busy, streaming, raw, hasFiles;
  final VoidCallback onSend, onStop, pick, toggle, hold;
  final ValueChanged<bool> move, release;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final demo = onVoice == null;
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    return ListenableBuilder(
      listenable: Listenable.merge([input, focus]),
      builder: (context, _) {
        final empty = input.text.isEmpty;
        final send = !raw && (input.text.trim().isNotEmpty || hasFiles);
        final ready = !busy && !streaming && !demo;
        final hint = !demo && empty && !focus.hasFocus;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(
              top: BorderSide(color: colors.outlineVariant, width: .5),
            ),
          ),
          child: Row(
            children: [
              if (!demo)
                IconButton(
                  tooltip: raw ? '键盘输入' : '切换语音消息',
                  onPressed: ready ? toggle : null,
                  icon: _RoundGlyph(
                    raw ? Icons.keyboard_outlined : Icons.volume_up_outlined,
                  ),
                ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: ready && (empty || raw)
                      ? (_) => hold()
                      : null,
                  onLongPressMoveUpdate: ready && (empty || raw)
                      ? (e) => move(e.offsetFromOrigin.dy < -55)
                      : null,
                  onLongPressEnd: ready && (empty || raw)
                      ? (_) => release(false)
                      : null,
                  onLongPressCancel: ready && (empty || raw)
                      ? () => release(true)
                      : null,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 46),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(raw ? 28 : 8),
                      border: Border.all(
                        color: colors.outlineVariant,
                        width: .5,
                      ),
                    ),
                    child: raw
                        ? const Center(
                            child: Text(
                              '按住 说话',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        : Stack(
                            alignment: Alignment.center,
                            children: [
                              TextField(
                                controller: input,
                                focusNode: focus,
                                enableInteractiveSelection: !empty || demo,
                                minLines: 1,
                                maxLines: height < 365 ? 2 : 5,
                                cursorColor: const Color(0xff07c160),
                                keyboardType: TextInputType.multiline,
                                textInputAction: TextInputAction.newline,
                                style: TextStyle(
                                  fontSize: 17,
                                  height: 1.4,
                                  color: colors.onSurface,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  hintText: demo ? '发消息给 Hermes' : null,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                    horizontal: 12,
                                  ),
                                  suffixIcon: focus.hasFocus && ready
                                      ? IconButton(
                                          tooltip: '语音输入',
                                          onPressed: onVoice,
                                          icon: const Icon(
                                            Icons.mic_none_rounded,
                                          ),
                                        )
                                      : null,
                                ),
                              ),
                              if (empty && ready)
                                Positioned.fill(
                                  right: focus.hasFocus ? 48 : 0,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      if (focus.hasFocus) {
                                        SystemChannels.textInput
                                            .invokeMethod<void>(
                                              'TextInput.show',
                                            );
                                      } else {
                                        focus.requestFocus();
                                      }
                                    },
                                  ),
                                ),
                              if (hint)
                                IgnorePointer(
                                  child: Text(
                                    '可按住 转文字',
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant.withValues(
                                        alpha: .56,
                                      ),
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  ),
                ),
              ),
              if (streaming)
                IconButton.filled(
                  tooltip: '停止生成',
                  onPressed: onStop,
                  icon: const Icon(Icons.stop_rounded),
                )
              else if (busy)
                const Padding(
                  padding: EdgeInsets.all(13),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (send || demo)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Tooltip(
                    message: '发送',
                    child: FilledButton(
                      onPressed: send ? onSend : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xff078c57),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(54, 38),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                      child: const Text('发送'),
                    ),
                  ),
                )
              else
                IconButton(
                  tooltip: '更多',
                  onPressed: pick,
                  icon: const _RoundGlyph(Icons.add),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RoundGlyph extends StatelessWidget {
  const _RoundGlyph(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    width: 31,
    height: 31,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        width: 1.9,
        color:
            IconTheme.of(context).color ??
            Theme.of(context).colorScheme.onSurface,
      ),
    ),
    child: Icon(icon, size: 22),
  );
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
