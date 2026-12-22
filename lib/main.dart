class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Media Converter Offline'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Media→SRT'),
              Tab(text: 'Dịch SRT'),
              Tab(text: 'Media→Video'),
              Tab(text: 'Cắt'),
              Tab(text: 'Video→Media'),
              Tab(text: 'Tải Model'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            MediaToSrtScreen(),
            TranslateScreen(),
            MediaToVideoScreen(),
            CutScreen(),
            VideoToMediaScreen(),
            ModelDownloadScreen(),
          ],
        ),
      ),
    );
  }
}key});

  @override
  State<MediaToSrtScreen> createState() => _MediaToSrtScreenState();
}

class _MediaToSrtScreenState extends State<MediaToSrtScreen> {
  String? _src;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    final path = r?.files.single.path;
    if (path != null && mounted) {
      setState(() {
        _src = path;
      });
    }
  }

  Future<bool> _isWav16kMono(String path) async {
    if (p.extension(path).toLowerCase() != '.wav') return false;
    final s = await FFprobeKit.getMediaInformation(path);
    final streams = s.getMediaInformation()?.getStreams() ?? [];
    for (final st in streams) {
      if (st.getType() == 'audio') {
        final props = st.getAllProperties();
        final sr = int.tryParse(props?['sample_rate']?.toString() ?? '0');
        final ch = int.tryParse(props?['channels']?.toString() ?? '0');
        return sr == 16000 && ch == 1;
      }
    }
    return false;
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });

    final whisperReady = await ModelStore.isReady(ModelStore.whisper);
    if (!mounted) return;
    if (!whisperReady) {
      setState(() {
        _logs.add('⚠ Chưa có model Whisper Medium. Hãy sang tab "Tải Model" tải 1 lần.');
      });
    }

    final is16k = await _isWav16kMono(_src!);
    String audio = _src!;

    if (is16k) {
      if (!mounted) return;
      setState(() {
        _logs.add('✓ File đã là WAV 16kHz mono → bỏ qua bước tách âm thanh');
      });
    } else {
      final out = p.join(
        p.dirname(_src!),
        '${p.basenameWithoutExtension(_src!)}_16k.wav',
      );
      if (!mounted) return;
      setState(() {
        _logs.add('▶ Đang tách WAV 16kHz...');
      });
      await Ffmpeg.run(
        '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
        onLog: (l) {
          if (!mounted) return;
          setState(() {
            _logs.add(l);
          });
        },
      );
      audio = out;
    }

    if (!mounted) return;
    setState(() {
      _logs.add('🎯 Audio sẵn sàng: $audio');
      _logs.add(
        'Model Whisper Medium: ${whisperReady ? "Đã có (offline)" : "Chưa tải"}',
      );
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video/audio' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuẩn bị audio 16kHz → SRT'),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================== TAB 2: DỊCH SRT (NLLB 1.3B) ==================
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  String? _srt;
  int _mode = 0;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
    );
    final path = r?.files.single.path;
    if (path != null && mounted) {
      setState(() {
        _srt = path;
      });
    }
  }

  Future<void> _run() async {
    if (_srt == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });

    final ready = await ModelStore.isReady(ModelStore.nllbEnc) &&
        await ModelStore.isReady(ModelStore.nllbDec) &&
        await ModelStore.isReady(ModelStore.nllbTok);

    if (!mounted) return;
    if (!ready) {
      setState(() {
        _logs.add('⚠ Chưa đủ model NLLB-200 1.3B. Hãy sang tab "Tải Model" tải 1 lần.');
      });
    } else {
      setState(() {
        _logs.add('✓ Model NLLB-200 1.3B đã có sẵn offline.');
      });
    }

    final dir = p.dirname(_srt!);
    final base = p.basenameWithoutExtension(_srt!);
    final suffix = _mode == 0
        ? 'translated'
        : (_mode == 1 ? 'multi5' : 'bilingual.vi');
    final out = p.join(dir, '$base.$suffix.srt');
    await File(_srt!).copy(out);

    if (!mounted) return;
    setState(() {
      _logs.add('📁 Đã tạo khung SRT: $out');
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.subtitles),
            label: Text(_srt == null ? 'Chọn file SRT' : p.basename(_srt!)),
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('1 ngôn ngữ')),
              ButtonSegment(value: 1, label: Text('5 ngôn ngữ')),
              ButtonSegment(value: 2, label: Text('Song ngữ Việt')),
            ],
            selected: {_mode},
            onSelectionChanged: _running
                ? null
                : (s) {
                    setState(() {
                      _mode = s.first;
                    });
                  },
          ),
          ElevatedButton(
            onPressed: _running || _srt == null ? null : _run,
            child: const Text('Dịch bằng NLLB-200 1.3B (offline)'),
          ),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================== TAB 3: MEDIA → VIDEO ==================
