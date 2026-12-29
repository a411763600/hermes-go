part of '../chat_view.dart';

// Parse inside Markdown, preserving literal code blocks and inline code.
class _MediaSyntax extends md.InlineSyntax {
  _MediaSyntax()
    : super(
        r'MEDIA:([^\s)\]<>\x60]+?\.(?:png|jpe?g|webp|gif|bmp))(?=$|[\s)\]<>\x60。，、！？；,;!]|[.](?:\s|$))',
        caseSensitive: false,
        startCharacter: 77,
      );
  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final path = match[1]!;
    if (!localImagePath(path)) return false;
    final image = md.Element.empty('img');
    image.attributes['src'] = Uri(
      scheme: 'hermes-media',
      queryParameters: {'path': path},
    ).toString();
    parser.addNode(image);
    return true;
  }
}

String? _imagePath(Uri url) {
  if (url.hasAuthority && url.host.isNotEmpty) return null;
  try {
    final path = switch (url.scheme) {
      'hermes-media' => url.queryParameters['path'],
      'file' || '' => Uri.decodeComponent(url.path),
      _ => null,
    };
    return path != null && localImagePath(path) ? path : null;
  } on FormatException {
    return null;
  }
}

class _ImagePreview extends StatefulWidget {
  const _ImagePreview({super.key, required this.pending, required this.load});
  final bool pending;
  final Future<Uint8List> Function() load;
  @override
  State<_ImagePreview> createState() => _ImagePreviewState();
}

class _ImagePreviewState extends State<_ImagePreview> {
  Uint8List? _bytes;
  bool _failed = false;
  int _width = 0, _height = 0;
  @override
  void initState() {
    super.initState();
    if (!widget.pending) unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final bytes = await widget.load();
      if (!mounted) return;
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final info = await ui.ImageDescriptor.encoded(buffer);
        _width = info.width;
        _height = info.height;
        info.dispose();
      } finally {
        buffer.dispose();
      }
      if (_width <= 0 || _height <= 0 || _width * _height > 40000000) {
        throw '尺寸过大';
      }
      if (mounted) setState(() => _bytes = bytes);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _retry() => Center(
    child: TextButton.icon(
      onPressed: () {
        setState(() {
          _failed = false;
          _bytes = null;
        });
        unawaited(_read());
      },
      icon: const Icon(Icons.refresh_rounded),
      label: const Text('图片加载失败，点此重试'),
    ),
  );

  Widget _image(Uint8List bytes, int maxSide, {bool full = false}) {
    final landscape = _width >= _height;
    return Image.memory(
      bytes,
      fit: BoxFit.contain,
      cacheWidth: landscape && _width > maxSide ? maxSide : null,
      cacheHeight: !landscape && _height > maxSide ? maxSide : null,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => full
          ? const Center(
              child: Text('图片无法显示', style: TextStyle(color: Colors.white)),
            )
          : _retry(),
    );
  }

  void _open(Uint8List bytes) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                maxScale: 6,
                child: _image(bytes, 3072, full: true),
              ),
              Positioned(
                top: 8,
                left: 8,
                child: SafeArea(
                  child: IconButton.filled(
                    tooltip: '关闭图片',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final size = (MediaQuery.sizeOf(context).width - 36)
        .clamp(96.0, 320.0)
        .toDouble();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: SizedBox(
            width: size,
            height: size,
            child: _failed
                ? _retry()
                : bytes == null
                ? const Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: '正在加载图片',
                      strokeWidth: 2,
                    ),
                  )
                : Semantics(
                    button: true,
                    label: '全屏查看图片',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _open(bytes),
                      child: _image(bytes, 960),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
