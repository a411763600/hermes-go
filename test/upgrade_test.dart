import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/chat_controller.dart';
import 'package:hermes_go/chat_view.dart';
import 'package:hermes_go/login_store.dart';
import 'package:hermes_go/model_catalog.dart';
import 'package:material_ui/material_ui.dart';

const _catalog = {
  'active_provider': 'custom:local',
  'default_model': 'primary',
  'groups': [
    {
      'provider': 'Local',
      'provider_id': 'custom:local',
      'models': [
        {'id': 'primary', 'label': 'Primary'},
      ],
      'extra_models': [
        {'id': '@custom:local:small', 'label': 'Small'},
      ],
    },
    {
      'provider': 'Cloud',
      'provider_id': 'cloud',
      'models': [
        {'id': 'small', 'label': 'Cloud Small'},
      ],
    },
  ],
};

class _Api implements HermesApi {
  @override
  Stream<Json> get events => const Stream.empty();
  final calls = <String, Json>{};
  bool failUpdate = false;
  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    calls[op] = args;
    switch (op) {
      case 'models':
        return _catalog;
      case 'live':
        return {
          'models': ['realtime', 'primary'],
        };
      case 'load':
        return {
          'id': args['sessionId'],
          'title': 'History',
          'model': 'small',
          'model_provider': 'cloud',
          'messages': [
            {'role': 'user', 'text': 'Test'},
          ],
          'input_tokens': 1200,
          'output_tokens': 345,
          'cache_read_tokens': 700,
          'cache_write_tokens': 70,
          'truncated': true,
        };
      case 'setModel':
        if (failUpdate) throw 'no';
        return {'id': args['sessionId'], ...args};
      case 'new':
        return {'id': 'one', 'title': 'New', ...args};
      case 'send':
        return {'streamId': 'reply'};
      case 'list':
        return {'sessions': [], 'activeProfile': 'default'};
      default:
        return {};
    }
  }
}

void main() {
  test('main, overflow and live models keep independent provider routes', () {
    final result = ModelCatalog.parse(_catalog, live: ['realtime', 'primary']);
    expect(result.choices.length, 4);
    expect(result.fallback!.label, 'Primary');
    expect(result.choices.where((entry) => entry.id == 'small'), hasLength(2));
    expect(result.choices.last.provider, 'custom:local');
    expect(
      ModelCatalog.parse({
        'configured_model_badges': {
          'x': {'provider': 'vendor'},
        },
      }).choices.single.id,
      'x',
    );
    expect(
      ModelCatalog.parse({'groups': [], 'default_model': 'default'})
          .fallback!
          .id,
      'default',
    );
  });

  test('usage respects reported totals, zero and unknown partial data', () {
    expect(SessionUsage.fromSession({'input_tokens': 1}).total, isNull);
    expect(
      SessionUsage.fromSession({'input_tokens': 0, 'output_tokens': 0}).total,
      0,
    );
    expect(
      SessionUsage.fromSession({
        'input_tokens': 1,
        'output_tokens': 2,
        'cache_read_tokens': 1,
      }).total,
      3,
    );
    expect(
      SessionUsage.fromSession({
        'total_tokens': '50',
        'input_tokens': 1,
        'output_tokens': 2,
      }).total,
      50,
    );
    expect(
      SessionUsage.fromSession({'input_tokens': -1, 'output_tokens': 1}).total,
      isNull,
    );
  });

  test('new and existing sessions use explicit routes and snapshots never double-count', () async {
    final api = _Api();
    final chat = ChatController(api, 'example');
    addTearDown(chat.dispose);
    await chat.refreshModels();
    final selected = chat.catalog!.choices[1];
    await chat.chooseModel(selected);
    await chat.selectSession('old');
    expect(chat.currentModel!.provider, 'cloud');
    await chat.refresh();
    expect(chat.usage.total, 1545);
    await chat.chooseModel(selected);
    expect(api.calls['setModel'], {'sessionId': 'old', ...selected.route});
    expect(chat.currentModel!.label, 'Small');
    api.failUpdate = true;
    await chat.chooseModel(chat.catalog!.choices.first);
    expect(chat.currentModel!.label, 'Small');
    expect(chat.error, isNotNull);
    chat.newChat();
    expect(chat.usage.total, isNull);
    await chat.send('Hello');
    expect(api.calls['new'], selected.route);
    expect(api.calls['send']!['model_provider'], 'custom:local');
    expect(api.calls['send']!['model'], 'small');
    expect(chat.canChoose, isFalse);
  });

  testWidgets(
    'model search, token details and double back preserve active chat',
    (t) async {
      final api = _Api();
      final chat = ChatController(api, 'example');
      addTearDown(chat.dispose);
      var background = 0;
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(connectionChannel, (call) async {
        if (call.method == 'background') background++;
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(connectionChannel, null),
      );
      await chat.refreshModels();
      await chat.selectSession('old');
      await t.pumpWidget(
        MaterialApp(
          home: ChatView(
            chat: chat,
            onConnections: () => fail('Unexpected exit'),
            onOpenWeb: () {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('累计 1,545 Token'));
      await t.pumpAndSettle();
      expect(find.text('1,200'), findsOneWidget);
      expect(find.text('345'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.tap(find.text('Cloud Small'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'realtime');
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, 'realtime'));
      await t.pumpAndSettle();
      expect(chat.currentModel!.id, 'realtime');
      await t.tap(find.byTooltip('历史对话'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(background, 0);
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('再按一次返回键退到后台'), findsOneWidget);
      expect(background, 0);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(background, 1);
      expect(chat.activeId, 'old');
    },
  );

  testWidgets(
    'login storage isolates mount path and port, never accepts HTTP',
    (t) async {
      final calls = <MethodCall>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(connectionChannel, (call) async {
        calls.add(call);
        return false;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(connectionChannel, null),
      );
      for (final url in [
        'https://example.com/a/',
        'https://example.com/b/',
        'https://example.com:8443/a/',
      ]) {
        await LoginStore(Uri.parse(url)).autoLaunch();
      }
      expect(calls.map((c) => c.arguments['scope']).toSet(), hasLength(3));
      expect(calls.every((c) => !c.arguments.containsKey('password')), isTrue);
      await expectLater(
        LoginStore(Uri.parse('http://localhost/')).autoLaunch(),
        throwsStateError,
      );
      expect(calls.length, 3);
    },
  );
}