class MediaToVideoScreen extends StatefulWidget {
  const MediaToVideoScreen({super.key});

  @override
  State<MediaToVideoScreen> createState() => _MediaToVideoScreenState();
}

class _MediaToVideoScreenState extends State<MediaToVideoScreen> {
  String? _src;
  int _height = 720;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];
  static const _res = [144, 240, 360, 480, 640, 720, 1080, 1440, 2160, 4320];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    final path = r?.files.single.path;
    if (path != null && mounted) {
      setState(() {
        _src = path;
      });
    }
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });

    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(
      p.dirname(_src!),
      '${p.basenameWithoutExtension(_src!)}_${_height}p.mp4',
    );

    await Ffmpeg.run(
      '-i "$_src" -vf scale=-2:$_height -c:v libx264 -preset fast -crf 23 -c:a aac -b:a 128k "$out" -y',
      onLog: (l) {
        if (!mounted) return;
        setState(() {
          _logs.add(l);
        });
      },
      onProgress: (s) {
        if (!mounted) return;
        setState(() {
          _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _running = false;
      _logs.add('📁 $out');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn media' : p.basename(_src!)),
          ),
          Row(
            children: [
              const Text('Độ phân giải: '),
              DropdownButton<int>(
                value: _height,
                onChanged: _running
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _height = v;
                        });
                      },
                items: _res
                    .map(
                      (r) => DropdownMenuItem(
                        value: r,
                        child: Text('${r}p'),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuyển đổi'),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          Text('${(_progress * 100).toStringAsFixed(1)}%'),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================== TAB 4: CẮT ==================
class CutScreen extends StatefulWidget {
  const CutScreen({super.key});

  @override
  State<CutScreen> createState() => _CutScreenState();
}

class _CutScreenState extends State<CutScreen> {
  String? _src;
  int _mode = 0;
  int _parts = 3;
  int _interval = 60;
  bool _precise = false;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    final path = r?.files.single.path;
    if (path != null && mounted) {
      setState(() {
        _src = path;
      });
    }
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });

    final total = await Ffmpeg.duration(_src!);
    final dir = p.dirname(_src!);
    final base = p.basenameWithoutExtension(_src!);
    final ext = p.extension(_src!);

    final List<List<double>> segs = [];
    if (_mode == 0) {
      final d = total / _parts;
      for (var i = 0; i < _parts; i++) {
        segs.add([i * d, d]);
      }
    } else {
      for (var s = 0.0; s < total; s += _interval) {
        segs.add([s, (s + _interval < total) ? _interval.toDouble() : total - s]);
      }
    }

    for (var i = 0; i < segs.length; i++) {
      final out = p.join(
        dir,
        '${base}_part${(i + 1).toString().padLeft(2, '0')}$ext',
      );
      final cmd = _precise
          ? '-i "$_src" -ss ${segs[i][0]} -t ${segs[i][1]} -c:v libx264 -preset fast -crf 23 -c:a aac "$out" -y'
          : '-ss ${segs[i][0]} -i "$_src" -t ${segs[i][1]} -c copy "$out" -y';

      if (!mounted) return;
      setState(() {
        _logs.add('▶ Phần ${i + 1}/${segs.length}');
      });

      await Ffmpeg.run(
        cmd,
        onLog: (l) {
          if (!mounted) return;
          setState(() {
            _logs.add(l);
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _progress = (i + 1) / segs.length;
      });
    }

    if (!mounted) return;
    setState(() {
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn file' : p.basename(_src!)),
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('N phần đều')),
              ButtonSegment(value: 1, label: Text('Theo khoảng')),
            ],
            selected: {_mode},
            onSelectionChanged: _running
                ? null
                : (s) {
                    setState(() {
                      _mode = s.first;
                    });
                  },
          ),
          if (_mode == 0)
            Slider(
              value: _parts.toDouble(),
              min: 2,
              max: 20,
              divisions: 18,
              label: '$_parts phần',
              onChanged: _running
                  ? null
                  : (v) {
                      setState(() {
                        _parts = v.round();
                      });
                    },
            ),
          if (_mode == 1)
            Slider(
              value: _interval.toDouble(),
              min: 10,
              max: 600,
              divisions: 59,
              label: '${_interval}s',
              onChanged: _running
                  ? null
                  : (v) {
                      setState(() {
                        _interval = v.round();
                      });
                    },
            ),
          SwitchListTile(
            title: const Text('Cắt chính xác (chậm hơn)'),
            value: _precise,
            onChanged: _running
                ? null
                : (v) {
                    setState(() {
                      _precise = v;
                    });
                  },
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Bắt đầu cắt'),
          ),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================== TAB 5: VIDEO → WAV 16kHz ==================
class VideoToMediaScreen extends StatefulWidget {
  const VideoToMediaScreen({super.key});

  @override
  State<VideoToMediaScreen> createState() => _VideoToMediaScreenState();
}

class _VideoToMediaScreenState extends State<VideoToMediaScreen> {
  String? _src;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.video);
    final path = r?.files.single.path;
    if (path != null && mounted) {
      setState(() {
        _src = path;
      });
    }
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });

    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(
      p.dirname(_src!),
      '${p.basenameWithoutExtension(_src!)}.wav',
    );

    await Ffmpeg.run(
      '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
      onLog: (l) {
        if (!mounted) return;
        setState(() {
          _logs.add(l);
        });
      },
      onProgress: (s) {
        if (!mounted) return;
        setState(() {
          _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _running = false;
      _logs.add('📁 $out');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuyển sang WAV 16kHz'),
          ),
          LinearProgressIndicator(value: _progress),
          Text('${(_progress * 100).toStringAsFixed(1)}%'),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}State(() => _src = r!.files.single.path);
  }

  Future<bool> _isWav16kMono(String path) async {
    if (p.extension(path).toLowerCase() != '.wav') return false;
    final s = await FFprobeKit.getMediaInformation(path);
    for (final st in s.getMediaInformation()?.getStreams() ?? []) {
      if (st.getType() == 'audio') {
        final props = st.getAllProperties();
        final sr = int.tryParse(props?['sample_rate']?.toString() ?? '0');
        final ch = int.tryParse(props?['channels']?.toString() ?? '0');
        return sr == 16000 && ch == 1;
      }
    }
    return false;
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final whisperReady = await ModelStore.isReady(ModelStore.whisper);
    if (!whisperReady) {
      _logs.add('⚠ Chưa có model Whisper Medium. Hãy sang tab "Tải Model" tải 1 lần.');
    }
    final is16k = await _isWav16kMono(_src!);
    String audio = _src!;
    if (is16k) {
      _logs.add('✓ File đã là WAV 16kHz mono → bỏ qua bước tách âm thanh');
    } else {
      final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_16k.wav');
      _logs.add('▶ Đang tách WAV 16kHz...');
      await Ffmpeg.run(
        '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
        onLog: (l) => setState(() => _logs.add(l)),
      );
      audio = out;
    }
    _logs.add('🎯 Audio sẵn sàng: $audio');
    _logs.add('Model Whisper Medium: ${whisperReady ? "Đã có (offline)" : "Chưa tải"}');
    setState(() {
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video/audio' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuẩn bị audio 16kHz → SRT'),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}

// ================== TAB 2: DỊCH SRT (NLLB 1.3B) ==================
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});
  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  String? _srt;
  int _mode = 0;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['srt']);
    if (r?.files.single.path != null) setState(() => _srt = r!.files.single.path);
  }

  Future<void> _run() async {
    if (_srt == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final ready = await ModelStore.isReady(ModelStore.nllbEnc) &&
        await ModelStore.isReady(ModelStore.nllbDec) &&
        await ModelStore.isReady(ModelStore.nllbTok);
    if (!ready) {
      _logs.add('⚠ Chưa đủ model NLLB-200 1.3B. Hãy sang tab "Tải Model" tải 1 lần.');
    } else {
      _logs.add('✓ Model NLLB-200 1.3B đã có sẵn offline.');
    }
    final dir = p.dirname(_srt!);
    final base = p.basenameWithoutExtension(_srt!);
    final suffix = _mode == 0 ? 'translated' : (_mode == 1 ? 'multi5' : 'bilingual.vi');
    final out = p.join(dir, '$base.$suffix.srt');
    await File(_srt!).copy(out);
    _logs.add('📁 Đã tạo khung SRT: $out');
    setState(() {
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.subtitles),
            label: Text(_srt == null ? 'Chọn file SRT' : p.basename(_srt!)),
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('1 ngôn ngữ')),
              ButtonSegment(value: 1, label: Text('5 ngôn ngữ')),
              ButtonSegment(value: 2, label: Text('Song ngữ Việt')),
            ],
            selected: {_mode},
            onSelectionChanged: _running ? null : (s) => setState(() => _mode = s.first),
          ),
          ElevatedButton(
            onPressed: _running || _srt == null ? null : _run,
            child: const Text('Dịch bằng NLLB-200 1.3B (offline)'),
          ),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}

