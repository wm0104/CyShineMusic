import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../services/app_logger.dart';
import '../ui/cover_image_source.dart';

/// Whole-track audio cache.
///
/// A track that has played through once is kept on disk, so playing it again
/// reads the local file instead of resolving and streaming it a second time.
/// Only complete files are kept; an interrupted download is thrown away.
class PlaybackCache {
  PlaybackCache._();

  static final PlaybackCache instance = PlaybackCache._();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      followRedirects: true,
    ),
  );

  final Map<String, Future<void>> _inflight = <String, Future<void>>{};
  Directory? _directory;

  static String cacheKey(MediaItem item) =>
      '${item.id}|${item.extras?['source'] ?? ''}'
      '|${item.extras?['quality'] ?? ''}';

  static String _fileName(String key) {
    final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (safe.length <= 120) return safe;
    return '${safe.substring(0, 60)}_${safe.substring(safe.length - 50)}';
  }

  Future<Directory?> _cacheDirectory() async {
    final cached = _directory;
    if (cached != null) return cached;
    try {
      final base = await getApplicationSupportDirectory();
      final directory = Directory('${base.path}/playback_cache');
      if (!directory.existsSync()) directory.createSync(recursive: true);
      return _directory = directory;
    } catch (error) {
      unawaited(AppLogger.write('playback-cache', 'dir failed: $error'));
      return null;
    }
  }

  /// Returns the cached file for [item] when a complete copy is on disk.
  Future<File?> lookup(MediaItem item) async {
    final directory = await _cacheDirectory();
    if (directory == null) return null;
    final file = File('${directory.path}/${_fileName(cacheKey(item))}.audio');
    if (!file.existsSync() || file.lengthSync() <= 0) return null;
    return file;
  }

  /// Stores the audio behind [source] for [item]. Repeated calls for the same
  /// track share one download.
  Future<void> store(MediaItem item, Uri source) {
    final key = cacheKey(item);
    final running = _inflight[key];
    if (running != null) return running;
    final task = _download(item, source, key);
    _inflight[key] = task;
    return task.whenComplete(() => _inflight.remove(key));
  }

  Future<void> _download(MediaItem item, Uri source, String key) async {
    final directory = await _cacheDirectory();
    if (directory == null) return;
    final target = File('${directory.path}/${_fileName(key)}.audio');
    if (target.existsSync() && target.lengthSync() > 0) return;
    final partial = File('${target.path}.part');
    try {
      final response = await _dio.get<ResponseBody>(
        source.toString(),
        options: Options(
          responseType: ResponseType.stream,
          headers: CoverImageSource.headersFor(source.toString()),
        ),
      );
      final body = response.data;
      if (body == null) return;
      final sink = partial.openWrite();
      try {
        await for (final chunk in body.stream) {
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
      if (partial.lengthSync() <= 0) {
        partial.deleteSync();
        return;
      }
      if (target.existsSync()) target.deleteSync();
      partial.renameSync(target.path);
    } catch (error) {
      unawaited(
        AppLogger.write('playback-cache', 'store failed ${item.id}: $error'),
      );
      if (partial.existsSync()) partial.deleteSync();
    }
  }
}
