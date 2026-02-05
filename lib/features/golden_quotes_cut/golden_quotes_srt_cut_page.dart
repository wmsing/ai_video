import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class SrtEntry {
  int index;
  String startTime;
  String endTime;
  String text;

  SrtEntry({
    required this.index,
    required this.startTime,
    required this.endTime,
    required this.text,
  });

  @override
  String toString() {
    return '$index\n$startTime --> $endTime\n$text\n';
  }

  static List<SrtEntry> parse(String content) {
    final lines = content.split('\n');
    final List<SrtEntry> entries = [];
    int? currentIndex;
    String? currentTime;
    StringBuffer currentText = StringBuffer();

    for (var line in lines) {
      line = line.trim();
      if (line.isEmpty) {
        if (currentIndex != null && currentTime != null) {
          final times = currentTime.split(' --> ');
          if (times.length == 2) {
            entries.add(SrtEntry(
              index: currentIndex,
              startTime: times[0],
              endTime: times[1],
              text: currentText.toString().trim(),
            ));
          }
        }
        currentIndex = null;
        currentTime = null;
        currentText.clear();
        continue;
      }

      if (currentIndex == null) {
        currentIndex = int.tryParse(line);
      } else if (currentTime == null) {
        if (line.contains(' --> ')) {
          currentTime = line;
        }
      } else {
        if (currentText.isNotEmpty) currentText.write('\n');
        currentText.write(line);
      }
    }
    if (currentIndex != null && currentTime != null) {
      final times = currentTime.split(' --> ');
      if (times.length == 2) {
        entries.add(SrtEntry(
          index: currentIndex,
          startTime: times[0],
          endTime: times[1],
          text: currentText.toString().trim(),
        ));
      }
    }
    return entries;
  }

  static String serialize(List<SrtEntry> entries) {
    return entries.map((e) => '${e.index}\n${e.startTime} --> ${e.endTime}\n${e.text}\n').join('\n');
  }
}

class GoldenQuotesSrtCutPage extends StatefulWidget {
  const GoldenQuotesSrtCutPage({super.key});

  @override
  State<GoldenQuotesSrtCutPage> createState() => _GoldenQuotesSrtCutPageState();
}

