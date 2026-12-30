import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';

const _user = {'role': 'user', 'text': '你好'};
const _reply = {'role': 'assistant', 'text': '服务器最终回复'};

Json _snapshot(
  String id, {
  String? stream,
  List<Json> messages = const [_user],
}) => {
  'id': id,
  'title': '会话 $id',
  'messages': messages,
  'streamId': stream,
  'readOnly': false,
  'truncated': false,
};

class _FakeApi implements HermesApi {
  final _events = StreamController<Json>.broadcast(sync: true);
  final calls = <({String op, Json args})>[];
  final handlers = <String, FutureOr<Json> Function(Json)>{};
  String profile = 'default';

  @override
  Stream<Json> get events => _events.stream;

  Iterable<Json> requests(String op) =>
      calls.where((call) => call.op == op).map((call) => call.args);

  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    calls.add((op: op, args: args));
    final handler = handlers[op];
    if (handler != null) return handler(args);
    return switch (op) {
      'new' => {'id': 'a', 'title': '新对话'},
      'list' => {
        'activeProfile': profile,
        'sessions': [
          {'id': 'a', 'title': '会话 a'},
        ],
      },
      'send' => {'streamId': 'turn-1'},
      'watch' || 'unwatch' => {},
      'stop' => {'cancelled': true},
      'load' => _snapshot(args['sessionId'], messages: [_user, _reply]),
      _ => throw UnsupportedError(op),
    };
  }

  void event(
    String type, {
    String text = '',
    String stream = 'turn-1',
    String id = 'a',
  }) {
    _events.add({
      'event': type,
      'streamId': stream,
      'sessionId': id,
      'text': text,
    });
  }
}

