import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../state/stage_audio_player.dart';
import '../../widgets/character_picker_modal.dart';
import '../../widgets/engines/engines.dart';
import '../../widgets/image_profile_picker_modal.dart';

/// 资源库 · 图片与音频分区（原独立「画廊」正式收口至此！）：
/// - 多维筛选（全部 / 图片 / 音频 / 收藏 / NSFW）
/// - 画框网格（折叠态零解码 `NsfwFrostedVeil`，点击直进 `LightboxCurtainView` 拉帘对比）
/// - 清晰展示引用关系微标（如「角色头像 · 沈清梧」），批量删除仅移卡片不伤共享资产
/// - 顶部一键跳转设置工坊 → 安全空间清理
class MediaSection extends StatefulWidget {
  const MediaSection({
    super.key,
    required this.libraryController,
    required this.onJumpToStorageCleanup,
    this.settingsController,
    this.compactMobile = false,
  });

  final LibraryController libraryController;
  final VoidCallback onJumpToStorageCleanup;
  final SettingsController? settingsController;
  final bool compactMobile;

  @override
  State<MediaSection> createState() => _MediaSectionState();
}

class _MediaSectionState extends State<MediaSection> {
  final Map<String, bool> _nsfwRevealed = <String, bool>{};
  String? _playingAudioId;
  late final StageAudioPlayer _previewAudioPlayer;

  @override
  void initState() {
    super.initState();
    _previewAudioPlayer = StageAudioPlayer(
      onCompleted: () {
        if (mounted) setState(() => _playingAudioId = null);
      },
      onFocusLost: () {
        if (mounted) setState(() => _playingAudioId = null);
      },
    );
  }

  @override
  void dispose() {
    unawaited(_previewAudioPlayer.dispose());
    super.dispose();
  }

  Future<void> _togglePreviewAudio(MediaItemVm item) async {
    if (_playingAudioId == item.id) {
      await _previewAudioPlayer.stop();
      if (mounted) setState(() => _playingAudioId = null);
      return;
    }
    setState(() => _playingAudioId = item.id);
    final bytes = await widget.libraryController.gateway.readAssetBytes(
      item.assetId,
    );
    if (!mounted || _playingAudioId != item.id) return;
    if (bytes != null && bytes.isNotEmpty) {
      await _previewAudioPlayer.playBytes(bytes, mimeType: item.mimeType);
    }
  }

  Future<void> _pickAndAssignCharacter(
    BuildContext hostContext,
    LightboxImageItem item, {
    required bool asAvatar,
  }) async {
    final characters = widget.libraryController.characters;
    if (characters.isEmpty) {
      widget.libraryController.shell.showNotice('资源库中暂无可选角色');
      return;
    }
    final picked = await showVelaCharacterPickerModal(
      context: hostContext,
      characters: characters,
      title: asAvatar ? '设为角色头像' : '设为角色参考图',
    );
    if (picked == null) return;
    final mediaMatch = widget.libraryController.media
        .where((m) => m.id == item.id)
        .firstOrNull;
    await widget.libraryController.assignMediaToCharacter(
      characterId: picked.id,
      assetId: mediaMatch?.assetId ?? item.id,
      asAvatar: asAvatar,
    );
  }

  Future<void> _pickAndBindProfileCover(
    BuildContext hostContext,
    LightboxImageItem item,
  ) async {
    final settings = widget.settingsController;
    if (settings == null) return;
    final profiles = settings.imageProfiles;
    if (profiles.isEmpty) {
      widget.libraryController.shell.showNotice('设置中暂无可选生图模型方案');
      return;
    }
    final picked = await showVelaImageProfilePickerModal(
      context: hostContext,
      profiles: profiles,
    );
    if (picked == null) return;
    final mediaMatch = widget.libraryController.media
        .where((m) => m.id == item.id)
        .firstOrNull;
    await settings.bindAssetToProfileCover(
      assetId: mediaMatch?.assetId ?? item.id,
      profileId: picked.id,
    );
  }

