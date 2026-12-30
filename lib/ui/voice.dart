part of '../chat_view.dart';

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet({
    super.key,
    this.raw = false,
    this.finish,
    required this.chat,
    required this.valid,
    required this.hasDraft,
  });
  final bool raw;
  final void Function(String?, PendingFile?)? finish;
  final ChatController chat;
  final bool Function() valid;
  final bool hasDraft;
  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> with WidgetsBindingObserver {
  static const mic = MethodChannel('hermes_go/voice');
  static const setting = 'voice.autoSend';
  SharedPreferencesAsync get prefs => SharedPreferencesAsync();
  int ticks = 0;
  bool limitReached = false;
  bool sliding = false;
  bool get held => widget.finish != null;
  void slide(bool v) {
    if (mounted && !closed && sliding != v) setState(() => sliding = v);
  }

  void release(bool cancel) {
    if (closed || limitReached) return;
    if (cancel || sliding || phase != '正在录音') {
      _cancel();
      return;
    }
    _stop();
  }

  final bars = List<double>.filled(30, 0, growable: true);
  Timer? timer;
  Uint8List? audio;
  String phase = '准备录音';
  String? error;
  bool auto = false, closed = false, sampling = false;
  bool get valid =>
      mounted &&
      !closed &&
      widget.valid() &&
      ModalRoute.of(context)?.isCurrent == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  void _clean() {
    closed = true;
    timer?.cancel();
    audio = null;
    unawaited(mic.invokeMethod<void>('cancel').catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!closed) _clean();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && mounted && !closed) {
      _cancel();
    }
  }

  void _cancel() {
    if (closed) return;
    _clean();
    if (held) {
      widget.finish!(null, null);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
  }

  void _fail(String message) {
    if (!mounted || closed) return;
    timer?.cancel();
    setState(() {
      phase = '操作未完成';
      error = message;
    });
  }

  Future<bool> _local() async {
    final cap = await widget.chat.voiceCapability();
    return cap['available'] == true && cap['provider'] == 'local';
  }

  Future<void> _start() async {
    setState(() {
      error = null;
      phase = '检查本地识别服务';
    });
    try {
      try {
        auto = await prefs.getBool(setting) ?? false;
      } catch (_) {
        auto = false;
      }
      if (!valid) return;
      if (!held && !await _local()) {
        _fail('服务器本地识别不可用，请检查 WebUI 语音设置。');
        return;
      }
      if (!valid) return;
      setState(() => phase = '准备麦克风');
      if (await mic.invokeMethod<bool>('permission') != true) {
        _fail('请在系统设置中允许 Hermes Go 使用麦克风。');
        return;
      }
      if (!valid) return;
      await mic.invokeMethod<void>('start');
      if (!valid) {
        _cancel();
        return;
      }
      ticks = 0;
      limitReached = false;
      bars.fillRange(0, bars.length, 0);
      setState(() => phase = '正在录音');
      timer = Timer.periodic(const Duration(milliseconds: 100), (tick) async {
        if (!valid) {
          _cancel();
          return;
        }
        ticks = tick.tick;
        if (ticks >= 1800) {
          limitReached = true;
          _stop();
          return;
        }
        if (sampling) return;
        sampling = true;
        try {
          final n = await mic.invokeMethod<int>('level') ?? 0;
          if (mounted && !closed && phase == '正在录音') {
            setState(() {
              bars.removeAt(0);
              bars.add((n / 15000).clamp(0.0, 1.0));
            });
          }
        } catch (_) {
          if (phase == '正在录音') _fail('录音已中断，请重新录音。');
        } finally {
          sampling = false;
        }
      });
    } catch (_) {
      _fail(phase == '准备麦克风' ? '无法启动麦克风，请检查权限或其他录音应用。' : '连接失败，请检查服务器。');
    }
  }

  Future<void> _stop() async {
    if (phase != '正在录音') return;
    timer?.cancel();

    setState(() => phase = '处理录音');
    try {
      final bytes = await mic.invokeMethod<Uint8List>('stop');
      if (!valid) return;
      if (bytes == null || bytes.isEmpty || ticks < 5) {
        _fail('录音太短，请重新录音。');
        return;
      }
      audio = bytes;
      await _upload();
    } catch (_) {
      _fail('录音失败，请重新录音。');
    }
  }

  Future<void> _upload() async {
    setState(() {
      error = null;
      phase = '正在识别语音';
    });
    try {
      if (!await _local()) {
        _fail('本地识别不可用，录音未上传。');
        return;
      }
      if (!valid) return;
      final data = await widget.chat.transcribe(audio!);
      if (!valid) return;
      final transcript = (data['transcript'] as String?)?.trim() ?? '';
      if (transcript.isEmpty) {
        audio = null;
        _fail('没有识别到语音，请重新录音。');
        return;
      }
      if (!mounted) return;
      final clip = held && widget.raw && !limitReached
          ? PendingFile(
              'go-voice-${DateTime.now().microsecondsSinceEpoch}-${(ticks / 10).ceil()}.m4a',
              audio!,
            )
          : null;
      _clean();
      if (held) {
        widget.finish!(transcript, clip);
        return;
      }
      Navigator.pop(context, (
        transcript,
        !limitReached && auto && !widget.hasDraft,
      ));
    } catch (_) {
      _fail('转写失败，可重试或取消并丢弃录音。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final recording = phase == '正在录音';
    final seconds = ticks ~/ 10;
    final time =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '取消语音输入',
                  onPressed: _cancel,
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: Text(
                    phase,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (recording && (!held || error != null))
                  IconButton.filled(
                    tooltip: '完成录音',
                    onPressed: _stop,
                    icon: const Icon(Icons.check),
                  )
                else
                  const SizedBox(width: 48),
              ],
            ),
            if (recording) ...[
              SizedBox(
                height: 70,
                child: Row(
                  children: [
                    for (final v in bars)
                      Expanded(
                        child: Center(
                          child: Container(
                            width: 4,
                            height: 5 + v * 52,
                            decoration: BoxDecoration(
                              color: c.primary,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                '$time / 03:00',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (held)
                Text(
                  sliding
                      ? '松开取消'
                      : widget.raw
                      ? '松开发送原始语音和文字 · 上滑取消'
                      : '松开转文字 · 上滑取消',
                  style: TextStyle(color: sliding ? c.error : c.primary),
                )
              else ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('识别后自动发送'),
                  subtitle: Text(
                    widget.hasDraft ? '已有草稿，本次只追加文字' : '仅在输入框为空时生效',
                  ),
                  value: auto,
                  onChanged: (value) async {
                    setState(() => auto = value);
                    try {
                      await prefs.setBool(setting, value);
                    } catch (_) {
                      if (mounted) setState(() => auto = false);
                    }
                  },
                ),
                Text(
                  auto && !widget.hasDraft
                      ? '点 ✓ 后识别并发送，满 180 秒仅填入文字'
                      : '点 ✓ 后填入输入框，可编辑',
                  style: TextStyle(color: c.primary),
                ),
              ],
            ] else if (error != null) ...[
              Text(error!, style: TextStyle(color: c.error)),
              TextButton(
                onPressed: audio == null ? (held ? _cancel : _start) : _upload,
                child: Text(
                  audio == null ? (held ? '重新按住录音' : '重新尝试') : '重试识别',
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 14),
              Text(
                audio == null ? '仅使用当前 WebUI 的本地识别' : '取消会丢弃结果，已上传的录音仍可能在服务器处理',
              ),
            ],
          ],
        ),
      ),
    );
  }
}
