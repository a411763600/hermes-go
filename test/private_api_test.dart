import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/private_api.dart';

class _Headers implements HttpHeaders {
  _Headers(this.contentType);
  @override
  final ContentType contentType;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Responses are memory-only. These tests never access a real host.
class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.body, String mime)
    : headers = _Headers(ContentType.parse(mime));

  factory _Response.json(Json data) => _Response(
    Stream.value(utf8.encode(jsonEncode(data))),
    'application/json',
  );

  factory _Response.sse(String text) => _Response(
    // Fragment multibyte UTF-8 and CRLF pairs across different packets.
    Stream.fromIterable(utf8.encode(text).map((n) => [n])),
    'text/event-stream',
  );

  @override
  int get contentLength => -1;
  final Stream<List<int>> body;
  @override
  final HttpHeaders headers;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => body.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _turn = {'sessionId': 'one', 'streamId': 'reply'};

String _frame(int n, String event, Json data) =>
    'id: reply:$n\r\nevent: $event\r\ndata: ${jsonEncode(data)}\r\n\r\n';

void main() {
  test(
    'private images use the signed-in request and exact scoped path',
    () async {
      const path = '/root/.hermes/cache/generated/images/a&b+#.png';
      final args = {'sessionId': 'one', 'path': path, 'snap': 'a' * 64};
      var calls = 0;
      final api = PrivateApi((route, body) async {
        calls++;
        final uri = Uri.parse(route);
        expect(uri.path, 'api/media');
        expect(uri.queryParameters, {
          'session_id': 'one',
          'path': path,
          'snap': 'a' * 64,
        });
        expect(body, isNull);
        if (calls == 2) return _Response.json({'error': 'unavailable'});
        return _Response(
          Stream.fromIterable([
            [1, 2],
            [3],
          ]),
          'image/png',
        );
      });
      addTearDown(api.dispose);
      expect((await api.call('media', args))['bytes'], [1, 2, 3]);
      await expectLater(api.call('media', args), throwsA(anything));
      await expectLater(
        api.call('media', {...args, 'path': 'https://invalid.example/a.jpg'}),
        throwsA(anything),
      );
      expect(calls, 2);
    },
  );
  test('native model routes are provider-specific and usage comes from the full session', () async {
    const choice = {'model': 'alpha', 'model_provider': 'custom:one'};
    final api = PrivateApi((path, body) async {
      if (path == 'api/models') return _Response.json({'groups': []});
      if (path.startsWith('api/models/live?')) {
        expect(Uri.parse(path).queryParameters['provider'], 'custom:one');
        return _Response.json({
          'models': ['alpha'],
        });
      }
      if (path == 'api/session/new') expect(body, choice);
      if (path == 'api/session/update') {
        expect(body, {'session_id': 'one', ...choice});
      }
      if (path == 'api/chat/start') {
        expect(body!['model'], 'alpha');
        expect(body['model_provider'], 'custom:one');
        return _Response.json({'stream_id': 'stream'});
      }
      return _Response.json({
        'session': {
          'session_id': 'one',
          ...choice,
          'messages': [],
          'input_tokens': 101,
          'output_tokens': 23,
          'cache_read_tokens': 50,
        },
      });
    });
    addTearDown(api.dispose);
    expect((await api.call('models'))['groups'], isEmpty);
    expect((await api.call('live', {'provider': 'custom:one'}))['models'], [
      'alpha',
    ]);
    expect((await api.call('new', choice))['model'], 'alpha');
    expect(
      (await api.call('setModel', {..._turn, ...choice}))['model_provider'],
      'custom:one',
    );
    await api.call('send', {
      ..._turn,
      ...choice,
      'key': 'unit-1',
      'text': 'hello',
    });
    final data = await api.call('load', _turn);
    expect(
      [data['input_tokens'], data['output_tokens'], data['cache_read_tokens']],
      [101, 23, 50],
    );
  });

  test('filter and project sessions, pending rows, attachments and read-only metadata', () async {
    final paths = <String>[];
    final api = PrivateApi((path, body) async {
      paths.add(path);
      expect(body, isNull);
      if (path.startsWith('api/sessions?')) {
        return _Response.json({
          'active_profile': 'demo',
          'sessions': [
            {'session_id': 'one&two', 'display_title': '主标题', 'title': '后备标题'},
            {'session_id': '2', 'archived': true},
            {'session_id': '3', 'hidden': true},
            {'session_id': '4', 'is_cli_session': true},
          ],
        });
      }
      return _Response.json({
        'session': {
          'session_id': 'one&two',
          'profile': 'demo',
          '_messages_truncated': true,
          'chat_read_only_reason': 'cron',
          'active_stream_id': 'reply',
          'pending_user_message': '继续',
          'messages': [
            {'role': 'system', 'content': 'hidden'},
            {
              'role': 'user',
              'content': 'hidden',
              '_source': 'delegation_wakeup',
            },
            {'role': 'tool', 'content': 'hidden'},
            {
              'role': 'user',
              'attachments': ['hidden'],
            },
            {
              'role': 'assistant',
              'content': [
                {'type': 'thinking', 'text': 'hidden'},
                {'type': 'output_text', 'text': '好'},
              ],
            },
            {'role': 'user', 'content': '继续', '_active_turn_user': true},
            {
              'role': 'assistant',
              '_anchor_activity_scene': {'final_answer': '已开始'},
            },
          ],
        },
      });
    });
    addTearDown(api.dispose);
    expect(await api.call('list'), {
      'activeProfile': 'demo',
      'sessions': [
        {'id': 'one&two', 'title': '主标题'},
      ],
    });
    final session = await api.call('load', {'sessionId': 'one&two'});
    expect(session['streamId'], 'reply');
    expect(session['truncated'], isTrue);
    expect(session['readOnly'], isTrue);
    expect((session['messages'] as List).map((m) => m['text']), [
      '［附件，请在 WebUI 查看］',
      '好',
      '继续',
      '已开始',
    ]);
    expect(jsonEncode(session), isNot(contains('hidden')));
    expect(Uri.parse(paths.first).queryParameters, {
      'sidebar_source': 'webui',
      'exclude_hidden': '1',
    });
    expect(Uri.parse(paths.last).queryParameters, {
      'session_id': 'one&two',
      'messages': '1',
      'resolve_model': '0',
      'msg_limit': '100',
    });
  });

  test('new and start use the exact WebUI body with an out-of-band key and no retry', () async {
    final calls = <String>[];
    final api = PrivateApi((path, body) async {
      calls.add(path);
      if (path == 'api/session/new') {
        expect(body, isEmpty);
        return _Response.json({
          'session': {'session_id': 'one'},
        });
      }
      expect(path, 'api/chat/start');
      expect((body as PrivateChatBody).idempotencyKey, 'go-abc');
      expect(jsonDecode(jsonEncode(body)), {
        'session_id': 'one',
        'message': '提问',
        'goal_continuation_id': '',
      });
      throw '未收到发送确认。';
    });
    addTearDown(api.dispose);
    expect(await api.call('new'), {'id': 'one', 'title': '新对话'});
    await expectLater(
      api.call('send', {'sessionId': 'one', 'text': '提问', 'key': 'go-abc'}),
      throwsA('未收到发送确认。'),
    );
    await expectLater(
      api.call('send', {
        'sessionId': 'one',
        'text': '提问',
        'key': 'bad\nheader',
      }),
      throwsA(isA<String>()),
    );
    expect(calls, ['api/session/new', 'api/chat/start']);
  });

  test(
    'never reveal malformed server responses or display a different session',
    () async {
      final api = PrivateApi(
        (path, body) async => _Response.json({
          'session': {'session_id': 'unrelated', 'messages': []},
        }),
      );
      addTearDown(api.dispose);
      await expectLater(
        api.call('load', _turn),
        throwsA(isNot(contains('unrelated'))),
      );
    },
  );

  testWidgets(
    'SSE handles split UTF-8, duplicate and foreign tokens, status and rotated session IDs',
    (tester) async {
      final api = PrivateApi(
        (path, body) async => _Response.sse(
          [
            ': ping\r\n\r\n',
            _frame(1, 'token', {'text': '你😊'}),
            _frame(1, 'token', {'text': '重复'}),
            _frame(2, 'token', {'stream_id': 'other', 'text': '其他'}),
            _frame(2, 'approval', {'command': 'hidden'}),
            _frame(3, 'token', {'text': '好'}),
            _frame(4, 'done', {
              'session': {'session_id': 'two'},
            }),
            _frame(5, 'stream_end', {}),
          ].join(),
        ),
      );
      addTearDown(api.dispose);
      final events = <Json>[];
      api.events.listen(events.add);
      await api.call('watch', _turn);
      await tester.pump();
      expect(events.map((e) => e['event']), [
        'delta',
        'status',
        'delta',
        'done',
      ]);
      expect(events.first['text'], '你😊');
      expect(events[2]['text'], '好');
      expect(events.last['sessionId'], 'two');
      expect(jsonEncode(events), isNot(contains('hidden')));
    },
  );

  test(
    'reconnect checks current session and resumes from numbered cursor',
    () async {
      final calls = <Uri>[];
      final api = PrivateApi((path, body) async {
        expect(body, isNull);
        final uri = Uri.parse(path);
        calls.add(uri);
        if (uri.path == 'api/session/status') {
          return _Response.json({
            'session_id': 'one',
            'active_stream_id': 'reply',
          });
        }
        return _Response.sse(
          _frame(1, 'token', {'text': '前'}) +
              (calls.length == 1
                  ? ''
                  : _frame(2, 'token', {'text': '后'}) +
                        _frame(3, 'stream_end', {})),
        );
      });
      addTearDown(api.dispose);
      final events = <Json>[];
      api.events.listen(events.add);
      final finish = api.events.firstWhere((e) => e['event'] == 'done');
      await api.call('watch', _turn);
      await finish.timeout(const Duration(seconds: 5));
      expect(
        events.where((e) => e['event'] == 'delta').map((e) => e['text']).join(),
        '前后',
      );
      expect(events.last['event'], 'done');
      expect(calls.last.queryParameters, {
        'stream_id': 'reply',
        'replay': '1',
        'after_seq': '1',
        'after_event_id': 'reply:1',
      });
      expect(calls.length, 3);
    },
  );

  test(
    'unnumbered relay disconnect settles against authoritative snapshot once',
    () async {
      final paths = <String>[];
      final api = PrivateApi((path, body) async {
        paths.add(Uri.parse(path).path);
        return switch (paths.last) {
          'api/session/new' => _Response.json({
            'session': {'session_id': 'one'},
          }),
          'api/chat/start' => _Response.json({'stream_id': 'reply'}),
          'api/chat/stream' => _Response.sse(
            'event: token\ndata: {"text":"部分"}\n\n',
          ),
          'api/session/status' => _Response.json({
            'session_id': 'one',
            'active_stream_id': null,
          }),
          'api/session' => _Response.json({
            'session': {
              'session_id': 'one',
              'messages': [
                {'role': 'user', 'content': '消息'},
                {'role': 'assistant', 'content': '完整回答'},
              ],
            },
          }),
          'api/sessions' => _Response.json({'sessions': []}),
          _ => throw StateError('Unexpected request'),
        };
      });
      final chat = ChatController(api, '示例');
      addTearDown(api.dispose);
      addTearDown(chat.dispose);
      final partial = api.events.firstWhere((e) => e['event'] == 'delta');
      final settled = Completer<void>();
      chat.addListener(() {
        if (!settled.isCompleted &&
            !chat.busy &&
            !chat.streaming &&
            chat.messages.lastOrNull?.text == '完整回答') {
          settled.complete();
        }
      });
      await chat.send('消息');
      await partial.timeout(const Duration(seconds: 2));
      expect(chat.messages.last.text, '部分');
      await settled.future.timeout(const Duration(seconds: 5));
      expect(chat.messages.last.text, '完整回答');
      expect(chat.streaming, isFalse);
      expect(paths, [
        'api/session/new',
        'api/chat/start',
        'api/chat/stream',
        'api/session/status',
        'api/session',
        'api/sessions',
      ]);
    },
  );

  test(
    'detach never cancels the server and an explicit stop must match the watch',
    () async {
      final paths = <String>[];
      final api = PrivateApi((path, body) async {
        paths.add(path);
        if (path.startsWith('api/chat/cancel?')) {
          return _Response.json({'stream_id': 'reply', 'cancelled': true});
        }
        return _Response(
          StreamController<List<int>>().stream,
          'text/event-stream',
        );
      });
      addTearDown(api.dispose);
      await api.call('watch', _turn);
      await Future<void>.delayed(Duration.zero);
      await api.call('unwatch', _turn);
      await Future<void>.delayed(Duration.zero);
      expect(paths.length, 1);
      await api.call('watch', _turn);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        api.call('stop', {..._turn, 'sessionId': 'other'}),
        throwsA(isA<String>()),
      );
      expect(await api.call('stop', _turn), {'cancelled': true});
      expect(paths.last, 'api/chat/cancel?stream_id=reply');
      expect(paths.length, 3);
      api.dispose();
    },
  );
}
