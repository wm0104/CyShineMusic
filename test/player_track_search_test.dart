import 'dart:async';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/download_capabilities.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/search_response.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_page.dart';
import 'package:cy_shine_music/features/search/search_controller.dart';
import 'package:cy_shine_music/features/search/search_page.dart';
import 'package:cy_shine_music/features/shell/widgets/toolbar_action.dart';
import 'package:cy_shine_music/router.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _original = PlayerState(
  track: PlayerTrack(
    id: 'local',
    kind: PlayerTrackKind.localFile,
    title: '当前歌曲',
    artist: '当前歌手',
    album: '',
    sourceLabel: '本地',
    qualityLabel: '',
  ),
  playing: true,
  position: Duration(seconds: 25),
  duration: Duration(minutes: 3),
);

final _result = MusicInfo.fromJson({
  'id': 'tx_result',
  'name': '搜索结果',
  'singer': '候选歌手',
  'source': 'tx',
  'meta': {'songId': 'resultMID', 'albumName': '候选专辑'},
});

class _Player extends PlayerController {
  _Player(super.ref);

  String? playedId;
  void seed() => state = _original;

  @override
  Future<void> playFromPlaylistQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> songs, {
    String? title,
  }) async {
    playedId = entry.musicId;
  }
}

class _Api extends MusicApi {
  final queries = <(String, MusicSource)>[];

  @override
  Future<SearchResponse> searchMusic({
    required String keyword,
    required MusicSource source,
    int page = 1,
    int limit = 30,
  }) async {
    queries.add((keyword, source));
    return SearchResponse(
      list: [_result],
      page: page,
      limit: limit,
      total: 1,
      allPage: 1,
      source: source,
    );
  }
}

void main() {
  testWidgets('portrait song search preserves playback and Discover on iOS', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({
      'navigation_mode': AppNavigationMode.singleCapsule.code,
    });
    final prefs = await SharedPreferences.getInstance();
    final router = createAppRouter();
    final audio = PlayerAudioHandler();
    final api = _Api();
    late _Player player;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicApiProvider.overrideWithValue(api),
        playerAudioHandlerProvider.overrideWithValue(audio),
        playerControllerProvider.overrideWith((ref) => player = _Player(ref)),
        downloadCapabilitiesProvider.overrideWithValue(
          const AsyncData(
            DownloadCapabilities(
              sources: {
                MusicSource.tx: [Quality.k320],
              },
              availableSources: [MusicSource.tx],
            ),
          ),
        ),
      ],
    );
    addTearDown(() {
      router.dispose();
      container.dispose();
      unawaited(audio.disposeHandler());
    });
    await container
        .read(searchControllerProvider.notifier)
        .search(keyword: '发现关键词', source: MusicSource.wy);
    final discovery = container.read(searchControllerProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: ThemeData(platform: TargetPlatform.iOS),
        ),
      ),
    );
    await _frames(tester);
    player.seed();
    await _frames(tester);
    await tester.tap(
      find
          .byWidgetPredicate(
            (widget) => widget is ToolbarAction && widget.tooltip == '播放页',
          )
          .hitTestable(),
    );
    await _frames(tester);
    final title = find.byKey(const ValueKey('player-open-track-search'));
    final page = find.byWidgetPredicate(
      (widget) => widget is SearchPage && widget.initialKeyword == '当前歌曲',
    );

    await tester.tap(title);
    await _frames(tester);
    expect(api.queries.last, ('当前歌曲', MusicSource.all));
    expect(tester.widget<SearchPage>(page).initialKeyword, '当前歌曲');
    expect(
      ModalRoute.of(tester.element(page)),
      isA<CupertinoPageRoute<void>>(),
    );
    expect(find.byTooltip('添加到歌单'), findsOneWidget);
    expect(find.byTooltip('选择音质下载'), findsOneWidget);
    expect(container.read(playerControllerProvider), same(_original));

    await tester.tap(find.byKey(const ValueKey('search-source-tx')));
    await _frames(tester);
    expect(api.queries.last, ('当前歌曲', MusicSource.tx));
    expect(container.read(searchControllerProvider), same(discovery));
    await tester.tap(find.byType(BackButton));
    await _frames(tester);
    expect(tester.widget<PlayerPage>(find.byType(PlayerPage)).active, isTrue);
    expect(container.read(playerControllerProvider), same(_original));

    await tester.tap(title);
    await _frames(tester);
    expect(api.queries.last, ('当前歌曲', MusicSource.all));
    expect(ModalRoute.of(tester.element(page))?.popGestureEnabled, isTrue);
    await tester.dragFrom(const Offset(4, 360), const Offset(300, 0));
    await _frames(tester);
    expect(page, findsNothing);
    expect(tester.widget<PlayerPage>(find.byType(PlayerPage)).active, isTrue);
    expect(container.read(playerControllerProvider), same(_original));
    expect(player.playedId, isNull);

    await tester.tap(title);
    await _frames(tester);
    await tester.tap(find.descendant(of: page, matching: find.text('搜索结果')));
    await _frames(tester);
    expect(page, findsNothing);
    expect(tester.widget<PlayerPage>(find.byType(PlayerPage)).active, isTrue);
    expect(player.playedId, _result.id);
    expect(container.read(searchControllerProvider), same(discovery));
  });
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
