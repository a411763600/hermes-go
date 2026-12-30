part of '../chat_view.dart';

int? _count(Object? value) {
  final number = int.tryParse('$value');
  return number != null && number >= 0 ? number : null;
}

String _number(Object? value) => _tokenCount(_count(value));

String _money(Object? value) {
  final cost = double.tryParse('$value');
  // WebUI reports zero when pricing is unavailable.
  if (cost == null || !cost.isFinite || cost <= 0) return '暂无数据';
  if (cost < 0.0001) return r'< $0.0001';
  return '\$${cost.toStringAsFixed(cost < 1 ? 4 : 2)}';
}

String _percent(Object? value) {
  final rate = double.tryParse('$value');
  return rate != null && rate >= 0 && rate <= 100
      ? '$rate%'.replaceFirst('.0%', '%')
      : '暂无数据';
}

List<Json> _rows(Object? data) =>
    data is List ? data.whereType<Json>().toList() : [];

class _InsightsPage extends StatefulWidget {
  const _InsightsPage(this.chat);
  final ChatController chat;
  @override
  State<_InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends State<_InsightsPage> {
  int? days = 30;
  DateTimeRange? custom;
  late Future<Json> report;
  late Future<Json> skills;
  late final int identity = widget.chat.identityRevision;
  String _date(DateTime day) => day.toIso8601String().split('T').first;

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_checkIdentity);
    _load();
  }

  void _checkIdentity() {
    if (mounted && widget.chat.identityRevision != identity) {
      widget.chat.removeListener(_checkIdentity);
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.chat.removeListener(_checkIdentity);
    super.dispose();
  }

  Future<Json> _fetch(Json query) async {
    final data = await widget.chat.insights(query);
    if (_count(data['total_sessions']) == null &&
        _count(data['total_tokens']) == null) {
      throw const FormatException();
    }
    return data;
  }

  void _load({bool refreshSkills = true}) {
    final query = days == null
        ? {'start': _date(custom!.start), 'end': _date(custom!.end)}
        : {'days': days};
    report = _fetch(query);
    // A fast failure can precede the next FutureBuilder subscription.
    report.ignore();
    if (refreshSkills) {
      skills = widget.chat.skillUsage().catchError(
        (Object _) => <String, dynamic>{},
      );
    }
  }

  Future<void> _chooseDates() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1970),
      lastDate: now,
      initialDateRange:
          custom ??
          DateTimeRange(
            start: DateTime(now.year, now.month, now.day - (days ?? 30) + 1),
            end: now,
          ),
      helpText: '选择统计日期',
      saveText: '确定',
    );
    if (!mounted || range == null || identity != widget.chat.identityRevision) {
      return;
    }
    setState(() {
      custom = range;
      days = null;
      _load(refreshSkills: false);
    });
  }

  Future<void> _refresh() async {
    setState(() => _load());
    try {
      await report;
    } catch (_) {
      /* The report builder shows the retry control. */
    }
  }

  @override
  Widget build(BuildContext context) {
    final valid = identity == widget.chat.identityRevision;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '使用统计',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
        ),
        actions: [
          if (valid)
            IconButton(
              tooltip: '刷新统计',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: !valid
          ? const Center(child: Text('当前配置已切换，请重新打开统计'))
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                        child: Row(
                          children: [
                            for (final period in [7, 30, 90, 365])
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 3,
                                      ),
                                      foregroundColor: days == period
                                          ? colors.onPrimary
                                          : colors.onSurfaceVariant,
                                      backgroundColor: days == period
                                          ? colors.primary
                                          : colors.surfaceContainerLow,
                                    ),
                                    onPressed: () => setState(() {
                                      days = period;
                                      _load(refreshSkills: false);
                                    }),
                                    child: FittedBox(child: Text('$period 天')),
                                  ),
                                ),
                              ),
                            IconButton(
                              tooltip: '自定义日期',
                              isSelected: days == null,
                              selectedIcon: Icon(
                                Icons.date_range_rounded,
                                color: colors.primary,
                              ),
                              onPressed: _chooseDates,
                              icon: const Icon(Icons.date_range_outlined),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: FutureBuilder<Json>(
                          future: report,
                          builder: (context, state) {
                            if (state.connectionState != ConnectionState.done) {
                              return const Center(
                                child: CircularProgressIndicator.adaptive(),
                              );
                            }
                            if (!state.hasData) {
                              return Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text('无法读取 WebUI 使用统计'),
                                    TextButton.icon(
                                      onPressed: _refresh,
                                      icon: const Icon(Icons.refresh),
                                      label: const Text('重试'),
                                    ),
                                  ],
                                ),
                              );
                            }
                            final data = state.requireData;
                            final daily = _rows(data['daily_tokens']);
                            final start =
                                data['effective_start'] ??
                                daily.firstOrNull?['date'];
                            final end =
                                data['effective_end'] ??
                                daily.lastOrNull?['date'];
                            final period = data['period_days'] ?? days;
                            final range = start != null && end != null
                                ? '$start 至 $end'
                                : period != null
                                ? '最近 $period 天'
                                : '服务器统计时段';
                            final fallback =
                                days == null && data['mode'] != 'custom';
                            return RefreshIndicator(
                              onRefresh: _refresh,
                              child: ListView(
                                key: ObjectKey(report),
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  32,
                                ),
                                children: [
                                  if (fallback)
                                    Text(
                                      '服务器返回了默认时段',
                                      style: TextStyle(color: colors.error),
                                    ),
                                  _Overview(data, range),
                                  if (daily.isNotEmpty)
                                    _StatCard(
                                      title: '每日 Token',
                                      child: _UsageChart(daily),
                                    ),
                                  _ModelStats(_rows(data['models'])),
                                  _ActivityStats(data),
                                  FutureBuilder<Json>(
                                    future: skills,
                                    builder: (context, snapshot) {
                                      final summary = snapshot.data;
                                      return summary == null || summary.isEmpty
                                          ? const SizedBox.shrink()
                                          : _SkillStats(summary);
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview(this.data, this.range);
  final Json data;
  final String range;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget metric(String name, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          colors.primary.withValues(alpha: .08),
          colors.surface,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            range,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _number(data['total_tokens']),
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.8,
                    ),
                  ),
                  const TextSpan(
                    text: '  Token',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
              style: TextStyle(color: colors.primary),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              metric('输入', _number(data['total_input_tokens'])),
              metric('输出', _number(data['total_output_tokens'])),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              metric('缓存读取', _number(data['total_cache_read_tokens'])),
              metric('缓存命中率', _percent(data['total_cache_hit_percent'])),
            ],
          ),
          Divider(height: 26, color: colors.primary.withValues(alpha: .18)),
          Row(
            children: [
              metric('会话', _number(data['total_sessions'])),
              metric('消息', _number(data['total_messages'])),
              metric('预估费用', _money(data['total_cost'])),
            ],
          ),
        ],
      ),
    );
  }
}

