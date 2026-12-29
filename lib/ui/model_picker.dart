part of '../chat_view.dart';

String _tokenCount(int? n) => n == null
    ? '暂无数据'
    : n.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      );

class _ChatHeading extends StatelessWidget {
  const _ChatHeading(this.chat);
  final ChatController chat;

  Future<void> _choose(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final id = chat.activeId;
    final identity = chat.identityRevision;
    unawaited(chat.refreshModels());
    final choice = await showModalBottomSheet<ModelChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _ModelPicker(chat),
    );
    if (choice != null &&
        context.mounted &&
        identity == chat.identityRevision &&
        id == chat.activeId) {
      await chat.chooseModel(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final model = chat.currentModel;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: chat.canChoose ? () => _choose(context) : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    model?.label ?? '选择模型',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (chat.canChoose)
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
              ],
            ),
          ),
        ),
        if (chat.activeId != null)
          Flexible(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () {
                FocusScope.of(context).unfocus();
                showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => _UsageDetails(chat),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  chat.usage.total == null
                      ? '会话用量 · 暂无数据'
                      : '累计 ${_tokenCount(chat.usage.total)} Token',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: colors.primary),
                ),
              ),
            ),
          )
        else if (model != null)
          Flexible(
            child: Text(
              model.group.isEmpty ? '新对话' : model.group,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

class _UsageDetails extends StatelessWidget {
  const _UsageDetails(this.chat);
  final ChatController chat;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) {
      final stats = chat.usage;
      final c = Theme.of(context).colorScheme;
      Widget row(String label, int? value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              _tokenCount(value),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('会话用量', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(chat.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 20),
              Text(
                '${_tokenCount(stats.total)}${stats.total == null ? '' : ' Token'}',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  color: c.primary,
                ),
              ),
              const SizedBox(height: 12),
              row('累计输入', stats.input),
              row('累计输出', stats.output),
              if (stats.cacheRead != null || stats.cacheWrite != null) ...[
                const Divider(),
                if (stats.cacheRead != null) row('缓存读取', stats.cacheRead),
                if (stats.cacheWrite != null) row('缓存写入', stats.cacheWrite),
              ],
              const SizedBox(height: 12),
              Text(
                '按 WebUI 返回的会话累计值统计，缓存用量不重复相加。回复结束后更新。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker(this.chat);
  final ChatController chat;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .86,
        child: ListenableBuilder(
          listenable: chat,
          builder: (context, _) {
            final groups = <String, List<ModelChoice>>{};
            for (final model
                in chat.catalog?.choices ?? const <ModelChoice>[]) {
              if ('${model.group} ${model.provider} ${model.id} ${model.label}'
                  .toLowerCase()
                  .contains(query)) {
                (groups[model.group] ??= []).add(model);
              }
            }
            final rows = <Object>[
              for (final item in groups.entries) ...[item.key, ...item.value],
            ];
            final selected = chat.currentModel;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择模型',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新模型',
                        onPressed: chat.loadingModels
                            ? null
                            : chat.refreshModels,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: TextField(
                    onChanged: (value) =>
                        setState(() => query = value.trim().toLowerCase()),
                    autocorrect: false,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: c.surfaceContainerHigh,
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: '搜索模型或供应商',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                if (chat.loadingModels)
                  const LinearProgressIndicator(minHeight: 2),
                if (chat.modelWarning != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    child: Text(
                      chat.modelWarning!,
                      style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                    ),
                  ),
                Expanded(
                  child: rows.isEmpty
                      ? Center(
                          child: Text(
                            chat.loadingModels
                                ? '正在获取模型…'
                                : query.isEmpty
                                ? '暂无可选模型'
                                : '没有匹配的模型',
                          ),
                        )
                      : ListView.builder(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final value = rows[index];
                            if (value is String) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  16,
                                  12,
                                  5,
                                ),
                                child: Text(
                                  value,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              );
                            }
                            final item = value as ModelChoice;
                            final current = selected?.same(item) == true;
                            return ListTile(
                              selected: current,
                              selectedTileColor: c.primaryContainer.withValues(
                                alpha: .45,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(15),
                              ),
                              title: Text(item.label),
                              subtitle: item.label != item.id
                                  ? Text(item.id)
                                  : null,
                              trailing: current
                                  ? const Icon(Icons.check_rounded)
                                  : null,
                              enabled: chat.canChoose,
                              onTap: () => Navigator.pop(context, item),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
