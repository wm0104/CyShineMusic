import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:cy_shine_music/core/playback/playback_cache.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(String id) => MediaItem(
  id: id,
  title: id,
  extras: const {'source': 'wy', 'quality': '999000'},
);

File _seed(Directory dir, String id, int bytes, {DateTime? seen}) {
  final file = PlaybackCache.fileFor(dir, _item(id));
  file.writeAsBytesSync(List<int>.filled(bytes, 0));
  if (seen != null) file.setLastModifiedSync(seen);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  final originalLimit = PlaybackCache.maxBytes;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('playback_cache_test');
    PlaybackCache.debugDirectory = temp;
    PlaybackCache.maxBytes = originalLimit;
  });

  tearDown(() {
    PlaybackCache.debugDirectory = null;
    PlaybackCache.maxBytes = originalLimit;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('totalBytes only counts finished tracks', () async {
    _seed(temp, 'a', 1024);
    _seed(temp, 'b', 2048);
    File('${temp.path}/stale.audio.part').writeAsBytesSync([0, 0, 0]);

    expect(await PlaybackCache.instance.totalBytes(), 3072);
  });

  test('clear removes tracks and partial downloads and reports the size', () async {
    final first = _seed(temp, 'a', 1024);
    _seed(temp, 'b', 2048);
    final partial = File('${temp.path}/x.audio.part')..writeAsBytesSync([0]);

    final freed = await PlaybackCache.instance.clear();

    expect(freed, 3072);
    expect(first.existsSync(), isFalse);
    expect(partial.existsSync(), isFalse);
    expect(await PlaybackCache.instance.totalBytes(), 0);
    expect(await PlaybackCache.instance.lookup(_item('a')), isNull);
  });

  test('lookup touches the file so recent plays survive eviction', () async {
    final file = _seed(temp, 'a', 16);
    file.setLastModifiedSync(DateTime(2020));

    expect(await PlaybackCache.instance.lookup(_item('a')), isNotNull);
    expect(
      file.statSync().modified.isAfter(DateTime(2021)),
      isTrue,
      reason: 'a cache hit should refresh the file time',
    );
  });

  test('eviction drops the least recently played track first', () async {
    PlaybackCache.maxBytes = 250;
    _seed(temp, 'old', 100, seen: DateTime(2020, 1, 1));
    _seed(temp, 'mid', 100, seen: DateTime(2021, 1, 1));
    _seed(temp, 'new', 100, seen: DateTime(2022, 1, 1));

    await PlaybackCache.instance.debugEvict(_item('new'));

    expect(PlaybackCache.fileFor(temp, _item('old')).existsSync(), isFalse);
    expect(PlaybackCache.fileFor(temp, _item('mid')).existsSync(), isTrue);
    expect(PlaybackCache.fileFor(temp, _item('new')).existsSync(), isTrue);
    expect(await PlaybackCache.instance.totalBytes(), lessThanOrEqualTo(250));
  });

  test('eviction never deletes the track that is playing', () async {
    PlaybackCache.maxBytes = 150;
    _seed(temp, 'saved', 100, seen: DateTime(2019, 1, 1));
    _seed(temp, 'fresh', 100, seen: DateTime(2023, 1, 1));
    PlaybackCache.instance.markPlaying(_item('saved'));

    await PlaybackCache.instance.debugEvict(_item('fresh'));

    expect(PlaybackCache.fileFor(temp, _item('saved')).existsSync(), isTrue);
  });
}
