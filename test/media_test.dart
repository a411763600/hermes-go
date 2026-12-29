import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/chat_view.dart';
import 'package:material_ui/material_ui.dart';

const path = '/root/.hermes/cache/generated/images/test_2026.png';

class _MediaApi implements HermesApi {
  final requests = <Json>[];
  bool failFirst = false;
  @override
  Stream<Json> get events => feed.stream;
  final feed = StreamController<Json>.broadcast(sync: true);
  final finalSession = Completer<Json>();
  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    if (op == 'send') return {'streamId': 's'};
    if (op == 'load') return finalSession.future;
    if (op == 'media') {
      requests.add(args);
      if (failFirst && requests.length == 1) throw 'unavailable';
      return {
        'bytes': File('android/app/src/main/res/mipmap-mdpi/ic_launcher.png')
            .readAsBytesSync(),
      };
    }
    return {'sessions': []};
  }
}

Future<ChatController> _showChat(
  WidgetTester t,
  _MediaApi api,
  String text,
) async {
  final chat = ChatController(api, 'Test')
    ..activeId = 'one'
    ..messages = [
      ChatMessage('assistant', text, {path: 'a' * 64}),
    ];
  addTearDown(api.feed.close);
  addTearDown(chat.dispose);
  await t.pumpWidget(
    MaterialApp(
      home: ChatView(
        chat: chat,
        onConnections: () => fail('Unexpected exit'),
        onOpenWeb: () {},
      ),
    ),
  );
  await t.pump();
  return chat;
}

void main() {
  testWidgets(
    'split MEDIA stream waits for final snapshot and downloads once',
    (t) async {
      final api = _MediaApi();
      final chat = await _showChat(t, api, 'initial');
      await chat.send('show image');
      for (final piece in ['ME', 'DIA:$path', '\n\nReady']) {
        api.feed.add({'event': 'delta', 'streamId': 's', 'text': piece});
        await t.pump();
      }
      api.feed.add({'event': 'done', 'streamId': 's'});
      await t.pump();
      expect(api.requests, isEmpty);
      api.finalSession.complete({
        'id': 'one',
        'title': 'one',
        'messages': [
          {'role': 'assistant', 'text': 'initial'},
          {'role': 'user', 'text': 'show image'},
          {
            'role': 'assistant',
            'text': 'MEDIA:$path\n\nReady',
            'snapshots': {path: 'a' * 64},
          },
        ],
      });
      await t.pump();
      await t.pump();
      expect(api.requests, [
        {'sessionId': 'one', 'path': path, 'snap': 'a' * 64},
      ]);
    },
  );
  testWidgets(
    'MEDIA loads in order, preserving snapshots and literal code; external links stay inert',
    (t) async {
      final api = _MediaApi();
      await _showChat(
        t,
        api,
        '第一张\n\nMEDIA:$path\n\n第二张 MEDIA:/tmp/图&1.JPG。\n\n`MEDIA:/tmp/code.png`\n\n```\nMEDIA:/tmp/test.png\n```\n\n![x](https://example.invalid/q.png)',
      );
      expect(api.requests, [
        {'sessionId': 'one', 'path': path, 'snap': 'a' * 64},
        {'sessionId': 'one', 'path': '/tmp/图&1.JPG'},
      ]);
    },
  );
  testWidgets(
    'missing image can retry; full-screen back retains same conversation',
    (t) async {
      final api = _MediaApi()..failFirst = true;
      final chat = await _showChat(t, api, '图片如下\n\nMEDIA:$path');
      await t.tap(find.text('图片加载失败，点此重试'));
      for (var i = 0; i < 30 && find.byType(Image).evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(api.requests.length, 2);
      await t.tap(find.byType(Image));
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(
        t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).maxScale,
        greaterThan(1),
      );
      final photo = find.byType(Image).last;
      final center = t.getCenter(photo);
      final first = await t.startGesture(
        center - const Offset(35, 0),
        pointer: 1,
      );
      final second = await t.startGesture(
        center + const Offset(35, 0),
        pointer: 2,
      );
      for (final dx in [50.0, 72.0, 95.0]) {
        await first.moveTo(center - Offset(dx, 0));
        await second.moveTo(center + Offset(dx, 0));
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(
        t
            .renderObject<RenderBox>(photo)
            .getTransformTo(null)
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      await first.up();
      await second.up();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(chat.activeId, 'one');
      expect(api.requests.length, 2);
    },
  );
}