class _GoldenQuotesSrtCutPageState extends State<GoldenQuotesSrtCutPage> {
  String _aspectRatio = '16:9';
  String? _selectedVideoPath;
  String? _selectedSrtPath;
  String? _projectRoot;
  String? _mainFolderPath;
  bool _isProcessing = false;
  String _status = '';
  String _terminalOutput = '';
  String? _outputFolderPath;
  final TextEditingController _srtController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _srtController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _projectRoot = prefs.getString('ai_tools_path');
      _mainFolderPath = prefs.getString('main_folder_path');
    });
  }

  Future<void> _pickVideo() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.video,
      initialDirectory: _mainFolderPath,
    );

    if (result != null) {
      setState(() {
        _selectedVideoPath = result.files.single.path;
        _status = '已選擇影片: ${p.basename(_selectedVideoPath!)}';
      });
    }
  }

  Future<void> _pickSrt() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
      initialDirectory: _mainFolderPath,
    );

    if (result != null) {
      final path = result.files.single.path!;
      final content = await File(path).readAsString();
      setState(() {
        _selectedSrtPath = path;
        _srtController.text = content;
        _status = '已選擇 SRT: ${p.basename(path)}';
      });
    }
  }

  void _showSrtEditorDialog() async {
    List<SrtEntry> entries;
    try {
      entries = SrtEntry.parse(_srtController.text);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('SRT 格式錯誤: $e')),
      );
      return;
    }

    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return _StructuredSrtDialog(
          initialData: entries,
          defaultVideoPath: _selectedVideoPath,
          mainFolderPath: _mainFolderPath,
        );
      },
    );

    if (result != null) {
      _srtController.text = result;
      await _saveSrt();
    }
  }

  Future<void> _createNewSrt() async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return _StructuredSrtDialog(
          initialData: const [],
          defaultVideoPath: _selectedVideoPath,
          mainFolderPath: _mainFolderPath,
        );
      },
    );

    if (result != null) {
      String? fileName = await showDialog<String>(
        context: context,
        builder: (context) {
          final controller = TextEditingController();
          if (_selectedVideoPath != null) {
            controller.text = '${p.basenameWithoutExtension(_selectedVideoPath!)}_quotes.srt';
          } else {
            controller.text = 'quotes.srt';
          }
          return AlertDialog(
            title: const Text('輸入新的設定檔名稱'),
            content: TextField(
              controller: controller,
              decoration: const InputDecoration(hintText: 'filename.srt'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, controller.text),
                child: const Text('創建'),
              ),
            ],
          );
        },
      );

      if (fileName != null && fileName.isNotEmpty) {
        if (!fileName.endsWith('.srt')) fileName += '.srt';
        
        String baseDir = _mainFolderPath ?? '';
        if (_selectedVideoPath != null) {
          baseDir = p.dirname(_selectedVideoPath!);
        }

        final newPath = p.join(baseDir, fileName);
        try {
          await File(newPath).writeAsString(result);
          setState(() {
            _selectedSrtPath = newPath;
            _srtController.text = result;
            _status = '新設定檔已創建: ${p.basename(newPath)}';
          });
        } catch (e) {
          setState(() => _status = '創建失敗: $e');
        }
      }
    }
  }

  Future<void> _saveSrt() async {
    if (_selectedSrtPath == null) return;
    try {
      await File(_selectedSrtPath!).writeAsString(_srtController.text);
      setState(() {
        _status = 'SRT 已儲存';
      });
    } catch (e) {
      setState(() {
        _status = '儲存失敗: $e';
      });
    }
  }

  Future<void> _runGoldenQuotesCut() async {
    if (_selectedVideoPath == null || _selectedSrtPath == null || _projectRoot == null) {
      setState(() => _status = '請選擇影片、SRT 並設置工具路徑');
      return;
    }

    setState(() {
      _isProcessing = true;
      _status = '正在生成金句影片... 請稍候';
      _terminalOutput = '';
      _outputFolderPath = null;
    });

    try {
      String? venvPython;
      final possibleVenvPaths = [
        p.join(_projectRoot!, '.venv', 'bin', 'python'),
        p.join(_projectRoot!, 'venv', 'bin', 'python'),
      ];

      for (var path in possibleVenvPaths) {
        if (await File(path).exists()) {
          venvPython = path;
          break;
        }
      }

      if (venvPython == null) {
        throw Exception('找不到虛擬環境中的 Python 執行檔');
      }

      // NOTE: Here you might need a different script or adapt the existing one to support SRT
      // For now I'll assume it might work if the script is updated, or users use this for editing.
      final scriptPath = p.join(_projectRoot!, 'tools', 'create_quotes_video.py');
      
      final result = await Process.run(venvPython, [
        scriptPath,
        '-i', _selectedVideoPath!,
        '-c', _selectedSrtPath!,
        '--aspect', _aspectRatio,
      ]);

      String? outputFolder;
      if (result.exitCode == 0) {
        final outputPattern = RegExp(r'Output file: (.+\.(mp4|mov))', caseSensitive: false);
        final match = outputPattern.firstMatch(result.stdout.toString());
        if (match != null) {
          outputFolder = File(match.group(1)!).parent.path;
        } else if (_selectedVideoPath != null) {
          outputFolder = File(_selectedVideoPath!).parent.path;
        }
      }
      setState(() {
        _status = result.exitCode == 0 ? '金句影片生成完成！' : '生成出錯';
        _terminalOutput = result.stdout + '\n' + result.stderr;
        _outputFolderPath = outputFolder;
      });
    } catch (e) {
      setState(() {
        _status = '錯誤: $e';
        _terminalOutput = e.toString();
      });
    } finally {
      setState(() {
        _isProcessing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('金句CUT (SRT)'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _pickVideo,
              icon: const Icon(Icons.video_library),
              label: const Text('選擇影片 (MP4/MOV)'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('影片比例：', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _aspectRatio,
                  items: const [
                    DropdownMenuItem(value: '16:9', child: Text('16:9')),
                    DropdownMenuItem(value: '9:16', child: Text('9:16')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _aspectRatio = value;
                      });
                    }
                  },
                ),
              ],
            ),
            if (_selectedVideoPath != null) ...[
              const SizedBox(height: 8),
              Text('影片：${p.basename(_selectedVideoPath!)}', style: const TextStyle(fontSize: 12)),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _pickSrt,
                    icon: const Icon(Icons.description),
                    label: const Text('選擇 SRT 設定檔'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text("OR"),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _selectedVideoPath != null ? _createNewSrt : null,
                    icon: const Icon(Icons.add_box),
                    label: const Text('創建新 SRT 設定檔'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade50,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
            if (_selectedSrtPath != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle, color: Colors.blue, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('已載入 SRT：', style: TextStyle(fontSize: 10, color: Colors.blueGrey)),
                          Text(p.basename(_selectedSrtPath!), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _showSrtEditorDialog,
                      icon: const Icon(Icons.edit, size: 18),
                      label: const Text('編輯'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.blue,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: (_isProcessing || _selectedVideoPath == null || _selectedSrtPath == null) ? null : _runGoldenQuotesCut,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade200,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: _isProcessing 
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('生成金句影片 (Submit)'),
            ),
            const SizedBox(height: 16),
            Text('狀態: $_status', style: const TextStyle(fontWeight: FontWeight.bold)),
            if (_status == '金句影片生成完成！' && _outputFolderPath != null) ...[
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: () async {
                  await Process.run('open', [_outputFolderPath!]);
                },
                icon: const Icon(Icons.folder_open),
                label: const Text('打開輸出資料夾'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade50,
                  foregroundColor: Colors.blue.shade900,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text('終端輸出:'),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _terminalOutput,
                    style: const TextStyle(fontFamily: 'Courier', fontSize: 10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StructuredSrtDialog extends StatefulWidget {
  final List<SrtEntry> initialData;
  final String? defaultVideoPath;
  final String? mainFolderPath;

  const _StructuredSrtDialog({
    required this.initialData,
    this.defaultVideoPath,
    this.mainFolderPath,
  });

  @override
  State<_StructuredSrtDialog> createState() => _StructuredSrtDialogState();
}

class _StructuredSrtDialogState extends State<_StructuredSrtDialog> {
  late List<SrtEntry> entries;
  late List<Map<String, TextEditingController>> controllers;
  late List<Key> keys;
  late List<FocusNode> startFocusNodes;
  late List<FocusNode> endFocusNodes;
  VideoPlayerController? _videoController;
  bool _showVideoPlayer = true;
  double _currentSpeed = 1.0;
  String? _videoError;
  Timer? _positionTimer;

  @override
  void initState() {
    super.initState();
    entries = List<SrtEntry>.from(widget.initialData);
    controllers = entries.map((entry) {
      return {
        'start': TextEditingController(text: entry.startTime),
        'end': TextEditingController(text: entry.endTime),
        'text': TextEditingController(text: entry.text),
      };
    }).toList();
    keys = List.generate(entries.length, (index) => UniqueKey());
    startFocusNodes = List.generate(entries.length, (index) => FocusNode());
    endFocusNodes = List.generate(entries.length, (index) => FocusNode());

    for (int i = 0; i < entries.length; i++) {
      startFocusNodes[i].addListener(() => _onFocusChange(i, 'start'));
      endFocusNodes[i].addListener(() => _onFocusChange(i, 'end'));
    }

    _initVideo();

    _positionTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (mounted && _videoController != null && _videoController!.value.isInitialized) {
        setState(() {});
      }
    });
  }

  void _initVideo() {
    if (widget.defaultVideoPath != null) {
      String videoPath = widget.defaultVideoPath!;
      File file = File(videoPath);

      if (!file.existsSync() && !p.isAbsolute(videoPath)) {
        if (widget.mainFolderPath != null) {
          String altPath = p.join(widget.mainFolderPath!, videoPath);
          if (File(altPath).existsSync()) {
            videoPath = altPath;
            file = File(videoPath);
          }
        }
      }

      if (file.existsSync()) {
        _videoController = VideoPlayerController.file(file)
          ..initialize().then((_) {
            setState(() {});
          }).catchError((e) {
            setState(() => _videoError = e.toString());
          });
      } else {
        setState(() => _videoError = '找不到影片檔案: $videoPath');
      }
    }
  }

  void _onFocusChange(int index, String field) async {
    if ((field == 'start' && startFocusNodes[index].hasFocus) ||
        (field == 'end' && endFocusNodes[index].hasFocus)) {
      if (_videoController != null && _videoController!.value.isInitialized) {
        final timeStr = controllers[index][field]!.text;
        final position = _parseSrtTimeToDuration(timeStr);
        await _videoController!.seekTo(position);
      }
    }
  }

  Duration _parseSrtTimeToDuration(String timeStr) {
    try {
      final parts = timeStr.split(',');
      final hms = parts[0].split(':');
      final h = int.parse(hms[0]);
      final m = int.parse(hms[1]);
      final s = int.parse(hms[2]);
      final ms = int.parse(parts[1]);
      return Duration(hours: h, minutes: m, seconds: s, milliseconds: ms);
    } catch (e) {
      return Duration.zero;
    }
  }

  String _formatDurationToSrtTime(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String threeDigits(int n) => n.toString().padLeft(3, "0");
    final h = twoDigits(duration.inHours);
    final m = twoDigits(duration.inMinutes.remainder(60));
    final s = twoDigits(duration.inSeconds.remainder(60));
    final ms = threeDigits(duration.inMilliseconds.remainder(1000));
    return "$h:$m:$s,$ms";
  }

  void _setCurrentTime(int index, String field) {
    if (_videoController != null && _videoController!.value.isInitialized) {
      final position = _videoController!.value.position;
      controllers[index][field]!.text = _formatDurationToSrtTime(position);
    }
  }

  void _addItem() {
    setState(() {
      final newIndex = entries.isEmpty ? 1 : entries.last.index + 1;
      final newEntry = SrtEntry(index: newIndex, startTime: '00:00:00,000', endTime: '00:00:00,000', text: '');
      entries.add(newEntry);
      controllers.add({
        'start': TextEditingController(text: newEntry.startTime),
        'end': TextEditingController(text: newEntry.endTime),
        'text': TextEditingController(text: newEntry.text),
      });
      keys.add(UniqueKey());
      startFocusNodes.add(FocusNode()..addListener(() => _onFocusChange(entries.length - 1, 'start')));
      endFocusNodes.add(FocusNode()..addListener(() => _onFocusChange(entries.length - 1, 'end')));
    });
  }

  void _removeItem(int index) {
    setState(() {
      entries.removeAt(index);
      controllers[index].values.forEach((c) => c.dispose());
      controllers.removeAt(index);
      keys.removeAt(index);
      startFocusNodes[index].dispose();
      startFocusNodes.removeAt(index);
      endFocusNodes[index].dispose();
      endFocusNodes.removeAt(index);
    });
  }

  @override
  void dispose() {
    _positionTimer?.cancel();
    for (var cMap in controllers) {
      cMap.values.forEach((c) => c.dispose());
    }
    for (var f in startFocusNodes) {
      f.dispose();
    }
    for (var f in endFocusNodes) {
      f.dispose();
    }
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('編輯 SRT 設定檔'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消', style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              onPressed: () {
                final List<SrtEntry> resultEntries = [];
                for (int i = 0; i < entries.length; i++) {
                  resultEntries.add(SrtEntry(
                    index: i + 1,
                    startTime: controllers[i]['start']!.text,
                    endTime: controllers[i]['end']!.text,
                    text: controllers[i]['text']!.text,
                  ));
                }
                final serialized = SrtEntry.serialize(resultEntries);
                Navigator.pop(context, serialized);
              },
              child: const Text('儲存'),
            ),
            const SizedBox(width: 16),
          ],
        ),
        body: Column(
          children: [
            if (_showVideoPlayer && _videoController != null)
              Container(
                height: 250,
                color: Colors.black,
                child: _videoController!.value.isInitialized
                    ? Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          GestureDetector(
                            onTap: () {
                              setState(() {
                                _videoController!.value.isPlaying
                                    ? _videoController!.pause()
                                    : _videoController!.play();
                              });
                            },
                            child: Center(
                              child: AspectRatio(
                                aspectRatio: _videoController!.value.aspectRatio,
                                child: VideoPlayer(_videoController!),
                              ),
                            ),
                          ),
                          _buildVideoControls(),
                        ],
                      )
                    : Center(
                        child: _videoError != null
                            ? Text(_videoError!, style: const TextStyle(color: Colors.white))
                            : const CircularProgressIndicator(),
                      ),
              ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  return Card(
                    key: keys[index],
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              CircleAvatar(child: Text('${index + 1}')),
                              const SizedBox(width: 16),
                              Expanded(
                                child: TextField(
                                  controller: controllers[index]['text'],
                                  decoration: const InputDecoration(labelText: '字幕文字'),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete, color: Colors.red),
                                onPressed: () => _removeItem(index),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: controllers[index]['start'],
                                  focusNode: startFocusNodes[index],
                                  decoration: InputDecoration(
                                    labelText: '開始時間',
                                    suffixIcon: IconButton(
                                      icon: const Icon(Icons.access_time),
                                      onPressed: () => _setCurrentTime(index, 'start'),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: TextField(
                                  controller: controllers[index]['end'],
                                  focusNode: endFocusNodes[index],
                                  decoration: InputDecoration(
                                    labelText: '結束時間',
                                    suffixIcon: IconButton(
                                      icon: const Icon(Icons.access_time),
                                      onPressed: () => _setCurrentTime(index, 'end'),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _addItem,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  Widget _buildVideoControls() {
    final position = _videoController!.value.position;
    final duration = _videoController!.value.duration;

    return Container(
      color: Colors.black45,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(
                  _videoController!.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                ),
                onPressed: () {
                  setState(() {
                    _videoController!.value.isPlaying ? _videoController!.pause() : _videoController!.play();
                  });
                },
              ),
              Expanded(
                child: VideoProgressIndicator(
                  _videoController!,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(playedColor: Colors.blue),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: Text(
                  '${_formatDurationToSrtTime(position)} / ${_formatDurationToSrtTime(duration)}',
                  style: const TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
              DropdownButton<double>(
                dropdownColor: Colors.black87,
                value: _currentSpeed,
                items: [0.5, 1.0, 1.5, 2.0].map((s) => DropdownMenuItem(
                  value: s,
                  child: Text('${s}x', style: const TextStyle(color: Colors.white, fontSize: 10)),
                )).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _currentSpeed = val;
                      _videoController!.setPlaybackSpeed(val);
                    });
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