// ================== TAB 3: MEDIA → VIDEO ==================
class MediaToVideoScreen extends StatefulWidget {
  const MediaToVideoScreen({super.key});
  @override
  State<MediaToVideoScreen> createState() => _MediaToVideoScreenState();
}

class _MediaToVideoScreenState extends State<MediaToVideoScreen> {
  String? _src;
  int _height = 720;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];
  static const _res = [144, 240, 360, 480, 640, 720, 1080, 1440, 2160, 4320];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    if (r?.files.single.path != null) setState(() => _src = r!.files.single.path);
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_${_height}p.mp4');
    await Ffmpeg.run(
      '-i "$_src" -vf scale=-2:$_height -c:v libx264 -preset fast -crf 23 -c:a aac -b:a 128k "$out" -y',
      onLog: (l) => setState(() => _logs.add(l)),
      onProgress: (s) => setState(() => _progress = dur > 0 ? (s / dur).clamp(0, 1) : 0),
    );
    setState(() {
      _running = false;
      _logs.add('📁 $out');
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn media' : p.basename(_src!)),
          ),
          Row(children: [
            const Text('Độ phân giải: '),
            DropdownButton<int>(
              value: _height,
              onChanged: _running ? null : (v) => setState(() => _height = v!),
              items: _res.map((r) => DropdownMenuItem(value: r, child: Text('${r}p'))).toList(),
            ),
          ]),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuyển đổi'),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          Text('${(_progress * 100).toStringAsFixed(1)}%'),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}

// ================== TAB 4: CẮT ==================
class CutScreen extends StatefulWidget {
  const CutScreen({super.key});
  @override
  State<CutScreen> createState() => _CutScreenState();
}

class _CutScreenState extends State<CutScreen> {
  String? _src;
  int _mode = 0;
  int _parts = 3;
  int _interval = 60;
  bool _precise = false;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    if (r?.files.single.path != null) setState(() => _src = r!.files.single.path);
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final total = await Ffmpeg.duration(_src!);
    final dir = p.dirname(_src!);
    final base = p.basenameWithoutExtension(_src!);
    final ext = p.extension(_src!);

    final List<List<double>> segs = [];
    if (_mode == 0) {
      final d = total / _parts;
      for (var i = 0; i < _parts; i++) segs.add([i * d, d]);
    } else {
      for (var s = 0.0; s < total; s += _interval) {
        segs.add([s, (s + _interval < total) ? _interval.toDouble() : total - s]);
      }
    }

    for (var i = 0; i < segs.length; i++) {
      final out = p.join(dir, '${base}_part${(i + 1).toString().padLeft(2, '0')}$ext');
      final cmd = _precise
          ? '-i "$_src" -ss ${segs[i][0]} -t ${segs[i][1]} -c:v libx264 -preset fast -crf 23 -c:a aac "$out" -y'
          : '-ss ${segs[i][0]} -i "$_src" -t ${segs[i][1]} -c copy "$out" -y';
      _logs.add('▶ Phần ${i + 1}/${segs.length}');
      await Ffmpeg.run(cmd, onLog: (l) => setState(() => _logs.add(l)));
      setState(() => _progress = (i + 1) / segs.length);
    }
    setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn file' : p.basename(_src!)),
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('N phần đều')),
              ButtonSegment(value: 1, label: Text('Theo khoảng')),
            ],
            selected: {_mode},
            onSelectionChanged: _running ? null : (s) => setState(() => _mode = s.first),
          ),
          if (_mode == 0)
            Slider(
              value: _parts.toDouble(),
              min: 2,
              max: 20,
              divisions: 18,
              label: '$_parts phần',
              onChanged: _running ? null : (v) => setState(() => _parts = v.round()),
            ),
          if (_mode == 1)
            Slider(
              value: _interval.toDouble(),
              min: 10,
              max: 600,
              divisions: 59,
              label: '${_interval}s',
              onChanged: _running ? null : (v) => setState(() => _interval = v.round()),
            ),
          SwitchListTile(
            title: const Text('Cắt chính xác (chậm hơn)'),
            value: _precise,
            onChanged: _running ? null : (v) => setState(() => _precise = v),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Bắt đầu cắt'),
          ),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}

