import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/music_sources/music_source_models.dart';
import '../../core/ui/app_toast.dart';

/// 以只读方式展示一个已导入音源的元数据与脚本地址。
///
/// 版式沿用 `_MusicSourceUpdateDialog`：同一套 AlertDialog、同一个宽度、
/// 同一组底部按钮尺寸，不引入新的视觉语言。
Future<void> showMusicSourceDetailDialog(
  BuildContext context, {
  required MusicSourceRecord record,
  required bool enabled,
  int? priority,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => MusicSourceDetailDialog(
      record: record,
      enabled: enabled,
      priority: priority,
    ),
  );
}

class MusicSourceDetailDialog extends StatelessWidget {
  const MusicSourceDetailDialog({
    super.key,
    required this.record,
    required this.enabled,
    this.priority,
  });

  final MusicSourceRecord record;
  final bool enabled;
  final int? priority;

  String get _platforms =>
      record.capabilities.keys.map((source) => source.label).join('、');

  String get _metaLine {
    final parts = <String>[
      record.version.isEmpty ? '版本未知' : '当前版本：${record.version}',
      if (enabled && priority != null)
        priority == 1 ? '首选' : '备用 ${priority! - 1}',
      if (_platforms.isNotEmpty) _platforms,
    ];
    return parts.join(' · ');
  }

  String get _creditLine => [
    record.author,
    record.homepage,
  ].where((value) => value.isNotEmpty).join(' · ');

  Future<void> _copyOrigin(BuildContext context) async {
    if (record.origin.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: record.origin));
      if (context.mounted) showAppToast(context, '已复制脚本地址');
    } catch (_) {
      if (context.mounted) {
        showAppToast(context, '复制失败，请稍后重试', type: AppToastType.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasOrigin = record.origin.isNotEmpty;
    return AlertDialog(
      icon: const Icon(Icons.info_outline_rounded),
      title: const Text('音源详情'),
      content: SizedBox(
        width: 420,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.5,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(record.name, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  _metaLine,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_creditLine.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    _creditLine,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (record.description.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  SelectableText(record.description),
                ],
                const SizedBox(height: 16),
                Text(
                  '脚本地址',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                if (hasOrigin)
                  SelectableText(
                    record.origin,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.45,
                    ),
                  )
                else
                  Text(
                    '未记录来源',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.outline,
                    ),
                  ),
                if (record.lastError != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    record.lastError!,
                    style: TextStyle(color: scheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      actions: [
        SizedBox(
          width: 420,
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: hasOrigin ? () => _copyOrigin(context) : null,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('复制地址', maxLines: 1),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('关闭'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
