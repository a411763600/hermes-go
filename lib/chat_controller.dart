import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'model_catalog.dart';

part 'activity.dart';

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

bool voiceFile(String name) =>
    RegExp(r'^go-voice-[0-9]+-[0-9]+\.m4a$').hasMatch(name);

class PendingFile {
  PendingFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
  Json? uploaded;
  String? session;
}

class ChatMessage {
  const ChatMessage(
    this.role,
    this.text, [
    this.snapshots = const {},
    this.files = const [],
  ]);
  final List<String> files;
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
  final traces = Expando<TurnTrace>();
  final _recent = <String, TurnTrace>{};
  TurnTrace? currentTrace;
  String? _prefix;
  String _replay = '';
  void _bind(TurnTrace trace) {
    final index = messages.lastIndexWhere((m) => m.role == 'user');
    if (index < 0) return;
    traces[messages[index]] = trace;
    currentTrace = trace;
    _prefix = index < messages.length - 1 && messages.last.role == 'assistant'
        ? messages.last.text
        : null;
    _replay = '';
  }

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
  int _connectionEpoch = 0;
  final _pendingPosts = <String, Future<Json>>{};
  final _running = <String>{};
  final _draftKeys = <String, Object>{};
  Object _blankDraft = Object();
  Object get draftKey =>
      activeId == null ? _blankDraft : _draftKeys[activeId] ?? activeId!;
  bool generating(String id) =>
      _running.contains(id) ||
      _pendingPosts.containsKey(id) ||
      (activeId == id && streaming);

  Future<Json> voiceCapability() => _api!.call('voiceCapability');
  Future<Json> transcribe(List<int> audio) =>
      _api!.call('transcribe', {'audio': base64Encode(audio)});
  Future<Json> insights(Json range) => _api!.call('insights', range);
  Future<Json> skillUsage() => _api!.call('skills');
  final _sampleTimers = <String, Timer>{};
  final _backgroundFailures = <String>{};
  bool needsReview(String id) => _backgroundFailures.contains(id);
  Timer? _stopCheck;
  bool _current(int ticket) => !_disposed && ticket == _epoch;

  String _key() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<Uint8List> voiceBytes(String name) async {
    final id = activeId;
    if (id == null || !voiceFile(name)) throw '语音不可用';
    final data = await _api!.call('media', {
      'sessionId': id,
      'path': name,
      'voice': true,
    });
    if (activeId != id) throw '会话已切换';
    return data['bytes'] as Uint8List;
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
    _stopCheck?.cancel();
    final previous = _stream;
    currentTrace = null;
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
    if (_disposed) return;
    if (busy && activeId == null) _blankDraft = Object();
    busy = false;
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
    _connectionEpoch++;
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
    _running.clear();
    _recent.clear();
    _backgroundFailures.clear();
    _pendingPosts.clear();
    _draftKeys.clear();
    _blankDraft = Object();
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
    for (final timer in _sampleTimers.values) {
      timer.cancel();
    }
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
      final rows = (reply['sessions'] as List).whereType<Json>();
      final ids = rows.map((s) => s['id']).toSet();
      sessions = [
        for (final session in sessions)
          if (!ids.contains(session.id) && generating(session.id)) session,
        for (final row in rows) ChatSession(row['id'], row['title']),
      ];
      _running
        ..clear()
        ..addAll(
          rows.where((s) => s['running'] == true).map((s) => s['id'] as String),
        );
      if (streaming && activeId != null) _running.add(activeId!);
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
    if (_disposed) return;
    final ticket = ++_epoch;
    _leaveStream();
    if (id != activeId) {
      if (busy && activeId == null) _blankDraft = Object();
      activeId = id;
      title = sessions.where((s) => s.id == id).firstOrNull?.title ?? '加载中…';
      messages = [];
      usage = const SessionUsage();
      _sessionModel = null;
      _readOnly = false;
      _uncertain = true;
    }
    busy = true;
    error = status = null;
    _emit();
    try {
      if (demo) {
        messages = _samples[id] ?? [];
        _stream = _sampleTimers.containsKey(id) ? id : null;
        title = sessions.firstWhere((s) => s.id == id).title;
        activeId = id;
      } else {
        // Wait only for this conversation's pending POST before reloading it.
        final pending = _pendingPosts[id];
        if (pending != null) {
          try {
            await pending;
          } catch (_) {
            /* Reconcile from the server below. */
          }
          if (!_current(ticket)) return;
        }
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
          [
            if (msg['files'] is List)
              for (final f in (msg['files'] as List).take(20))
                if (f is String)
                  f
                else if (f is Map && f['name'] is String)
                  f['name'] as String,
          ],
        ),
    ];
    if (_settlingTicket == ticket &&
        activeId != null &&
        data['id'] != activeId) {
      _draftKeys[data['id'] as String] = draftKey;
      _draftKeys[activeId!] = Object();
    }
    activeId = data['id'];
    if (_backgroundFailures.remove(id)) {
      error = '上次发送未确认，请核对当前记录。';
    }
    _sessionModel = ModelChoice.fromSession(data);
    usage = SessionUsage.fromSession(data);
    messages = loaded;
    final lastUser = loaded.lastIndexWhere((m) => m.role == 'user');
    for (var i = 0; i < loaded.length; i++) {
      if (loaded[i].role != 'user') continue;
      final history = TurnTrace();
      final steps = data['messages'][i]['steps'];
      if (steps is List) {
        for (final step in steps.whereType<Json>()) {
          history.add(step, historical: true);
        }
      }
      if (i == lastUser && data['streamId'] == null) {
        final recent = _recent[id];
        if (recent != null &&
            recent.question == loaded[i].text &&
            recent.ordinal == i) {
          recent.finish();
          recent.merge(history);
          traces[loaded[i]] = recent;
          continue;
        }
      }
      if (history.steps.isNotEmpty) traces[loaded[i]] = history;
    }
    title = data['title'];
    _readOnly = data['readOnly'] == true;
    _uncertain = false;
    status = _readOnly
        ? '只读会话，请在 WebUI 查看'
        : data['truncated'] == true
        ? '仅显示最近的消息，完整记录请打开 WebUI'
        : null;
    final stream = data['streamId'] as String?;
    if (stream == null) {
      _running.remove(id);
    } else {
      _running.add(id);
    }
    if (stream != null && resume) {
      await _watch(stream, ticket);
    } else if (stream != null) {
      _uncertain = true;
      status = '任务可能还在进行，请刷新查看进度';
    }
  }

