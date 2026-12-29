// Exercise real certificate replacement on one socket address, independently
// of the Android emulator. The loopback fixture never receives credentials.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/certificate.dart';
import 'package:hermes_go/private_session.dart';

void main() {
  test('a new leaf blocks both a reconnect and a pending client', () async {
    final fixture = await Process.start(
      Platform.isWindows ? 'python' : 'python3',
      [
        '-X',
        'utf8',
        '-B',
        '-u',
        '-c',
        '''
import sys
sys.path.insert(0, "ci")
from fixture import serving

with serving(0, secure=True) as server:
    print(server.server_port, server.fingerprint)
    for command in sys.stdin:
        if command.strip() == "replace":
            server.rotate_certificate()
            print(server.fingerprint)
        else:
            print(server.stats()["auth_checks"])
''',
      ],
    );
    final stream = StreamIterator(
      fixture.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final errors = fixture.stderr.transform(utf8.decoder).join();
    addTearDown(() async {
      await fixture.stdin.close();
      await stream.cancel();
      final code = await fixture.exitCode.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          fixture.kill();
          return -1;
        },
      );
      if (code != 0) fail(await errors);
    });
    Future<String> read() async {
      expect(
        await stream.moveNext().timeout(const Duration(seconds: 10)),
        isTrue,
      );
      return stream.current;
    }

    final first = (await read()).split(' ');
    final uri = Uri(
      scheme: 'https',
      host: '127.0.0.1',
      port: int.parse(first[0]),
      path: '/',
    );
    final hash = first[1].toUpperCase();
    final CertificateReview displayed;
    try {
      await inspectServer(uri, null, () {});
      fail('First use requires user confirmation');
    } on CertificateReview catch (review) {
      displayed = review;
    }
    expect(displayed.hash, hash);
    final target = (await inspectServer(uri, hash, () {}))!;
    final client = PrivateSession(target, () => fail('Unexpected logout'));
    addTearDown(client.dispose);
    expect(await client.needsLogin(), isTrue);
    final repeated = (await inspectServer(uri, hash, () {}))!;
    final pending = PrivateSession(repeated, () => fail('Unexpected logout'));
    addTearDown(pending.dispose);
    fixture.stdin.writeln('replace');
    final next = (await read()).toUpperCase();
    expect(next, isNot(hash));
    // If the server rotated while the user was comparing the fingerprint,
    // the original button cannot approve the replacement certificate.
    await expectLater(
      VerifiedServer.verify(uri, displayed.leaf, displayed.hash),
      throwsA(isA<HandshakeException>()),
    );
    await expectLater(pending.needsLogin(), throwsA(contains('证书验证失败')));
    await expectLater(
      inspectServer(uri, hash, () {}),
      throwsA(
        isA<CertificateReview>()
            .having((r) => r.changed, 'changed', isTrue)
            .having((r) => r.hash, 'new fingerprint', next),
      ),
    );
    fixture.stdin.writeln('checks');
    expect(await read(), '1');
  });
}
