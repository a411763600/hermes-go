import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/web_api.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _turn = {'sessionId': 'preview', 'streamId': 'reply'};

class _Page {
  _Page() {
    api = WebApi.withExecutor(
      _evaluate,
      () => load(),
      Uri.parse('https://example.invalid:8443/hermes/'),
      () => signedOut++,
    );
  }

  late final WebApi api;
  int signedOut = 0;
  final calls = <Json>[];
  final scripts = <String>[];
  Future<String> Function() load = () async => '/* fixture */';
  FutureOr<Object> Function(Json)? handle;

  Future<Object> _evaluate(String script) async {
    scripts.add(script);
    final raw = RegExp(r'const request = (.+);').firstMatch(script)!.group(1)!;
    final request = jsonDecode(raw) as Json;
    calls.add(request);
    if (handle != null) return await handle!(request);
    reply(request);
    return 0;
  }

  void post(Json message) {
    api.receive(JavaScriptMessage(message: jsonEncode(message)));
  }

  void reply(Json request) => post({
    'id': request['id'],
    'ok': true,
    'data': request['op'] == 'probe' ? {'ready': true} : {},
  });

  void event(String id, {bool expired = false}) => post({
    'watchId': id,
    ..._turn,
    'event': expired ? 'error' : 'delta',
    'text': 'ok',
    'login': expired,
  });
}

