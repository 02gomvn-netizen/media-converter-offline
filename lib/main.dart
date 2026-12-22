import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_min_gpl/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Media Converter Offline',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
        home: const Home(),
      );
}

class Home extends StatelessWidget {
  const Home({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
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

// ================== FFMPEG ==================
class Ffmpeg {
  static Future<double> duration(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    return double.tryParse(s.getMediaInformation()?.getDuration() ?? '0') ?? 0;
  }

  static Future<bool> run(
    String cmd, {
    required void Function(String) onLog,
    void Function(double)? onProgress,
  }) async {
    final c = Completer<bool>();
    await FFmpegKit.executeAsync(
      cmd,
      (session) async {
        final rc = await session.getReturnCode();
        final ok = ReturnCode.isSuccess(rc);
        onLog(ok
            ? '✅ Hoàn tất'
            : '❌ ${await session.getFailStackTrace() ?? "Lỗi"}');
        if (!c.isCompleted) c.complete(ok);
      },
      (log) {
        final m = log.getMessage();
        if (m != null && m.isNotEmpty) onLog(m);
      },
      (stats) {
        final t = stats.getTime();
        if (t != null) onProgress?.call(t / 1000.0);
      },
    );
    return c.future;
  }
}

// ================== MODEL ==================
class ModelFile {
  final String name;
  final String url;
  final int expectedMb;
  const ModelFile(this.name, this.url, this.expectedMb);
}

class ModelStore {
  static const whisper = ModelFile(
    'ggml-medium.bin',
    'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.bin',
    1530,
  );
  static const nllbEnc = ModelFile(
    'nllb_1.3b_encoder.onnx',
    'https://huggingface.co/Xenova/nllb-200-1.3B/resolve/main/onnx/encoder_model_quantized.onnx',
    1700,
  );
  static const nllbDec = ModelFile(
    'nllb_1.3b_decoder.onnx',
    'https://huggingface.co/Xenova/nllb-200-1.3B/resolve/main/onnx/decoder_model_merged_quantized.onnx',
    1100,
  );
  static const nllbTok = ModelFile(
    'nllb_tokenizer.json',
    'https://huggingface.co/Xenova/nllb-200-1.3B/resolve/main/tokenizer.json',
    1,
  );
  static const all = [whisper, nllbEnc, nllbDec, nllbTok];

  static Future<Directory> modelDir() async {
    final ext = await getExternalStorageDirectory();
    final base = ext ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'MediaConverterModels'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<bool> isReady(ModelFile m) async {
    final d = await modelDir();
    final f = File(p.join(d.path, m.name));
    return f.existsSync() && f.lengthSync() > 10000;
  }

  static Future<void> download(
    ModelFile m,
    void Function(int r, int t) onProgress,
  ) async {
    final dir = await modelDir();
    final dest = File(p.join(dir.path, m.name));
    final part = File('${dest.path}.part');
    var existing = part.existsSync() ? part.lengthSync() : 0;
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(m.url));
    if (existing > 0) {
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
    }
    final res = await req.close();
    final sink = (res.statusCode == 206 && existing > 0)
        ? part.openWrite(mode: FileMode.append)
        : part.openWrite(mode: FileMode.write);
    if (res.statusCode != 206) existing = 0;
    final total = res.contentLength > 0 ? existing + res.contentLength : 0;
    var received = existing;
    await for (final chunk in res) {
      sink.add(chunk);
      received += chunk.length;
      onProgress(received, total);
    }
    await sink.close();
    client.close();
    if (dest.existsSync()) dest.deleteSync();
    part.renameSync(dest.path);
  }
}

// ================== WIDGET DÙNG CHUNG ==================
class LogBox extends StatelessWidget {
  final List<String> logs;
  const LogBox(this.logs, {super.key});
  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          color: Colors.black12,
          padding: const EdgeInsets.all(8),
          child: ListView.builder(
            itemCount: logs.length,
            itemBuilder: (_, i) => Text(
              logs[i],
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            ),
          ),
        ),
      );
}

// ================== TAB 6: TẢI MODEL ==================
class ModelDownloadScreen extends StatefulWidget {
  const ModelDownloadScreen({super.key});
  @override
  State<ModelDownloadScreen> createState() => _ModelDownloadScreenState();
}

class _ModelDownloadScreenState extends State<ModelDownloadScreen> {
  final Map<String, bool> _ready = {};
  final Map<String, double> _progress = {};
  final Map<String, String> _status = {};
  String? _active;

