part of '../chat_view.dart';

const _deviceFiles = MethodChannel('hermes_go/files');

Future<List<PendingFile>> _pickFiles(BuildContext context) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final item in [
              ('camera', '拍照', Icons.photo_camera_outlined),
              ('album', '相册', Icons.photo_library_outlined),
              ('file', '附件', Icons.folder_open_rounded),
            ])
              TextButton(
                onPressed: () => Navigator.pop(ctx, item.$1),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.surface,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(item.$3, size: 30),
                    ),
                    const SizedBox(height: 8),
                    Text(item.$2),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
  if (action == null) return [];
  final list = await _deviceFiles.invokeListMethod<dynamic>(action);
  return [
    for (final item in list ?? const [])
      PendingFile(
        _cleanName(item['name'] as String),
        item['bytes'] as Uint8List,
      ),
  ];
}

String _cleanName(String name) {
  final clean = name.replaceAll(RegExp(r'[\x00-\x1f\x7f"\\/]'), '_').trim();
  if (clean.isEmpty || clean == '.' || clean == '..' || clean.length > 240) {
    throw const FormatException();
  }
  return clean;
}

class _Tray extends StatelessWidget {
  const _Tray({required this.files, required this.remove});
  final List<PendingFile> files;
  final ValueChanged<PendingFile> remove;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 70,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        for (final file in files)
          Card(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (RegExp(
                  r'\.(png|jpe?g|gif|webp|bmp)$',
                  caseSensitive: false,
                ).hasMatch(file.name))
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      file.bytes,
                      width: 58,
                      height: 58,
                      fit: BoxFit.cover,
                      cacheWidth: 150,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.image_not_supported_outlined),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: SizedBox(
                      width: 110,
                      child: Text(
                        file.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: '移除附件',
                  onPressed: () => remove(file),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class _SentFile extends StatefulWidget {
  const _SentFile({super.key, required this.chat, required this.name});
  final ChatController chat;
  final String name;
  @override
  State<_SentFile> createState() => _SentFileState();
}

class _SentFileState extends State<_SentFile> {
  bool playing = false;
  int ticket = 0;
  void stop() {
    ticket++;
    if (playing) {
      unawaited(
        _deviceFiles.invokeMethod<void>('stop').catchError((Object _) {}),
      );
    }
    playing = false;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  Future<void> play() async {
    if (playing) {
      setState(stop);
      return;
    }
    final t = ++ticket;
    setState(() => playing = true);
    try {
      final bytes = await widget.chat.voiceBytes(widget.name);
      if (mounted && ticket == t) {
        await _deviceFiles.invokeMethod<void>('play', bytes);
      }
    } catch (_) {
      if (mounted && ticket == t) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('语音无法播放，请检查服务器附件。')));
      }
    } finally {
      if (mounted && ticket == t) setState(() => playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!voiceFile(widget.name)) {
      return Chip(
        avatar: const Icon(Icons.attach_file, size: 16),
        label: Text(widget.name, overflow: TextOverflow.ellipsis),
      );
    }
    return FilledButton.tonalIcon(
      onPressed: play,
      icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
      label: Text(
        '${playing ? '停止播放' : '播放语音'}  ·  ${widget.name.split('-').last.split('.').first} 秒',
      ),
    );
  }
}
