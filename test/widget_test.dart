import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/main.dart';
import 'package:hermes_go/web_api.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'address validation preserves prefixes and validates the server origin',
    () {
      expect(
        parseServer(' sample.example/hermes ').toString(),
        'https://sample.example/hermes/',
      );
      expect(
        parseServer('http://192.168.1.10:8787').toString(),
        'http://192.168.1.10:8787/',
      );
      expect(parseServer('http://100.122.10.25:8787').host, '100.122.10.25');
      for (final bad in [
        '',
        'http://example.com',
        'http://172.40.0.1',
        'https://example.com/?token=abc',
        'https://u:p@sample.example',
        'file:///tmp/',
        'javascript:alert(1)',
        'https://example.com#fragment',
      ]) {
        expect(() => parseServer(bad), throwsA(anything), reason: bad);
      }
      final server = parseServer('https://example.com/');
      expect(sameOrigin(server, 'https://example.com/login'), isTrue);
      expect(sameOrigin(server, 'https://example.com:8000/'), isFalse);
      expect(sameOrigin(server, 'https://example.com.a.example/'), isFalse);
      expect(sameOrigin(server, 'http://example.com/'), isFalse);
    },
  );

  testWidgets(
    'entry validates input, prompts for HTTP, opens and closes local demo',
    (t) async {
      t.view.physicalSize = const Size(375, 750);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(const HermesGo());
      await t.pumpAndSettle();
      await t.tap(find.text('连接服务器'));
      await t.pumpAndSettle();
      expect(find.textContaining('请输入你的'), findsOneWidget);
      await t.enterText(
        find.byKey(const ValueKey('server')),
        'http://192.168.1.3:8787',
      );
      await t.tap(find.text('连接服务器'));
      await t.pumpAndSettle();
      expect(find.text('连接未加密的地址？'), findsOneWidget);
      await t.tap(find.text('返回修改'));
      await t.pumpAndSettle();
      await t.tap(find.text('先试试本地演示'));
      await t.pumpAndSettle();
      expect(find.text('今天想做点什么？'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('连接服务器'), findsOneWidget);
    },
  );
}