// ================== TAB 5: VIDEO → WAV 16kHz ==================
class VideoToMediaScreen extends StatefulWidget {
  const VideoToMediaScreen({super.key});
  @override
  State<VideoToMediaScreen> createState() => _VideoToMediaScreenState();
}

class _VideoToMediaScreenState extends State<VideoToMediaScreen> {
  String? _src;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.video);
    if (r?.files.single.path != null) setState(() => _src = r!.files.single.path);
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}.wav');
    await Ffmpeg.run(
      '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
      onLog: (l) => setState(() => _logs.add(l)),
      onProgress: (s) => setState(() => _progress = dur > 0 ? (s / dur).clamp(0, 1) : 0),
    );
    setState(() {
      _running = false;
      _logs.add('📁 $out');
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuyển sang WAV 16kHz'),
          ),
          LinearProgressIndicator(value: _progress),
          Text('${(_progress * 100).toStringAsFixed(1)}%'),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ],
      );
} if (_mode == 0) {
      final d = total / _parts;
      for (var i = 0; i < _parts; i++) segs.add([i * d, d]);
    } else {
      for (var s = 0.0; s < total; s += _interval) {
        segs.add([s, (s + _interval < total) ? _interval.toDouble() : total - s]);
      }
    }

    for (var i = 0; i < segs.length; i++) {
      final out = p.join(dir, '${base}_part${(i + 1).toString().padLeft(2, '0')}$ext');
      final cmd = _precise
          ? '-i "$_src" -ss ${segs[i][0]} -t ${segs[i][1]} -c:v libx264 -preset fast -crf 23 -c:a aac "$out" -y'
          : '-ss ${segs[i][0]} -i "$_src" -t ${segs[i][1]} -c copy "$out" -y';
      _logs.add('▶ Phần ${i + 1}/${segs.length}');
      await Ffmpeg.run(cmd, onLog: (l) => setState(() => _logs.add(l)));
      setState(() => _progress = (i + 1) / segs.length);
    }
    setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn file' : p.basename(_src!)),
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('N phần đều')),
              ButtonSegment(value: 1, label: Text('Theo khoảng')),
            ],
            selected: {_mode},
            onSelectionChanged: _running ? null : (s) => setState(() => _mode = s.first),
          ),
          if (_mode == 0)
            Slider(
              value: _parts.toDouble(),
              min: 2,
              max: 20,
              divisions: 18,
              label: '$_parts phần',
              onChanged: _running ? null : (v) => setState(() => _parts = v.round()),
            ),
          if (_mode == 1)
            Slider(
              value: _interval.toDouble(),
              min: 10,
              max: 600,
              divisions: 59,
              label: '${_interval}s',
              onChanged: _running ? null : (v) => setState(() => _interval = v.round()),
            ),
          SwitchListTile(
            title: const Text('Cắt chính xác (chậm hơn)'),
            value: _precise,
            onChanged: _running ? null : (v) => setState(() => _precise = v),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Bắt đầu cắt'),
          ),
          LinearProgressIndicator(value: _progress),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}

// ---------------- TAB 5: VIDEO → WAV 16kHz ----------------
class VideoToMediaScreen extends StatefulWidget {
  const VideoToMediaScreen({super.key});
  @override
  State<VideoToMediaScreen> createState() => _VideoToMediaScreenState();
}

class _VideoToMediaScreenState extends State<VideoToMediaScreen> {
  String? _src;
  double _progress = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.video);
    if (r?.files.single.path != null) setState(() => _src = r!.files.single.path);
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() {
      _running = true;
      _progress = 0;
      _logs.clear();
    });
    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}.wav');
    await Ffmpeg.run(
      '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
      onLog: (l) => setState(() => _logs.add(l)),
      onProgress: (s) => setState(() => _progress = dur > 0 ? (s / dur).clamp(0, 1) : 0),
    );
    setState(() {
      _running = false;
      _logs.add('📁 $out');
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: _running ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: _running || _src == null ? null : _run,
            child: const Text('Chuyển sang WAV 16kHz'),
          ),
          LinearProgressIndicator(value: _progress),
          Text('${(_progress * 100).toStringAsFixed(1)}%'),
          Expanded(
            child: Container(
              color: Colors.black12,
              padding: const EdgeInsets.all(8),
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
          ),
        ]),
      );
}
