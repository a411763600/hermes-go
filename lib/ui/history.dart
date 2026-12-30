part of '../chat_view.dart';

class _HistoryDrawer extends StatefulWidget {
  const _HistoryDrawer({
    required this.chat,
    required this.onNew,
    required this.onOpenWeb,
    required this.onConnections,
  });
  final ChatController chat;
  final VoidCallback onNew;
  final VoidCallback onOpenWeb;
  final VoidCallback onConnections;

  @override
  State<_HistoryDrawer> createState() => _HistoryDrawerState();
}

class _HistoryDrawerState extends State<_HistoryDrawer> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _closeAnd(VoidCallback callback) {
    FocusScope.of(context).unfocus();
    Navigator.pop(context);
    callback();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final chat = widget.chat;
    final query = _search.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? chat.sessions
        : chat.sessions
              .where((s) => s.title.toLowerCase().contains(query))
              .toList();
    return Drawer(
      width: (MediaQuery.sizeOf(context).width * .86)
          .clamp(240, 368)
          .toDouble(),
      backgroundColor: colors.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            children: [
              Expanded(
                child: CustomScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const SizedBox(width: 10),
                              const HermesLogo(30),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'Hermes Go',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: '收起侧栏',
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(Icons.close_rounded, size: 21),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _search,
                            onChanged: (text) => setState(() {}),
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: '搜索对话标题',
                              hintStyle: const TextStyle(fontSize: 15),
                              filled: true,
                              fillColor: colors.surfaceContainer,
                              isDense: true,
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _search.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清空搜索',
                                      onPressed: () => setState(_search.clear),
                                      icon: const Icon(
                                        Icons.cancel_outlined,
                                        size: 18,
                                      ),
                                    ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          ListTile(
                            leading: const Icon(Icons.edit_square, size: 21),
                            title: const Text('新建对话'),
                            onTap: () => _closeAnd(widget.onNew),
                          ),
                          if (!chat.demo)
                            ListTile(
                              leading: const Icon(
                                Icons.bar_chart_rounded,
                                size: 22,
                              ),
                              title: const Text('使用统计'),
                              onTap: () {
                                final navigator = Navigator.of(context);
                                _closeAnd(
                                  () => navigator.push<void>(
                                    MaterialPageRoute(
                                      builder: (_) => _InsightsPage(chat),
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (!chat.demo)
                            ListTile(
                              leading: const Icon(
                                Icons.widgets_outlined,
                                size: 21,
                              ),
                              title: const Text('打开原版 WebUI'),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                              ),
                              onTap: () => _closeAnd(widget.onOpenWeb),
                            ),
                          const Divider(height: 16),
                          Row(
                            children: [
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  query.isEmpty ? '历史对话' : '搜索结果',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (chat.demo)
                                const SizedBox(height: 42)
                              else if (chat.busy && !chat.streaming)
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              else
                                IconButton(
                                  tooltip: '刷新历史',
                                  onPressed: chat.refreshSessions,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 19,
                                  ),
                                ),
                            ],
                          ),
                          if (filtered.isEmpty && !chat.busy)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 22),
                              child: Text(
                                query.isEmpty ? '暂无历史对话' : '没有匹配的对话',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SliverList.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final session = filtered[index];
                        return ListTile(
                          trailing: chat.needsReview(session.id)
                              ? Icon(
                                  Icons.error_outline_rounded,
                                  color: colors.error,
                                  semanticLabel: '发送待确认',
                                )
                              : chat.generating(session.id)
                              ? Text(
                                  '生成中',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : null,
                          selected: chat.activeId == session.id,
                          selectedTileColor: colors.surfaceContainer,
                          selectedColor: colors.onSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                          ),
                          title: Text(
                            session.title.trim().isEmpty
                                ? '未命名对话'
                                : session.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: chat.activeId == session.id
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                          onTap: () => _closeAnd(() {
                            if (session.id != chat.activeId) {
                              unawaited(chat.selectSession(session.id));
                            }
                          }),
                        );
                      },
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: MediaQuery.viewInsetsOf(context).bottom,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 8),
              ListTile(
                leading: Icon(Icons.dns_outlined, color: colors.primary),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                title: const Text('服务器连接'),
                subtitle: Text(
                  chat.demo ? '本地演示' : chat.serverLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 22),
                onTap: () => _closeAnd(widget.onConnections),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
