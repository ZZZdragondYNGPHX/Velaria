import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/engines/engines.dart';

/// 从右侧优雅滑出的「单图工坊 / 修图」面板：
/// - 改写提示词草稿、切换生图方案/画风、选参考图；
/// - 内嵌茶金遮罩画布 `ImageMaskCanvas`（无遮罩走 `img2img`，涂抹遮罩走局部重绘 `inpaint`）；
/// - 保留完整父子血缘谱系。
Future<void> showImageWorkshopSheet({
  required BuildContext context,
  required StageSessionController stageController,
  required SettingsController settingsController,
  required IllustrationVm illustration,
  required int candidateIndex,
}) {
  final safeIdx = candidateIndex.clamp(0, illustration.candidates.length - 1);
  final candidate = illustration.candidates[safeIdx];

  return showVelaSideSheet<void>(
    context: context,
    title: VelaL10n.stage.imageWorkshop,
    subtitle: candidate.styleName ?? candidate.modelName ?? '定向修图与局部重绘',
    width: 460,
    builder: (sheetContext) => _ImageWorkshopBody(
      stageController: stageController,
      settingsController: settingsController,
      illustration: illustration,
      candidate: candidate,
    ),
  );
}

class _ImageWorkshopBody extends StatefulWidget {
  const _ImageWorkshopBody({
    required this.stageController,
    required this.settingsController,
    required this.illustration,
    required this.candidate,
  });

  final StageSessionController stageController;
  final SettingsController settingsController;
  final IllustrationVm illustration;
  final IllustrationCandidateVm candidate;

  @override
  State<_ImageWorkshopBody> createState() => _ImageWorkshopBodyState();
}

class _ImageWorkshopBodyState extends State<_ImageWorkshopBody> {
  late final TextEditingController _promptController;
  late final ImageMaskController _maskController;
  String? _selectedProfileId;
  late String _selectedModel;
  late String _selectedStyle;
  String? _selectedReferenceAssetId;
  Size? _resolvedImageSize;
  final Map<String, bool> _revealedRefNsfw = <String, bool>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController(
      text: widget.candidate.positivePrompt ?? widget.illustration.quote ?? '',
    );
    _maskController = ImageMaskController();

    final profiles = widget.settingsController.imageProfiles;
    final matchedProfile = profiles
        .where(
          (p) =>
              p.id == widget.candidate.modelName ||
              p.name == widget.candidate.modelName,
        )
        .firstOrNull ??
        profiles.where((p) => p.isDefault).firstOrNull ??
        profiles.firstOrNull;
    _selectedProfileId = matchedProfile?.id;
    _selectedModel =
        matchedProfile?.id ??
        widget.candidate.modelName ??
        'NAI V5';

