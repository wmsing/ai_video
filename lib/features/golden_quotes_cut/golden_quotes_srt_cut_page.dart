import 'dart:async';
import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  String _selectedStyle = 'zoo2';
  String? _selectedVideoPath;
  String? _selectedSrtPath;
  String? _projectRoot;
  String? _mainFolderPath;
  bool _isProcessing = false;
  String _status = '';
  String _terminalOutput = '';
  String? _outputFolderPath;
  final TextEditingController _srtController = TextEditingController();
  bool _draggingVideo = false;
  bool _draggingSrt = false;

  final List<String> _styles = ['zoo', 'king', 'king_bg', 'bird_bg', 'scare_bg', 'zoo2'];
  static const _videoExtensions = {'.mp4', '.mov', '.m4v', '.mkv', '.avi', '.webm'};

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

  Future<void> _applyVideoPath(String path) async {
    final ext = p.extension(path).toLowerCase();
    if (!_videoExtensions.contains(ext)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('請拖入影片檔（${_videoExtensions.join(', ')}）')),
      );
      return;
    }
    setState(() {
      _selectedVideoPath = path;
      _status = '已選擇影片: ${p.basename(path)}';
    });
  }

  Future<void> _applySrtPath(String path) async {
    if (p.extension(path).toLowerCase() != '.srt') {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('請拖入 .srt 檔案')),
      );
      return;
    }
    final content = await File(path).readAsString();
    if (!mounted) return;
    setState(() {
      _selectedSrtPath = path;
      _srtController.text = content;
      _status = '已選擇 SRT: ${p.basename(path)}';
    });
  }

  Future<void> _pickVideo() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.video,
      initialDirectory: _mainFolderPath,
    );

    if (result != null && result.files.single.path != null) {
      await _applyVideoPath(result.files.single.path!);
    }
  }

  Future<void> _pickSrt() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
      initialDirectory: _mainFolderPath,
    );

    if (result != null && result.files.single.path != null) {
      await _applySrtPath(result.files.single.path!);
    }
  }

  String? _firstDroppedPath(DropDoneDetails details) {
    if (details.files.isEmpty) return null;
    return details.files.first.path;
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

    await showDialog<String>(
      context: context,
      builder: (context) {
        return _StructuredSrtDialog(
          initialData: entries,
          defaultVideoPath: _selectedVideoPath,
          mainFolderPath: _mainFolderPath,
          srtFilePath: _selectedSrtPath,
          onSave: (result) async {
            _srtController.text = result;
            await _saveSrt();
          },
        );
      },
    );
  }

  Future<void> _createNewSrt() async {
    String? createdSrt;
    await showDialog<String>(
      context: context,
      builder: (context) {
        return _StructuredSrtDialog(
          initialData: const [],
          defaultVideoPath: _selectedVideoPath,
          mainFolderPath: _mainFolderPath,
          srtFilePath: null, // New file, no path yet
          onSave: (result) {
            createdSrt = result;
          },
        );
      },
    );

    if (createdSrt != null) {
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
          await File(newPath).writeAsString(createdSrt!);
          setState(() {
            _selectedSrtPath = newPath;
            _srtController.text = createdSrt!;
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

      final scriptPath = p.join(_projectRoot!, 'tools', 'index2.py');
      
      final result = await Process.run(venvPython, [
        scriptPath,
        '-v', _selectedVideoPath!,
        '-s', _selectedSrtPath!,
        '--style', _selectedStyle,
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
            DropTarget(
              onDragEntered: (_) => setState(() => _draggingVideo = true),
              onDragExited: (_) => setState(() => _draggingVideo = false),
              onDragDone: (details) async {
                setState(() => _draggingVideo = false);
                final path = _firstDroppedPath(details);
                if (path != null) await _applyVideoPath(path);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _draggingVideo ? Colors.deepPurple : Colors.transparent,
                    width: 2,
                  ),
                  color: _draggingVideo ? Colors.deepPurple.withValues(alpha: 0.08) : null,
                ),
                child: ElevatedButton.icon(
                  onPressed: _pickVideo,
                  icon: const Icon(Icons.video_library),
                  label: Text(_draggingVideo ? '放開以載入影片' : '選擇影片 (MP4/MOV) / 拖放'),
                ),
              ),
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
                const SizedBox(width: 16),
                const Text('樣式：', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _selectedStyle,
                  items: _styles.map((style) => DropdownMenuItem(
                    value: style,
                    child: Text(style),
                  )).toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _selectedStyle = value;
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
                  child: DropTarget(
                    onDragEntered: (_) => setState(() => _draggingSrt = true),
                    onDragExited: (_) => setState(() => _draggingSrt = false),
                    onDragDone: (details) async {
                      setState(() => _draggingSrt = false);
                      final path = _firstDroppedPath(details);
                      if (path != null) await _applySrtPath(path);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _draggingSrt ? Colors.deepPurple : Colors.transparent,
                          width: 2,
                        ),
                        color: _draggingSrt ? Colors.deepPurple.withValues(alpha: 0.08) : null,
                      ),
                      child: ElevatedButton.icon(
                        onPressed: _pickSrt,
                        icon: const Icon(Icons.description),
                        label: Text(_draggingSrt ? '放開以載入 SRT' : '選擇 SRT 設定檔 / 拖放'),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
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
  final String? srtFilePath; // Fixed path context for pinning
  final Function(String)? onSave;

  const _StructuredSrtDialog({
    required this.initialData,
    this.defaultVideoPath,
    this.mainFolderPath,
    this.srtFilePath,
    this.onSave,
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
  bool _isVideoFullscreen = false;
  int _activeEditIndex = 0;
  /// When false, prev/next manual selection is kept and not overwritten by playback sync.
  bool _followVideoCue = true;
  double _currentSpeed = 1.0;
  String? _videoError;
  Timer? _positionTimer;
  final ScrollController _scrollController = ScrollController();
  int? _pinnedIndex;
  bool _isScrollingToPin = false;

  void _setActiveEditIndex(int index, {bool manual = false, bool unfocus = false}) {
    if (entries.isEmpty) return;
    final clamped = index.clamp(0, entries.length - 1);
    setState(() {
      if (manual) _followVideoCue = false;
      _activeEditIndex = clamped;
    });
    // Used by prev/next so Space keeps controlling play/pause.
    if (unfocus) FocusManager.instance.primaryFocus?.unfocus();
  }

  void _enterOrExitVideoFullscreen() {
    setState(() {
      _isVideoFullscreen = !_isVideoFullscreen;
      if (_isVideoFullscreen && entries.isNotEmpty) {
        if (_pinnedIndex != null) {
          final pinnedListIndex = entries.indexWhere((e) => e.index == _pinnedIndex);
          if (pinnedListIndex != -1) _activeEditIndex = pinnedListIndex;
        }
        _activeEditIndex = _activeEditIndex.clamp(0, entries.length - 1);
      }
    });
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _save() {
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
    if (widget.onSave != null) {
      widget.onSave!(serialized);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SRT 已儲存')),
      );
    } else {
      Navigator.pop(context, serialized);
    }
  }

  void _togglePlayPause() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        // Resume following the playing position after manual prev/next.
        _followVideoCue = true;
        controller.play();
      }
    });
  }

  bool _isEditingTextField() {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null ||
        ctx.findAncestorWidgetOfExactType<TextField>() != null ||
        ctx.findAncestorWidgetOfExactType<TextFormField>() != null;
  }

  /// Global handler so Space / Cmd+S work even when Focus is on buttons/AppBar.
  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!mounted) return false;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      FocusManager.instance.primaryFocus?.unfocus();
      return true;
    }

    final isSaveChord = event.logicalKey == LogicalKeyboardKey.keyS &&
        (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed);
    if (isSaveChord) {
      _save();
      return true;
    }

    if (event.logicalKey != LogicalKeyboardKey.space) return false;
    // Keep Space typing only while a text field is focused.
    if (_isEditingTextField()) return false;
    _togglePlayPause();
    return true;
  }

  @override
  void initState() {
    super.initState();
    _loadPin();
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
      startFocusNodes[i].addListener(_onFocusListener);
      endFocusNodes[i].addListener(_onFocusListener);
    }

    _initVideo();
    HardwareKeyboard.instance.addHandler(_onHardwareKey);

    _positionTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (!mounted || _videoController == null || !_videoController!.value.isInitialized) {
        return;
      }
      _maybeAutoAdvanceActiveEntry();
      setState(() {});
    });
  }

  bool _isEditingActiveCueTimes() {
    if (entries.isEmpty) return false;
    final i = _activeEditIndex.clamp(0, entries.length - 1);
    return startFocusNodes[i].hasFocus || endFocusNodes[i].hasFocus;
  }

  /// Keep the bottom edit row aligned with the current video position.
  int _indexForVideoPosition(Duration position) {
    if (entries.isEmpty) return 0;

    for (int i = 0; i < entries.length; i++) {
      final start = _parseSrtTimeToDuration(controllers[i]['start']!.text);
      final end = _parseSrtTimeToDuration(controllers[i]['end']!.text);
      if (position >= start && position <= end) return i;
    }

    // Between / past cues: land on the next cue after the last finished one.
    int lastEnded = -1;
    for (int i = 0; i < entries.length; i++) {
      final end = _parseSrtTimeToDuration(controllers[i]['end']!.text);
      if (position > end) lastEnded = i;
    }
    if (lastEnded < 0) return 0;
    if (lastEnded >= entries.length - 1) return entries.length - 1;
    return lastEnded + 1;
  }

  void _maybeAutoAdvanceActiveEntry() {
    if (!_followVideoCue) return;
    if (entries.length < 2) return;
    // Only pause sync while user is tweaking start/end times.
    if (_isEditingActiveCueTimes()) return;
    // Don't yank the row while paused after a manual prev/next.
    if (!_videoController!.value.isPlaying) return;

    final target = _indexForVideoPosition(_videoController!.value.position);
    if (target != _activeEditIndex) {
      _activeEditIndex = target;
      // Drop leftover text focus so the next cue can keep syncing.
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  Future<void> _loadPin() async {
    if (widget.srtFilePath == null) return;
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getInt('pin_${widget.srtFilePath}');
    if (pin != null) {
      setState(() {
        _pinnedIndex = pin;
        _isScrollingToPin = true;
      });
      // Scroll to pinned index after build
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients && _pinnedIndex != null) {
          int targetIndex = entries.indexWhere((e) => e.index == _pinnedIndex);
          if (targetIndex != -1) {
            // Using 135.0 as a more conservative height estimate to avoid scrolling too far down
            _scrollController.animateTo(
              targetIndex * 136.0,
              duration: const Duration(milliseconds: 1000),
              curve: Curves.easeOutCubic,
            ).then((_) {
              if (mounted) {
                setState(() {
                  _isScrollingToPin = false;
                });
              }
            });
          } else {
            setState(() => _isScrollingToPin = false);
          }
        } else {
          setState(() => _isScrollingToPin = false);
        }
      });
    }
  }

  Future<void> _togglePin(int entryIndex) async {
    if (widget.srtFilePath == null) return;
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (_pinnedIndex == entryIndex) {
        _pinnedIndex = null;
        prefs.remove('pin_${widget.srtFilePath}');
      } else {
        _pinnedIndex = entryIndex;
        prefs.setInt('pin_${widget.srtFilePath}', entryIndex);
      }
    });
  }

  void _onFocusListener() {
    if (!mounted) return;
    for (int i = 0; i < startFocusNodes.length; i++) {
      if (startFocusNodes[i].hasFocus) {
        _setActiveEditIndex(i, manual: true);
        _syncVideoToField(i, 'start');
        return;
      }
      if (endFocusNodes[i].hasFocus) {
        _setActiveEditIndex(i, manual: true);
        _syncVideoToField(i, 'end');
        return;
      }
    }
  }

  void _syncVideoToField(int index, String field) async {
    if (_videoController != null && _videoController!.value.isInitialized) {
      final timeStr = controllers[index][field]!.text;
      final position = _parseSrtTimeToDuration(timeStr);
      await _videoController!.seekTo(position);
    }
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

  void _addItem({int? afterId}) async {
    int insertAt = entries.length;

    if (afterId == null && entries.isNotEmpty) {
      final idController = TextEditingController();
      final result = await showDialog<int?>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('新增項目'),
          content: TextField(
            controller: idController,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '插入在第幾個 ID 之後？',
              hintText: '輸入現有的 ID (如: 5)，留空則加到最後',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, -1),
              child: const Text('加到最後'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, int.tryParse(idController.text)),
              child: const Text('確定'),
            ),
          ],
        ),
      );

      if (result != null && result != -1) {
        final idx = entries.indexWhere((e) => e.index == result);
        if (idx != -1) {
          insertAt = idx + 1;
        }
      }
    } else if (afterId != null) {
      final idx = entries.indexWhere((e) => e.index == afterId);
      if (idx != -1) {
        insertAt = idx + 1;
      }
    }

    setState(() {
      String inheritedTime = '00:00:00,000';
      if (insertAt > 0 && insertAt <= controllers.length) {
        inheritedTime = controllers[insertAt - 1]['end']!.text;
      }

      final newIndex = (insertAt < entries.length) ? entries[insertAt].index : (entries.isEmpty ? 1 : entries.last.index + 1);
      final newEntry = SrtEntry(index: newIndex, startTime: inheritedTime, endTime: inheritedTime, text: '');
      
      entries.insert(insertAt, newEntry);
      controllers.insert(insertAt, {
        'start': TextEditingController(text: newEntry.startTime),
        'end': TextEditingController(text: newEntry.endTime),
        'text': TextEditingController(text: newEntry.text),
      });
      keys.insert(insertAt, UniqueKey());
      
      final sn = FocusNode()..addListener(_onFocusListener);
      final en = FocusNode()..addListener(_onFocusListener);
      startFocusNodes.insert(insertAt, sn);
      endFocusNodes.insert(insertAt, en);
      
      _reindexEntries();
    });
  }

  void _reindexEntries() {
    for (int i = 0; i < entries.length; i++) {
      entries[i].index = i + 1;
    }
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
      _reindexEntries();
      if (entries.isEmpty) {
        _activeEditIndex = 0;
      } else {
        _activeEditIndex = _activeEditIndex.clamp(0, entries.length - 1);
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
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
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      child: Dialog.fullscreen(
        child: Scaffold(
            appBar: AppBar(
              title: Text(_isVideoFullscreen ? '全屏預覽' : '編輯 SRT 設定檔'),
              leading: _isVideoFullscreen
                  ? IconButton(
                      icon: const Icon(Icons.arrow_back),
                      tooltip: '返回字幕編輯',
                      onPressed: _enterOrExitVideoFullscreen,
                    )
                  : null,
              actions: [
                if (_isVideoFullscreen)
                  TextButton.icon(
                    onPressed: _enterOrExitVideoFullscreen,
                    icon: const Icon(Icons.fullscreen_exit),
                    label: const Text('返回編輯'),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消', style: TextStyle(color: Colors.red)),
                ),
                ElevatedButton(
                  onPressed: _save,
                  child: const Text('儲存'),
                ),
                const SizedBox(width: 16),
              ],
            ),
            body: Stack(
              children: [
                Column(
                  children: [
                    if (_showVideoPlayer && _videoController != null)
                      _buildVideoSection(),
                    if (_isVideoFullscreen)
                      _buildFullscreenEditBar()
                    else
                      Expanded(
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                            final isPinned = _pinnedIndex == (index + 1);
                            return Card(
                              key: keys[index],
                              color: isPinned ? Colors.yellow.shade50 : null,
                              elevation: isPinned ? 4 : 1,
                              child: Padding(
                                padding: const EdgeInsets.all(12.0),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        IconButton(
                                          icon: Icon(
                                            isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                                            color: isPinned ? Colors.orange : Colors.grey,
                                            size: 20,
                                          ),
                                          tooltip: isPinned ? '取消釘選' : '釘選此行',
                                          onPressed: () => _togglePin(index + 1),
                                        ),
                                        CircleAvatar(
                                          radius: 14,
                                          backgroundColor: isPinned
                                              ? Colors.orange
                                              : Theme.of(context).primaryColor,
                                          child: Text(
                                            '${index + 1}',
                                            style: const TextStyle(fontSize: 12, color: Colors.white),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: TextField(
                                            controller: controllers[index]['text'],
                                            onTap: () => _setActiveEditIndex(index, manual: true),
                                            decoration: const InputDecoration(labelText: '字幕文字'),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.add_circle_outline, color: Colors.green),
                                          tooltip: '在後方插入',
                                          onPressed: () => _addItem(afterId: entries[index].index),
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
                if (_isScrollingToPin)
                  Container(
                    color: Colors.white.withOpacity(0.8),
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text('正在跳轉至釘選位置...', style: TextStyle(color: Colors.grey)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            floatingActionButton: _isVideoFullscreen
                ? null
                : FloatingActionButton(
                    onPressed: _addItem,
                    child: const Icon(Icons.add),
                  ),
          ),
        ),
      );
  }

  Widget _buildVideoSection() {
    final initialized = _videoController!.value.isInitialized;
    final videoView = GestureDetector(
      onTap: _togglePlayPause,
      child: Center(
        child: initialized
            ? AspectRatio(
                aspectRatio: _videoController!.value.aspectRatio,
                child: VideoPlayer(_videoController!),
              )
            : (_videoError != null
                ? Text(_videoError!, style: const TextStyle(color: Colors.white))
                : const CircularProgressIndicator()),
      ),
    );

    final section = Container(
      color: Colors.black,
      height: _isVideoFullscreen ? null : 298,
      child: Column(
        children: [
          Expanded(child: videoView),
          if (initialized) _buildVideoControls(),
        ],
      ),
    );

    if (_isVideoFullscreen) {
      return Expanded(child: section);
    }
    return section;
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
                onPressed: _togglePlayPause,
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
                items: [0.5, 1.0, 1.5, 2.0]
                    .map((s) => DropdownMenuItem(
                          value: s,
                          child: Text('${s}x', style: const TextStyle(color: Colors.white, fontSize: 10)),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _currentSpeed = val;
                      _videoController!.setPlaybackSpeed(val);
                    });
                  }
                },
              ),
              IconButton(
                icon: Icon(
                  _isVideoFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  color: Colors.white,
                ),
                tooltip: _isVideoFullscreen ? '返回字幕編輯' : '全屏播放',
                onPressed: _enterOrExitVideoFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFullscreenEditBar() {
    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }
    final index = _activeEditIndex.clamp(0, entries.length - 1);
    return Material(
      elevation: 8,
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: '上一句',
                    onPressed: index > 0
                        ? () => _setActiveEditIndex(index - 1, manual: true, unfocus: true)
                        : null,
                  ),
                  CircleAvatar(
                    radius: 12,
                    child: Text('${index + 1}', style: const TextStyle(fontSize: 11, color: Colors.white)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controllers[index]['text'],
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: '字幕文字',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: '下一句',
                    onPressed: index < entries.length - 1
                        ? () => _setActiveEditIndex(index + 1, manual: true, unfocus: true)
                        : null,
                  ),
                  TextButton.icon(
                    onPressed: _enterOrExitVideoFullscreen,
                    icon: const Icon(Icons.list_alt, size: 18),
                    label: const Text('完整列表'),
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
                        isDense: true,
                        labelText: '開始時間',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.access_time, size: 18),
                          onPressed: () => _setCurrentTime(index, 'start'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controllers[index]['end'],
                      focusNode: endFocusNodes[index],
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: '結束時間',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.access_time, size: 18),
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
      ),
    );
  }
}
