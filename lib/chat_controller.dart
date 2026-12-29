import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'model_catalog.dart';

typedef Json = Map<String, dynamic>;

abstract interface class HermesApi {
  Future<Json> call(String op, [Json args = const {}]);
  Stream<Json> get events;
}

const imageByteLimit = 12 * 1024 * 1024;

bool localImagePath(String path) =>
    path.length <= 4096 &&
    (path.startsWith('/') || RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path)) &&
    !path.startsWith('//') &&
    !RegExp(r'[\x00-\x1f\x7f]|[\\/]\.\.([\\/]|$)').hasMatch(path) &&
    RegExp(r'\.(png|jpe?g|webp|gif|bmp)$', caseSensitive: false).hasMatch(path);

class ChatMessage {
  const ChatMessage(this.role, this.text, [this.snapshots = const {}]);
  final Json snapshots;
  final String role;
  final String text;
}

class ChatSession {
  const ChatSession(this.id, this.title);
  final String id;
  final String title;
}

class ChatController extends ChangeNotifier {
  ChatController(HermesApi api, this.serverLabel, {this.endpoint})
    : _api = api {
    _subscription = api.events.listen(_event);
  }
  ChatController.demoMode()
    : _api = null,
      endpoint = null,
      serverLabel = '本地演示';
  final HermesApi? _api;
  final Uri? endpoint;
  final String serverLabel;
  bool get demo => _api == null;
  StreamSubscription<Json>? _subscription;
  final _random = Random.secure();
  final Map<String, List<ChatMessage>> _samples = {};
  List<ChatMessage> messages = [];
  List<ChatSession> sessions = [];
  String? activeId;
  String title = '新对话';
  String? error;
  String? status;
  String? _stream;
  String? _stopping;
  String? _profile;
  ModelCatalog? catalog;
  ModelMemory? _memory;
  ModelChoice? _preferred;
  ModelChoice? _sessionModel;
  SessionUsage usage = const SessionUsage();
  ModelChoice? get currentModel {
    final active = activeId == null ? _preferred : _sessionModel;
    if (active == null) return activeId == null ? catalog?.fallback : null;
    return catalog?.resolve(active) ?? active;
  }

  bool get canChoose =>
      !demo && !busy && !streaming && !_readOnly && !_uncertain;
  bool loadingModels = false;
  String? modelWarning;
  int _modelEpoch = 0;
  Future<void>? _restoring;
  bool _readOnly = false;
  bool _uncertain = false;
  bool busy = false;
  bool get streaming => _stream != null;
  int? _settlingTicket;
  // A streamed path can be split across deltas. Its snapshot digest comes
  // only from the final session. Do not fetch an unversioned copy first.
  bool get awaitingReplySnapshot => streaming || _settlingTicket == _epoch;
  bool _disposed = false;
  int identityRevision = 0;
  int _epoch = 0;
  int _listEpoch = 0;
  Timer? _timer;
  Timer? _stopCheck;
  bool _current(int ticket) => !_disposed && ticket == _epoch;

  String _key() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<Uint8List> loadImage(String id, String path, String? snap) async {
    final identity = identityRevision;
    if (_disposed || _api == null || id != activeId || !localImagePath(path)) {
      throw '图片不可用';
    }
    final response = await _api.call('media', {
      'sessionId': id,
      'path': path,
      'snap': ?snap,
    });
    final bytes = response['bytes'];
    if (_disposed ||
        id != activeId ||
        identity != identityRevision ||
        bytes is! Uint8List ||
        bytes.isEmpty ||
        bytes.length > imageByteLimit) {
      throw '图片不可用';
    }
    return bytes;
  }

  void clearError() {
    error = null;
    _emit();
  }

