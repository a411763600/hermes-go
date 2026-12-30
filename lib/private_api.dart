import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'chat_controller.dart';

class VoiceBody extends UnmodifiableMapView<String, dynamic> {
  VoiceBody(this.audio, {this.session, this.name = 'voice.m4a'})
    : super(const {});
  final String? session;
  final String name;
  final Uint8List audio;
  static const boundary = 'hermesGoVoice8a36eea2c512';
  Uint8List encode() =>
      (BytesBuilder()
            ..add(
              utf8.encode(
                '${session == null ? '' : '--$boundary\r\nContent-Disposition: form-data; name="session_id"\r\n\r\n$session\r\n'}--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$name"\r\nContent-Type: ${session == null ? "audio/mp4" : "application/octet-stream"}\r\n\r\n',
              ),
            )
            ..add(audio)
            ..add(ascii.encode('\r\n--$boundary--\r\n')))
          .takeBytes();
}

/// The transport sends this key in Idempotency-Key, not in the JSON payload.
class PrivateChatBody extends UnmodifiableMapView<String, dynamic> {
  PrivateChatBody(
    this.idempotencyKey,
    String sessionId,
    String message,
    Json route,
  ) : super({
        'session_id': sessionId,
        'message': message,
        'goal_continuation_id': '',
        ...route,
      });

  final String idempotencyKey;
}

const _invalid = 'WebUI 返回的数据格式异常，请刷新会话。';

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

String _id(Object? value) => _text(value) ?? (throw _invalid);

Json _route(Json args) => {
  if (_text(args['model']) != null) ...{
    'model': args['model'],
    'model_provider': _text(args['model_provider']),
  },
};

Json _details(Json row) => {
  ..._route(row),
  for (final field in const [
    'input_tokens',
    'output_tokens',
    'total_tokens',
    'cache_read_tokens',
    'cache_write_tokens',
  ])
    if (row[field] is num || row[field] is String) field: row[field],
};

Json _summary(Json row) => {
  'id': _id(row['session_id']),
  'title': _text(row['display_title']) ?? _text(row['title']) ?? '新对话',
};

String _messageText(Json row) {
  final content = row['content'];
  if (_text(content) != null) return content;
  if (content is List) {
    final out = StringBuffer();
    for (final part in content) {
      if (part is String) {
        out.write(part);
      } else if (part is Json &&
          const {'text', 'input_text', 'output_text'}.contains(part['type'])) {
        out.write(_text(part['text']) ?? _text(part['content']) ?? '');
      }
    }
    final result = _text(out.toString());
    if (result != null) return result;
  }
  final anchor = row['_anchor_activity_scene'];
  return anchor is Json ? _text(anchor['final_answer']) ?? '' : '';
}

// Follow the WebUI's visible transcript projection. Do not turn tool results,
// internal delegation wakes or reasoning into ordinary user messages.
List<Json> _transcript(Json session) {
  final rows = session['messages'];
  if (rows is! List) throw _invalid;
  final messages = <Json>[];
  final pending = _text(session['pending_user_message'])?.trim();
  var present = false;
  Json? turn;
  for (final row in rows.whereType<Json>()) {
    final role = row['role'];
    if (turn != null && role == 'assistant' && row['tool_calls'] is List) {
      for (final call in (row['tool_calls'] as List).whereType<Json>().take(
        80,
      )) {
        final fn = call['function'];
        if (fn is Json && fn['name'] is String) {
          ((turn['steps'] ??= <Json>[]) as List).add({
            'id': call['id'],
            'name': fn['name'],
            'args': fn['arguments'],
          });
        }
      }
    }
    if (role == 'tool' &&
        row['tool_call_id'] != null &&
        turn?['steps'] is List) {
      for (final s in turn!['steps'] as List) {
        if (s['id'] == row['tool_call_id']) {
          s['done'] = true;
          s['is_error'] = row['is_error'];
          s['output'] = String.fromCharCodes(
            _messageText(row).runes.take(3000),
          );
        }
      }
    }
    if ((role != 'user' && role != 'assistant') ||
        row['_source'] == 'delegation_wakeup' ||
        row['recovery_control'] == true) {
      continue;
    }
    var text = _messageText(row);
    if (_hiddenMessage.hasMatch(text)) continue;
    if (role == 'user' &&
        row['_active_turn_user'] == true &&
        text.trim() == pending) {
      present = true;
    }
    if (text.trim().isEmpty) {
      if (row['attachments'] case List attachments
          when attachments.isNotEmpty) {
        text = '［附件，请在 WebUI 查看］';
      } else {
        continue;
      }
    }
    messages.add({
      'role': role,
      if (role == 'user' && row['attachments'] is List)
        'files': (row['attachments'] as List)
            .whereType<String>()
            .where(
              (n) =>
                  RegExp(r'^[^/\\\x00-\x1f]{1,230}\.[a-zA-Z0-9]{1,12}$')
                      .hasMatch(n),
            )
            .take(20)
            .toList(),
      'text': text,
      if (row['_media_snapshots'] is Json) 'snapshots': row['_media_snapshots'],
    });
    if (role == 'user') turn = messages.last;
  }
  if (pending != null &&
      _text(session['active_stream_id']) != null &&
      session['pending_user_source'] != 'delegation_wakeup' &&
      !present &&
      !(messages.isNotEmpty &&
          messages.last['role'] == 'user' &&
          messages.last['text'].trim() == pending)) {
    messages.add({'role': 'user', 'text': pending});
  }
  return messages;
}

