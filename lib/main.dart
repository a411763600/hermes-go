import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'certificate.dart';
import 'chat_controller.dart';
import 'chat_view.dart';
import 'connection_view.dart';
import 'login_store.dart';
import 'model_catalog.dart';
import 'web_api.dart';

const serverKey = 'hermes.server.v1';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HermesGo());
}

class HermesGo extends StatelessWidget {
  const HermesGo({super.key});

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff286c60),
          brightness: brightness,
        ).copyWith(
          surface: Color(dark ? 0xff181a19 : 0xfffdfdfb),
          primary: Color(dark ? 0xff92d7c3 : 0xff286c60),
          onPrimary: Color(dark ? 0xff0a342c : 0xffffffff),
          outlineVariant: Color(dark ? 0xff414543 : 0xffdedfdb),
        );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Hermes Go',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: const ConnectionScreen(),
  );
}

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  final _address = TextEditingController();
  String? _error;
  bool _saved = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restore(launch: true));
  }

  Future<void> _restore({bool launch = false}) async {
    try {
      final value = await SharedPreferencesAsync().getString(serverKey);
      final pins = await CertificateStore.keys();
      if (!mounted) return;
      if (value != null && _address.text.isEmpty) _address.text = value;
      setState(() => _saved = value != null || pins.isNotEmpty);
      if (launch && value != null && _address.text == value && !_opening) {
        final endpoint = parseServer(value);
        if (endpoint.scheme == 'https' &&
            await LoginStore(endpoint).autoLaunch() &&
            mounted &&
            !_opening &&
            _address.text == value &&
            ModalRoute.of(context)?.isCurrent == true) {
          await _connect();
        }
      }
    } catch (_) {
      // A failure to read previous preferences must not block a new connection.
    }
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _forget() async {
    LoginStore? selected;
    try {
      final uri = parseServer(_address.text);
      if (uri.scheme == 'https') {
        final store = LoginStore(uri);
        if (await store.hasPassword()) selected = store;
      }
    } catch (_) {
      // Clearing all credentials also works with an incomplete address.
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除本机连接？'),
        content: const Text(
          '删除本机保存的所有网页登录密码、自动登录设置、默认模型、地址、证书指纹及 WebView Cookie。服务器上的对话会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          if (selected != null)
            TextButton(
              onPressed: () async {
                try {
                  await selected!.remove();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已删除此地址的密码并关闭自动登录。')),
                    );
                  }
                } catch (_) {
                  if (mounted) setState(() => _error = '清除失败，请重试。');
                }
                if (ctx.mounted) Navigator.pop(ctx, false);
              },
              child: const Text('仅删除此地址的密码'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('全部清除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await LoginStore.clear();
      await ModelMemory.clear();
      await CertificateStore.clear();
      await SharedPreferencesAsync().remove(serverKey);
      await WebViewCookieManager().clearCookies();
      if (!mounted) return;
      _address.clear();
      setState(() {
        _saved = false;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '清除失败，请在 Android 设置中清除应用存储。');
    }
  }

  Future<void> _connect() async {
    if (_opening || !mounted) return;
    _opening = true;
    try {
      await _openAddress();
    } finally {
      _opening = false;
    }
  }

  Future<void> _openAddress() async {
    FocusScope.of(context).unfocus();
    final Uri endpoint;
    try {
      endpoint = parseServer(_address.text);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }
    setState(() => _error = null);
    if (endpoint.scheme == 'http') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('连接未加密的地址？'),
          content: Text(
            '${endpoint.host} 使用 HTTP，登录信息和对话可能被同一网络中的其他人读取。仅在你信任的私有网络中继续。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('返回修改'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('继续连接'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionView(
          endpoint: endpoint,
          onConnected: () async {
            try {
              await SharedPreferencesAsync().setString(
                serverKey,
                endpoint.toString(),
              );
              if (mounted) setState(() => _saved = true);
            } catch (_) {
              // Address persistence is optional. Do not interrupt the active chat.
            }
          },
        ),
      ),
    );
    if (mounted) await _restore();
  }

  Future<void> _demo() async {
    final chat = ChatController.demoMode();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => ChatView(
          chat: chat,
          onConnections: () => Navigator.pop(ctx),
          onOpenWeb: () => Navigator.pop(ctx),
        ),
      ),
    );
    // The outgoing route may still be animating.
    chat.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Hermes Go',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18),
        ),
        centerTitle: false,
        backgroundColor: c.surface,
        actions: [
          if (_saved)
            IconButton(
              tooltip: '清除已保存的连接',
              icon: const Icon(Icons.link_off_rounded),
              onPressed: _forget,
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(horizontal: 26),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: bounds.maxHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CustomPaint(
                            size: const Size.square(50),
                            painter: Wing(c.primary),
                          ),
                          const SizedBox(height: 28),
                          const Text(
                            '连接你的 Hermes',
                            style: TextStyle(
                              fontSize: 28,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.8,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '填写手机可以访问的 WebUI 首页地址。首次连接自签名服务器时，先核对证书，再输入网页登录密码。',
                            style: TextStyle(
                              color: c.onSurfaceVariant,
                              height: 1.65,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 34),
                          TextField(
                            controller: _address,
                            key: const ValueKey('server'),
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.go,
                            autocorrect: false,
                            enableSuggestions: false,
                            onChanged: (_) {
                              if (_error != null) setState(() => _error = null);
                            },
                            onSubmitted: (_) => _connect(),
                            decoration: InputDecoration(
                              labelText: 'WebUI 地址',
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.always,
                              hintText: 'https://hermes.example.com',
                              hintStyle: TextStyle(
                                fontSize: 15,
                                color: c.onSurfaceVariant.withValues(alpha: .7),
                              ),
                              prefixIcon: const Icon(
                                Icons.language_outlined,
                                size: 21,
                              ),
                              errorText: _error,
                              errorMaxLines: 3,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderSide: BorderSide(color: c.outlineVariant),
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: FilledButton(
                              onPressed: _connect,
                              style: FilledButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: const Text(
                                '连接服务器',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: TextButton.icon(
                              onPressed: _demo,
                              icon: const Icon(
                                Icons.play_circle_outline_rounded,
                                size: 20,
                              ),
                              label: const Text('先试试本地演示'),
                            ),
                          ),
                          const SizedBox(height: 32),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 16,
                                color: c.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '请使用可信服务器的首页地址。局域网可填 http://电脑的局域网 IP:端口，手机上的 localhost 指向手机本身。',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.onSurfaceVariant,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
