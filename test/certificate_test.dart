import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_go/certificate.dart';
import 'package:hermes_go/private_api.dart';
import 'package:hermes_go/private_session.dart';

void main() {
  late Directory dir;
  late File pem;
  late File key;
  late HttpServer server;
  late Uri uri;
  late String hash;
  final received = <String>[];

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('hermes-go-test-');
    pem = File('${dir.path}/cert.pem');
    key = File('${dir.path}/key.pem');
    final generated = await Process.run('openssl', [
      'req',
      '-new',
      '-newkey',
      'rsa:2048',
      '-x509',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=127.0.0.1',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
      '-addext',
      'basicConstraints=critical,CA:FALSE',
      '-keyout',
      key.path,
      '-out',
      pem.path,
    ]);
    expect(
      generated.exitCode,
      0,
      reason: 'Tests require OpenSSL 1.1.1 or newer.',
    );
    hash = fingerprint(
      base64Decode(
        (await pem.readAsLines()).where((line) => !line.startsWith('-')).join(),
      ),
    );
    final context = SecurityContext()
      ..useCertificateChain(pem.path)
      ..usePrivateKey(key.path);
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    uri = Uri.parse('https://127.0.0.1:${server.port}/hermes/');
    server.listen(
      (req) async {
        final res = req.response;
        final path = req.uri.path;
        received.add(path);
        final body = await utf8.decodeStream(req);
        res.headers.contentType = ContentType.json;
        if (path == '/hermes/api/auth/status') {
          res.write(
            '{"auth_enabled":true,"password_auth_enabled":true,"logged_in":false}',
          );
        } else if (path == '/hermes/api/auth/login') {
          expect(req.headers.value('Origin'), uri.origin);
          expect(jsonDecode(body)['password'], 'test-only');
          res.cookies.add(
            Cookie('test', 'fixture')
              ..secure = true
              ..httpOnly = true
              ..path = '/',
          );
          res.write('{"ok":true}');
        } else {
          expect(req.cookies.single.value, 'fixture');
          if (path == '/hermes/') {
            res.headers.contentType = ContentType.html;
            res.write(
              '<script>window.__HERMES_CONFIG__={maxUploadBytes:20,csrfToken:"temporary"};</script>',
            );
          } else if (path == '/hermes/api/session/new') {
            expect(req.headers.value('X-Hermes-CSRF-Token'), 'temporary');
            res.write('{"session":{"session_id":"demo"}}');
          } else if (path == '/hermes/api/redirect') {
            res.statusCode = 307;
            res.headers.set('Location', '/forbidden');
          } else {
            fail('Unexpected request');
          }
        }
        await res.close();
      },
      onError: (Object _) {
        /* The initial untrusted handshake must fail. */
      },
    );
  });
  tearDownAll(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });
  setUp(received.clear);

  test(
    'untrusted and replaced leaves require review before any HTTP',
    () async {
      for (final saved in [null, '0' * 64]) {
        await expectLater(
          inspectServer(uri, saved, () {}),
          throwsA(
            isA<CertificateReview>()
                .having((r) => r.hash, 'SHA-256', hash)
                .having((r) => r.changed, 'changed', saved != null),
          ),
        );
      }
      expect(received, isEmpty);
    },
  );

  test(
    'file import accepts a single matching PEM or DER public certificate',
    () async {
      final bytes = await pem.readAsBytes();
      expect(matchesPublicFile(bytes, hash), isTrue);
      expect(matchesPublicFile(await key.readAsBytes(), hash), isFalse);
      expect(matchesPublicFile(bytes, '0' * 64), isFalse);
      expect(
        matchesPublicFile(
          utf8.encode('${utf8.decode(bytes)}\n${utf8.decode(bytes)}'),
          hash,
        ),
        isFalse,
      );
      final der = base64Decode(
        (await pem.readAsLines()).where((line) => !line.startsWith('-')).join(),
      );
      expect(matchesPublicFile(der, hash), isTrue);
      expect(matchesPublicFile(der, '0' * 64), isFalse);
    },
  );

  test(
    'reviewing the displayed certificate does not send application data',
    () async {
      final CertificateReview displayed;
      try {
        await inspectServer(uri, null, () {});
        fail('An unknown certificate must require explicit confirmation');
      } on CertificateReview catch (review) {
        displayed = review;
      }
      expect(displayed.hash, hash);
      expect(received, isEmpty);
      await expectLater(
        VerifiedServer.verify(uri, displayed.leaf, '0' * 64),
        throwsA(isA<String>()),
      );
      await VerifiedServer.verify(uri, displayed.leaf, displayed.hash);
      expect(received, isEmpty);
    },
  );

  test(
    'verified login, session cookie and CSRF work under a subpath',
    () async {
      final verified = (await inspectServer(uri, hash, () {}))!;
      var expired = false;
      final session = PrivateSession(verified, () => expired = true);
      addTearDown(session.dispose);
      expect(await session.needsLogin(), isTrue);
      await session.signIn('test-only');
      final api = PrivateApi(session.request);
      addTearDown(api.dispose);
      expect((await api.call('new'))['id'], 'demo');
      await expectLater(
        session.request('api/../..', null),
        throwsA(isA<String>()),
      );
      await expectLater(
        session.request('api/redirect', null),
        throwsA(isA<String>()),
      );
      expect(expired, isTrue);
      expect(received, [
        '/hermes/api/auth/status',
        '/hermes/api/auth/login',
        '/hermes/',
        '/hermes/api/session/new',
        '/hermes/api/redirect',
      ]);
    },
  );

  test('same certificate cannot authorize another port', () async {
    final verified = (await inspectServer(uri, hash, () {}))!;
    final client = verified.createClient();
    addTearDown(() => client.close(force: true));
    await expectLater(
      client.getUrl(uri.replace(port: 1)),
      throwsA(isA<String>()),
    );
    expect(received, isEmpty);
  });
  test('a matching pin cannot override an invalid DNS name', () async {
    await expectLater(
      inspectServer(uri.replace(host: 'localhost'), hash, () {}),
      throwsA(isA<HandshakeException>()),
    );
    expect(received, isEmpty);
  });
}
