import 'package:flutter/material.dart';

import '../app/l10n.dart';
import '../app/theme.dart';
import '../design/vela_controls.dart';
import '../design/vela_surface.dart';

/// 全局 5 秒底部轻撤销条（磨砂纸面质感 + 茶金强调 + 一键撤销）。
class UndoBanner extends StatelessWidget {
  const UndoBanner({
    super.key,
    required this.message,
    required this.onUndo,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: VelaFrostedBar(
          key: const Key('vela_undo_banner'),
          padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
          borderRadius: VelaRadius.pill,
          borderColor: theme.teaGoldBorder,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.history_rounded,
                size: 16,
                color: theme.teaGold,
              ),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: theme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              VelaPillButton(
                key: const Key('vela_undo_action'),
                label: VelaL10n.common.undo,
                variant: VelaButtonVariant.gold,
                size: VelaButtonSize.sm,
                onPressed: onUndo,
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const Key('vela_undo_dismiss'),
                tooltip: VelaL10n.common.close,
                onPressed: onDismiss,
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: theme.inkSoft,
                ),
                style: IconButton.styleFrom(
                  minimumSize: const Size(28, 28),
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