    final styles = widget.settingsController.imageStyles;
    final defaultStyle = matchedProfile?.defaultStylePresetId == null
        ? null
        : styles
              .where((s) => s.id == matchedProfile!.defaultStylePresetId)
              .firstOrNull;
    _selectedStyle =
        widget.candidate.styleName ??
        defaultStyle?.name ??
        (styles.isNotEmpty ? styles.first.name : 'NAI 默认画风');
    _selectedReferenceAssetId = widget.candidate.assetId;
  }

  @override
  void dispose() {
    _promptController.dispose();
    _maskController.dispose();
    super.dispose();
  }

  static (int, int) _fitMaskDimensions(
    int srcW,
    int srcH, {
    int maxEdge = 2048,
  }) {
    final safeW = srcW > 0 ? srcW : 1024;
    final safeH = srcH > 0 ? srcH : 1024;
    final longest = math.max(safeW, safeH);
    if (longest <= maxEdge) return (safeW, safeH);
    final scale = maxEdge / longest;
    return (
      math.max(64, (safeW * scale).round()),
      math.max(64, (safeH * scale).round()),
    );
  }

  double get _effectiveAspectRatio {
    if (_resolvedImageSize != null &&
        _resolvedImageSize!.width > 0 &&
        _resolvedImageSize!.height > 0) {
      return _resolvedImageSize!.width / _resolvedImageSize!.height;
    }
    if (widget.candidate.width > 0 && widget.candidate.height > 0) {
      return widget.candidate.width / widget.candidate.height;
    }
    return widget.illustration.aspectRatio;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final hasMask = _maskController.hasMask;
      final activeProfile = widget.settingsController.imageProfiles
          .where((p) => p.id == _selectedProfileId)
          .firstOrNull;
      final srcW = (_resolvedImageSize != null && _resolvedImageSize!.width > 0)
          ? _resolvedImageSize!.width.round()
          : (widget.candidate.width > 0
                ? widget.candidate.width
                : (activeProfile?.effectiveWidth ?? 1024));
      final srcH =
          (_resolvedImageSize != null && _resolvedImageSize!.height > 0)
          ? _resolvedImageSize!.height.round()
          : (widget.candidate.height > 0
                ? widget.candidate.height
                : (activeProfile?.effectiveHeight ?? 1024));
      final (exportW, exportH) = _fitMaskDimensions(srcW, srcH);
      final maskBytes = hasMask
          ? await _maskController.exportMaskPngBytes(
              width: exportW,
              height: exportH,
            )
          : null;
      final ok = await widget.stageController.refineIllustration(
        illustrationId: widget.illustration.id,
        parentCandidateId: widget.candidate.id,
        promptDraft: _promptController.text.trim(),
        modelName: _selectedModel,
        styleName: _selectedStyle,
        hasMask: hasMask,
        maskPngBytes: maskBytes,
        referenceAssetId: _selectedReferenceAssetId,
      );
      if (ok && mounted) {
        Navigator.of(context).maybePop();
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final profiles = widget.settingsController.imageProfiles;
    final activeProfile = profiles
        .where((p) => p.id == _selectedProfileId)
        .firstOrNull;
    final styleNames = <String>{
      _selectedStyle,
      ...widget.settingsController.imageStyles.map((s) => s.name),
    }.toList(growable: false);

    return ListenableBuilder(
      listenable: _maskController,
      builder: (context, _) {
        final hasMask = _maskController.hasMask;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: ListView(
                key: const Key('vela_image_workshop_sheet'),
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                children: <Widget>[
                  // 茶金遮罩画布（自动对齐原图真实纵横比，竖图零偏移）
                  ImageMaskCanvas(
                    image: widget.candidate.image,
                    controller: _maskController,
                    aspectRatio: _effectiveAspectRatio,
                    onImageSizeResolved: (size) {
                      if (!mounted || _resolvedImageSize == size) return;
                      setState(() => _resolvedImageSize = size);
                    },
                  ),
                  const SizedBox(height: 16),
                  // 提示词草稿
                  Text(
                    '提示词草稿',
                    style: VelaTypography.ui(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('vela_workshop_prompt_field'),
                    controller: _promptController,
                    maxLines: 3,
                    minLines: 2,
                    style: VelaTypography.ui(fontSize: 13, color: theme.ink),
                    decoration: const InputDecoration(
                      hintText: '描述你想调整的光影、构图或局部细节…',
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 真实模型方案快切下拉（一选联动整套连接 / 写词 / 画风 / 采样参数）
                  Text(
                    '模型方案',
                    style: VelaTypography.ui(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (profiles.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.surfaceAlt,
                        borderRadius: VelaRadius.mdAll,
                        border: Border.all(color: theme.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const Key('vela_workshop_profile_dropdown'),
                          isExpanded: true,
                          value: activeProfile?.id ?? profiles.first.id,
                          dropdownColor: theme.surface,
                          icon: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: theme.inkSoft,
                          ),
                          items: profiles
                              .map(
                                (prof) => DropdownMenuItem<String>(
                                  value: prof.id,
                                  child: Text(
                                    '${prof.name} · ${prof.summarySubtitle}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: VelaTypography.ui(
                                      fontSize: 13,
                                      color: theme.ink,
                                    ),
                                  ),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (nextId) {
                            if (nextId == null) return;
                            final picked = profiles
                                .where((p) => p.id == nextId)
                                .firstOrNull;
                            if (picked == null) return;
                            final linkedStyle =
                                picked.defaultStylePresetId == null
                                    ? null
                                    : widget.settingsController.imageStyles
                                          .where(
                                            (s) =>
                                                s.id ==
                                                picked.defaultStylePresetId,
                                          )
                                          .firstOrNull;
                            setState(() {
                              _selectedProfileId = picked.id;
                              _selectedModel = picked.id;
                              if (linkedStyle != null) {
                                _selectedStyle = linkedStyle.name;
                              }
                            });
                          },
                        ),
                      ),
                    )
                  else
                    VelaStatusBadge(
                      label: _selectedModel,
                      tone: VelaBadgeTone.gold,
                    ),
                  const SizedBox(height: 14),
                  // 画风预设
                  Text(
                    VelaL10n.gallery.styleLabel,
                    style: VelaTypography.ui(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: styleNames.map((name) {
                      final active = name == _selectedStyle;
                      return VelaPillButton(
                        label: name,
                        size: VelaButtonSize.sm,
                        variant: active
                            ? VelaButtonVariant.gold
                            : VelaButtonVariant.secondary,
                        onPressed: () => setState(() => _selectedStyle = name),
                      );
                    }).toList(growable: false),
                  ),
                  const SizedBox(height: 14),
                  // 参考图选择
                  Text(
                    '参考底图',
                    style: VelaTypography.ui(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 66,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: widget.illustration.candidates.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final item = widget.illustration.candidates[idx];
                        final selected =
                            _selectedReferenceAssetId == item.assetId;
                        final isFolded =
                            item.isNsfw && !(_revealedRefNsfw[item.id] ?? false);
                        return GestureDetector(
                          key: Key('vela_workshop_ref_${item.id}'),
                          onTap: () => setState(
                            () => _selectedReferenceAssetId = item.assetId,
                          ),
                          child: Container(
                            width: 96,
                            decoration: BoxDecoration(
                              borderRadius: VelaRadius.smAll,
                              border: Border.all(
                                color: selected
                                    ? theme.teaGold
                                    : theme.border,
                                width: selected ? 1.8 : 1.0,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: <Widget>[
                                NsfwFrostedVeil(
                                  folded: isFolded,
                                  compact: true,
                                  showRefoldButton: false,
                                  borderRadius: 0,
                                  onFoldChanged: (folded) => setState(
                                    () => _revealedRefNsfw[item.id] = !folded,
                                  ),
                                  childBuilder: (_) => Image(
                                    image: item.image,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xBD141316),
                                      borderRadius: VelaRadius.pillAll,
                                    ),
                                    child: Text(
                                      '#${idx + 1}',
                                      style: VelaTypography.tabular(
                                        fontSize: 10,
                                        color: const Color(0xFFEFEAE1),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 血缘谱系卡
                  VelaPaperCard(
                    padding: const EdgeInsets.all(12),
                    borderRadius: VelaRadius.md,
                    color: theme.surfaceAlt.withValues(alpha: 0.5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.account_tree_outlined,
                              size: 14,
                              color: theme.teaGold,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              VelaL10n.gallery.lineageTitle,
                              style: VelaTypography.ui(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: theme.ink,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.candidate.parentLabel != null
                              ? '${widget.candidate.parentLabel} → 当前图（Seed ${widget.candidate.seed ?? '—'}）→ 即将生成子候选'
                              : '原始生成（Seed ${widget.candidate.seed ?? '—'}）→ 即将派生子候选',
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            color: theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const VelaHairlineDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
              child: Row(
                children: <Widget>[
                  VelaPillButton(
                    label: VelaL10n.common.cancel,
                    variant: VelaButtonVariant.ghost,
                    size: VelaButtonSize.sm,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  VelaPillButton(
                    key: const Key('vela_workshop_submit'),
                    label: hasMask ? '局部重绘生成新候选' : '以图生图生成新候选',
                    icon: hasMask
                        ? Icons.auto_fix_high_rounded
                        : Icons.auto_awesome_rounded,
                    variant: VelaButtonVariant.primary,
                    loading: _submitting,
                    onPressed: _submit,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
