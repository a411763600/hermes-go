// Run explicitly with flutter test ci/check_private_test.dart. Uses the real
// pinned Python handlers in a temporary profile, without an agent or model.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/certificate.dart';
import 'package:hermes_go/private_api.dart';
import 'package:hermes_go/private_session.dart';

void main() {
  test(
    'native HTTPS login, list, new and load against the pinned WebUI',
    () async {
      final random = Random.secure();
      final secret = fingerprint(List.generate(32, (_) => random.nextInt(256)));
      final server = await Process.start(
        Platform.isWindows ? 'python' : 'python3',
        ['-B', 'ci/check_webui.py', '--private'],
      );
      final errors = server.stderr.transform(utf8.decoder).join();
      final ready = Completer<List<String>>();
      server.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (line.startsWith('READY ') && !ready.isCompleted) {
                ready.complete(line.split(' '));
              }
            },
            onDone: () {
              if (!ready.isCompleted) {
                ready.completeError('WebUI failed to start.');
              }
            },
          );
      addTearDown(() async {
        await server.stdin.close();
        final code = await server.exitCode.timeout(
          const Duration(seconds: 12),
          onTimeout: () {
            server.kill();
            return -1;
          },
        );
        if (code != 0) fail(await errors);
      });
      server.stdin.writeln(secret);
      final info = await ready.future.timeout(const Duration(seconds: 20));
      final uri = Uri(
        scheme: 'https',
        host: '127.0.0.1',
        port: int.parse(info[1]),
        path: '/',
      );
      final verified = (await inspectServer(
        uri,
        info[2].toUpperCase(),
        () {},
      ))!;
      final session = PrivateSession(verified, () => fail('Unexpected logout'));
      addTearDown(session.dispose);
      expect(await session.needsLogin(), isTrue);
      await session.signIn(secret);
      final api = PrivateApi(session.request);
      addTearDown(api.dispose);
      expect((await api.call('list'))['sessions'], isList);
      expect((await api.call('models'))['groups'], isList);
      final created = await api.call('new', {
        'model': 'preview-small',
        'model_provider': 'custom',
      });
      expect(created['model'], 'preview-small');
      final changed = await api.call('setModel', {
        'sessionId': created['id'],
        'model': 'preview-large',
        'model_provider': 'custom',
      });
      expect(changed['model'], 'preview-large');
      final loaded = await api.call('load', {'sessionId': created['id']});
      expect(loaded['id'], created['id']);
      expect(loaded['model'], 'preview-large');
      expect(loaded['model_provider'], 'custom');
      expect(loaded['input_tokens'], 0);
      expect(loaded['output_tokens'], 0);
      expect(loaded['messages'], isList);
      final insights = await api.call('insights', {'days': 7});
      expect(insights['period_days'], 7);
      expect(insights['daily_tokens'], hasLength(7));
      expect(
        insights['total_tokens'],
        insights['total_input_tokens'] + insights['total_output_tokens'],
      );
      final custom = await api.call('insights', {
        'start': '2024-02-28',
        'end': '2024-03-01',
      });
      expect(custom['period_days'], 3);
      expect(custom['mode'], 'custom');
      expect((await api.call('skills'))['total_invocations'], 5);
      final media = await api.call('media', {
        'sessionId': created['id'],
        'path': utf8.decode(base64Decode(info[3])),
      });
      expect(
        fingerprint(media['bytes']),
        fingerprint(await File('assets/hermes_go.png').readAsBytes()),
      );
    },
  );
}
