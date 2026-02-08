import 'dart:async';
import 'dart:io';
import 'package:bloc/bloc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'download_event.dart';
import 'download_state.dart';
import '../../../shared/blocs/ffmpeg_bloc.dart';

class DownloadBloc extends Bloc<DownloadEvent, DownloadState> {
  DownloadBloc() : super(DownloadInitial()) {
    on<StartDownload>(_onStartDownload);
    on<CancelDownload>(_onCancelDownload);
  }

  Future<void> _onStartDownload(StartDownload event, Emitter<DownloadState> emit) async {
    try {
      emit(DownloadLoading(0.0));
      final url = event.url;
      final savePath = event.savePath;
      final name = event.name;

      // Create subfolder
      final folderPath = p.join(savePath, name);
      final folder = Directory(folderPath);
      if (!await folder.exists()) {
        await folder.create(recursive: true);
      }

      // Save to history
      final prefs = await SharedPreferences.getInstance();
      final history = prefs.getStringList('download_history') ?? [];
      history.add(url);
      await prefs.setStringList('download_history', history);

      String? filePath;
      if (url.contains('youtube.com') || url.contains('youtu.be')) {
        filePath = await _downloadYouTube(url, folderPath, emit);
      } else if (url.endsWith('.m3u8')) {
        filePath = await _downloadM3U8(url, folderPath, emit);
      } else {
        throw Exception('Unsupported URL type');
      }

      emit(DownloadSuccess(filePath));
    } catch (e) {
      emit(DownloadError(e.toString()));
    }
  }

  Future<String> _downloadYouTube(String url, String savePath, Emitter<DownloadState> emit) async {
    final fileName = 'youtube_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final filePath = p.join(savePath, fileName);
    
    emit(const DownloadLoading(0.1));
    print('[DownloadBloc] Starting yt-dlp download for $url');

    try {
      // 1. Resolve paths for yt-dlp and ffmpeg
      // We check: 1. The current workspace folder, 2. System PATH, 3. Common macOS locations
      final ytdlpPath = await _findCommandPath('yt-dlp', [
        p.join(savePath, 'yt-dlp'),            // Check in user's workspace folder
        '/Users/wmsing/miniconda3/bin/yt-dlp', 
        '/usr/local/bin/yt-dlp',               
        '/opt/homebrew/bin/yt-dlp',            
      ]);

      final ffmpegPath = await _findCommandPath('ffmpeg', [
        p.join(savePath, 'ffmpeg'),            // Check in user's workspace folder
        '/opt/homebrew/bin/ffmpeg',            
        '/usr/local/bin/ffmpeg',               
      ]);

      print('[DownloadBloc] Using yt-dlp: $ytdlpPath');
      print('[DownloadBloc] Using ffmpeg: $ffmpegPath');

      final args = [
        '-f', 'bestvideo[height<=1080]+bestaudio/best[height<=1080]/best',
        '--merge-output-format', 'mp4',
        '--ffmpeg-location', ffmpegPath,
        '-o', filePath,
        url,
      ];

      final process = await Process.start(ytdlpPath, args);
      
      // Monitor progress from yt-dlp output
      process.stdout.transform(SystemEncoding().decoder).listen((data) {
        // yt-dlp output looks like: [download]  10.0% of 100.00MiB at 1.00MiB/s ETA 01:30
        final RegExp progressRegExp = RegExp(r'(\d+\.\d+)%');
        final match = progressRegExp.firstMatch(data);
        if (match != null) {
          final progressPercent = double.tryParse(match.group(1)!) ?? 0.0;
          emit(DownloadLoading(progressPercent / 100.0));
        }
        print('[yt-dlp] $data');
      });

      process.stderr.transform(SystemEncoding().decoder).listen((data) {
        print('[yt-dlp error] $data');
      });

      final exitCode = await process.exitCode;
      if (exitCode != 0) {
        throw Exception('yt-dlp failed with exit code $exitCode');
      }

      // 2. Optional: Fix/Re-encode to ensure compatibility (as requested by user)
      print('[DownloadBloc] Re-encoding for compatibility (libx264)...');
      final fixedFileName = 'fixed_${fileName}';
      final fixedPath = p.join(savePath, fixedFileName);
      
      final ffmpegArgs = [
        '-y',
        '-i', filePath,
        '-c:v', 'libx264',
        '-preset', 'ultrafast', // Changed from superfast to ultrafast for more speed
        '-crf', '23',
        '-c:a', 'copy',
        fixedPath
      ];

      final ffmpegProcess = await Process.start(ffmpegPath, ffmpegArgs);
      
      // Pipe FFmpeg output so user knows it's not dead
      ffmpegProcess.stderr.transform(SystemEncoding().decoder).listen((data) {
        // FFmpeg progress matches look like: frame=  123 fps= 30 q=23.0 size= 1024kB time=00:00:05.00
        if (data.contains('time=')) {
          print('[FFmpeg Fix] $data');
        }
      });

      final ffmpegExitCode = await ffmpegProcess.exitCode;
      if (ffmpegExitCode == 0) {
        // Delete the unfixed file
        try { await File(filePath).delete(); } catch (_) {}
        return fixedPath;
      } else {
        print('[DownloadBloc] FFmpeg fix failed code: $ffmpegExitCode');
        return filePath; 
      }
    } catch (e) {
      print('[DownloadBloc] yt-dlp error: $e');
      rethrow;
    }
  }

  /// Helper to find the absolute path of a command (yt-dlp or ffmpeg)
  Future<String> _findCommandPath(String commandName, List<String> fallbackPaths) async {
    // 1. Try "which" command
    try {
      final result = await Process.run('which', [commandName]);
      if (result.exitCode == 0) {
        return result.stdout.toString().trim();
      }
    } catch (_) {}

    // 2. Try the fallback paths provided
    for (final path in fallbackPaths) {
      if (await File(path).exists()) {
        return path;
      }
    }

    // 3. Last resort: just try the command name and hope it's in the environment
    return commandName;
  }

  Future<String> _downloadM3U8(String url, String savePath, Emitter<DownloadState> emit) async {
    // Use shared FfmpegBloc for m3u8 download
    final fileName = 'playlist_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final ffmpegBloc = FfmpegBloc();
    ffmpegBloc.add(StartFfmpegDownload(url, savePath, fileName));
    // Listen for completion
    final completer = Completer<String>();
    final subscription = ffmpegBloc.stream.listen((state) {
      if (state is FfmpegLoading) {
        emit(DownloadLoading(state.progress));
      } else if (state is FfmpegSuccess) {
        completer.complete(state.filePath);
      } else if (state is FfmpegError) {
        completer.completeError(state.error);
      }
    });
    final filePath = await completer.future;
    await subscription.cancel();
    return filePath;
  }

  // List<String> _parseM3U8(String content, String baseUrl) {
  //   final lines = LineSplitter.split(content).toList();
  //   final segments = <String>[];

  //   for (final line in lines) {
  //     if (line.startsWith('#')) continue;
  //     if (line.isNotEmpty) {
  //       final segmentUrl = line.startsWith('http') ? line : p.join(p.dirname(baseUrl), line);
  //       segments.add(segmentUrl);
  //     }
  //   }

  //   return segments;
  // }

  void _onCancelDownload(CancelDownload event, Emitter<DownloadState> emit) {
    // Cancel logic - for now, just reset
    emit(DownloadInitial());
  }
}