// Retain the original daily resolution even for a full year. Start on the
// latest date and let the user scroll back to any earlier day.
class _UsageChart extends StatefulWidget {
  const _UsageChart(this.rows, {this.hourly = false});
  final List<Json> rows;
  final bool hourly;
  @override
  State<_UsageChart> createState() => _UsageChartState();
}

class _UsageChartState extends State<_UsageChart> {
  late int index;
  int _input(Json r) =>
      _count(r[widget.hourly ? 'sessions' : 'input_tokens']) ?? 0;
  int _output(Json r) => widget.hourly ? 0 : _count(r['output_tokens']) ?? 0;
  int _total(Json r) => _input(r) + _output(r);
  String _label(Json r) => widget.hourly
      ? '${r['hour'].toString().padLeft(2, '0')}:00'
      : '${r['date'] ?? ''}';

  @override
  void initState() {
    super.initState();
    index = widget.rows.length - 1;
    if (widget.hourly) {
      for (var i = 0; i < widget.rows.length; i++) {
        if (_total(widget.rows[i]) > _total(widget.rows[index])) index = i;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final current = rows[index];
    final colors = Theme.of(context).colorScheme;
    final accent = Theme.of(context).brightness == Brightness.light
        ? const Color(0xffdb8b42)
        : const Color(0xffffbe7a);
    final peak = rows.map(_total).reduce((a, b) => a > b ? a : b);
    final scale = peak > 0 ? 94 / peak : 0.0;
    final idle = colors.surfaceContainerHigh;
    Widget value(String name, int total, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 9, color: color),
        const SizedBox(width: 5),
        Text('$name ${_number(total)}', style: const TextStyle(fontSize: 13)),
      ],
    );
    if (peak == 0) {
      return Text(
        widget.hourly ? '暂无活跃记录' : '暂无每日用量',
        style: TextStyle(color: colors.onSurfaceVariant),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              _label(current),
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.hourly
                        ? '${_number(_total(current))} 个会话'
                        : '${_number(_total(current))} Token',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) {
            final step = (box.maxWidth / rows.length).clamp(
              widget.hourly ? 10.0 : 17.0,
              58.0,
            );
            return SizedBox(
              height: 126,
              child: ListView.builder(
                reverse: true,
                scrollDirection: Axis.horizontal,
                itemCount: rows.length,
                itemExtent: step,
                itemBuilder: (context, n) {
                  final i = rows.length - 1 - n;
                  final row = rows[i];
                  final selected = i == index;
                  final label = _label(row);
                  final shortLabel = widget.hourly
                      ? row['hour'].toString()
                      : label.split('-').last;
                  final visible =
                      step >= 32 || (widget.hourly ? i % 4 == 0 : n % 3 == 0);
                  final width = (step * .69).clamp(5.0, 28.0);
                  return Semantics(
                    button: true,
                    selected: selected,
                    label:
                        '$label ${_number(_total(row))} ${widget.hourly ? "个会话" : "Token"}',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => index = i),
                      child: Column(
                        children: [
                          Container(
                            alignment: Alignment.bottomCenter,
                            height: 102,
                            width: width,
                            decoration: BoxDecoration(
                              color: selected
                                  ? colors.primary.withValues(alpha: .13)
                                  : null,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_output(row) > 0)
                                    Container(
                                      height: _output(row) * scale,
                                      color: accent,
                                    ),
                                  if (_input(row) > 0)
                                    Container(
                                      height: _input(row) * scale,
                                      color: colors.primary,
                                    ),
                                  if (_total(row) == 0)
                                    Container(height: 2, color: idle),
                                ],
                              ),
                            ),
                          ),
                          if (visible)
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  shortLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: selected
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
        if (!widget.hourly) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              value('输入', _input(current), colors.primary),
              value('输出', _output(current), accent),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '缓存读取 ${_number(current['cache_read_tokens'])}  ·  预估 ${_money(current['cost'])}',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _ActivityStats extends StatelessWidget {
  const _ActivityStats(this.data);
  final Json data;
  @override
  Widget build(BuildContext context) {
    final week = _rows(data['activity_by_day']);
    final hours = _rows(data['activity_by_hour']);
    const names = {
      'Mon': '周一',
      'Tue': '周二',
      'Wed': '周三',
      'Thu': '周四',
      'Fri': '周五',
      'Sat': '周六',
      'Sun': '周日',
    };
    final colors = Theme.of(context).colorScheme;
    if (week.isEmpty && hours.isEmpty) return const SizedBox.shrink();
    return _StatCard(
      title: '活跃时段 · 会话数',
      child: Column(
        children: [
          if (week.isNotEmpty)
            Row(
              children: [
                for (final row in week)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          names[row['day']] ?? row['day'].toString(),
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 5),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _number(row['sessions']),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          if (hours.isNotEmpty) ...[
            if (week.isNotEmpty) const Divider(height: 28),
            _UsageChart(hours, hourly: true),
          ],
        ],
      ),
    );
  }
}

class _ModelStats extends StatelessWidget {
  const _ModelStats(this.rows);
  final List<Json> rows;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final sorted = rows.toList()
      ..sort(
        (a, b) => (_count(b['total_tokens']) ?? 0).compareTo(
          _count(a['total_tokens']) ?? 0,
        ),
      );
    final maxTokens = _count(sorted.firstOrNull?['total_tokens']) ?? 0;
    return _StatCard(
      title: '模型用量排行',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sorted.isEmpty) const Text('暂无模型记录'),
          for (final row in sorted)
            Theme(
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                title: Text(
                  row['model']?.toString() ?? '未知模型',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 6),
                    if (maxTokens > 0)
                      LinearProgressIndicator(
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(3),
                        value: (_count(row['total_tokens']) ?? 0) / maxTokens,
                        backgroundColor: colors.surfaceContainerHigh,
                      ),
                    const SizedBox(height: 5),
                    Text(
                      '${_number(row['total_tokens'])} Token  ·  ${_money(row['cost'])}',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '输入 ${_number(row['input_tokens'])}  ·  输出 ${_number(row['output_tokens'])}',
                  ),
                  Text(
                    '${_number(row['sessions'])} 个会话  ·  缓存命中率 ${_percent(row['cache_hit_percent'])}',
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SkillStats extends StatelessWidget {
  const _SkillStats(this.data);
  final Json data;
  @override
  Widget build(BuildContext context) {
    final usage = data['usage'];
    if (usage is! Json) return const SizedBox.shrink();
    final rows = usage.entries.where((r) => r.value is Json).toList();
    int uses(MapEntry<String, dynamic> row) =>
        _count(row.value['use_count']) ?? 0;
    rows.sort((a, b) => uses(b).compareTo(uses(a)));
    return _StatCard(
      title: '技能统计 · 全部时间',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '共 ${_number(data['total_invocations'])} 次操作，使用 ${_number(data['unique_skills_used'])} 种技能',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
          for (final item in rows.take(10))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                item.key,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                '查看 ${_number(item.value['view_count'])}  ·  修改 ${_number(item.value['patch_count'])}',
              ),
              trailing: Text('调用 ${_number(uses(item))} 次'),
            ),
        ],
      ),
    );
  }
}
