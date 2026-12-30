import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'dart:convert' show jsonEncode;
import 'dart:ui' as ui show ImageDescriptor, ImmutableBuffer;

import 'package:markdown/markdown.dart' as md;

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_controller.dart';
import 'login_store.dart';
import 'model_catalog.dart';

part 'ui/conversation.dart';
part 'ui/image_preview.dart';
part 'ui/history.dart';
part 'ui/voice.dart';
part 'ui/insights.dart';
part 'ui/model_picker.dart';

class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.chat,
    required this.onOpenWeb,
    required this.onConnections,
    this.active = true,
  });

  final ChatController chat;
  final VoidCallback onOpenWeb;
  final VoidCallback onConnections;
  final bool active;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _scaffold = GlobalKey<ScaffoldState>();
  Timer? _backWindow;
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _drafts = <Object, TextEditingValue>{};
  final _showJump = ValueNotifier(false);
  bool _follow = true;
  bool _scrollScheduled = false;
  late Object _observedId;
  Timer? _historyTimer;
  late int _identityRevision;

  ChatController get chat => widget.chat;

  @override
  void initState() {
    super.initState();
    _observedId = chat.draftKey;
    _identityRevision = chat.identityRevision;
    chat.addListener(_chatUpdated);
  }

  @override
  void didUpdateWidget(covariant ChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != chat) {
      oldWidget.chat.removeListener(_chatUpdated);
      chat.addListener(_chatUpdated);
      _resetDrafts();
    }
  }

  @override
  void dispose() {
    _historyTimer?.cancel();
    _backWindow?.cancel();
    chat.removeListener(_chatUpdated);
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    _showJump.dispose();
    super.dispose();
  }

  void _resetDrafts() {
    _identityRevision = chat.identityRevision;
    _observedId = chat.draftKey;
    _input.clear();
    _drafts.clear();
    _follow = true;
    _showJump.value = false;
  }

  void _chatUpdated() {
    if (chat.identityRevision != _identityRevision) {
      _resetDrafts();
    } else if (_observedId != chat.draftKey) {
      // Keep unsent drafts separate while the user browses history.
      if (_input.text.isNotEmpty) {
        _drafts[_observedId] = _input.value.copyWith(
          composing: TextRange.empty,
        );
      } else {
        _drafts.remove(_observedId);
      }
      _observedId = chat.draftKey;
      _input.value = _drafts.remove(_observedId) ?? TextEditingValue.empty;
      _follow = true;
      _showJump.value = false;
    }
    _pinToLatest();
  }

  // Re-check after layout, including changes to the keyboard and Markdown
  // height. A user scrolling back through history takes priority.
  void _pinToLatest() {
    if (_scrollScheduled || !_follow) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scroll.hasClients || !_follow) return;
      final position = _scroll.position;
      if (!position.isScrollingNotifier.value && position.extentAfter > 0.5) {
        _scroll.jumpTo(position.maxScrollExtent);
      }
    });
  }

  void _goToLatest() {
    _follow = true;
    _showJump.value = false;
    if (_scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
    _pinToLatest();
  }

  bool _handleScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification && n.scrollDelta != null) {
      if (n.dragDetails != null || !_follow) {
        _follow = n.metrics.extentAfter <= 24;
        _showJump.value = !_follow;
      }
    }
    if (n is ScrollEndNotification && _follow) _pinToLatest();
    return false;
  }

  Future<void> _dictate() async {
    final owner = chat;
    final key = owner.draftKey;
    final revision = owner.identityRevision;
    final original = _input.text;
    bool valid() =>
        mounted &&
        owner == chat &&
        key == owner.draftKey &&
        revision == owner.identityRevision &&
        !owner.streaming &&
        !owner.busy;
    _focus.unfocus();
    final result = await showModalBottomSheet<(String, bool)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      enableDrag: false,
      builder: (_) => _VoiceSheet(
        chat: owner,
        valid: valid,
        hasDraft: original.trim().isNotEmpty,
      ),
    );
    if (!mounted || result == null || !valid()) return;
    final before = _input.text;
    final text = before.isEmpty
        ? result.$1
        : '$before${before.endsWith(' ') || before.endsWith('\n') ? '' : ' '}${result.$1}';
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (result.$2 &&
        before.isEmpty &&
        original.isEmpty &&
        ModalRoute.of(context)?.isCurrent == true) {
      await _send();
    } else {
      _focus.requestFocus();
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || chat.busy || chat.streaming) return;
    final target = chat;
    final identity = chat.identityRevision;
    final original = _input.value.copyWith(composing: TextRange.empty);
    _input.clear();
    _goToLatest();
    await target.send(
      text,
      onUnsent: (key) {
        if (!mounted || target != chat || identity != chat.identityRevision) {
          return;
        }
        if (key == chat.draftKey) {
          if (_input.text.isEmpty) _input.value = original;
        } else {
          _drafts.putIfAbsent(key, () => original);
        }
      },
    );
  }

  void _drawerChanged(bool open) {
    _historyTimer?.cancel();
    if (!open) return;
    _focus.unfocus();
    if (chat.demo) return;
    Future<void> update() async {
      await chat.refreshSessions();
      if (mounted &&
          _scaffold.currentState?.isDrawerOpen == true &&
          chat.sessions.any((s) => chat.generating(s.id))) {
        _historyTimer?.cancel();
        _historyTimer = Timer(const Duration(seconds: 6), update);
      }
    }

    unawaited(update());
  }

  void _choosePrompt(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _focus.requestFocus();
  }

  void _newChat() {
    _focus.unfocus();
    chat.newChat();
  }

  void _openWeb() {
    _focus.unfocus();
    if (chat.demo) {
      widget.onConnections();
    } else {
      widget.onOpenWeb();
    }
  }

  Future<void> _handleBack() async {
    final scaffold = _scaffold.currentState;
    if (scaffold?.isDrawerOpen == true) {
      _backWindow?.cancel();
      scaffold!.closeDrawer();
      return;
    }
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      _backWindow?.cancel();
      FocusScope.of(context).unfocus();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (_backWindow?.isActive != true) {
      const window = Duration(seconds: 2);
      _backWindow = Timer(window, () {});
      messenger.removeCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(content: Text('再按一次返回键退到后台'), duration: window),
      );
      return;
    }
    _backWindow?.cancel();
    messenger.removeCurrentSnackBar();
    try {
      await connectionChannel.invokeMethod<bool>('background');
    } on PlatformException {
      if (mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('请使用系统主页键返回桌面。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final guard = widget.active && !chat.demo;
    return PopScope(
      canPop: !guard,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && guard) unawaited(_handleBack());
      },
      child: Listener(
        onPointerDown: (_) => _backWindow?.cancel(),
        child: ListenableBuilder(
          listenable: chat,
          builder: (context, _) {
            final idle = !chat.busy && !chat.streaming;
            final empty = chat.messages.isEmpty;
            final title = chat.activeId == null || chat.title.trim().isEmpty
                ? 'Hermes Go'
                : chat.title;
            return Scaffold(
              key: _scaffold,
              backgroundColor: colors.surface,
              onDrawerChanged: _drawerChanged,
              drawer: _HistoryDrawer(
                chat: chat,
                onOpenWeb: _openWeb,
                onNew: _newChat,
                onConnections: widget.onConnections,
              ),
              appBar: AppBar(
                surfaceTintColor: Colors.transparent,
                backgroundColor: colors.surface,
                elevation: 0,
                scrolledUnderElevation: 0,
                toolbarHeight: 60,
                titleSpacing: 2,
                centerTitle: false,
                leading: Builder(
                  builder: (context) => IconButton(
                    tooltip: '历史对话',
                    onPressed: () => Scaffold.of(context).openDrawer(),
                    icon: const Icon(Icons.menu_rounded),
                  ),
                ),
                title: !chat.demo
                    ? _ChatHeading(chat)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (chat.demo)
                            Text(
                              '本地演示',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.primary,
                              ),
                            ),
                        ],
                      ),
                actions: [
                  TextButton.icon(
                    onPressed: _openWeb,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onSurface,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    icon: Icon(
                      chat.demo ? Icons.link_rounded : Icons.language_rounded,
                      size: 19,
                    ),
                    label: Text(chat.demo ? '连接' : 'WebUI'),
                  ),
                  IconButton(
                    tooltip: '新建对话',
                    onPressed: _newChat,
                    icon: const Icon(Icons.edit_square, size: 21),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
              body: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: Column(
                      children: [
                        Expanded(
                          child: empty
                              ? (chat.busy || chat.streaming
                                    ? const Center(
                                        child:
                                            CircularProgressIndicator.adaptive(),
                                      )
                                    : _Welcome(
                                        demo: chat.demo,
                                        onPrompt: _choosePrompt,
                                      ))
                              : _conversation(),
                        ),
                        if (chat.error?.isNotEmpty == true)
                          _ErrorNotice(
                            message: chat.error!,
                            onDismiss: chat.clearError,
                            onRefresh: idle ? chat.refresh : null,
                          )
                        else if (chat.status?.isNotEmpty == true)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                            child: Text(
                              chat.status!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        _Composer(
                          onVoice: chat.demo ? null : _dictate,
                          input: _input,
                          focus: _focus,
                          streaming: chat.streaming,
                          busy: chat.busy,
                          onSend: _send,
                          onStop: chat.stop,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _conversation() {
    final messages = chat.messages;
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            if (n.depth == 0 && n.metrics.axis == Axis.vertical) _pinToLatest();
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _handleScroll,
            child: RefreshIndicator(
              onRefresh: chat.refresh,
              notificationPredicate: (n) =>
                  !chat.demo &&
                  !chat.busy &&
                  !chat.streaming &&
                  defaultScrollNotificationPredicate(n),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                key: ValueKey(chat.activeId),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                itemCount: messages.length,
                itemBuilder: (context, i) {
                  final message = messages[i];
                  final trace = chat.traces[message];
                  final turn = _Turn(
                    chat: chat,
                    snapshots: message.snapshots,
                    text: message.text,
                    user: message.role == 'user',
                    streaming:
                        i == messages.length - 1 && chat.awaitingReplySnapshot,
                  );
                  if (trace == null ||
                      (trace.steps.isEmpty && chat.currentTrace != trace)) {
                    return turn;
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      turn,
                      _Timeline(
                        key: ObjectKey(trace),
                        trace: trace,
                        live: chat.currentTrace == trace,
                        status: chat.status,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 10,
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: _showJump,
              builder: (context, visible, _) => visible
                  ? FloatingActionButton.small(
                      heroTag: null,
                      tooltip: '回到最新消息',
                      onPressed: _goToLatest,
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHigh,
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      elevation: 2,
                      shape: const CircleBorder(),
                      child: const Icon(Icons.arrow_downward_rounded, size: 20),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}
