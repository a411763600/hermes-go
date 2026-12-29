import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/certificate_panel.dart';
import 'package:material_ui/material_ui.dart';

const _digest =
    '000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F';
const _first = '信任此证书并继续';
const _replace = '信任新证书并继续';
const _file = '从文件导入证书';

Future<void> _show(
  WidgetTester tester, {
  bool changed = false,
  bool busy = false,
  String? error,
  bool dark = false,
  double scale = 1,
  VoidCallback? onConfirm,
  VoidCallback? onImport,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: CertificatePanel(
                endpoint: Uri.parse('https://server.example:8788/'),
                fingerprint: _digest,
                validUntil: DateTime(2032, 4, 5),
                changed: changed,
                busy: busy,
                error: error,
                onConfirm: onConfirm ?? () => fail('Unexpected trust decision'),
                onImport: onImport ?? () => fail('Unexpected file selection'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'first review shows the full fingerprint without an input field',
    (tester) async {
      var accepted = 0;
      await _show(tester, onConfirm: () => accepted++);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('server.example:8788'), findsOneWidget);
      expect(find.textContaining('2032-04-05'), findsOneWidget);
      expect(
        find.text(
          '00:01:02:03:04:05:06:07\n'
          '08:09:0A:0B:0C:0D:0E:0F\n'
          '10:11:12:13:14:15:16:17\n'
          '18:19:1A:1B:1C:1D:1E:1F',
        ),
        findsOneWidget,
      );
      expect(find.text(_replace), findsNothing);
      expect(find.text(_file), findsOneWidget);
      expect(accepted, 0);
      await tester.tap(find.text(_first));
      await tester.pump();
      expect(accepted, 1);
    },
  );

  testWidgets('a replacement certificate requires its own explicit approval', (
    tester,
  ) async {
    var accepted = 0;
    await _show(tester, changed: true, onConfirm: () => accepted++);
    expect(find.text('服务器证书已更换'), findsOneWidget);
    expect(find.text(_first), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(accepted, 0);
    await tester.tap(find.text(_replace));
    await tester.pump();
    expect(accepted, 1);
  });

  testWidgets(
    'import is independent and a failed import never confirms trust',
    (tester) async {
      var imports = 0;
      await _show(tester, onImport: () => imports++);
      expect(imports, 0);
      await tester.tap(find.text(_file));
      await tester.pump();
      expect(imports, 1);
      const message = '证书文件不匹配。';
      await _show(tester, error: message);
      expect(find.text(message), findsOneWidget);
      expect(find.text(_file), findsOneWidget);
    },
  );

  testWidgets('neither action accepts a second tap during verification', (
    tester,
  ) async {
    await _show(tester);
    final confirm = tester.getCenter(find.text(_first));
    final importFile = tester.getCenter(find.text(_file));
    await _show(tester, busy: true);
    await tester.tapAt(confirm);
    await tester.tapAt(importFile);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'small screen with large text in dark mode keeps actions reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      await _show(tester, changed: true, dark: true, scale: 1.8);
      for (final action in [_replace, _file]) {
        final target = find.text(action);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