void main() {
  late _Page page;
  late WebApi api;
  setUp(() {
    page = _Page();
    api = page.api;
  });
  tearDown(() => api.dispose());
  test('only reassemble image frames for a matching active request', () async {
    await api.attach();
    page.handle = (req) {
      page.post({'mediaId': 'unrelated', 'part': 'AAAA'});
      for (final part in ['AQI=', 'Aw==']) {
        page.post({'mediaId': req['id'], 'part': part});
      }
      page.post({
        'id': req['id'],
        'ok': true,
        'data': {'length': 3},
      });
      return 0;
    };
    expect((await api.call('media'))['bytes'], [1, 2, 3]);
  });

  test('concurrent attaches share a native handshake and one probe', () async {
    final results = await Future.wait([api.attach(), api.attach()]);
    expect(results.every((result) => result['ready'] == true), isTrue);
    expect(page.calls.map((call) => call['op']), ['attach', 'probe']);
    expect(page.scripts.first, contains('/* fixture */'));
    expect(page.scripts.first, contains('channel.postMessage'));
    for (final script in page.scripts) {
      expect(
        script,
        contains('location.origin !== "https://example.invalid:8443"'),
      );
      expect(script, contains('window !== window.top'));
      expect(script, contains("typeof channel.postMessage !== 'function'"));
      expect(script, contains("typeof bridge.request !== 'function'"));
    }
    expect(page.scripts.last, contains('bridge.request(request)'));
    expect(page.scripts.last, isNot(contains('/* fixture */')));
  });

  for (final failure in <Object, String>{
    1: '来源不一致',
    2: '消息通道不可用',
    3: '未成功注入',
    4: '未确认接收操作',
    5: '重新加载',
    'null': '未返回执行结果',
  }.entries) {
    final code = failure.key;
    test(
      'dispatch code $code fails immediately despite an early reply',
      () async {
        page.handle = (request) {
          page.reply(request);
          return code;
        };
        await expectLater(api.attach(), throwsA(contains(failure.value)));
        await expectLater(api.call('list'), throwsA(contains('等待')));
        expect(page.calls, hasLength(1));
      },
    );
  }

  test(
    'a dispatch refusal never retries send or reflects platform errors',
    () async {
      await api.attach();
      page.handle = (_) => 2;
      await expectLater(
        api.call('send', {'text': 'fixture'}),
        throwsA(contains('消息通道')),
      );
      page.handle = (_) => throw StateError('private-script');
      await expectLater(
        api.call('probe'),
        throwsA(allOf(contains('WebView'), isNot(contains('private-script')))),
      );
      page.handle = (request) {
        page.post({
          'id': request['id'],
          'ok': false,
          'error': 'private-headers',
        });
        return 0;
      };
      await expectLater(
        api.call('list'),
        throwsA(isNot(contains('private-headers'))),
      );
      expect(
        page.calls.where((request) => request['op'] == 'send'),
        hasLength(1),
      );
    },
  );

  testWidgets('missing native handshake blocks the HTTP probe', (tester) async {
    page.handle = (_) => 0;
    final failed = expectLater(api.attach(), throwsA(contains('消息通道未回应')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await failed;
    expect(page.calls.map((call) => call['op']), ['attach']);
  });

  testWidgets('unanswered operations time out once with specific guidance', (
    tester,
  ) async {
    await api.attach();
    page.handle = (_) => 0;
    const expected = {
      'probe': '登录状态超时',
      'load': '会话内容超时',
      'list': '会话列表超时',
      'open': '网页会话超时',
      'watch': '接收回复超时',
      'unwatch': '断开回复监听超时',
      'send': '避免重复发送',
      'new': '确认是否已创建',
      'stop': '停止生成超时',
    };
    for (final item in expected.entries) {
      final failed = expectLater(
        api.call(item.key, _turn),
        throwsA(contains(item.value)),
      );
      await tester.pump(const Duration(seconds: 26));
      await failed;
      page.post({'id': page.calls.last['id'], 'ok': false, 'login': true});
      expect(page.signedOut, 0);
    }
    expect(page.calls.length, 2 + expected.length);
  });

  test(
    'a WebUI HTTP timeout also receives operation-specific guidance',
    () async {
      await api.attach();
      page.handle = (request) {
        page.post({'id': request['id'], 'ok': false, 'timeout': true});
        return 0;
      };
      await expectLater(api.call('send'), throwsA(contains('避免重复发送')));
      await expectLater(api.call('load'), throwsA(contains('会话内容超时')));
    },
  );

  test('a stale asset load cannot attach to a new page', () async {
    final delayed = Completer<String>();
    page.load = () => delayed.future;
    final stale = expectLater(api.attach(), throwsA(contains('重新加载')));
    api.reset();
    page.load = () async => '/* current */';
    await api.attach();
    delayed.complete('/* stale */');
    await stale;
    await api.call('list');
    expect(page.scripts.join(), isNot(contains('/* stale */')));
    expect(page.calls.map((c) => c['op']), ['attach', 'probe', 'list']);
  });

  test('reset aborts pending work and ignores stale sign-outs and native completions', () async {
    await api.attach();
    final result = Completer<Object>();
    page.handle = (_) => result.future;
    final failed = expectLater(api.call('list'), throwsA(contains('重新加载')));
    final id = page.calls.last['id'];
    api.reset();
    await failed;
    page.handle = null;
    await api.attach();
    page.post({'id': id, 'ok': false, 'login': true});
    result.complete(1);
    await api.call('list');
    expect(page.signedOut, 0);
  });

  test(
    'previous watches of the same stream cannot update a new document',
    () async {
      final events = <Json>[];
      final subscription = api.events.listen(events.add);
      await api.attach();
      await api.call('watch', _turn);
      final old = page.calls.last['id'] as String;
      api.reset();
      await api.attach();
      await api.call('watch', _turn);
      final current = page.calls.last['id'] as String;
      page.event(old);
      page.event(old, expired: true);
      page.event(current);
      expect(events.single['text'], 'ok');
      expect(page.signedOut, 0);
      await api.call('unwatch', _turn);
      page.event(current, expired: true);
      expect(page.signedOut, 0);
      await subscription.cancel();
    },
  );

  test('only a current 401 notifies sign-out, once', () async {
    await api.attach();
    page.handle = (request) {
      page.post({'id': request['id'], 'ok': false, 'login': true});
      return 0;
    };
    await expectLater(api.call('list'), throwsA(contains('登录已过期')));
    page.post({'id': page.calls.last['id'], 'ok': false, 'login': true});
    await expectLater(api.call('list'), throwsA(contains('等待')));
    expect(page.signedOut, 1);
  });
}
