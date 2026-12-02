import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import '../search/search_controller.dart';
import '../search/search_page.dart';

void openPlayerTrackSearch(BuildContext context, String title) {
  final keyword = title.trim();
  if (keyword.isEmpty) return;

  Widget buildPage(BuildContext context) => ProviderScope(
    overrides: [
      searchControllerProvider.overrideWith(
        () => SearchController(defaultSource: MusicSource.all),
      ),
    ],
    child: SearchPage.songSearch(initialKeyword: keyword),
  );

  unawaited(
    Navigator.of(context, rootNavigator: true).push<void>(
      Theme.of(context).platform == TargetPlatform.iOS
          ? CupertinoPageRoute<void>(builder: buildPage)
          : MaterialPageRoute<void>(builder: buildPage),
    ),
  );
}