  void _leaveStream() {
    _timer?.cancel();
    _stopCheck?.cancel();
    final previous = _stream;
    _stream = null;
    _stopping = null;
    if (previous != null && !demo) {
      unawaited(
        _api!
            .call('unwatch', {'streamId': previous})
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  void newChat() {
    if (busy) return;
    _epoch++;
    _leaveStream();
    messages = [];
    activeId = null;
    _sessionModel = null;
    usage = const SessionUsage();
    title = '新对话';
    error = status = null;
    _readOnly = _uncertain = false;
    _emit();
  }

  void suspend() {
    if (busy && activeId != null) _uncertain = true;
    _epoch++;
    _listEpoch++;
    _modelEpoch++;
    loadingModels = false;
    busy = false;
    _leaveStream();
  }

  void clearIdentity() {
    identityRevision++;
    suspend();
    sessions = [];
    _profile = null;
    _memory = null;
    _preferred = null;
    catalog = null;
    modelWarning = null;
    newChat();
  }

  @override
  void dispose() {
    _disposed = true;
    suspend();
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> refreshSessions() async {
    if (demo || _disposed) return;
    final ticket = ++_listEpoch;
    try {
      final reply = await _api!.call('list');
      if (_disposed || ticket != _listEpoch) return;
      final profile = reply['activeProfile'] as String?;
      if ((_memory != null || _profile != null) && profile != _profile) {
        clearIdentity();
      }
      _profile = profile;
      if (endpoint != null) {
        if (_memory == null) {
          final memory = _memory = ModelMemory(endpoint!, profile);
          _restoring = _restoreModel(memory);
        }
        if (catalog == null) unawaited(refreshModels());
      }
      sessions = [
        for (final row in reply['sessions'] as List)
          ChatSession(row['id'], row['title']),
      ];
    } catch (e) {
      if (_disposed || ticket != _listEpoch) return;
      error = e.toString();
    }
    _emit();
  }

  Future<void> _restoreModel(ModelMemory memory) async {
    try {
      final last = await memory.read();
      if (!_disposed &&
          memory == _memory &&
          _preferred == null &&
          last != null) {
        _preferred = last;
        _emit();
      }
    } catch (_) {
      // A broken preference must not prevent the user from connecting.
    }
  }

  Future<void> refreshModels() async {
    if (demo || _disposed || loadingModels) return;
    final ticket = ++_modelEpoch;
    bool valid() => !_disposed && ticket == _modelEpoch;
    loadingModels = true;
    modelWarning = null;
    _emit();
    try {
      final data = await _api!.call('models');
      if (!valid()) return;
      final base = ModelCatalog.parse(data);
      catalog = base;
      _emit();
      if (base.active.isNotEmpty) {
        try {
          final live = await _api.call('live', {'provider': base.active});
          if (!valid()) return;
          if (live['models'] is List) {
            catalog = ModelCatalog.parse(data, live: live['models']);
          }
        } catch (_) {
          if (valid()) modelWarning = '实时列表暂不可用，当前显示 WebUI 已返回的模型。';
        }
      }
      if (valid() && catalog!.choices.isEmpty) {
        modelWarning = '服务器没有返回可选模型，请检查 WebUI 配置。';
      }
    } catch (_) {
      if (valid()) modelWarning = '无法刷新模型，请检查服务器后重试。';
    } finally {
      if (valid()) {
        loadingModels = false;
        _emit();
      }
    }
  }

  Future<void> chooseModel(ModelChoice choice) async {
    if (!canChoose || _disposed || catalog?.resolve(choice) == null) return;
    final ticket = ++_epoch;
    final id = activeId;
    busy = true;
    error = null;
    _emit();
    try {
      if (id != null) {
        final data = await _api!.call('setModel', {
          'sessionId': id,
          ...choice.route,
        });
        if (!_current(ticket)) return;
        final returned = ModelChoice.fromSession(data);
        if (data['id'] != id ||
            returned == null ||
            !(catalog?.resolve(returned) ?? returned).same(choice)) {
          throw '未确认模型切换';
        }
        _sessionModel = returned;
      }
      _preferred = choice;
      try {
        await _memory?.write(choice);
      } catch (_) {
        if (_current(ticket)) error = '已切换模型，但无法记住下次选择。';
      }
    } catch (_) {
      if (_current(ticket)) {
        _uncertain = id != null;
        error = '服务器未确认模型切换，请刷新会话后重试。';
      }
    } finally {
      if (_current(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<void> refresh() async {
    if (busy || demo) return;
    final id = activeId;
    clearError();
    await refreshSessions();
    if (!_disposed && !busy && id != null && activeId == id) {
      await selectSession(id);
    }
  }

  Future<void> selectSession(String id) async {
    if (busy || _disposed) return;
    final ticket = ++_epoch;
    _leaveStream();
    busy = true;
    error = status = null;
    _emit();
    try {
      if (demo) {
        messages = [...?_samples[id]];
        title = sessions.firstWhere((s) => s.id == id).title;
        activeId = id;
      } else {
        await _load(id, ticket);
      }
    } catch (e) {
      if (_current(ticket)) {
        error = e.toString();
        _uncertain = activeId != null;
      }
    } finally {
      if (_current(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<void> _load(String id, int ticket, {bool resume = true}) async {
    final data = await _api!.call('load', {'sessionId': id});
    if (!_current(ticket)) return;
    final loaded = [
      for (final msg in data['messages'] as List)
        ChatMessage(
          msg['role'],
          msg['text'],
          msg['snapshots'] is Json ? msg['snapshots'] : const {},
        ),
    ];
    activeId = data['id'];
    _sessionModel = ModelChoice.fromSession(data);
    usage = SessionUsage.fromSession(data);
    messages = loaded;
    title = data['title'];
    _readOnly = data['readOnly'] == true;
    _uncertain = false;
    status = _readOnly
        ? '只读会话，请在 WebUI 查看'
        : data['truncated'] == true
        ? '仅显示最近的消息，完整记录请打开 WebUI'
        : null;
    final stream = data['streamId'] as String?;
    if (stream != null && resume) {
      await _watch(stream, ticket);
    } else if (stream != null) {
      _uncertain = true;
      status = '任务可能还在进行，请刷新查看进度';
    }
  }

  Future<void> _watch(String stream, int ticket) async {
    _stream = stream;
    status = '正在生成…';
    _emit();
    try {
      await _api!.call('watch', {'sessionId': activeId, 'streamId': stream});
    } catch (_) {
      if (_current(ticket)) {
        _leaveStream();
        _uncertain = true;
        status = null;
      }
      rethrow;
    }
  }

  Future<void> send(String text) async {
    text = text.trim();
    if (_disposed || text.isEmpty || busy || streaming) return;
    if (_readOnly || _uncertain) {
      error = _readOnly ? '此会话只读，请新建对话。' : '上次发送结果未确认，请先刷新会话。';
      _emit();
      return;
    }
    if (demo) {
      _sample(text);
      return;
    }
    final ticket = ++_epoch;
    busy = true;
    error = null;
    status = '正在发送…';
    _emit();
    var posted = false;
    try {
      if (activeId == null) {
        if (_restoring != null) await _restoring;
        if (!_current(ticket)) return;
        final selected = _preferred;
        if (selected != null &&
            catalog != null &&
            catalog!.resolve(selected) == null &&
            !loadingModels) {
          throw '已记住的模型当前不可用，请重新选择模型。';
        }
        final created = await _api!.call('new', selected?.route ?? const {});
        if (!_current(ticket)) return;
        activeId = created['id'];
        final confirmed = ModelChoice.fromSession(created);
        _sessionModel = confirmed ?? selected;
        usage = SessionUsage.fromSession(created);
        title = String.fromCharCodes(text.runes.take(26));
        sessions = [ChatSession(activeId!, title), ...sessions];
        if (selected != null &&
            confirmed != null &&
            !(catalog?.resolve(confirmed) ?? confirmed).same(selected)) {
          throw '服务器采用了其他模型，消息未发送。请核对模型后再发送。';
        }
      }
      messages = [...messages, ChatMessage('user', text)];
      _emit();
      posted = true;
      final data = await _api!.call('send', {
        'sessionId': activeId,
        'text': text,
        'key': 'go-${_key()}',
        ...?_sessionModel?.route,
      });
      if (!_current(ticket)) return;
      await _watch(data['streamId'], ticket);
    } catch (e) {
      if (_current(ticket)) {
        _uncertain = posted;
        status = null;
        error = posted ? '$e 请先刷新核对发送结果。' : e.toString();
      }
    } finally {
      if (_current(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  void _event(Json event) {
    if (_disposed || _stream == null || event['streamId'] != _stream) return;
    final text = event['text'] as String? ?? '';
    switch (event['event']) {
      case 'delta':
        status = null;
        if (messages.isNotEmpty && messages.last.role == 'assistant') {
          messages.last = ChatMessage('assistant', messages.last.text + text);
        } else {
          messages.add(ChatMessage('assistant', text));
        }
      case 'status':
        status = text;
      case 'done':
      case 'error':
        final failed = event['event'] == 'error';
        final id = event['sessionId'] as String? ?? activeId;
        _stream = null;
        _stopping = null;
        _stopCheck?.cancel();
        status = null;
        if (id != null) {
          unawaited(_settle(id, failed ? text : null));
          return;
        }
    }
    _emit();
  }

  Future<void> _settle(String id, String? problem) async {
    final ticket = ++_epoch;
    _settlingTicket = ticket;
    busy = true;
    error = problem;
    _emit();
    try {
      await _load(id, ticket, resume: false);
      if (_current(ticket)) unawaited(refreshSessions());
    } catch (e) {
      if (_current(ticket)) {
        _uncertain = true;
        error = '回复未同步，请刷新。$e';
      }
    } finally {
      if (_current(ticket)) {
        _settlingTicket = null;
        busy = false;
        _emit();
      }
    }
  }

  Future<void> stop() async {
    final stream = _stream;
    if (stream == null || _disposed || _stopping == stream) return;
    if (demo) {
      _leaveStream();
      status = null;
      _emit();
      return;
    }
    _stopping = stream;
    status = '正在停止…';
    _emit();
    try {
      await _api!.call('stop', {'streamId': stream, 'sessionId': activeId});
      if (stream != _stream || _disposed) return;
      _stopCheck?.cancel();
      _stopCheck = Timer(const Duration(seconds: 3), () {
        if (!_disposed && stream == _stream) unawaited(refresh());
      });
    } catch (e) {
      if (_stream == stream && !_disposed) {
        _stopping = null;
        error = e.toString();
        status = null;
        _emit();
      }
    }
  }

  void _sample(String text) {
    error = status = null;
    if (activeId == null) {
      activeId = _key();
      title = String.fromCharCodes(text.runes.take(24));
      sessions = [ChatSession(activeId!, title), ...sessions];
    }
    final reply = text.toLowerCase().contains('dart')
        ? '一个小小的 Dart 示例：\n\n```dart\nvoid main() {\n  print("你好，Hermes Go");\n}\n```\n\n试试长按复制这条消息。'
        : text.contains('工作') || text.contains('安排')
        ? '可以把今天分成三个时间段。\n\n1. **上午**　专注完成最重要的一件事。\n2. **下午**　处理沟通和协作。\n3. **下班前**　复盘进度，记录明天的第一步。'
        : '你好，我是 **Hermes Go**。\n\n这里是离线演示，回复来自预置示例。你可以试试停止生成、打开历史记录或新建对话。\n\n连接你的 Hermes WebUI 后，就能与服务器上的模型聊天。';
    _stream = _key();
    final units = reply.runes.toList();
    messages = [
      ...messages,
      ChatMessage('user', text),
      const ChatMessage('assistant', ''),
    ];
    _samples[activeId!] = messages;
    _emit();
    var n = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 32), (timer) {
      n = min(n + 2, units.length);
      messages.last = ChatMessage(
        'assistant',
        String.fromCharCodes(units.take(n)),
      );
      if (n == units.length) {
        timer.cancel();
        _stream = null;
      }
      _emit();
    });
  }
}
