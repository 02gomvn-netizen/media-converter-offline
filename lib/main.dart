import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_flutter_new.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Media Converter Offline',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 5, vsync: this);
  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Media Converter Offline'),
          bottom: TabBar(
            controller: _tab,
            isScrollable: true,
            tabs: const [
              Tab(text: 'Media→SRT'),
              Tab(text: 'Dịch SRT'),
              Tab(text: 'Media→Video'),
              Tab(text: 'Cắt'),
              Tab(text: 'Video→Media'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tab,
          children: const [
            MediaToSrtScreen(),
            TranslateScreen(),
            MediaToVideoScreen(),
            CutScreen(),
            VideoToMediaScreen(),
          ],
        ),
      );
}

// ---------------- TIỆN ÍCH FFMPEG ----------------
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
        if (!ok) {
          final trace = await session.getFailStackTrace();
          onLog('❌ ${trace ?? "Lỗi không rõ"}');
        } else {
          onLog('✅ Hoàn tất');
        }
        if (!c.isCompleted) c.complete(ok);
      },
      (log) => onLog(log.getMessage() ?? ''),
      (stats) {
        final t = stats.getTime();
        if (t != null) onProgress?.call(t / 1000.0);
      },
    );
    return c.future;
  }
}

// ---------------- TAB 1: MEDIA → SRT ----------------
class MediaToSrtScreen extends StatefulWidget {
  const MediaToSrtScreen({super.key});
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
    if (r?.files.single.path != null) setState(() => _src = r!.files.single.path);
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
    _logs.add('🎯 Audio sẵn sàng cho Whisper: $audio');
    _logs.add('⚠ Bản APK v1 này đã hoàn tất bước chuẩn bị audio; phần chép lời Whisper sẽ nối ở bản kế tiếp.');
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
            child: const Text('Chuẩn bị audio 16kHz'),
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

// ---------------- TAB 2: DỊCH SRT ----------------
class TranslateScreen extends StatelessWidget {
  const TranslateScreen({super.key});
  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Dịch SRT offline (NLLB-200) sẽ được nối ở bản kế tiếp sau khi APK đầu tiên cài chạy ổn định.',
            textAlign: TextAlign.center,
          ),
        ),
      );
}

// ---------------- TAB 3: MEDIA → VIDEO ----------------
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

// ---------------- TAB 4: CẮT ----------------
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