final _hiddenMessage = RegExp(
  r'^\s*(?:\[?context compaction|\[your active task list was preserved across context compression\]'
  r'|the live worker stopped before this run finished\.?\s*$'
  r'|\[system:.*(?:continue exactly where you left off|do not retry the same tool call))',
  caseSensitive: false,
  dotAll: true,
);

/// Native equivalent of assets/hermes_bridge.js for the restricted chat view.
/// [request] owns TLS, the trusted server origin, cookies, CSRF and HTTP errors.
class PrivateApi implements HermesApi {
  PrivateApi(this.request);

  final Future<HttpClientResponse> Function(String path, Json? body) request;
  final _events = StreamController<Json>.broadcast(sync: true);
  _Watch? _active;
  bool _closed = false;

  @override
  Stream<Json> get events => _events.stream;

  Future<Json> _media(Json args) async {
    final path = _id(args['path']);
    final voice = args['voice'] == true;
    if (voice ? !voiceFile(path) : !localImagePath(path)) throw _invalid;
    final uri = Uri(
      path: voice ? 'api/file/raw' : 'api/media',
      queryParameters: {
        'path': path,
        'session_id': _id(args['sessionId']),
        if (args['snap'] is String) 'snap': args['snap'] as String,
      },
    );
    final response = await request(uri.toString(), null);
    final type = response.headers.contentType?.mimeType;
    if (response.contentLength > imageByteLimit ||
        !const {
          'audio/mp4',
          'audio/x-m4a',
          'video/mp4',
          'image/png',
          'image/jpeg',
          'image/webp',
          'image/gif',
          'image/bmp',
          'application/octet-stream',
        }.contains(type)) {
      await response.listen(null).cancel();
      throw _invalid;
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 18))) {
      if (buffer.length + chunk.length > imageByteLimit) throw _invalid;
      buffer.add(chunk);
    }
    return {'bytes': buffer.takeBytes()};
  }

  Future<Json> _json(String path, [Json? body]) async {
    final response = await request(path, body);
    try {
      if (response.headers.contentType?.mimeType != 'application/json') {
        await response.listen(null).cancel();
        throw _invalid;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 18))) {
        if (bytes.length + chunk.length > 24 * 1024 * 1024) throw _invalid;
        bytes.add(chunk);
      }
      final value = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (value is! Json || value['error'] != null) throw _invalid;
      return value;
    } on TimeoutException {
      throw '读取 WebUI 响应超时，请刷新查看。';
    } catch (_) {
      throw _invalid;
    }
  }

  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    if (_closed) throw '连接已关闭。';
    switch (op) {
      case 'voiceCapability':
        return _json('api/transcribe/capability');
      case 'upload':
        return _json(
          'api/upload',
          VoiceBody(
            base64Decode(args['audio'] as String),
            name: _id(args['name']),
            session: _id(args['sessionId']),
          ),
        );
      case 'transcribe':
        return _json(
          'api/transcribe',
          VoiceBody(base64Decode(args['audio'] as String)),
        );
      case 'insights':
        final query = args['days'] is int
            ? {'days': args['days'].toString()}
            : {'start': _id(args['start']), 'end': _id(args['end'])};
        return _json(
          Uri(path: 'api/insights', queryParameters: query).toString(),
        );
      case 'skills':
        return _json('api/skills/usage');
      case 'media':
        return _media(args);
      case 'models':
        return _json('api/models');
      case 'live':
        final provider = Uri.encodeQueryComponent(_id(args['provider']));
        return _json('api/models/live?provider=$provider');
      case 'setModel':
        final id = _id(args['sessionId']);
        if (_route(args).isEmpty) throw _invalid;
        final session = (await _json('api/session/update', {
          'session_id': id,
          ..._route(args),
        }))['session'];
        if (session is! Json || session['session_id'] != id) throw _invalid;
        return {..._summary(session), ..._details(session)};
      case 'list':
        final result = await _json(
          'api/sessions?sidebar_source=webui&exclude_hidden=1',
        );
        final rows = result['sessions'];
        if (rows is! List) throw _invalid;
        return {
          'activeProfile': _text(result['active_profile']),
          'sessions': [
            for (final row in rows.whereType<Json>())
              if (_text(row['session_id']) != null &&
                  row['archived'] != true &&
                  row['hidden'] != true &&
                  row['is_cli_session'] != true)
                {
                  ..._summary(row),
                  if ((row['is_streaming'] ??
                          (_text(row['active_stream_id']) != null)) ==
                      true)
                    'running': true,
                },
          ],
        };
      case 'new':
        final session = (await _json(
          'api/session/new',
          _route(args),
        ))['session'];
        if (session is! Json) throw _invalid;
        return {..._summary(session), ..._details(session)};
      case 'load':
        final id = _id(args['sessionId']);
        final encoded = Uri.encodeQueryComponent(id);
        final data = await _json(
          'api/session?session_id=$encoded'
          '&messages=1&resolve_model=0&msg_limit=100',
        );
        final session = data['session'];
        if (session is! Json || session['session_id'] != id) throw _invalid;
        return {
          ..._summary(session),
          ..._details(session),
          'messages': _transcript(session),
          'activeProfile': _text(session['profile']),
          'streamId': _text(session['active_stream_id']),
          'truncated': session['_messages_truncated'] == true,
          'readOnly':
              session['read_only'] == true ||
              _text(session['chat_read_only_reason']) != null,
        };
      case 'send':
        final id = _id(args['sessionId']);
        final key = _id(args['key']);
        if (key.length > 200 || key.codeUnits.any((c) => c < 33 || c > 126)) {
          throw _invalid;
        }
        // No automatic write retries, including on servers without key support.
        final data = await _json(
          'api/chat/start',
          PrivateChatBody(key, id, _id(args['text']), {
            ..._route(args),
            if (args['attachments'] is List) 'attachments': args['attachments'],
          }),
        );
        if (data['session_id'] != null && data['session_id'] != id) {
          throw _invalid;
        }
        return {'streamId': _id(data['stream_id'])};
      case 'watch':
        final next = _Watch(_id(args['sessionId']), _id(args['streamId']));
        _detach();
        _active = next;
        unawaited(_observe(next, 0));
        return {};
      case 'unwatch':
        if (args['streamId'] == null || args['streamId'] == _active?.streamId) {
          _detach();
        }
        return {};
      case 'stop':
        final watch = _active;
        if (watch == null ||
            watch.sessionId != args['sessionId'] ||
            watch.streamId != args['streamId']) {
          throw '当前会话已切换，无法停止先前的回复。';
        }
        final stream = Uri.encodeQueryComponent(watch.streamId);
        final data = await _json('api/chat/cancel?stream_id=$stream');
        if (data['cancelled'] is! bool ||
            (data['stream_id'] != null &&
                data['stream_id'] != watch.streamId)) {
          throw _invalid;
        }
        return {'cancelled': data['cancelled']};
      default:
        throw '当前连接方式不支持此操作。';
    }
  }

  void _detach() {
    final old = _active;
    _active = null;
    old?.retry?.cancel();
    old?.flush?.cancel();
    // Only detach the listener. The task on the server keeps running.
    unawaited(old?.lines?.cancel().catchError((Object _) {}));
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _detach();
    _events.close();
  }

  void _emit(_Watch watch, String event, String text, {String? nextSession}) {
    if (watch != _active) return;
    if (event != 'delta') _flush(watch);
    if (watch != _active) return;
    if (event == 'done' || event == 'error') _detach();
    _events.add({
      'event': event,
      'sessionId': nextSession ?? watch.sessionId,
      'streamId': watch.streamId,
      'text': text,
    });
  }

  void _flush(_Watch watch) {
    watch.flush?.cancel();
    watch.flush = null;
    if (watch.pending.isEmpty || watch != _active) return;
    final text = watch.pending.toString();
    watch.pending.clear();
    _emit(watch, 'delta', text);
  }

  void _consume(_Watch watch, String event, String id, String data) {
    final payload = jsonDecode(data);
    if (payload is! Json) return;
    if (payload['stream_id'] != null &&
        payload['stream_id'] != watch.streamId) {
      return;
    }
    final prefix = '${watch.streamId}:';
    if (id.contains(':') && !id.startsWith(prefix)) return;
    final seq = id.startsWith(prefix)
        ? int.tryParse(id.substring(prefix.length))
        : null;
    if (seq != null && seq > 0) {
      if (seq <= watch.seq) return;
      watch.seq = seq;
    } else if (event == 'token') {
      // Old relays lack a safe token cursor. After a disconnect poll the turn
      // status, then let ChatController reload the final transcript.
      watch.unnumbered = true;
    }
    switch (event) {
      case 'token':
        watch.thinking = false;
        final chunk = payload['text'];
        if (chunk is! String || chunk.isEmpty) return;
        watch.pending.write(chunk);
        watch.flush ??= Timer(
          const Duration(milliseconds: 24),
          () => _flush(watch),
        );
      case 'approval':
        _emit(watch, 'status', '请在 WebUI 确认操作');
      case 'clarify':
        _emit(watch, 'status', '请在 WebUI 回答追问');
      case 'reasoning':
        if (!watch.thinking) _emit(watch, 'status', '正在思考…');
        watch.thinking = true;
      case 'tool':
      case 'tool_complete':
      case 'reasoning_summary':
        watch.thinking = false;
        _emit(
          watch,
          'activity',
          jsonEncode({
            'name': payload['name'],
            'args': payload['args'],
            'preview': payload['preview'],
            'id': payload['tool_call_id'],
            'duration': payload['duration'],
            'is_error': payload['is_error'],
            'done': event != 'tool',
            if (event == 'reasoning_summary') 'summary': payload['text'],
          }),
        );

      case 'apperror':
      case 'error':
        _emit(watch, 'error', '本次回复发生错误，请在 WebUI 查看详情。');
      case 'done':
      case 'cancel':
      case 'stream_end':
        final session = payload['session'];
        final next = session is Json ? _text(session['session_id']) : null;
        _emit(watch, 'done', '', nextSession: next);
    }
  }

  Future<void> _read(_Watch watch) async {
    final path = Uri(
      path: 'api/chat/stream',
      queryParameters: {
        'stream_id': watch.streamId,
        'replay': '1',
        'after_seq': '${watch.seq}',
        if (watch.seq > 0) 'after_event_id': '${watch.streamId}:${watch.seq}',
      },
    ).toString();
    final response = await request(path, null);
    if (_active != watch ||
        response.headers.contentType?.mimeType != 'text/event-stream') {
      await response.listen(null).cancel();
      return;
    }
    final lines = StreamIterator(
      response
          .timeout(const Duration(seconds: 90))
          .transform(utf8.decoder)
          .transform(const LineSplitter()),
    );
    watch.lines = lines;
    try {
      var event = '', id = '';
      final data = <String>[];
      while (_active == watch && await lines.moveNext()) {
        final line = lines.current;
        if (line.isEmpty) {
          if (data.isNotEmpty) _consume(watch, event, id, data.join('\n'));
          event = id = '';
          data.clear();
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('id:')) {
          id = line.substring(3).trim();
        } else if (line.startsWith('data:')) {
          data.add(line.substring(5).trimLeft());
        }
      }
    } finally {
      watch.lines = null;
      await lines.cancel();
    }
  }

  Future<void> _observe(_Watch watch, int failures) async {
    final previous = watch.seq;
    try {
      if (failures > 0) {
        final id = Uri.encodeQueryComponent(watch.sessionId);
        final status = await _json('api/session/status?session_id=$id');
        if (_active != watch) return;
        if (status['session_id'] != watch.sessionId) throw _invalid;
        if (status['active_stream_id'] != watch.streamId) {
          _emit(watch, 'done', '');
          return;
        }
      }
      if (!watch.unnumbered) await _read(watch);
    } catch (_) {
      // Never include server diagnostics or private request data in events.
    }
    if (_active != watch) return;
    if (watch.seq > previous) failures = 0;
    const delays = [1000, 2500, 5000, 10000];
    if (failures >= delays.length) {
      _emit(watch, 'error', '连接中断，任务可能仍在执行。请刷新会话查看结果。');
      return;
    }
    _emit(watch, 'status', '正在恢复连接…');
    if (_active == watch) {
      watch.retry = Timer(Duration(milliseconds: delays[failures]), () {
        if (_active == watch) unawaited(_observe(watch, failures + 1));
      });
    }
  }
}

class _Watch {
  _Watch(this.sessionId, this.streamId);
  final String sessionId;
  final String streamId;
  final pending = StringBuffer();
  Timer? flush;
  Timer? retry;
  StreamIterator<String>? lines;
  int seq = 0;
  bool unnumbered = false;
  bool thinking = false;
}