  @override
  void initState() {
    super.initState();
    _checkAll();
  }

  Future<void> _checkAll() async {
    for (final m in ModelStore.all) {
      final ok = await ModelStore.isReady(m);
      if (!mounted) return;
      setState(() {
        _ready[m.name] = ok;
        if (ok) _status[m.name] = 'Đã tải - Dùng offline vĩnh viễn';
      });
    }
  }

  Future<void> _downloadOne(ModelFile m) async {
    if (_active != null) return;
    setState(() {
      _active = m.name;
      _progress[m.name] = 0;
      _status[m.name] = 'Đang tải...';
    });
    try {
      await ModelStore.download(m, (r, t) {
        if (!mounted) return;
        setState(() {
          _progress[m.name] = t > 0 ? r / t : 0;
          final mb = (r / 1048576).toStringAsFixed(1);
          final tot = t > 0 ? (t / 1048576).toStringAsFixed(0) : '?';
          _status[m.name] = 'Đang tải $mb / $tot MB';
        });
      });
      if (!mounted) return;
      setState(() {
        _ready[m.name] = true;
        _status[m.name] = 'Đã tải - Dùng offline vĩnh viễn';
        _active = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status[m.name] = 'Lỗi: $e';
        _active = null;
      });
    }
  }

  Future<void> _downloadAll() async {
    for (final m in ModelStore.all) {
      if (_ready[m.name] == true) continue;
      await _downloadOne(m);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allReady = ModelStore.all.every((m) => _ready[m.name] == true);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          allReady ? '✅ Đủ model, offline vĩnh viễn.' : 'Tải 1 lần qua WiFi.',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        ElevatedButton.icon(
          onPressed: (_active != null || allReady)
              ? null
              : () {
                  _downloadAll();
                },
          icon: const Icon(Icons.download),
          label: const Text('Tải tất cả (Whisper Medium + NLLB 1.3B)'),
        ),
        ...ModelStore.all.map((m) {
          final done = _ready[m.name] == true;
          final prog = _progress[m.name] ?? 0;
          final st = _status[m.name] ?? 'Chưa tải (~${m.expectedMb} MB)';
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(m.name,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(st),
                  if (_active == m.name)
                    LinearProgressIndicator(value: prog),
                  ElevatedButton(
                    onPressed: (done || _active != null)
                        ? null
                        : () {
                            _downloadOne(m);
                          },
                    child: Text(done ? 'Đã tải ✓' : 'Tải file này'),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

// ================== TAB 1: MEDIA → SRT ==================
class MediaToSrtScreen extends StatefulWidget {
  const MediaToSrtScreen({super.key});
  @override
  State<MediaToSrtScreen> createState() => _MediaToSrtScreenState();
}

class _MediaToSrtScreenState extends State<MediaToSrtScreen> {
  String? _src;
  bool _running = false;
  double _progress = 0;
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

  Future<bool> _isWav16k(String path) async {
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
    final whisperOk = await ModelStore.isReady(ModelStore.whisper);
    if (!whisperOk && mounted) {
      setState(() {
        _logs.add('⚠ Chưa có Whisper Medium ở tab Tải Model');
      });
    }
    String audio = _src!;
    if (await _isWav16k(_src!)) {
      if (mounted) {
        setState(() {
          _logs.add('✓ Đã là WAV 16kHz mono, bỏ qua tách audio');
        });
      }
    } else {
      final out =
          p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_16k.wav');
      await Ffmpeg.run(
        '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
        onLog: (l) {
          if (mounted) {
            setState(() {
              _logs.add(l);
            });
          }
        },
      );
      audio = out;
    }
    if (!mounted) return;
    setState(() {
      _logs.add('🎯 Audio sẵn sàng: $audio');
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running
                  ? null
                  : () {
                      _pick();
                    },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn video/audio' : p.basename(_src!)),
            ),
            ElevatedButton(
              onPressed: (_running || _src == null)
                  ? null
                  : () {
                      _run();
                    },
              child: const Text('Chuẩn bị audio 16kHz → SRT'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
      );
}

// ================== TAB 2: DỊCH SRT ==================
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});
  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  String? _srt;
  int _mode = 0;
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
      _logs.clear();
    });
    final ok = await ModelStore.isReady(ModelStore.nllbEnc) &&
        await ModelStore.isReady(ModelStore.nllbDec) &&
        await ModelStore.isReady(ModelStore.nllbTok);
    final suffix =
        _mode == 0 ? 'translated' : (_mode == 1 ? 'multi5' : 'bilingual.vi');
    final out = p.join(
        p.dirname(_srt!), '${p.basenameWithoutExtension(_srt!)}.$suffix.srt');
    await File(_srt!).copy(out);
    if (!mounted) return;
    setState(() {
      _logs.add(ok
          ? '✓ Có đủ model NLLB 1.3B offline'
          : '⚠ Chưa tải đủ model NLLB 1.3B');
      _logs.add('📁 Khung SRT: $out');
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running
                  ? null
                  : () {
                      _pick();
                    },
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
              onPressed: (_running || _srt == null)
                  ? null
                  : () {
                      _run();
                    },
              child: const Text('Dịch bằng NLLB 1.3B'),
            ),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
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
        p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_${_height}p.mp4');
    await Ffmpeg.run(
      '-i "$_src" -vf scale=-2:$_height -c:v libx264 -preset fast -crf 23 -c:a aac -b:a 128k "$out" -y',
      onLog: (l) {
        if (mounted) {
          setState(() {
            _logs.add(l);
          });
        }
      },
      onProgress: (s) {
        if (mounted) {
          setState(() {
            _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0;
          });
        }
      },
    );
    if (mounted) {
      setState(() {
        _running = false;
        _logs.add('📁 $out');
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running
                  ? null
                  : () {
                      _pick();
                    },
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
                          if (v != null) {
                            setState(() {
                              _height = v;
                            });
                          }
                        },
                  items: _res
                      .map((r) => DropdownMenuItem(
                            value: r,
                            child: Text('${r}p'),
                          ))
                      .toList(),
                ),
              ],
            ),
            ElevatedButton(
              onPressed: (_running || _src == null)
                  ? null
                  : () {
                      _run();
                    },
              child: const Text('Chuyển đổi'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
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
    final segs = <List<double>>[];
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
      final out =
          p.join(dir, '${base}_part${(i + 1).toString().padLeft(2, '0')}$ext');
      final cmd = _precise
          ? '-i "$_src" -ss ${segs[i][0]} -t ${segs[i][1]} -c:v libx264 -preset fast -crf 23 -c:a aac "$out" -y'
          : '-ss ${segs[i][0]} -i "$_src" -t ${segs[i][1]} -c copy "$out" -y';
      await Ffmpeg.run(cmd, onLog: (l) {
        if (mounted) {
          setState(() {
            _logs.add(l);
          });
        }
      });
      if (mounted) {
        setState(() {
          _progress = (i + 1) / segs.length;
        });
      }
    }
    if (mounted) {
      setState(() {
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running
                  ? null
                  : () {
                      _pick();
                    },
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
              onPressed: (_running || _src == null)
                  ? null
                  : () {
                      _run();
                    },
              child: const Text('Bắt đầu cắt'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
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
    final out =
        p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}.wav');
    await Ffmpeg.run(
      '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
      onLog: (l) {
        if (mounted) {
          setState(() {
            _logs.add(l);
          });
        }
      },
      onProgress: (s) {
        if (mounted) {
          setState(() {
            _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0;
          });
        }
      },
    );
    if (mounted) {
      setState(() {
        _running = false;
        _logs.add('📁 $out');
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running
                  ? null
                  : () {
                      _pick();
                    },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
            ),
            ElevatedButton(
              onPressed: (_running || _src == null)
                  ? null
                  : () {
                      _run();
                    },
              child: const Text('Chuyển sang WAV 16kHz'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
      );
}tAllProperties();
        final sr = int.tryParse(props?['sample_rate']?.toString() ?? '0');
        final ch = int.tryParse(props?['channels']?.toString() ?? '0');
        return sr == 16000 && ch == 1;
      }
    }
    return false;
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() { _running = true; _progress = 0; _logs.clear(); });
    final whisperOk = await ModelStore.isReady(ModelStore.whisper);
    if (!whisperOk && mounted) {
      setState(() { _logs.add('⚠ Chưa có Whisper Medium ở tab Tải Model'); });
    }
    String audio = _src!;
    if (await _isWav16k(_src!)) {
      if (mounted) setState(() { _logs.add('✓ Đã là WAV 16kHz mono, bỏ qua tách audio'); });
    } else {
      final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_16k.wav');
      await Ffmpeg.run(
        '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
        onLog: (l) { if (mounted) setState(() { _logs.add(l); }); },
      );
      audio = out;
    }
    if (!mounted) return;
    setState(() {
      _logs.add('🎯 Audio sẵn sàng: $audio');
      _running = false;
      _progress = 1;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running ? null : () { _pick(); },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn video/audio' : p.basename(_src!)),
            ),
            ElevatedButton(
              onPressed: (_running || _src == null) ? null : () { _run(); },
              child: const Text('Chuẩn bị audio 16kHz → SRT'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
      );
}

// ================== TAB 2: DỊCH SRT ==================
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});
  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  String? _srt;
  int _mode = 0;
  bool _running = false;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
    );
    final path = r?.files.single.path;
    if (path != null && mounted) setState(() { _srt = path; });
  }

  Future<void> _run() async {
    if (_srt == null) return;
    setState(() { _running = true; _logs.clear(); });
    final ok = await ModelStore.isReady(ModelStore.nllbEnc) &&
        await ModelStore.isReady(ModelStore.nllbDec) &&
        await ModelStore.isReady(ModelStore.nllbTok);
    final suffix = _mode == 0 ? 'translated' : (_mode == 1 ? 'multi5' : 'bilingual.vi');
    final out = p.join(p.dirname(_srt!), '${p.basenameWithoutExtension(_srt!)}.$suffix.srt');
    await File(_srt!).copy(out);
    if (!mounted) return;
    setState(() {
      _logs.add(ok ? '✓ Có đủ model NLLB 1.3B offline' : '⚠ Chưa tải đủ model NLLB 1.3B');
      _logs.add('📁 Khung SRT: $out');
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running ? null : () { _pick(); },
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
              onSelectionChanged: _running ? null : (s) { setState(() { _mode = s.first; }); },
            ),
            ElevatedButton(
              onPressed: (_running || _srt == null) ? null : () { _run(); },
              child: const Text('Dịch bằng NLLB 1.3B'),
            ),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
  final List<String> _logs = [];
  static const _res = [144, 240, 360, 480, 640, 720, 1080, 1440, 2160, 4320];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    final path = r?.files.single.path;
    if (path != null && mounted) setState(() { _src = path; });
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() { _running = true; _progress = 0; _logs.clear(); });
    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}_${_height}p.mp4');
    await Ffmpeg.run(
      '-i "$_src" -vf scale=-2:$_height -c:v libx264 -preset fast -crf 23 -c:a aac -b:a 128k "$out" -y',
      onLog: (l) { if (mounted) setState(() { _logs.add(l); }); },
      onProgress: (s) {
        if (mounted) setState(() { _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0; });
      },
    );
    if (mounted) setState(() { _running = false; _logs.add('📁 $out'); });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running ? null : () { _pick(); },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn media' : p.basename(_src!)),
            ),
            Row(
              children: [
                const Text('Độ phân giải: '),
                DropdownButton<int>(
                  value: _height,
                  onChanged: _running ? null : (v) { if (v != null) setState(() { _height = v; }); },
                  items: _res.map((r) => DropdownMenuItem(value: r, child: Text('${r}p'))).toList(),
                ),
              ],
            ),
            ElevatedButton(
              onPressed: (_running || _src == null) ? null : () { _run(); },
              child: const Text('Chuyển đổi'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.media);
    final path = r?.files.single.path;
    if (path != null && mounted) setState(() { _src = path; });
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() { _running = true; _progress = 0; _logs.clear(); });
    final total = await Ffmpeg.duration(_src!);
    final dir = p.dirname(_src!);
    final base = p.basenameWithoutExtension(_src!);
    final ext = p.extension(_src!);
    final segs = <List<double>>[];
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
      await Ffmpeg.run(cmd, onLog: (l) { if (mounted) setState(() { _logs.add(l); }); });
      if (mounted) setState(() { _progress = (i + 1) / segs.length; });
    }
    if (mounted) setState(() { _running = false; });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running ? null : () { _pick(); },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn file' : p.basename(_src!)),
            ),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('N phần đều')),
                ButtonSegment(value: 1, label: Text('Theo khoảng')),
              ],
              selected: {_mode},
              onSelectionChanged: _running ? null : (s) { setState(() { _mode = s.first; }); },
            ),
            if (_mode == 0)
              Slider(
                value: _parts.toDouble(),
                min: 2,
                max: 20,
                divisions: 18,
                label: '$_parts phần',
                onChanged: _running ? null : (v) { setState(() { _parts = v.round(); }); },
              ),
            if (_mode == 1)
              Slider(
                value: _interval.toDouble(),
                min: 10,
                max: 600,
                divisions: 59,
                label: '${_interval}s',
                onChanged: _running ? null : (v) { setState(() { _interval = v.round(); }); },
              ),
            SwitchListTile(
              title: const Text('Cắt chính xác (chậm hơn)'),
              value: _precise,
              onChanged: _running ? null : (v) { setState(() { _precise = v; }); },
            ),
            ElevatedButton(
              onPressed: (_running || _src == null) ? null : () { _run(); },
              child: const Text('Bắt đầu cắt'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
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
  bool _running = false;
  double _progress = 0;
  final List<String> _logs = [];

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.video);
    final path = r?.files.single.path;
    if (path != null && mounted) setState(() { _src = path; });
  }