  void _openLightbox(List<MediaItemVm> initialImages, int initialIndex) {
    final ids = initialImages.map((m) => m.id).toSet();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: velaDuration(context, VelaMotion.drawerMs),
        reverseTransitionDuration: velaDuration(context, VelaMotion.microMs),
        transitionsBuilder: (ctx, animation, _, child) {
          if (velaReduceMotion(ctx)) return child;
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: VelaMotion.curve,
            ),
            child: child,
          );
        },
        pageBuilder: (routeCtx, _, _) => ListenableBuilder(
          listenable: widget.libraryController,
          builder: (ctx, _) {
            final liveMap = <String, MediaItemVm>{
              for (final m in widget.libraryController.media) m.id: m,
            };
            final liveItems = <LightboxImageItem>[
              for (final orig in initialImages)
                if (liveMap.containsKey(orig.id))
                  liveMap[orig.id]!.toLightboxItem()
                else if (ids.contains(orig.id))
                  orig.toLightboxItem(),
            ];
            return LightboxCurtainView(
              items: liveItems,
              initialIndex: initialIndex,
              onClose: () => Navigator.of(routeCtx).maybePop(),
              onToggleFavorite: (item) =>
                  widget.libraryController.toggleMediaFavorite(item.id),
              onSetAsAvatar: (item) => _pickAndAssignCharacter(
                routeCtx,
                item,
                asAvatar: true,
              ),
              onSetAsReference: (item) => _pickAndAssignCharacter(
                routeCtx,
                item,
                asAvatar: false,
              ),
              onSetAsProfileCover: widget.settingsController == null
                  ? null
                  : (item) => _pickAndBindProfileCover(routeCtx, item),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final items = widget.libraryController.filteredMedia;
    final imagesOnly = items
        .where((m) => m.kind == MediaItemKind.image)
        .toList(growable: false);
    final batch = widget.libraryController.batchMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: widget.compactMobile
              ? const EdgeInsets.fromLTRB(14, 8, 14, 6)
              : const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: <Widget>[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: VelaSegmentedSwitch<MediaFilterKind>(
                  compact: true,
                  value: widget.libraryController.mediaFilter,
                  onChanged: widget.libraryController.setMediaFilter,
                  options: const <VelaSegmentOption<MediaFilterKind>>[
                    VelaSegmentOption(
                      value: MediaFilterKind.all,
                      label: '全部类型',
                    ),
                    VelaSegmentOption(
                      value: MediaFilterKind.image,
                      label: '图片',
                    ),
                    VelaSegmentOption(
                      value: MediaFilterKind.audio,
                      label: '音频',
                    ),
                    VelaSegmentOption(
                      value: MediaFilterKind.starred,
                      label: '收藏',
                    ),
                    VelaSegmentOption(
                      value: MediaFilterKind.nsfw,
                      label: 'NSFW',
                    ),
                  ],
                ),
              ),
              if (!widget.compactMobile)
                VelaPillButton(
                  key: const Key('vela_media_storage_cleanup_btn'),
                label: VelaL10n.library.storageCleanup,
                icon: Icons.cleaning_services_outlined,
                variant: VelaButtonVariant.secondary,
                size: VelaButtonSize.sm,
                onPressed: widget.onJumpToStorageCleanup,
              ),
            ],
          ),
        ),
        const VelaHairlineDivider(),
        Expanded(
          child: items.isEmpty
              ? const VelaEmptyState(
                  icon: Icons.photo_library_outlined,
                  title: '当前筛选下暂无媒体卡片',
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 1040
                        ? 4
                        : (constraints.maxWidth >= 720
                              ? 3
                              : (constraints.maxWidth >= 280 ? 2 : 1));
                    final dense = widget.compactMobile;
                    return GridView.builder(
                      key: const Key('vela_media_grid'),
                      padding: dense
                          ? const EdgeInsets.fromLTRB(12, 12, 12, 28)
                          : const EdgeInsets.fromLTRB(16, 16, 16, 36),
                      itemCount: items.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: dense ? 10 : 14,
                        mainAxisSpacing: dense ? 10 : 14,
                        childAspectRatio: dense ? 0.80 : 0.94,
                      ),
                      itemBuilder: (context, idx) {
                        final item = items[idx];
                        final selected = widget.libraryController.selectedIds
                            .contains(item.id);
                        return _buildMediaCard(
                          context,
                          theme,
                          item,
                          imagesOnly: imagesOnly,
                          batch: batch,
                          selected: selected,
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMediaCard(
    BuildContext context,
    VelaTheme theme,
    MediaItemVm item, {
    required List<MediaItemVm> imagesOnly,
    required bool batch,
    required bool selected,
  }) {
    final isAudio = item.kind == MediaItemKind.audio;
    final isFolded = item.isNsfw && !(_nsfwRevealed[item.id] ?? false);

    return VelaPaperCard(
      key: Key('vela_media_card_${item.id}'),
      padding: EdgeInsets.zero,
      borderRadius: VelaRadius.md,
      highlighted: selected,
      onTap: batch
          ? () => widget.libraryController.toggleSelectItem(item.id)
          : () {
              if (isAudio) {
                unawaited(_togglePreviewAudio(item));
              } else if (!isFolded) {
                final imgIdx = imagesOnly.indexWhere((m) => m.id == item.id);
                _openLightbox(imagesOnly, imgIdx < 0 ? 0 : imgIdx);
              }
            },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (isAudio)
                  _AudioCardCover(
                    item: item,
                    playing: _playingAudioId == item.id,
                  )
                else
                  NsfwFrostedVeil(
                    folded: isFolded,
                    showRefoldButton: item.isNsfw,
                    borderRadius: 0,
                    onFoldChanged: (folded) =>
                        setState(() => _nsfwRevealed[item.id] = !folded),
                    childBuilder: (_) =>
                        Image(image: item.image, fit: BoxFit.cover),
                  ),
                if (batch)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: const Color(0xBF141316),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? theme.terracotta
                              : const Color(0x88FFFFFF),
                        ),
                      ),
                      child: Icon(
                        selected
                            ? Icons.check_rounded
                            : Icons.circle_outlined,
                        size: 14,
                        color: selected
                            ? theme.terracotta
                            : const Color(0xFFEFEAE1),
                      ),
                    ),
                  ),
                if (!batch && !isFolded)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: InkWell(
                      key: Key('vela_media_star_${item.id}'),
                      borderRadius: VelaRadius.pillAll,
                      onTap: () =>
                          widget.libraryController.toggleMediaFavorite(item.id),
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: const BoxDecoration(
                          color: Color(0xA6141316),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          item.isStarred
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 15,
                          color: item.isStarred
                              ? const Color(0xFFDDA958)
                              : const Color(0xFFEFEAE1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: widget.compactMobile
                ? const EdgeInsets.fromLTRB(9, 7, 9, 8)
                : const EdgeInsets.fromLTRB(11, 9, 11, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: widget.compactMobile ? 12 : 12.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
                if (!widget.compactMobile) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 11,
                      color: theme.inkSoft,
                    ),
                  ),
                  const SizedBox(height: 6),
                ] else
                  const SizedBox(height: 4),
                if (item.references.isEmpty)
                  Text(
                    widget.compactMobile
                        ? StorageStatsVm.formatBytes(item.fileSizeBytes)
                        : '未绑定角色或剧目 · ${StorageStatsVm.formatBytes(item.fileSizeBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.tabular(
                      fontSize: 10.5,
                      color: theme.inkFaint,
                    ),
                  )
                else if (widget.compactMobile)
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: VelaStatusBadge(
                          label: item.references.first.label,
                          tone: VelaBadgeTone.entity,
                        ),
                      ),
                      if (item.references.length > 1) ...<Widget>[
                        const SizedBox(width: 4),
                        Text(
                          '+${item.references.length - 1}',
                          style: VelaTypography.tabular(
                            fontSize: 10.5,
                            color: theme.inkFaint,
                          ),
                        ),
                      ],
                    ],
                  )
                else
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: item.references
                        .take(2)
                        .map(
                          (r) => VelaStatusBadge(
                            label: r.label,
                            tone: VelaBadgeTone.entity,
                          ),
                        )
                        .toList(growable: false),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioCardCover extends StatelessWidget {
  const _AudioCardCover({required this.item, required this.playing});

  final MediaItemVm item;
  final bool playing;

  static String _formatDuration(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final durationText = item.durationSeconds > 0
        ? _formatDuration(item.durationSeconds)
        : null;
    final badgeLabel = playing
        ? (durationText != null ? '正在试听 · $durationText' : '正在试听')
        : (durationText != null ? '语音 · $durationText' : '语音');
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            theme.surfaceAlt,
            Color.alphaBlend(theme.teaGoldSoft, theme.surface),
          ],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: playing ? theme.teaGold : theme.surface,
                border: Border.all(color: theme.teaGoldBorder),
              ),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 24,
                color: playing ? theme.surface : theme.teaGold,
              ),
            ),
            const SizedBox(height: 8),
            VelaStatusBadge(
              label: badgeLabel,
              tone: playing ? VelaBadgeTone.gold : VelaBadgeTone.neutral,
            ),
          ],
        ),
      ),
    );
  }
}