// Drain asynchronous continuations started by terminal events, including list().
Future<void> _settled() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeApi api;
  late ChatController chat;

  setUp(() {
    api = _FakeApi();
    chat = ChatController(api, '测试站点');
  });

  test('live tools match completions and merge persisted output', () async {
    api.handlers['load'] = (_) => _snapshot(
      'a',
      messages: [
        {
          ..._user,
          'steps': [
            {
              'name': 'terminal',
              'args': '{"command":"pwd"}',
              'output': '/work',
              'done': true,
            },
          ],
        },
        _reply,
      ],
    );
    await chat.send('你好');
    api.event('activity', text: '{"name":"terminal","args":{"command":"pwd"}}');
    final t = chat.currentTrace!;
    expect(t.steps.single.done, false);
    api.event(
      'activity',
      text: '{"name":"terminal","done":true,"duration":1.2}',
    );
    api.event('done');
    await _settled();
    expect(chat.traces[chat.messages.first]!.steps.single.output, '/work');
    expect(t.steps.single.seconds, 1.2);
    expect(t.ended, isNotNull);
  });
  test('sensitive commands and output are hidden', () {
    final s = ToolStep({
      'name': 'terminal',
      'args': {'command': 'echo password=example'},
      'output': 'Authorization: Bearer example',
    });
    expect(s.args, isNot(contains('example')));
    expect(s.output, isNot(contains('example')));
  });
  test('resuming a partially stored answer skips replayed prefix', () async {
    api.handlers['load'] = (_) => _snapshot(
      'a',
      stream: 'turn-1',
      messages: [
        _user,
        {'role': 'assistant', 'text': 'abc'},
      ],
    );
    await chat.selectSession('a');
    api.event('delta', text: 'a');
    api.event('delta', text: 'bcd');
    expect(chat.messages.last.text, 'abcd');
  });
  tearDown(() async {
    chat.dispose();
    await api._events.close();
  });

  test(
    'double taps create one session, send once and watch the accepted turn',
    () async {
      final created = Completer<Json>();
      api.handlers['new'] = (_) => created.future;
      await chat.send('  \n');
      expect(api.calls, isEmpty);
      final sending = chat.send('  你好  ');
      await chat.send('你好');
      expect(chat.busy, isTrue);
      expect(api.requests('new'), hasLength(1));
      created.complete({'id': 'a', 'title': '新对话'});
      await sending;
      await chat.send('你好');
      expect(api.calls.map((c) => c.op), ['new', 'send', 'watch']);
      final payload = api.requests('send').single;
      expect(payload['sessionId'], 'a');
      expect(payload['text'], '你好');
      expect(payload['key'], matches(RegExp(r'^[!-~]{1,200}$')));
      expect(api.requests('watch').single, {
        'sessionId': 'a',
        'streamId': 'turn-1',
      });
      expect(chat.messages.single.text, '你好');
      expect(chat.streaming, isTrue);
      expect(chat.busy, isFalse);
    },
  );

  test('deltas form one reply, duplicate terminal signals settle once after session rotation', () async {
    await chat.send('你好');
    api.event('status', text: '正在使用工具');
    expect(chat.status, '正在使用工具');
    api.event('delta', text: '一');
    api.event('delta', text: '二');
    expect(chat.messages.map((m) => m.role), ['user', 'assistant']);
    expect(chat.messages.last.text, '一二');
    api.event('done', id: 'continuation');
    api.event('done');
    api.event('delta', text: '迟到的片段');
    await _settled();
    expect(api.requests('load').single['sessionId'], 'continuation');
    expect(chat.activeId, 'continuation');
    expect(chat.messages.map((m) => m.text), ['你好', '服务器最终回复']);
    expect(chat.streaming, isFalse);
    expect(chat.busy, isFalse);
    expect(chat.error, isNull);
    await chat.send('下一轮');
    expect(api.requests('new'), hasLength(1));
    expect(api.requests('send').last['sessionId'], 'continuation');
    expect(api.requests('send').map((r) => r['key']).toSet(), hasLength(2));
  });

  test(
    'ambiguous send failure blocks another POST until explicit reconciliation',
    () async {
      api.handlers['send'] = (_) => throw TimeoutException('响应丢失');
      await chat.send('你好');
      expect(chat.error, isNotNull);
      chat.clearError();
      await chat.send('你好');
      expect(api.requests('send'), hasLength(1));
      expect(api.requests('watch'), isEmpty);
      await chat.refresh();
      expect(chat.messages.last.text, _reply['text']);
      expect(chat.error, isNull);
      api.handlers.remove('send');
      await chat.send('继续');
      expect(api.requests('send'), hasLength(2));
      expect(chat.streaming, isTrue);
    },
  );

  test(
    'failed watch can reattach to the same turn without resending',
    () async {
      api.handlers['watch'] = (_) => throw StateError('连接关闭');
      await chat.send('你好');
      expect(chat.streaming, isFalse);
      expect(chat.error, isNotNull);
      api.handlers.remove('watch');
      api.handlers['load'] = (_) => _snapshot('a', stream: 'turn-1');
      await chat.refresh();
      expect(api.requests('watch'), hasLength(2));
      expect(api.requests('send'), hasLength(1));
      expect(chat.streaming, isTrue);
      api.event('delta', text: '重连成功');
      expect(chat.messages.last.text, '重连成功');
    },
  );

  test('disconnected stream reconciles without looping if server still reports active', () async {
    await chat.send('你好');
    api.handlers['load'] = (_) => _snapshot('a', stream: 'turn-1');
    api.event('error', text: '网络中断');
    await _settled();
    expect(chat.streaming, isFalse);
    expect(chat.error, contains('网络中断'));
    await chat.send('不能重发');
    expect(api.requests('send'), hasLength(1));
    expect(api.requests('watch'), hasLength(1));
    await chat.refresh();
    expect(chat.streaming, isTrue);
    api.handlers.remove('load');
    api.event('done');
    await _settled();
    expect(chat.messages.last.text, _reply['text']);
    expect(chat.error, isNull);
  });

  test(
    'a lost terminal snapshot leaves sending blocked until a successful reload',
    () async {
      await chat.send('你好');
      api.handlers['load'] = (_) => throw StateError('网络中断');
      api.event('done');
      await _settled();
      expect(chat.error, isNotNull);
      expect(chat.busy, isFalse);
      await chat.send('重复');
      expect(api.requests('send'), hasLength(1));
      api.handlers.remove('load');
      await chat.refresh();
      expect(chat.messages.last.text, _reply['text']);
    },
  );

  test(
    'only an explicit stop cancels, even when a late delta races a second tap',
    () async {
      await chat.send('你好');
      final response = Completer<Json>();
      api.handlers['stop'] = (_) => response.future;
      final stopping = chat.stop();
      api.event('delta', text: '停止前的最后一个字');
      final repeated = chat.stop();
      api.event('done');
      response.complete({'cancelled': true});
      await Future.wait([stopping, repeated]);
      await _settled();
      expect(api.requests('stop').single, {
        'sessionId': 'a',
        'streamId': 'turn-1',
      });
      expect(chat.streaming, isFalse);
      expect(chat.busy, isFalse);
      expect(chat.messages.last.text, _reply['text']);
    },
  );

  testWidgets('if stop loses its terminal event, a timer checks the server', (
    tester,
  ) async {
    await chat.send('你好');
    await chat.stop();
    expect(api.requests('load'), isEmpty);
    await tester.pump(const Duration(seconds: 4));
    expect(api.requests('load').single['sessionId'], 'a');
    expect(chat.streaming, isFalse);
    expect(chat.messages.last.text, _reply['text']);
    expect(api.requests('stop'), hasLength(1));
  });

  test(
    'switching sessions detaches the listener and ignores old turn events',
    () async {
      await chat.send('你好');
      api.handlers['load'] = (_) => _snapshot('b', stream: 'turn-2');
      await chat.selectSession('b');
      expect(api.requests('unwatch').single['streamId'], 'turn-1');
      expect(api.requests('stop'), isEmpty);
      api.event('delta', text: '旧会话');
      api.event('done');
      api.event('error', text: '旧会话出错');
      api.event('delta', text: '新会话', id: 'b', stream: 'turn-2');
      expect(chat.activeId, 'b');
      expect(chat.messages.map((m) => m.text), ['你好', '新会话']);
      expect(chat.error, isNull);
      expect(chat.streaming, isTrue);
      chat.newChat();
      expect(chat.messages, isEmpty);
      expect(api.requests('unwatch').last['streamId'], 'turn-2');
      expect(api.requests('stop'), isEmpty);
    },
  );

  test(
    'newest selection wins even while loading a different session',
    () async {
      final old = Completer<Json>();
      api.handlers['load'] = (args) =>
          args['sessionId'] == 'a' ? old.future : _snapshot('b');
      final first = chat.selectSession('a');
      await chat.selectSession('b');
      old.complete(_snapshot('a', stream: 'a-stream'));
      await first;
      expect(chat.activeId, 'b');
      expect(chat.busy, isFalse);
      expect(api.requests('watch'), isEmpty);
    },
  );

  test(
    'creating a session in the background sends once to its own id',
    () async {
      final created = Completer<Json>();
      api.handlers['new'] = (_) => created.future;
      final draft = chat.draftKey;
      final sending = chat.send('first');
      await chat.selectSession('b');
      created.complete({'id': 'a'});
      await sending;
      expect(api.requests('send').single['sessionId'], 'a');
      expect(api.requests('watch'), isEmpty);
      expect(chat.activeId, 'b');
      expect(chat.messages.last.text, _reply['text']);
      await chat.selectSession('a');
      expect(chat.draftKey, draft);
      expect(api.requests('stop'), isEmpty);
    },
  );

  test(
    'pending POST cannot switch the view back or replace a different stream',
    () async {
      final accepted = Completer<Json>();
      api.handlers['send'] = (a) =>
          a['sessionId'] == 'a' ? accepted.future : {'streamId': 'turn-2'};
      await chat.selectSession('a');
      final first = chat.send('first');
      await chat.selectSession('b');
      await chat.send('second');
      accepted.complete({'streamId': 'turn-1'});
      await first;
      api.event('delta', text: 'stale');
      api.event('delta', text: 'current', id: 'b', stream: 'turn-2');
      expect(chat.messages.last.text, 'current');
      expect(chat.activeId, 'b');
      expect(api.requests('watch').single['streamId'], 'turn-2');
      expect(api.requests('send').map((r) => r['sessionId']), ['a', 'b']);
      expect(api.requests('stop'), isEmpty);
    },
  );

  test(
    'returning during an unconfirmed send waits for that POST only',
    () async {
      final accepted = Completer<Json>();
      api.handlers['send'] = (_) => accepted.future;
      await chat.selectSession('a');
      final first = chat.send('first');
      chat.newChat();
      api.handlers['load'] = (_) => _snapshot('a', stream: 'turn-1');
      final back = chat.selectSession('a');
      await chat.send('duplicate');
      expect(chat.busy, isTrue);
      expect(api.requests('load'), hasLength(1));
      accepted.complete({'streamId': 'turn-1'});
      await Future.wait([first, back]);
      expect(api.requests('send'), hasLength(1));
      expect(api.requests('watch'), hasLength(1));
      expect(chat.streaming, isTrue);
    },
  );

  test('late snapshot cannot replace a new session after suspension', () async {
    final previous = Completer<Json>();
    api.handlers['load'] = (_) => previous.future;
    final loading = chat.selectSession('a');
    chat.suspend();
    api.handlers.remove('load');
    await chat.selectSession('b');
    previous.complete(_snapshot('a', stream: 'turn-1'));
    await loading;
    expect(chat.activeId, 'b');
    expect(chat.title, '会话 b');
    expect(api.requests('watch'), isEmpty);
    expect(chat.busy, isFalse);
  });

  test('suspending during POST blocks another send until the server replies to refresh', () async {
    final accepted = Completer<Json>();
    api.handlers['send'] = (_) => accepted.future;
    final sending = chat.send('你好');
    await _settled();
    chat.suspend();
    accepted.complete({'streamId': 'turn-1'});
    await sending;
    await chat.send('你好');
    expect(chat.error, isNotNull);
    expect(api.requests('send'), hasLength(1));
    expect(api.requests('watch'), isEmpty);
    await chat.refresh();
    expect(chat.error, isNull);
    expect(chat.messages.last.text, _reply['text']);
  });

  test(
    'a failed stop can be retried without disturbing another turn',
    () async {
      await chat.send('你好');
      api.handlers['stop'] = (_) => throw TimeoutException('连接已断开');
      await chat.stop();
      expect(chat.error, isNotNull);
      expect(chat.streaming, isTrue);
      final stopping = Completer<Json>();
      api.handlers['stop'] = (_) => stopping.future;
      final retry = chat.stop();
      expect(api.requests('stop'), hasLength(2));
      api.handlers['load'] = (_) => _snapshot('b', stream: 'turn-2');
      await chat.selectSession('b');
      stopping.completeError(StateError('上一会话停止失败'));
      await retry;
      expect(chat.error, isNull);
      expect(chat.streaming, isTrue);
      expect(chat.activeId, 'b');
    },
  );

  test(
    'profile change discards old messages, history and late list responses',
    () async {
      await chat.refreshSessions();
      await chat.send('你好');
      final pending = Completer<Json>();
      api.handlers['list'] = (_) => pending.future;
      final older = chat.refreshSessions();
      api.handlers['list'] = (_) => {
        'activeProfile': '工作',
        'sessions': [
          {'id': 'b', 'title': '新的个人配置'},
        ],
      };
      await chat.refresh();
      pending.complete({
        'activeProfile': 'default',
        'sessions': [
          {'id': 'a', 'title': '旧配置'},
        ],
      });
      await older;
      api.event('delta', text: '旧数据');
      expect(chat.identityRevision, 1);
      expect(chat.activeId, isNull);
      expect(chat.messages, isEmpty);
      expect(chat.sessions.single.id, 'b');
      expect(api.requests('load'), isEmpty);
      expect(api.requests('stop'), isEmpty);
      expect(chat.streaming, isFalse);
    },
  );

  test('logout discards an outstanding POST result and never subscribes to the old stream', () async {
    final accepted = Completer<Json>();
    api.handlers['send'] = (_) => accepted.future;
    final sending = chat.send('你好');
    await _settled();
    expect(api.requests('send'), hasLength(1));
    chat.clearIdentity();
    accepted.complete({'streamId': 'turn-1'});
    await sending;
    expect(api.requests('watch'), isEmpty);
    expect(chat.activeId, isNull);
    expect(chat.sessions, isEmpty);
    expect(chat.messages, isEmpty);
    expect(chat.busy, isFalse);
  });

  test(
    'read-only snapshots block writes without disabling a new conversation',
    () async {
      api.handlers['load'] = (_) => {..._snapshot('a'), 'readOnly': true};
      await chat.selectSession('a');
      await chat.send('不可用');
      expect(api.requests('send'), isEmpty);
      expect(chat.error, isNotNull);
      chat.newChat();
      await chat.send('新会话');
      expect(api.requests('send').single['text'], '新会话');
      expect(chat.error, isNull);
    },
  );
}