  Future<void> _run() async {
    if (_src == null) return;
    setState(() { _running = true; _progress = 0; _logs.clear(); });
    final dur = await Ffmpeg.duration(_src!);
    final out = p.join(p.dirname(_src!), '${p.basenameWithoutExtension(_src!)}.wav');
    await Ffmpeg.run(
      '-i "$_src" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$out" -y',
      onLog: (l) { if (mounted) setState(() { _logs.add(l); }); },
      onProgress: (s) {
        if (mounted) setState(() { _progress = dur > 0 ? (s / dur).clamp(0.0, 1.0) : 0.0; });
      },
    );
    if (mounted) setState(() { _running = false; _logs.add('📁 $out'); });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _running ? null : () { _pick(); },
              icon: const Icon(Icons.folder_open),
              label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
            ),
            ElevatedButton(
              onPressed: (_running || _src == null) ? null : () { _run(); },
              child: const Text('Chuyển sang WAV 16kHz'),
            ),
            LinearProgressIndicator(value: _progress),
            LogBox(_logs),
          ],
        ),
      );
}ate<MediaToSrtScreen> {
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
            onPressed: _running
                ? null
                : () {
                    _pick();
                  },
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video/audio' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: (_running || _src == null)
                ? null
                : () {
                    _run();
                  },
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
            onPressed: _running
                ? null
                : () {
                    _pick();
                  },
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
            onPressed: (_running || _srt == null)
                ? null
                : () {
                    _run();
                  },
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
            onPressed: _running
                ? null
                : () {
                    _pick();
                  },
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
            onPressed: (_running || _src == null)
                ? null
                : () {
                    _run();
                  },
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
            onPressed: _running
                ? null
                : () {
                    _pick();
                  },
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
            onPressed: (_running || _src == null)
                ? null
                : () {
                    _run();
                  },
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
            onPressed: _running
                ? null
                : () {
                    _pick();
                  },
            icon: const Icon(Icons.folder_open),
            label: Text(_src == null ? 'Chọn video' : p.basename(_src!)),
          ),
          ElevatedButton(
            onPressed: (_running || _src == null)
                ? null
                : () {
                    _run();
                  },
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
}ing = false;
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
}              value: _height,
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
