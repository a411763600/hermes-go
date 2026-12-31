import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/chat_view.dart';
import 'package:material_ui/material_ui.dart';

class _Server implements HermesApi {
  final calls = <String>[];
  final oldRange = Completer<Json>();
  @override
  Stream<Json> get events => const Stream.empty();
  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    calls.add(op);
    switch (op) {
      case 'upload':
        return {'filename': args['name'], 'path': '/tmp/${args['name']}'};
      case 'voiceCapability':
        return {'available': true, 'provider': 'local'};
      case 'transcribe':
        return {'transcript': '检查 Login 方法'};
      case 'list':
        return {
          'sessions': [
            {'id': 'a', 'title': '第一场讨论', 'running': true},
            {'id': 'b', 'title': '第二场讨论'},
          ],
        };
      case 'load':
        final id = args['sessionId'];
        return {
          'id': id,
          'title': id,
          'streamId': id == 'a' ? 'first' : null,
          'messages': [
            {'role': 'user', 'text': '问题 $id'},
          ],
        };
      case 'send':
        expect(args['sessionId'], 'b');
        return {'streamId': 'second'};
      case 'watch':
      case 'unwatch':
        return {};
      case 'skills':
        return {
          'total_invocations': 5,
          'unique_skills_used': 1,
          'usage': {
            'research': {'use_count': 5},
          },
        };
      case 'insights':
        final days = args['days'];
        if (days == 7) return oldRange.future;
        return {
          'total_sessions': 13,
          'total_messages': 37,
          'total_tokens': days == 90 ? 9900 : 1500,
          'total_input_tokens': 1200,
          'total_output_tokens': 300,
          'period_days': days,
          'total_cache_hit_percent': 40,
          'total_cache_read_tokens': 480,
          'daily_tokens': [
            for (var i = 0; i < days; i++)
              {
                'date': DateTime(
                  2026,
                  1,
                  i + 1,
                ).toIso8601String().substring(0, 10),
                'input_tokens': 40,
                'output_tokens': 10,
              },
          ],
          'models': [
            {
              'model': 'alpha',
              'total_tokens': 1500,
              'sessions': 13,
              'input_tokens': 1200,
              'output_tokens': 300,
              'cost': .82,
            },
          ],
          'activity_by_hour': [
            for (var i = 0; i < 24; i++)
              {'hour': i, 'sessions': i == 17 ? 13 : 0},
          ],
        };
      default:
        throw StateError(op);
    }
  }
}

Future<ChatController> _open(WidgetTester t, _Server server) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 640);
  addTearDown(t.view.reset);
  final chat = ChatController(server, 'test');
  addTearDown(chat.dispose);
  await chat.refreshSessions();
  await chat.selectSession('a');
  await t.pumpWidget(
    MaterialApp(
      home: ChatView(
        chat: chat,
        onConnections: () => fail('left app'),
        onOpenWeb: () {},
      ),
    ),
  );
  await t.pump();
  return chat;
}