  Future<void> _watch(String stream, int ticket) async {
    _stream = stream;
    final i = messages.lastIndexWhere((m) => m.role == 'user');
    if (i >= 0) {
      final previous = _recent.remove(activeId);
      final trace = TurnTrace()
        ..question = messages[i].text
        ..ordinal = i
        ..stream = stream
        ..started = previous?.stream == stream
            ? previous?.started
            : DateTime.now();
      _recent[activeId!] = trace;
      if (_recent.length > 24) _recent.remove(_recent.keys.first);
      _bind(trace);
    }
    _running.add(activeId!);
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

  Future<void> send(
    String text, {
    List<PendingFile> files = const [],
    void Function(Object key)? onUnsent,
  }) async {
    text = text.trim();
    if (_disposed || text.isEmpty || busy || streaming) return;
    if (_readOnly || _uncertain) {
      onUnsent?.call(draftKey);
      error = _readOnly ? '此会话只读，请新建对话。' : '上次发送结果未确认，请先刷新会话。';
      _emit();
      return;
    }
    if (demo) {
      _sample(text);
      return;
    }
    final ticket = ++_epoch;
    final connection = _connectionEpoch;
    final draft = _blankDraft;
    var id = activeId;
    var model = _sessionModel;
    final preference = _preferred;
    busy = true;
    error = null;
    status = '正在发送…';
    _emit();
    var posted = false;
    try {
      if (id == null) {
        if (_restoring != null) await _restoring;
        if (connection != _connectionEpoch) return;
        final selected = preference ?? _preferred;
        if (selected != null &&
            catalog != null &&
            catalog!.resolve(selected) == null &&
            !loadingModels) {
          throw '已记住的模型当前不可用，请重新选择模型。';
        }
        final created = await _api!.call('new', selected?.route ?? const {});
        if (connection != _connectionEpoch) return;
        id = created['id'] as String;
        final confirmed = ModelChoice.fromSession(created);
        model = confirmed ?? selected;
        final label = String.fromCharCodes(text.runes.take(26));
        _draftKeys[id] = draft;
        if (_blankDraft == draft) _blankDraft = Object();
        sessions = [
          ChatSession(id, label),
          ...sessions.where((s) => s.id != id),
        ];
        if (_current(ticket)) {
          activeId = id;
          _sessionModel = model;
          usage = SessionUsage.fromSession(created);
          title = label;
        }
        if (selected != null &&
            confirmed != null &&
            !(catalog?.resolve(confirmed) ?? confirmed).same(selected)) {
          throw '服务器采用了其他模型，消息未发送。请核对模型后再发送。';
        }
      }
      final attachments = <Json>[];
      for (final f in files) {
        if (!_current(ticket) || connection != _connectionEpoch) {
          throw '会话已切换，上传已停止。';
        }
        status = '上传附件 ${attachments.length + 1}/${files.length} · ${f.name}';
        _emit();
        if (f.session != id || f.uploaded == null) {
          final uploaded = await _api!.call('upload', {
            'name': f.name,
            'audio': base64Encode(f.bytes),
            'sessionId': id,
          });
          if (uploaded['filename'] is! String || uploaded['path'] is! String) {
            throw '上传失败，请重试。';
          }
          f.session = id;
          f.uploaded = {
            'name': uploaded['filename'],
            'path': uploaded['path'],
            'size': uploaded['size'],
            'mime': uploaded['mime'],
            'is_image': uploaded['is_image'] == true,
          };
        }
        attachments.add(f.uploaded!);
      }
      if (files.isNotEmpty &&
          (!_current(ticket) || connection != _connectionEpoch)) {
        throw '会话已切换，附件未发送。';
      }
      if (_current(ticket)) {
        messages = [
          ...messages,
          ChatMessage('user', text, const {}, [
            for (final a in attachments) a['name'] as String,
          ]),
        ];
      }
      posted = true;
      final post = _api!.call('send', {
        'sessionId': id,
        'text': text,
        if (attachments.isNotEmpty) 'attachments': attachments,
        'key': 'go-${_key()}',
        ...?model?.route,
      });
      _pendingPosts[id] = post;
      _emit();
      final Json data;
      try {
        data = await post;
      } finally {
        if (_pendingPosts[id] == post) _pendingPosts.remove(id);
      }
      if (connection != _connectionEpoch) return;
      _running.add(id);
      if (!_current(ticket)) {
        _emit();
        unawaited(refreshSessions());
        return;
      }
      await _watch(data['streamId'], ticket);
    } catch (e) {
      if (_current(ticket)) {
        _uncertain = posted;
        status = null;
        error = posted ? '$e 请先刷新核对发送结果。' : e.toString();
      } else if (connection == _connectionEpoch) {
        if (id != null) {
          _backgroundFailures.add(id);
        } else {
          if (activeId != null) _blankDraft = draft;
          error = '新对话未能发送，请检查连接。';
        }
        _emit();
      }
      if (!posted && connection == _connectionEpoch) {
        onUnsent?.call(id == null ? draft : _draftKeys[id] ?? id);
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
      case 'activity':
        try {
          final item = jsonDecode(text);
          if (item is Json) currentTrace?.add(item);
        } on FormatException {
          return;
        }
        final step = currentTrace?.steps.where((s) => !s.done).lastOrNull;
        status = step == null ? null : '正在${step.label}…';
      case 'delta':
        status = null;
        if (_prefix != null) {
          _replay += text;
          final prefix = _prefix!;
          if (prefix.startsWith(_replay) && prefix != _replay) return;
          messages.last = ChatMessage(
            'assistant',
            _replay.startsWith(prefix) ? _replay : prefix + _replay,
          );
          _prefix = null;
          _replay = '';
          _emit();
          return;
        }
        if (messages.isNotEmpty && messages.last.role == 'assistant') {
          messages.last = ChatMessage('assistant', messages.last.text + text);
        } else {
          messages.add(ChatMessage('assistant', text));
        }
      case 'status':
        status = text;
      case 'done':
      case 'error':
        currentTrace?.finish();
        currentTrace = null;
        final failed = event['event'] == 'error';
        final id = event['sessionId'] as String? ?? activeId;
        _running.remove(activeId);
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
      _sampleTimers.remove(activeId)?.cancel();
      _running.remove(activeId);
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
      _draftKeys[activeId!] = _blankDraft;
      _blankDraft = Object();
      title = String.fromCharCodes(text.runes.take(24));
      sessions = [ChatSession(activeId!, title), ...sessions];
    }
    final reply = text.toLowerCase().contains('dart')
        ? '一个小小的 Dart 示例：\n\n```dart\nvoid main() {\n  print("你好，Hermes Go");\n}\n```\n\n试试长按复制这条消息。'
        : text.contains('工作') || text.contains('安排')
        ? '可以把今天分成三个时间段。\n\n1. **上午**　专注完成最重要的一件事。\n2. **下午**　处理沟通和协作。\n3. **下班前**　复盘进度，记录明天的第一步。'
        : '你好，我是 **Hermes Go**。\n\n这里是离线演示，回复来自预置示例。你可以试试停止生成、打开历史记录或新建对话。\n\n连接你的 Hermes WebUI 后，就能与服务器上的模型聊天。';
    final id = activeId!;
    _stream = id;
    _running.add(id);
    final units = reply.runes.toList();
    messages = [
      ...messages,
      ChatMessage('user', text),
      const ChatMessage('assistant', ''),
    ];
    final transcript = _samples[id] = messages;
    _emit();
    var n = 0;
    _sampleTimers[id] = Timer.periodic(const Duration(milliseconds: 32), (
      timer,
    ) {
      n = min(n + 2, units.length);
      transcript.last = ChatMessage(
        'assistant',
        String.fromCharCodes(units.take(n)),
      );
      if (n == units.length) {
        timer.cancel();
        _sampleTimers.remove(id);
        _running.remove(id);
        if (activeId == id) _stream = null;
      }
      _emit();
    });
  }
}
