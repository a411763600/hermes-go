import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/chat_view.dart';
import 'package:material_ui/material_ui.dart';

Future<ChatController> _openDemo(
  WidgetTester tester, {
  VoidCallback? onConnections,
  bool dark = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 760);
  addTearDown(tester.view.reset);
  final chat = ChatController.demoMode();
  addTearDown(chat.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: ChatView(
        chat: chat,
        onOpenWeb: () => fail('演示模式不能打开真实服务器'),
        onConnections: onConnections ?? () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  return chat;
}

void main() {
  testWidgets(
    'demo identifies itself and suggestions fill the composer without sending',
    (tester) async {
      var connected = false;
      final chat = await _openDemo(
        tester,
        onConnections: () => connected = true,
      );
      expect(find.text('本地演示'), findsOneWidget);
      expect(find.text('WebUI'), findsNothing);
      await tester.tap(find.text('介绍一下 Hermes Go'));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, '介绍一下 Hermes Go');
      expect(chat.messages, isEmpty);
      await tester.tap(find.text('连接'));
      await tester.pump();
      expect(connected, isTrue);
    },
  );

  testWidgets(
    'send a Chinese prompt, stream code, start a new chat and search history',
    (tester) async {
      final chat = await _openDemo(tester, dark: true);
      await tester.tap(find.text('写一段 Dart 代码'));
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      expect(find.byTooltip('停止生成'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(chat.streaming, isFalse);
      expect(chat.messages.first.text, '写一段 Dart 代码');
      expect(chat.messages.last.role, 'assistant');
      expect(chat.messages.last.text, isNotEmpty);
      expect(find.byTooltip('复制回复'), findsOneWidget);
      await tester.tap(find.byTooltip('新建对话'));
      await tester.pumpAndSettle();
      expect(chat.messages, isEmpty);
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      final search = find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'xxxxx-not-a-real-session');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的对话'), findsOneWidget);
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的对话'), findsNothing);
      final title = chat.sessions.first.title;
      final tile = find.descendant(
        of: find.byType(Drawer),
        matching: find.text(title),
      );
      await tester.tap(tile.first);
      await tester.pumpAndSettle();
      expect(chat.activeId, isNotNull);
      expect(chat.messages, isNotEmpty);
    },
  );

  testWidgets(
    'small phone keyboard stays below multiline input and generation can stop',
    (tester) async {
      final chat = await _openDemo(tester);
      tester.view.physicalSize = const Size(320, 570);
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '介绍一下 Hermes Go\n用中文。');
      await tester.pump();
      expect(
        tester.getBottomRight(find.byType(TextField)).dy,
        lessThanOrEqualTo(300),
      );
      await tester.tap(find.byTooltip('发送'));
      await tester.pump(const Duration(milliseconds: 80));
      expect(chat.streaming, isTrue);
      await tester.tap(find.byTooltip('停止生成'));
      await tester.pumpAndSettle();
      expect(chat.streaming, isFalse);
      expect(find.byTooltip('发送'), findsOneWidget);
    },
  );

  testWidgets(
    'unsent drafts stay with their session and clear on profile change',
    (tester) async {
      final chat = await _openDemo(tester);
      await chat.send('第一条消息');
      await tester.pumpAndSettle();
      final firstId = chat.activeId!;
      String draft() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      await tester.enterText(find.byType(TextField), '待补充的信息');
      chat.newChat();
      await tester.pumpAndSettle();
      expect(draft(), isEmpty);
      await tester.enterText(find.byType(TextField), '未发送的草稿');
      await chat.selectSession(firstId);
      await tester.pumpAndSettle();
      expect(draft(), '待补充的信息');
      chat.clearIdentity();
      await tester.pumpAndSettle();
      expect(draft(), isEmpty);
    },
  );

  testWidgets(
    'long messages allow scrolling back and jumping to the newest reply',
    (tester) async {
      final chat = await _openDemo(tester);
      await chat.send('长消息\n' * 60);
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      expect(scroll.position.extentAfter, lessThan(1));
      await tester.drag(find.byType(ListView), const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(find.byTooltip('回到最新消息'), findsOneWidget);
      await tester.tap(find.byTooltip('回到最新消息'));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, lessThan(1));
    },
  );
}
