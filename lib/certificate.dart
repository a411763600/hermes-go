import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _deadline = Duration(seconds: 10);

String fingerprint(List<int> der) =>
    sha256.convert(der).toString().toUpperCase();

String formatFingerprint(String hex) =>
    RegExp('..').allMatches(hex).map((part) => part[0]).join(':');

bool matchesPublicFile(Uint8List bytes, String expected) {
  if (bytes.isEmpty || bytes.length > 32768) return false;
  if (bytes.first == 0x30) return fingerprint(bytes) == expected;
  final pem = ascii.decode(bytes, allowInvalid: true).trim();
  final match = RegExp(
    r'^-----BEGIN CERTIFICATE-----\s+([A-Za-z0-9+/=\s]+)\s+-----END CERTIFICATE-----$',
  ).firstMatch(pem);
  if (match == null) return false;
  try {
    return fingerprint(base64Decode(match[1]!.replaceAll(RegExp(r'\s'), ''))) ==
        expected;
  } on FormatException {
    return false;
  }
}

/// Store only public leaf fingerprints. On each connection the certificate
/// bytes are recovered from the peer, matched, and validated by the TLS stack.
class CertificateStore {
  static const _prefix = 'hermes.cert.v1.';
  static String _key(Uri server) =>
      _prefix + fingerprint(utf8.encode(server.origin));

  static Future<String?> read(Uri server) =>
      SharedPreferencesAsync().getString(_key(server));

  static Future<void> save(Uri server, String hash) =>
      SharedPreferencesAsync().setString(_key(server), hash);

  static Future<Set<String>> keys() async =>
      (await SharedPreferencesAsync().getKeys())
          .where((k) => k.startsWith(_prefix))
          .toSet();

  static Future<void> clear() async {
    for (final key in await keys()) {
      await SharedPreferencesAsync().remove(key);
    }
  }
}

class CertificateReview implements Exception {
  const CertificateReview(this.leaf, this.changed);
  final X509Certificate leaf;
  final bool changed;
  String get hash => fingerprint(leaf.der);
  @override
  String toString() => changed ? '服务器证书已更换' : '服务器证书未受系统信任';
}

bool validNow(X509Certificate leaf) {
  final now = DateTime.now();
  return !now.isBefore(leaf.startValidity) && now.isBefore(leaf.endValidity);
}

/// Returns null for the ordinary WebView route. Never approves a bad
/// certificate in a callback. No application bytes are sent on this socket.
Future<VerifiedServer?> inspectServer(
  Uri server,
  String? saved,
  void Function() connected, {
  void Function(VerifiedServer)? systemTrusted,
}) async {
  final tcp = await Socket.connect(
    server.host,
    server.port,
    timeout: _deadline,
  );
  connected();
  if (server.scheme == 'http') {
    tcp.destroy();
    return null;
  }
  SecureSocket? tls;
  X509Certificate? rejected;
  late X509Certificate leaf;
  try {
    tls = await SecureSocket.secure(
      tcp,
      host: server.host,
      onBadCertificate: (cert) {
        rejected = cert;
        return false;
      },
    ).timeout(_deadline);
    leaf = tls.peerCertificate!;
  } on HandshakeException {
    if (rejected == null) rethrow;
    leaf = rejected!;
  } finally {
    (tls ?? tcp).destroy();
  }
  if (!validNow(leaf)) throw '证书已过期或尚未生效，请检查设备时间和服务器证书。';
  if (saved == null && rejected == null) {
    systemTrusted?.call(
      VerifiedServer._(
        server,
        fingerprint(leaf.der),
        SecurityContext.defaultContext,
      ),
    );
    return null;
  }
  if (saved != fingerprint(leaf.der)) {
    throw CertificateReview(leaf, saved != null);
  }
  return VerifiedServer.verify(server, leaf, saved!);
}

/// Explicitly trusted certificate for exactly one HTTPS origin. Each new TLS
/// socket must pass platform name/date/trust checks and match the exact leaf
/// before the HTTP client is allowed to write any headers or request body.
class VerifiedServer {
  VerifiedServer._(this.endpoint, this._hash, this._context);
  final Uri endpoint;
  final String _hash;
  String get certificateId => _hash;
  final SecurityContext _context;

  static Future<VerifiedServer> verify(
    Uri endpoint,
    X509Certificate leaf,
    String hash,
  ) async {
    if (endpoint.scheme != 'https' ||
        endpoint.userInfo.isNotEmpty ||
        !validNow(leaf) ||
        fingerprint(leaf.der) != hash) {
      throw '证书与目标服务器不匹配。';
    }
    final context = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(leaf.pem));
    final target = VerifiedServer._(endpoint, hash, context);
    final socket = await (await target._connect(endpoint, null, null)).socket;
    socket.destroy();
    return target;
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (uri.origin != endpoint.origin ||
        uri.userInfo.isNotEmpty ||
        proxyHost != null ||
        proxyPort != null) {
      throw '无法向其他地址发送请求。';
    }
    final task = await SecureSocket.startConnect(
      uri.host,
      uri.port,
      context: _context,
    );
    Future<Socket> checked() async {
      final socket = await task.socket.timeout(
        _deadline,
        onTimeout: () {
          task.cancel();
          throw TimeoutException('TLS');
        },
      );
      final leaf = socket.peerCertificate;
      if (leaf == null || !validNow(leaf) || fingerprint(leaf.der) != _hash) {
        socket.destroy();
        throw const HandshakeException('Server identity changed');
      }
      return socket;
    }

    return ConnectionTask.fromSocket(checked(), task.cancel);
  }

  HttpClient createClient() => HttpClient(context: _context)
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = _connect
    ..connectionTimeout = _deadline;
}
