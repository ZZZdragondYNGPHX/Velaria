import 'package:flutter/material.dart';

import '../app/l10n.dart';
import '../app/theme.dart';
import '../design/design.dart';
import '../state/models.dart';

/// 灯箱「设为方案封面」专用生图模型方案选择器。
Future<ImageProfileVm?> showVelaImageProfilePickerModal({
  required BuildContext context,
  required List<ImageProfileVm> profiles,
}) {
  return showVelaModal<ImageProfileVm>(
    context: context,
    title: VelaL10n.gallery.setAsProfileCover,
    subtitle: '选择要绑定为封面的生图模型方案',
    maxWidth: 440,
    contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
    builder: (modalCtx) {
      final theme = VelaTheme.of(modalCtx);
      if (profiles.isEmpty) {
        return const VelaEmptyState(
          icon: Icons.photo_album_outlined,
          title: '暂无生图模型方案',
          description: '请先在「设置 → 模型与媒体」创建模型方案后再绑定封面。',
        );
      }

      return Column(
        key: const Key('vela_image_profile_picker_modal'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: profiles.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final prof = profiles[idx];
                return VelaPaperCard(
                  key: Key('vela_prof_picker_${prof.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  borderRadius: VelaRadius.md,
                  highlighted: prof.isDefault,
                  onTap: () => Navigator.of(modalCtx).pop(prof),
                  child: Row(
                    children: <Widget>[
                      VelaPortraitFrame(
                        name: prof.name,
                        image: prof.coverImage,
                        width: 40,
                        height: 50,
                        shape: VelaPortraitShape.square,
                        borderRadius: 6,
                        goldRim: prof.isDefault,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              prof.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VelaTypography.ui(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: theme.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              prof.summarySubtitle,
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
                      if (prof.isDefault)
                        const VelaStatusBadge(
                          label: '默认',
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
