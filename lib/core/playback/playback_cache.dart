import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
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

  /// The cache trims itself down to this size, oldest played first.
  static int maxBytes = 1 << 30;

  /// Tests point this at a temporary directory instead of the app support dir.
  @visibleForTesting
  static Directory? debugDirectory;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      followRedirects: true,
    ),
  );

  final Map<String, Future<void>> _inflight = <String, Future<void>>{};
  Directory? _directory;
  String? _playingKey;
  int _generation = 0;

  static String cacheKey(MediaItem item) =>
      '${item.id}|${item.extras?['source'] ?? ''}'
      '|${item.extras?['quality'] ?? ''}';

  static String _baseName(String path) {
    final slash = path.lastIndexOf(RegExp(r'[\\/]'));
    return slash < 0 ? path : path.substring(slash + 1);
  }

  static String _fileName(String key) {
    final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (safe.length <= 120) return safe;
    return '${safe.substring(0, 60)}_${safe.substring(safe.length - 50)}';
  }

  Future<Directory?> _cacheDirectory() async {
    final override = debugDirectory;
    if (override != null) {
      if (!override.existsSync()) override.createSync(recursive: true);
      return override;
    }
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

  /// Remembers which track is playing so eviction never deletes it.
  void markPlaying(MediaItem item) => _playingKey = cacheKey(item);

  /// Where [item] would live; tests use it to seed the cache.
  @visibleForTesting
  static File fileFor(Directory directory, MediaItem item) =>
      File('${directory.path}/${_fileName(cacheKey(item))}.audio');

  /// Runs the eviction pass; tests cannot wait for a real download to finish.
  @visibleForTesting
  Future<void> debugEvict(MediaItem keep) => _evict(keepKey: cacheKey(keep));

  /// Returns the cached file for [item] when a complete copy is on disk.
  ///
  /// A hit refreshes the file time, which is what eviction sorts by.
  Future<File?> lookup(MediaItem item) async {
    final directory = await _cacheDirectory();
    if (directory == null) return null;
    final key = cacheKey(item);
    final file = File('${directory.path}/${_fileName(key)}.audio');
    if (!file.existsSync() || file.lengthSync() <= 0) return null;
    try {
      file.setLastModifiedSync(DateTime.now());
    } catch (_) {
      // Touch is best effort; a read-only file still plays.
    }
    return file;
  }

  /// Total size of the cached tracks, ignoring partial downloads.
  Future<int> totalBytes() async {
    final directory = await _cacheDirectory();
    if (directory == null) return 0;
    var total = 0;
    for (final entity in directory.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.audio')) continue;
      try {
        total += entity.lengthSync();
      } catch (_) {
        // A file removed mid-scan simply does not count.
      }
    }
    return total;
  }

  /// Deletes every cached track and partial download. Returns freed bytes.
  Future<int> clear() async {
    final directory = await _cacheDirectory();
    final freed = await totalBytes();
    if (directory == null) return freed;
    _generation++;
    _inflight.clear();
    for (final entity in directory.listSync(followLinks: false)) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.audio') && !entity.path.endsWith('.part')) {
        continue;
      }
      try {
        entity.deleteSync();
      } catch (error) {
        unawaited(AppLogger.write('playback-cache', 'clear failed: $error'));
      }
    }
    return freed;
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
    final generation = _generation;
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
      // Clearing the cache while this download ran wins over the download.
      if (generation != _generation) {
        if (partial.existsSync()) partial.deleteSync();
        return;
      }
      if (partial.lengthSync() <= 0) {
        partial.deleteSync();
        return;
      }
      if (target.existsSync()) target.deleteSync();
      partial.renameSync(target.path);
      await _evict(keepKey: key);
    } catch (error) {
      unawaited(
        AppLogger.write('playback-cache', 'store failed ${item.id}: $error'),
      );
      if (partial.existsSync()) partial.deleteSync();
    }
  }

  /// Trims the cache to [maxBytes], dropping the least recently played files
  /// first. The file just written and the track being played are kept.
  Future<void> _evict({required String keepKey}) async {
    final directory = await _cacheDirectory();
    if (directory == null) return;
    // Compare bare file names: listSync hands back native separators while the
    // paths built here use "/", so full-path comparison misses on Windows.
    final protected = <String>{
      '${_fileName(keepKey)}.audio',
      if (_playingKey != null) '${_fileName(_playingKey!)}.audio',
    };
    final entries = <({File file, DateTime seen, int size})>[];
    var total = 0;
    for (final entity in directory.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.audio')) continue;
      try {
        final stat = entity.statSync();
        entries.add((file: entity, seen: stat.modified, size: stat.size));
        total += stat.size;
      } catch (_) {
        // Ignore files that vanish during the scan.
      }
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.seen.compareTo(b.seen));
    for (final entry in entries) {
      if (total <= maxBytes) break;
      if (protected.contains(_baseName(entry.file.path))) continue;
      try {
        entry.file.deleteSync();
        total -= entry.size;
      } catch (error) {
        unawaited(AppLogger.write('playback-cache', 'evict failed: $error'));
      }
    }
  }
}
