import 'package:flutter/material.dart';

import '../app/l10n.dart';
import '../app/theme.dart';
import '../design/design.dart';
import '../state/models.dart';

/// 灯箱「设为头像 / 设为参考图」专用目标角色选择器：
/// 绝不盲改列表首位角色，始终明确由用户点选目标角色。
Future<CharacterVm?> showVelaCharacterPickerModal({
  required BuildContext context,
  required List<CharacterVm> characters,
  required String title,
  String? subtitle,
  String? suggestedCharacterId,
}) {
  return showVelaModal<CharacterVm>(
    context: context,
    title: title,
    subtitle: subtitle ?? '请选择要绑定的目标角色',
    maxWidth: 440,
    contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
    builder: (modalCtx) {
      final theme = VelaTheme.of(modalCtx);
      if (characters.isEmpty) {
        return const VelaEmptyState(
          icon: Icons.person_off_outlined,
          title: '暂无可选角色',
          description: '请先在资源库创建角色后再绑定头像或参考图',
        );
      }

      return Column(
        key: const Key('vela_character_picker_modal'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: characters.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final c = characters[idx];
                final isSuggested = c.id == suggestedCharacterId;
                return VelaPaperCard(
                  key: Key('vela_char_picker_${c.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  borderRadius: VelaRadius.md,
                  highlighted: isSuggested,
                  onTap: () => Navigator.of(modalCtx).pop(c),
                  child: Row(
                    children: <Widget>[
                      VelaPortraitFrame(
                        name: c.name,
                        image: c.avatarImage,
                        width: 40,
                        height: 40,
                        shape: VelaPortraitShape.circle,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VelaTypography.editorialTitle(
                                fontSize: 14.5,
                                color: theme.ink,
                              ),
                            ),
                            if (c.subtitle.isNotEmpty)
                              Text(
                                c.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: VelaTypography.ui(
                                  fontSize: 11.5,
                                  color: theme.inkSoft,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (isSuggested)
                        const VelaStatusBadge(
                          label: '当前主角',
                          tone: VelaBadgeTone.gold,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: () => Navigator.of(modalCtx).maybePop(),
            ),
          ),
        ],
      );
    },
  );
}