Future<void> _drawer(WidgetTester t) async {
  await t.tap(find.byTooltip('历史对话'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  for (final action in ['拍照', '相册', '附件']) {
    testWidgets(
      'select $action, remove one item, send remaining with caption',
      (t) async {
        final server = _Server();
        final chat = await _open(t, server);
        await chat.selectSession('b');
        await t.pumpAndSettle();
        const channel = MethodChannel('hermes_go/files');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(
            call.method,
            {'拍照': 'camera', '相册': 'album', '附件': 'file'}[action],
          );
          return [
            for (final name in ['a.txt', '文档.pdf'])
              {
                'name': name,
                'bytes': Uint8List.fromList([65]),
              },
          ];
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await t.tap(find.byTooltip('更多'));
        await t.pumpAndSettle();
        await t.tap(find.text(action));
        await t.pumpAndSettle();
        expect(find.text('文档.pdf'), findsOneWidget);
        await t.tap(find.byTooltip('移除附件').first);
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), '读一下');
        await t.pump();
        await t.tap(find.byTooltip('发送'));
        await t.pump();
        expect(server.calls.where((s) => s == 'upload').length, 1);
        expect(chat.messages.last.files, ['文档.pdf']);
        expect(chat.messages.last.text, '读一下');
      },
    );
  }

  for (final mode in ['text', 'cancel', 'raw']) {
    testWidgets('hold to record $mode', (t) async {
      final server = _Server();
      final chat = await _open(t, server);
      await chat.selectSession('b');
      await t.pumpAndSettle();
      const channel = MethodChannel('hermes_go/voice');
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'permission' => true,
          'level' => 4200,
          'stop' => Uint8List.fromList([1, 2]),
          _ => null,
        },
      );
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
      if (mode == 'raw') {
        await t.tap(find.byTooltip('切换语音消息'));
        await t.pumpAndSettle();
      }
      final gesture = await t.startGesture(
        t.getCenter(find.text(mode == 'raw' ? '按住 说话' : '可按住 转文字')),
      );
      await t.pump(const Duration(milliseconds: 650));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('正在录音'), findsOneWidget);
      if (mode == 'cancel') {
        await gesture.moveBy(const Offset(0, -100));
        await t.pump();
        expect(find.text('松开取消'), findsOneWidget);
      }
      await gesture.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(server.calls.contains('transcribe'), mode != 'cancel');
      expect(server.calls.contains('upload'), mode == 'raw');
      expect(server.calls.contains('send'), mode == 'raw');
      if (mode == 'text') expect(find.text('检查 Login 方法'), findsOneWidget);
    });
  }
  for (final cancel in [true, false]) {
    testWidgets('voice preserves draft and respects cancellation $cancel', (
      t,
    ) async {
      final server = _Server();
      final chat = await _open(t, server);
      await chat.selectSession('b');
      await t.pumpAndSettle();
      const channel = MethodChannel('hermes_go/voice');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'permission' => true,
          'level' => 4000,
          'stop' => Uint8List.fromList([1, 2]),
          _ => null,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.enterText(find.byType(TextField), '请');
      await t.pump();
      await t.tap(find.byTooltip('语音输入'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byTooltip(cancel ? '取消语音输入' : '完成录音'));
      await t.pumpAndSettle();
      expect(find.text(cancel ? '请' : '请 检查 Login 方法'), findsOneWidget);
      expect(server.calls.contains('transcribe'), !cancel);
      expect(server.calls.contains('send'), false);
    });
  }

  testWidgets(
    'switch mid-reply, send in B, return to A with its own draft, and start a new chat',
    (t) async {
      final server = _Server();
      final chat = await _open(t, server);
      await t.enterText(find.byType(TextField), '甲草稿');
      await _drawer(t);
      expect(find.text('生成中'), findsOneWidget);
      await t.tap(find.text('第二场讨论'));
      await t.pumpAndSettle();
      expect(chat.activeId, 'b');
      expect(find.text('甲草稿'), findsNothing);
      await t.enterText(find.byType(TextField), '乙问题');
      await t.pump();
      await t.tap(find.byTooltip('发送'));
      await t.pump();
      expect(chat.streaming, isTrue, reason: '${server.calls} ${chat.error}');
      await _drawer(t);
      await t.tap(find.text('第一场讨论'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(chat.activeId, 'a');
      expect(find.text('甲草稿'), findsOneWidget);
      expect(chat.streaming, isTrue);
      await t.tap(find.byTooltip('新建对话'));
      await t.pumpAndSettle();
      expect(chat.activeId, isNull);
      expect(server.calls.where((op) => op == 'send'), hasLength(1));
      expect(server.calls, isNot(contains('stop')));
    },
  );

  testWidgets(
    'usage opens mid-stream, shows data, respects new range and keeps the chat active',
    (t) async {
      final server = _Server();
      final chat = await _open(t, server);
      await _drawer(t);
      await t.tap(find.text('使用统计'));
      await t.pumpAndSettle();
      expect(find.text('1,500  Token', findRichText: true), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      expect(find.text('暂无数据'), findsWidgets);
      expect(find.text(r'$0.00'), findsNothing);
      await t.tap(find.text('7 天'));
      await t.pump();
      await t.tap(find.text('90 天'));
      await t.pumpAndSettle();
      server.oldRange.complete({'total_tokens': 1, 'total_sessions': 1});
      await t.pumpAndSettle();
      expect(find.text('9,900  Token', findRichText: true), findsOneWidget);
      await t.drag(find.byType(ListView).first, const Offset(0, -440));
      await t.pumpAndSettle();
      expect(find.text('alpha'), findsOneWidget);
      await t.tap(find.text('alpha'));
      await t.pumpAndSettle();
      expect(find.textContaining('输入 1,200'), findsOneWidget);
      await t.drag(find.byType(ListView).first, const Offset(0, -540));
      await t.pumpAndSettle();
      expect(find.text('research'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(chat.streaming, isTrue);
      expect(server.calls, isNot(contains('unwatch')));
      expect(t.takeException(), isNull);
    },
  );
}
