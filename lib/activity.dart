part of 'chat_controller.dart';

String _safe(dynamic value) {
  if (value == null) return '';
  final s = String.fromCharCodes(value.toString().runes.take(3000));
  if (RegExp(
    r'password|passwd|authorization|bearer\s|cookie|api[_-]?key|token\b|secret|private key|sk-[\w-]{8}|https?://[^/\s]+@|密码|密钥|--?p\s+\S|[a-z0-9_+/=-]{36,}',
    caseSensitive: false,
  ).hasMatch(s)) {
    return '已隐藏可能包含凭据的内容';
  }
  return s.trim();
}

class ToolStep {
  ToolStep(Json p)
    : id = p['id']?.toString(),
      name = p['summary'] != null ? '思考摘要' : _safe(p['name']) {
    dynamic a = p['args'];
    if (a is String) {
      try {
        a = jsonDecode(a);
      } on FormatException {
        /* plain text */
      }
    }
    args = _safe(
      p['summary'] ??
          (a is Map
              ? a.entries.map((e) => '${e.key}: ${e.value}').join('\n')
              : a),
    );
    if (args.isEmpty) args = _safe(p['preview']);
    update(p);
  }
  final String? id;
  final String name;
  String args = '', output = '';
  bool done = false, failed = false;
  double? seconds;
  void update(Json p) {
    done = p['done'] == true;
    failed = p['is_error'] == true;
    seconds = double.tryParse('${p['duration']}');
    output = _safe(p['output']);
  }

  String get label =>
      const {
        'terminal': '执行命令',
        'skill_view': '查看技能',
        'skill_manage': '管理技能',
        'read_file': '读取文件',
        'write_file': '写入文件',
        'patch': '修改文件',
        'web_search': '搜索网页',
        'web_extract': '读取网页',
        'search_files': '搜索文件',
      }[name] ??
      name;
}

class TurnTrace {
  final steps = <ToolStep>[];
  String question = '', stream = '';
  int ordinal = -1;
  DateTime? started, ended;
  void finish() {
    ended ??= DateTime.now();
  }

  void add(Json p, {bool historical = false}) {
    final item = ToolStep(p);
    if (item.name.isEmpty) return;
    if (item.done && !historical && item.name != '思考摘要') {
      final open = steps.where(
        (s) =>
            !s.done &&
            s.name == item.name &&
            (item.id == null || s.id == item.id),
      );
      final match =
          open.where((s) => s.args == item.args).firstOrNull ??
          open.firstOrNull;
      if (match != null) {
        match.update(p);
        return;
      }
    }
    if (steps.length < 80) steps.add(item);
  }

  void merge(TurnTrace history) {
    final remaining = steps.toList();
    for (final h in history.steps) {
      final s = remaining
          .where(
            (s) =>
                s.name == h.name &&
                (s.id == null || s.id == h.id) &&
                s.args == h.args,
          )
          .firstOrNull;
      if (s == null) {
        if (steps.length < 80) steps.add(h);
        continue;
      }
      remaining.remove(s);
      if (h.output.isNotEmpty) s.output = h.output;
      s.done |= h.done;
      s.failed |= h.failed;
    }
  }
}
