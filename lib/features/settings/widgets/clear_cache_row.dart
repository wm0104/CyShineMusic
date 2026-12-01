import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/playback/playback_cache.dart';
import '../../../core/ui/app_toast.dart';
import 'settings_action.dart';

/// Settings row that reports the playback cache size and clears it after a
/// confirmation, so a stray tap can never wipe the cache.
class ClearMusicCacheRow extends StatefulWidget {
  const ClearMusicCacheRow({super.key});

  @override
  State<ClearMusicCacheRow> createState() => _ClearMusicCacheRowState();
}

class _ClearMusicCacheRowState extends State<ClearMusicCacheRow> {
  int? _bytes;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final bytes = await PlaybackCache.instance.totalBytes();
    if (!mounted) return;
    setState(() => _bytes = bytes);
  }

  String get _subtitle {
    if (_busy) return '正在清理…';
    final bytes = _bytes;
    if (bytes == null) return '正在统计…';
    if (bytes <= 0) return '暂无缓存';
    return '已缓存 ${formatCacheSize(bytes)}';
  }

  Future<void> _confirmAndClear() async {
    if (_busy) return;
    final bytes = await PlaybackCache.instance.totalBytes();
    if (!mounted) return;
    if (bytes <= 0) {
      showAppToast(context, '暂无缓存', type: AppToastType.info);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_sweep_outlined),
        title: const Text('清理音乐缓存？'),
        content: Text(
          '将删除已缓存的歌曲，共 ${formatCacheSize(bytes)}。'
          '清理后这些歌会重新解析、重新下载。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final freed = await PlaybackCache.instance.clear();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _bytes = 0;
    });
    showAppToast(
      context,
      '已清理 ${formatCacheSize(freed)}',
      type: AppToastType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsAction(
      key: const ValueKey('clear-music-cache-setting'),
      interactionKey: const ValueKey('clear-music-cache-action'),
      icon: Icons.delete_sweep_outlined,
      title: '清理音乐缓存',
      subtitle: _subtitle,
      trailing: Icons.chevron_right_rounded,
      onTap: () => unawaited(_confirmAndClear()),
    );
  }
}

/// Cache sizes stay under a gigabyte, so two decimals would just be noise.
String formatCacheSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit <= 1 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}
