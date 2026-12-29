import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'media_atelier_widgets.dart';

/// 精雕 SceneWeave 生图核心配置区：
/// - 暖沙纸页 × 琥珀茶金 3-Tab：`模型方案 (N)` · `提示词预设 (N)` · `画风预设 (N)`
/// - 右上角轻量「生图连接」抽屉入口（管理拼车 / NovelAI 官方 / ComfyUI / OpenAI 与独立凭据）
/// - 底部折叠「生图与语音行为设置」（`MediaSettings`）
class ImageStudioSection extends StatefulWidget {
  const ImageStudioSection({
    super.key,
    required this.settingsController,
    this.isMobileCompact = false,
  });

  final SettingsController settingsController;
  final bool isMobileCompact;

  @override
  State<ImageStudioSection> createState() => _ImageStudioSectionState();
}

class _ImageStudioSectionState extends State<ImageStudioSection> {
  int _tabIndex = 0;

  // 各 Tab 的内联编辑对象（null 表示列表态）
  ImageProfileVm? _editingProfile;
  bool _creatingProfile = false;

  ImagePromptPresetVm? _editingPrompt;
  bool _creatingPrompt = false;
  ImageBackendKind? _promptBackendFilter;

  ImageStylePresetVm? _editingStyle;
  bool _creatingStyle = false;

  // MediaSettings 折叠区
  bool _mediaSettingsExpanded = false;

  void _openConnectionsSheet() {
    showVelaSideSheet<void>(
      context: context,
      title: '生图连接管理',
      subtitle: '独立维护拼车 / NovelAI 官方 / ComfyUI / OpenAI 节点与系统凭据',
      width: 440,
      builder: (_) => _ImageConnectionsDrawerBody(
        settingsController: widget.settingsController,
      ),
    );
  }

  Future<void> _openImportStyleJsonModal() {
    return showVelaModal<void>(
      context: context,
      title: '导入画风 JSON',
      subtitle: '支持选文件或直接粘贴单份画风预设 JSON，1 秒入库',
      builder: (modalCtx) => _ImportStyleJsonModalBody(
        onImport: (rawJson) async {
          await widget.settingsController.importStylePresetJson(rawJson);
          if (modalCtx.mounted) {
            Navigator.of(modalCtx).maybePop();
          }
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final theme = VelaTheme.of(context);
    final ctrl = widget.settingsController;
    final profiles = ctrl.imageProfiles;
    final prompts = ctrl.imagePromptPresets;
    final styles = ctrl.imageStyles;
    final connections = ctrl.imageConnections;

    final connectionsBtn = VelaPillButton(
      key: const Key('vela_image_connections_btn'),
      label: '连接 (${connections.length})',
      icon: Icons.cable_rounded,
      size: VelaButtonSize.sm,
      variant: VelaButtonVariant.secondary,
      onPressed: _openConnectionsSheet,
    );

    final tabs = <AtelierTabItem>[
      AtelierTabItem(
        id: 'profiles',
        label: '模型方案',
        count: profiles.length,
      ),
      AtelierTabItem(
        id: 'prompts',
        label: '提示词预设',
        count: prompts.length,
      ),
      AtelierTabItem(
        id: 'styles',
        label: '画风预设',
        count: styles.length,
      ),
    ];

    Future<void> onTabChanged(int idx) async {
      if (idx == _tabIndex) return;
      final hasActiveEditor =
          _editingProfile != null ||
          _editingPrompt != null ||
          _editingStyle != null;
      if (hasActiveEditor &&
          !await widget.settingsController.confirmLeaveInlineEditor()) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _tabIndex = idx;
        _editingProfile = null;
        _creatingProfile = false;
        _editingPrompt = null;
        _creatingPrompt = false;
        _editingStyle = null;
        _creatingStyle = false;
      });
    }

    final tabContent = _tabIndex == 0
        ? _buildProfilesTab(context, p, profiles)
        : (_tabIndex == 1
              ? _buildPromptsTab(context, p, prompts)
              : _buildStylesTab(context, p, styles));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.isMobileCompact) ...<Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 2, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '生图工坊',
                    style: VelaTypography.ui(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
                connectionsBtn,
              ],
            ),
          ),
          // 移动端单层圆角白卡：与上方 LLM 与下方 TTS 统一，彻底消除“框套框”
          Material(
            key: const Key('vela_image_studio_panel'),
            color: theme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
                  child: AtelierTopTabBar(
                    activeIndex: _tabIndex,
                    onChanged: (idx) => unawaited(onTabChanged(idx)),
                    tabs: tabs,
                  ),
                ),
                tabContent,
              ],
            ),
          ),
        ] else
          // 桌面端主 3-Tab 暖沙纸页容器
          Container(
            key: const Key('vela_image_studio_panel'),
            decoration: BoxDecoration(
              color: p.paperBg,
              borderRadius: VelaRadius.lgAll,
              border: Border.all(color: p.fieldBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  AtelierTopTabBar(
                    activeIndex: _tabIndex,
                    onChanged: (idx) => unawaited(onTabChanged(idx)),
                    tabs: tabs,
                    trailing: connectionsBtn,
                  ),
                  const SizedBox(height: 12),
                  tabContent,
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        // 生图与语音行为设置折叠区（MediaSettings）：双行清晰排布，避免孤字折行
        AtelierDisclosureCapsule(
          toggleKey: const Key('vela_media_settings_toggle'),
          summary: '生图与语音行为设置',
          subtitle: _mediaSettingsDetail(ctrl.mediaSettings),
          expanded: _mediaSettingsExpanded,
          onToggle: () =>
              setState(() => _mediaSettingsExpanded = !_mediaSettingsExpanded),
          child: _MediaSettingsEditor(
            settings: ctrl.mediaSettings,
            onSave: (next) => ctrl.updateMediaSettings(next),
          ),
        ),
      ],
    );
  }

  String _mediaSettingsDetail(MediaSettingsVm s) {
    final mode = s.ttsScriptMode == TtsScriptModeVm.director ? '语音导演' : '规则切句';
    final rate = s.ttsPlaybackRate
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    return '前文 ${s.contextPreviousMessages} 楼 · $mode · ${rate}x';
  }

  // ---- Tab 1: 模型方案 ----

  Widget _buildProfilesTab(
    BuildContext context,
    AtelierPalette p,
    List<ImageProfileVm> profiles,
  ) {
    if (_editingProfile != null) {
      final editor = _ImageProfileEditor(
        key: ValueKey<String>(
          _creatingProfile ? 'new_profile' : _editingProfile!.id,
        ),
        initial: _editingProfile!,
        isNew: _creatingProfile,
        settingsController: widget.settingsController,
        onBack: () => setState(() {
          _editingProfile = null;
          _creatingProfile = false;
        }),
        onSaved: () => setState(() {
          _editingProfile = null;
          _creatingProfile = false;
        }),
      );
      return widget.isMobileCompact
          ? Padding(padding: const EdgeInsets.all(14), child: editor)
          : editor;
    }

    final newProfileBtn = VelaPillButton(
      key: const Key('vela_new_image_profile_btn'),
      label: '新建方案',
      icon: Icons.add_rounded,
      size: VelaButtonSize.sm,
      variant: VelaButtonVariant.gold,
      onPressed: () {
        final conns = widget.settingsController.imageConnections;
        final naiConn = conns
            .where((c) => c.backendType == ImageBackendKind.nai)
            .firstOrNull;
        setState(() {
          _creatingProfile = true;
          _editingProfile = ImageProfileVm(
            id: '',
            name: 'NAI 新方案',
            backendType: ImageBackendKind.nai,
            connectionId: naiConn?.id,
            promptMode: ImagePromptModeVm.tags,
            llmPresetId: 'nai-v5-illustration',
            defaultStylePresetId: widget.settingsController.imageStyles
                .where((s) => s.backendType == ImageBackendKind.nai)
                .firstOrNull
                ?.id,
            defaultSize: ImageSizePresetVm.portrait,
            width: 832,
            height: 1216,
            naiParams: const NaiSamplingParamsVm(
              model: NaiModelVm.naiDiffusion5Full,
              steps: 23,
              scale: 6.0,
              cfgRescale: 0.0,
              sampler: NaiSamplerVm.kEulerAncestral,
              noiseSchedule: NaiNoiseScheduleVm.karras,
              useCharCaptions: true,
            ),
          );
        });
      },
    );

    if (widget.isMobileCompact) {
      return Column(
        key: const Key('vela_image_profiles_list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Align(
              alignment: Alignment.centerRight,
              child: newProfileBtn,
            ),
          ),
          const VelaHairlineDivider(),
          if (profiles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(14),
              child: VelaEmptyState(
                icon: Icons.auto_awesome_outlined,
                title: '尚未配置生图模型方案',
                description: '点击右上角「新建方案」，绑定 NovelAI、ComfyUI 或 OpenAI 生图。',
              ),
            )
          else
            for (var i = 0; i < profiles.length; i++) ...<Widget>[
              if (i > 0) const VelaHairlineDivider(indent: 14),
              _buildProfileCard(context, p, profiles[i], flat: true),
            ],
        ],
      );
    }

    return Column(
      key: const Key('vela_image_profiles_list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              '一套方案打包连接、写词格式、画风与采样参数，舞台划词与工坊一键切换',
              style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
            ),
            newProfileBtn,
          ],
        ),
        const SizedBox(height: 12),
        if (profiles.isEmpty)
          const VelaEmptyState(
            icon: Icons.auto_awesome_outlined,
            title: '尚未配置生图模型方案',
            description: '点击右上角「新建方案」，绑定 NovelAI、ComfyUI 或 OpenAI 生图。',
          )
        else
          ...profiles.map(
            (prof) => _buildProfileCard(context, p, prof, flat: false),
          ),
      ],
    );
  }

  Widget _buildProfileCard(
    BuildContext context,
    AtelierPalette p,
    ImageProfileVm prof, {
    required bool flat,
  }) {
    final connName = widget.settingsController.imageConnections
        .where((c) => c.id == prof.connectionId)
        .firstOrNull
        ?.name;

    final rowContent = Row(
      children: <Widget>[
        // 封面缩略图（已设显示封面图，未设展示优雅暖沙印记）
        if (prof.hasCover)
          VelaPortraitFrame(
            name: prof.name,
            image: prof.coverImage,
            width: 48,
            height: 60,
            shape: VelaPortraitShape.square,
            borderRadius: 8,
            goldRim: prof.isDefault,
          )
        else
          Container(
            width: 48,
            height: 60,
            decoration: BoxDecoration(
              color: p.fieldFill,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.fieldBorder),
            ),
            child: Icon(
              switch (prof.backendType) {
                ImageBackendKind.nai => Icons.auto_awesome_outlined,
                ImageBackendKind.comfyUi => Icons.account_tree_outlined,
                ImageBackendKind.openAi => Icons.image_outlined,
              },
              size: 20,
              color: p.amber,
            ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    prof.name,
                    style: VelaTypography.ui(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  VelaStatusBadge(
                    label: prof.backendType.shortTag,
                    tone: VelaBadgeTone.entity,
                  ),
                  if (prof.isDefault)
                    const VelaStatusBadge(
                      label: '默认',
                      tone: VelaBadgeTone.gold,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                prof.summarySubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.tabular(
                  fontSize: 12,
                  color: p.labelInk,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                <String>[
                  if (connName != null) '连接：$connName',
                  '${prof.defaultSize.label} ${prof.effectiveWidth}×${prof.effectiveHeight}',
                  prof.hasCover ? '已设封面' : '未设封面',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.ui(
                  fontSize: 11.5,
                  color: p.mutedInk,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          key: Key('vela_delete_image_profile_${prof.id}'),
          tooltip: '删除方案',
          onPressed: widget.settingsController.imageProfiles.length <= 1
              ? null
              : () async {
                  final confirmed = await showVelaConfirmModal(
                    context: context,
                    title: '删除生图模型方案？',
                    message: '将永久删除「${prof.name}」，此操作不可撤销。',
                    confirmLabel: '确认删除',
                    isDanger: true,
                  );
                  if (!confirmed || !mounted) return;
                  await widget.settingsController.deleteImageProfile(prof.id);
                },
          icon: Icon(
            Icons.delete_outline_rounded,
            size: 17,
            color: p.mutedInk,
          ),
          style: IconButton.styleFrom(
            minimumSize: const Size(32, 32),
            padding: EdgeInsets.zero,
          ),
        ),
        Icon(Icons.chevron_right_rounded, size: 18, color: p.mutedInk),
      ],
    );

    if (flat) {
      return InkWell(
        key: Key('vela_image_profile_card_${prof.id}'),
        onTap: () => setState(() {
          _creatingProfile = false;
          _editingProfile = prof;
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: rowContent,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: p.activeTileBg,
        borderRadius: VelaRadius.mdAll,
        child: InkWell(
          key: Key('vela_image_profile_card_${prof.id}'),
          borderRadius: VelaRadius.mdAll,
          onTap: () => setState(() {
            _creatingProfile = false;
            _editingProfile = prof;
          }),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: VelaRadius.mdAll,
              border: Border.all(
                color: prof.isDefault ? p.amberBorder : p.fieldBorder,
                width: prof.isDefault ? 1.2 : 1.0,
              ),
            ),
            child: rowContent,
          ),
        ),
      ),
    );
  }

  // ---- Tab 2: 提示词预设 ----

  Widget _buildPromptsTab(
    BuildContext context,
    AtelierPalette p,
    List<ImagePromptPresetVm> allPrompts,
  ) {
    if (_editingPrompt != null) {
      final editor = _ImagePromptPresetEditor(
        key: ValueKey<String>(
          _creatingPrompt ? 'new_prompt' : _editingPrompt!.id,
        ),
        initial: _editingPrompt!,
        isNew: _creatingPrompt,
        settingsController: widget.settingsController,
        onBack: () => setState(() {
          _editingPrompt = null;
          _creatingPrompt = false;
        }),
        onSave: (next) async {
          final saved = await widget.settingsController.saveImagePromptPreset(
            next,
          );
          if (saved != null && mounted) {
            setState(() {
              _editingPrompt = null;
              _creatingPrompt = false;
            });
            return true;
          }
          return false;
        },
        onDelete: _creatingPrompt || _editingPrompt!.builtin
            ? null
            : () async {
                final target = _editingPrompt!;
                final confirmed = await showVelaConfirmModal(
                  context: context,
                  title: '删除提示词预设？',
                  message: '将永久删除「${target.name}」，此操作不可撤销。',
                  confirmLabel: '确认删除',
                  isDanger: true,
                );
                if (!confirmed || !mounted) return;
                final ok = await widget.settingsController
                    .deleteImagePromptPreset(target.id);
                if (ok && mounted) {
                  setState(() {
                    _editingPrompt = null;
                    _creatingPrompt = false;
                  });
                }
              },
      );
      return widget.isMobileCompact
          ? Padding(padding: const EdgeInsets.all(14), child: editor)
          : editor;
    }

    final filtered = _promptBackendFilter == null
        ? allPrompts
        : allPrompts
              .where((item) => item.backendType == _promptBackendFilter)
              .toList(growable: false);

    Widget buildPromptRow(ImagePromptPresetVm preset) => Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    preset.name,
                    style: VelaTypography.ui(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  VelaStatusBadge(
                    label: preset.backendType.shortTag,
                    tone: VelaBadgeTone.entity,
                  ),
                  if (preset.builtin)
                    const VelaStatusBadge(
                      label: '内置',
                      tone: VelaBadgeTone.neutral,
                    ),
                  if (preset.multiPanel)
                    const VelaStatusBadge(
                      label: '一图多格',
                      tone: VelaBadgeTone.gold,
                    ),
                ],
              ),
              if (preset.note.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  preset.note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12,
                    color: p.mutedInk,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          Icons.chevron_right_rounded,
          size: 18,
          color: p.mutedInk,
        ),
      ],
    );

    final headerControls = Wrap(
      spacing: 6,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            VelaPillButton(
              label: '全部 (${allPrompts.length})',
              size: VelaButtonSize.sm,
              variant: _promptBackendFilter == null
                  ? VelaButtonVariant.gold
                  : VelaButtonVariant.ghost,
              onPressed: () => setState(() => _promptBackendFilter = null),
            ),
            ...ImageBackendKind.values.map(
              (kind) => VelaPillButton(
                label: kind.shortTag,
                size: VelaButtonSize.sm,
                variant: _promptBackendFilter == kind
                    ? VelaButtonVariant.gold
                    : VelaButtonVariant.ghost,
                onPressed: () => setState(() => _promptBackendFilter = kind),
              ),
            ),
          ],
        ),
        VelaPillButton(
          key: const Key('vela_new_prompt_preset_btn'),
          label: '新建写词预设',
          icon: Icons.add_rounded,
          size: VelaButtonSize.sm,
          variant: VelaButtonVariant.gold,
          onPressed: () => setState(() {
            _creatingPrompt = true;
            _editingPrompt = const ImagePromptPresetVm(
              id: '',
              name: '自定义写词预设',
              backendType: ImageBackendKind.nai,
              note: '自定义画面写词规则与上下文模板',
            );
          }),
        ),
      ],
    );

    if (widget.isMobileCompact) {
      return Column(
        key: const Key('vela_image_prompts_list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: headerControls,
          ),
          const VelaHairlineDivider(),
          for (var i = 0; i < filtered.length; i++) ...<Widget>[
            if (i > 0) const VelaHairlineDivider(indent: 14),
            InkWell(
              key: Key('vela_prompt_preset_card_${filtered[i].id}'),
              onTap: () => setState(() {
                _creatingPrompt = false;
                _editingPrompt = filtered[i];
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: buildPromptRow(filtered[i]),
              ),
            ),
          ],
        ],
      );
    }

    return Column(
      key: const Key('vela_image_prompts_list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        headerControls,
        const SizedBox(height: 12),
        ...filtered.map(
          (preset) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: p.activeTileBg,
              borderRadius: VelaRadius.mdAll,
              child: InkWell(
                key: Key('vela_prompt_preset_card_${preset.id}'),
                borderRadius: VelaRadius.mdAll,
                onTap: () => setState(() {
                  _creatingPrompt = false;
                  _editingPrompt = preset;
                }),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: VelaRadius.mdAll,
                    border: Border.all(color: p.fieldBorder),
                  ),
                  child: buildPromptRow(preset),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---- Tab 3: 画风预设 ----

  Widget _buildStylesTab(
    BuildContext context,
    AtelierPalette p,
    List<ImageStylePresetVm> styles,
  ) {
    if (_editingStyle != null) {
      final editor = _ImageStylePresetEditor(
        key: ValueKey<String>(
          _creatingStyle ? 'new_style' : _editingStyle!.id,
        ),
        initial: _editingStyle!,
        isNew: _creatingStyle,
        settingsController: widget.settingsController,
        onBack: () => setState(() {
          _editingStyle = null;
          _creatingStyle = false;
        }),
        onSave: (next) async {
          final saved = await widget.settingsController.saveImageStyle(next);
          if (saved != null && mounted) {
            setState(() {
              _editingStyle = null;
              _creatingStyle = false;
            });
            return true;
          }
          return false;
        },
        onDelete: _creatingStyle || _editingStyle!.builtin
            ? null
            : () async {
                final target = _editingStyle!;
                final confirmed = await showVelaConfirmModal(
                  context: context,
                  title: '删除画风预设？',
                  message: '将永久删除「${target.name}」，此操作不可撤销。',
                  confirmLabel: '确认删除',
                  isDanger: true,
                );
                if (!confirmed || !mounted) return;
                final ok = await widget.settingsController.deleteImageStyle(
                  target.id,
                );
                if (ok && mounted) {
                  setState(() {
                    _editingStyle = null;
                    _creatingStyle = false;
                  });
                }
              },
      );
      return widget.isMobileCompact
          ? Padding(padding: const EdgeInsets.all(14), child: editor)
          : editor;
    }

    final actionButtons = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: <Widget>[
        VelaPillButton(
          key: const Key('vela_import_style_json_btn'),
          label: '导入画风 JSON',
          icon: Icons.file_upload_outlined,
          size: VelaButtonSize.sm,
          variant: VelaButtonVariant.gold,
          onPressed: _openImportStyleJsonModal,
        ),
        VelaPillButton(
          key: const Key('vela_new_style_preset_btn'),
          label: '新建画风',
          icon: Icons.add_rounded,
          size: VelaButtonSize.sm,
          variant: VelaButtonVariant.secondary,
          onPressed: () => setState(() {
            _creatingStyle = true;
            _editingStyle = const ImageStylePresetVm(
              id: '',
              name: '自定义画风',
              backendType: ImageBackendKind.nai,
              positivePrefix: 'very aesthetic, masterpiece',
            );
          }),
        ),
      ],
    );

    Widget buildStyleRow(ImageStylePresetVm st) => Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    st.name,
                    style: VelaTypography.ui(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  VelaStatusBadge(
                    label: st.backendType.shortTag,
                    tone: VelaBadgeTone.entity,
                  ),
                  if (st.builtin) const VelaStatusBadge(label: '内置'),
                  if (st.isDefault)
                    const VelaStatusBadge(
                      label: '默认',
                      tone: VelaBadgeTone.gold,
                    ),
                ],
              ),
              if (st.positivePrefix.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  '正向：${st.positivePrefix}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.mono(
                    fontSize: 11.5,
                    color: p.labelInk,
                  ),
                ),
              ],
              if (st.negativePrompt.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  '负面：${st.negativePrompt}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.mono(
                    fontSize: 11,
                    color: p.mutedInk,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          Icons.chevron_right_rounded,
          size: 18,
          color: p.mutedInk,
        ),
      ],
    );

    if (widget.isMobileCompact) {
      return Column(
        key: const Key('vela_image_styles_list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: actionButtons,
          ),
          const VelaHairlineDivider(),
          for (var i = 0; i < styles.length; i++) ...<Widget>[
            if (i > 0) const VelaHairlineDivider(indent: 14),
            InkWell(
              key: Key('vela_style_preset_card_${styles[i].id}'),
              onTap: () => setState(() {
                _creatingStyle = false;
                _editingStyle = styles[i];
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: buildStyleRow(styles[i]),
              ),
            ),
          ],
        ],
      );
    }

    return Column(
      key: const Key('vela_image_styles_list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              '统一管理正向词缀与负面底线，支持一键导入画风 JSON',
              style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
            ),
            actionButtons,
          ],
        ),
        const SizedBox(height: 12),
        ...styles.map(
          (st) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: p.activeTileBg,
              borderRadius: VelaRadius.mdAll,
              child: InkWell(
                key: Key('vela_style_preset_card_${st.id}'),
                borderRadius: VelaRadius.mdAll,
                onTap: () => setState(() {
                  _creatingStyle = false;
                  _editingStyle = st;
                }),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: VelaRadius.mdAll,
                    border: Border.all(
                      color: st.isDefault ? p.amberBorder : p.fieldBorder,
                    ),
                  ),
                  child: buildStyleRow(st),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 精雕「编辑模型方案」页面（1:1 呼应暖沙纸页 × 茶金理想布局）。
class _ImageProfileEditor extends StatefulWidget {
  const _ImageProfileEditor({
    super.key,
    required this.initial,
    required this.isNew,
    required this.settingsController,
    required this.onBack,
    required this.onSaved,
  });

  final ImageProfileVm initial;
  final bool isNew;
  final SettingsController settingsController;
  final VoidCallback onBack;
  final VoidCallback onSaved;

  @override
  State<_ImageProfileEditor> createState() => _ImageProfileEditorState();
}

class _ImageProfileEditorState extends State<_ImageProfileEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  // NovelAI 采样输入
  late final TextEditingController _stepsCtrl;
  late final TextEditingController _cfgCtrl;
  late final TextEditingController _rescaleCtrl;
  late final TextEditingController _seedCtrl;
  late final TextEditingController _editStrengthCtrl;
  late final TextEditingController _editNoiseCtrl;

  // ComfyUI 工作流 JSON
  late final TextEditingController _comfyWorkflowCtrl;

  // OpenAI 参数
  late final TextEditingController _oaiModelCtrl;
  late final TextEditingController _oaiQualityCtrl;
  late final TextEditingController _oaiExtraCtrl;

  late ImageBackendKind _backendType;
  String? _connectionId;
  late ImagePromptModeVm _promptMode;
  String? _llmPresetId;
  String? _stylePresetId;
  late ImageSizePresetVm _sizePreset;
  String? _coverAssetId;
  late bool _isDefault;

  late NaiSamplingParamsVm _nai;
  late OpenAiImageParamsVm _oai;

  bool _advancedExpanded = false;
  bool _coverExpanded = false;
  bool _saving = false;
  final VelaDirtyTracker _dirty = VelaDirtyTracker();
  bool _confirmingBack = false;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _backendType.name,
    _connectionId,
    _promptMode.name,
    _llmPresetId,
    _stylePresetId,
    _sizePreset.name,
    _widthCtrl.text,
    _heightCtrl.text,
    _coverAssetId,
    _isDefault,
    _nai.model.name,
    _nai.sampler.name,
    _nai.noiseSchedule.name,
    _nai.useCharCaptions,
    _nai.legacyUc,
    _nai.varietyBoost,
    _nai.decrisper,
    _stepsCtrl.text,
    _cfgCtrl.text,
    _rescaleCtrl.text,
    _seedCtrl.text,
    _editStrengthCtrl.text,
    _editNoiseCtrl.text,
    _comfyWorkflowCtrl.text,
    _oai.apiMode.name,
    _oai.sizeParam.name,
    _oai.responseFormat.name,
    _oaiModelCtrl.text,
    _oaiQualityCtrl.text,
    _oaiExtraCtrl.text,
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingBack || !mounted) return false;
    _confirmingBack = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingBack = false;
    }
  }

  Future<void> _requestBack() async {
    if (await _confirmLeave() && mounted) {
      widget.onBack();
    }
  }

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _nameCtrl = TextEditingController(text: init.name);
    _widthCtrl = TextEditingController(text: '${init.effectiveWidth}');
    _heightCtrl = TextEditingController(text: '${init.effectiveHeight}');

    _backendType = init.backendType;
    _connectionId = init.connectionId;
    _promptMode = init.promptMode;
    _llmPresetId = init.llmPresetId;
    _stylePresetId = init.defaultStylePresetId;
    _sizePreset = init.defaultSize;
    _coverAssetId = init.coverAssetId;
    _isDefault = init.isDefault;

    _nai = init.naiParams;
    _oai = init.openaiParams;

    _stepsCtrl = TextEditingController(text: '${_nai.steps}');
    _cfgCtrl = TextEditingController(text: _formatNumber(_nai.scale));
    _rescaleCtrl = TextEditingController(text: _formatNumber(_nai.cfgRescale));
    _seedCtrl = TextEditingController(
      text: _nai.seed == null ? '' : '${_nai.seed}',
    );
    _editStrengthCtrl = TextEditingController(
      text: _formatNumber(_nai.editStrength),
    );
    _editNoiseCtrl = TextEditingController(text: _formatNumber(_nai.editNoise));

    _comfyWorkflowCtrl = TextEditingController(
      text: init.comfyParams.workflowJson,
    );

    _oaiModelCtrl = TextEditingController(text: _oai.model);
    _oaiQualityCtrl = TextEditingController(text: _oai.quality);
    _oaiExtraCtrl = TextEditingController(text: _oai.extraBodyJson);
    _dirty.bindSnapshot(_currentSnapshot);
    widget.settingsController.registerInlineEditorGuard(_confirmLeave);
  }

  @override
  void dispose() {
    widget.settingsController.unregisterInlineEditorGuard(_confirmLeave);
    _nameCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _stepsCtrl.dispose();
    _cfgCtrl.dispose();
    _rescaleCtrl.dispose();
    _seedCtrl.dispose();
    _editStrengthCtrl.dispose();
    _editNoiseCtrl.dispose();
    _comfyWorkflowCtrl.dispose();
    _oaiModelCtrl.dispose();
    _oaiQualityCtrl.dispose();
    _oaiExtraCtrl.dispose();
    super.dispose();
  }

  static String _formatNumber(double value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  NaiSamplingParamsVm _currentNaiParams() {
    final steps = int.tryParse(_stepsCtrl.text.trim()) ?? _nai.steps;
    final cfg = double.tryParse(_cfgCtrl.text.trim()) ?? _nai.scale;
    final rescale =
        double.tryParse(_rescaleCtrl.text.trim()) ?? _nai.cfgRescale;
    final rawSeed = _seedCtrl.text.trim();
    final seed = rawSeed.isEmpty ? null : int.tryParse(rawSeed);
    final strength =
        double.tryParse(_editStrengthCtrl.text.trim()) ?? _nai.editStrength;
    final noise =
        double.tryParse(_editNoiseCtrl.text.trim()) ?? _nai.editNoise;

    return _nai.copyWith(
      steps: steps.clamp(1, 50),
      scale: cfg.clamp(0.0, 20.0),
      cfgRescale: rescale.clamp(0.0, 1.0),
      seed: seed,
      clearSeed: rawSeed.isEmpty,
      editStrength: strength.clamp(0.0, 1.0),
      editNoise: noise.clamp(0.0, 1.0),
    );
  }

  void _onBackendChanged(ImageBackendKind next) {
    final ctrl = widget.settingsController;
    final conns = ctrl.imageConnections
        .where((c) => c.backendType == next)
        .toList(growable: false);
    final prompts = ctrl.imagePromptPresets
        .where((pr) => pr.backendType == next)
        .toList(growable: false);
    final styles = ctrl.imageStyles
        .where((st) => st.backendType == next)
        .toList(growable: false);

    setState(() {
      _backendType = next;
      _promptMode = switch (next) {
        ImageBackendKind.nai => ImagePromptModeVm.tags,
        ImageBackendKind.comfyUi => ImagePromptModeVm.hybrid,
        ImageBackendKind.openAi => ImagePromptModeVm.natural,
      };
      if (!conns.any((c) => c.id == _connectionId)) {
        _connectionId = conns.firstOrNull?.id;
      }
      if (!prompts.any((pr) => pr.id == _llmPresetId)) {
        _llmPresetId = prompts.firstOrNull?.id;
      }
      if (!styles.any((st) => st.id == _stylePresetId)) {
        _stylePresetId = styles.firstOrNull?.id;
      }
    });
  }

  Future<void> _openQuickNewConnection() async {
    final connDirty = VelaDirtyTracker();
    final created = await showVelaModal<ImageConnectionVm>(
      context: context,
      title: '新建生图连接',
      subtitle: '创建后自动绑定到当前方案，凭据单独存入系统密钥库',
      isDirty: () => connDirty.isDirty,
      builder: (modalCtx) => _ImageConnectionFormModal(
        initial: ImageConnectionVm(
          id: '',
          name: switch (_backendType) {
            ImageBackendKind.nai => '拼车',
            ImageBackendKind.comfyUi => 'ComfyUI 本地',
            ImageBackendKind.openAi => 'OpenAI 兼容',
          },
          backendType: _backendType,
          endpoint: switch (_backendType) {
            ImageBackendKind.nai => 'https://image.novelai.net',
            ImageBackendKind.comfyUi => 'http://127.0.0.1:8188',
            ImageBackendKind.openAi => 'https://api.openai.com/v1',
          },
        ),
        dirtyTracker: connDirty,
        onSave: (conn, secret) async {
          final saved = await widget.settingsController.saveImageConnection(
            conn,
            secretPlaintext: secret,
          );
          if (saved != null && modalCtx.mounted) {
            connDirty.markClean();
            Navigator.of(modalCtx).pop(saved);
          }
          return saved != null;
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
    if (created != null && mounted && created.backendType == _backendType) {
      setState(() => _connectionId = created.id);
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final w = _sizePreset == ImageSizePresetVm.custom
          ? (int.tryParse(_widthCtrl.text.trim()) ?? 832).clamp(256, 2048)
          : _sizePreset.defaultWidth;
      final h = _sizePreset == ImageSizePresetVm.custom
          ? (int.tryParse(_heightCtrl.text.trim()) ?? 1216).clamp(256, 2048)
          : _sizePreset.defaultHeight;

      final nextProfile = widget.initial.copyWith(
        name: name,
        backendType: _backendType,
        connectionId: _connectionId,
        clearConnectionId: _connectionId == null || _connectionId!.isEmpty,
        promptMode: _promptMode,
        llmPresetId: _llmPresetId,
        clearLlmPresetId: _llmPresetId == null || _llmPresetId!.isEmpty,
        defaultStylePresetId: _stylePresetId,
        clearDefaultStylePresetId:
            _stylePresetId == null || _stylePresetId!.isEmpty,
        defaultSize: _sizePreset,
        width: w,
        height: h,
        coverAssetId: _coverAssetId,
        clearCoverAssetId: _coverAssetId == null || _coverAssetId!.isEmpty,
        naiParams: _currentNaiParams(),
        comfyParams: ComfyProfileParamsVm(
          workflowJson: _comfyWorkflowCtrl.text.trim(),
        ),
        openaiParams: _oai.copyWith(
          model: _oaiModelCtrl.text.trim(),
          quality: _oaiQualityCtrl.text.trim(),
          extraBodyJson: _oaiExtraCtrl.text.trim(),
        ),
        isDefault: _isDefault,
      );

      final savingSnapshot = _dirty.captureSnapshot();
      final saved =
          await widget.settingsController.saveImageProfile(nextProfile);
      if (saved != null && mounted) {
        _dirty.commitSnapshot(savingSnapshot);
        widget.onSaved();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final ctrl = widget.settingsController;

    final filteredConnections = ctrl.imageConnections
        .where((c) => c.backendType == _backendType)
        .toList(growable: false);
    final filteredPrompts = ctrl.imagePromptPresets
        .where((pr) => pr.backendType == _backendType)
        .toList(growable: false);
    final filteredStyles = ctrl.imageStyles
        .where((st) => st.backendType == _backendType)
        .toList(growable: false);

    final liveNai = _currentNaiParams();
    final hasCover = _coverAssetId != null && _coverAssetId!.trim().isNotEmpty;

    return Column(
      key: const Key('vela_image_profile_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 返回条与页眉（严格呼应截图 `< 返回 | 模型方案 / 编辑模型方案`）
        Row(
          children: <Widget>[
            InkWell(
              key: const Key('vela_image_profile_back'),
              borderRadius: VelaRadius.smAll,
              onTap: _saving ? null : _requestBack,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 19,
                      color: p.labelInk,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '返回',
                      style: VelaTypography.ui(
                        fontSize: 13.5,
                        color: p.labelInk,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              width: 1,
              height: 28,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: p.divider,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '模型方案',
                    style: VelaTypography.ui(fontSize: 11.5, color: p.mutedInk),
                  ),
                  Text(
                    widget.isNew ? '新建模型方案' : '编辑模型方案',
                    style: VelaTypography.editorialTitle(
                      fontSize: 16.5,
                      color: p.ink,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        AbsorbPointer(
          absorbing: _saving,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 1. 方案名称
              AtelierTextField(
                fieldKey: const Key('vela_img_prof_name'),
                label: '方案名称',
                controller: _nameCtrl,
                hintText: '例如：NAI V5',
              ),
        const SizedBox(height: 16),

        // 2. 生图后端（三段浮起卡片选择器）
        AtelierCardTraySelector<ImageBackendKind>(
          label: '生图后端',
          value: _backendType,
          onChanged: _onBackendChanged,
          options: const <AtelierCardChoice<ImageBackendKind>>[
            AtelierCardChoice(
              key: Key('vela_img_backend_nai'),
              value: ImageBackendKind.nai,
              title: 'NovelAI (V4.5/V5)',
            ),
            AtelierCardChoice(
              key: Key('vela_img_backend_comfyUi'),
              value: ImageBackendKind.comfyUi,
              title: 'ComfyUI 工作流',
            ),
            AtelierCardChoice(
              key: Key('vela_img_backend_openAi'),
              value: ImageBackendKind.openAi,
              title: 'OpenAI 兼容',
            ),
          ],
        ),
        const SizedBox(height: 16),

        // 3. 绑定生图连接（按后端筛选 + 快捷新建连接）
        AtelierDropdownField<String?>(
          fieldKey: const Key('vela_img_prof_connection'),
          label: '绑定生图连接',
          trailing: InkWell(
            key: const Key('vela_img_prof_quick_conn'),
            borderRadius: VelaRadius.pillAll,
            onTap: _openQuickNewConnection,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                '+ 新建连接',
                style: VelaTypography.ui(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.amber,
                ),
              ),
            ),
          ),
          value: _connectionId,
          hintText: filteredConnections.isEmpty ? '暂无对应连接，请点击右上角新建' : '选择生图连接',
          items: <DropdownMenuItem<String?>>[
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('未绑定连接'),
            ),
            ...filteredConnections.map(
              (c) => DropdownMenuItem<String?>(
                value: c.id,
                child: Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
          onChanged: (v) {
            setState(() => _connectionId = v);
          },
        ),
        const SizedBox(height: 16),

        // 4. 提示词与角色展开格式
        AtelierDropdownField<ImagePromptModeVm>(
          fieldKey: const Key('vela_img_prof_prompt_mode'),
          label: '提示词与角色展开格式',
          value: _promptMode,
          items: ImagePromptModeVm.values
              .map(
                (m) => DropdownMenuItem<ImagePromptModeVm>(
                  value: m,
                  child: Text(m.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _promptMode = v);
            }
          },
        ),
        const SizedBox(height: 16),

        // 5. 配套提示词 LLM 预设
        AtelierDropdownField<String?>(
          fieldKey: const Key('vela_img_prof_llm_preset'),
          label: '配套提示词 LLM 预设',
          value: _llmPresetId,
          items: <DropdownMenuItem<String?>>[
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('自动匹配内置预设'),
            ),
            ...filteredPrompts.map(
              (pr) => DropdownMenuItem<String?>(
                value: pr.id,
                child: Text(
                  pr.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
          onChanged: (v) {
            setState(() => _llmPresetId = v);
          },
        ),
        const SizedBox(height: 16),

        // 6. 默认画风 / 正负面预设
        AtelierDropdownField<String?>(
          fieldKey: const Key('vela_img_prof_style_preset'),
          label: '默认画风 / 正负面预设',
          value: _stylePresetId,
          items: <DropdownMenuItem<String?>>[
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('不附加默认画风'),
            ),
            ...filteredStyles.map(
              (st) => DropdownMenuItem<String?>(
                value: st.id,
                child: Text(
                  st.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
          onChanged: (v) {
            setState(() => _stylePresetId = v);
          },
        ),
        const SizedBox(height: 18),
        Divider(height: 1, color: p.divider),
        const SizedBox(height: 16),

        // 7. 默认画幅（2×2 卡片托盘）
        AtelierCardTraySelector<ImageSizePresetVm>(
          label: '默认画幅',
          twoColumnGrid: true,
          value: _sizePreset,
          onChanged: (next) {
            setState(() {
              _sizePreset = next;
              if (next != ImageSizePresetVm.custom) {
                _widthCtrl.text = '${next.defaultWidth}';
                _heightCtrl.text = '${next.defaultHeight}';
              }
            });
          },
          options: const <AtelierCardChoice<ImageSizePresetVm>>[
            AtelierCardChoice(
              key: Key('vela_img_size_portrait'),
              value: ImageSizePresetVm.portrait,
              title: '竖图',
              subtitle: '832×1216',
            ),
            AtelierCardChoice(
              key: Key('vela_img_size_landscape'),
              value: ImageSizePresetVm.landscape,
              title: '横图',
              subtitle: '1216×832',
            ),
            AtelierCardChoice(
              key: Key('vela_img_size_square'),
              value: ImageSizePresetVm.square,
              title: '方图',
              subtitle: '1024×1024',
            ),
            AtelierCardChoice(
              key: Key('vela_img_size_custom'),
              value: ImageSizePresetVm.custom,
              title: '自定义',
              subtitle: '手填宽高',
            ),
          ],
        ),
        if (_sizePreset == ImageSizePresetVm.custom) ...<Widget>[
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: AtelierTextField(
                  fieldKey: const Key('vela_img_custom_width'),
                  label: '宽度 (px)',
                  controller: _widthCtrl,
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AtelierTextField(
                  fieldKey: const Key('vela_img_custom_height'),
                  label: '高度 (px)',
                  controller: _heightCtrl,
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        Divider(height: 1, color: p.divider),
        const SizedBox(height: 16),

        // 8. 后端专属参数区
        if (_backendType == ImageBackendKind.nai)
          _buildNaiParamsSection(p, liveNai)
        else if (_backendType == ImageBackendKind.comfyUi)
          _buildComfyParamsSection(p)
        else
          _buildOpenAiParamsSection(p),

        const SizedBox(height: 14),

        // 9. 折叠摘要胶囊：方案预览（封面图）
        AtelierDisclosureCapsule(
          toggleKey: const Key('vela_img_cover_toggle'),
          summary: hasCover ? '方案预览（封面图）· 已设封面' : '方案预览（封面图）· 未设封面',
          expanded: _coverExpanded,
          onToggle: () => setState(() => _coverExpanded = !_coverExpanded),
          child: hasCover
              ? Row(
                  children: <Widget>[
                    VelaPortraitFrame(
                      name: _nameCtrl.text,
                      image: widget.initial
                          .copyWith(coverAssetId: _coverAssetId)
                          .coverImage,
                      width: 84,
                      height: 112,
                      shape: VelaPortraitShape.bookCover,
                      goldRim: true,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '已绑定封面资产',
                            style: VelaTypography.ui(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _coverAssetId!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.mono(
                              fontSize: 11,
                              color: p.mutedInk,
                            ),
                          ),
                          const SizedBox(height: 10),
                          VelaPillButton(
                            label: '移除封面',
                            size: VelaButtonSize.sm,
                            variant: VelaButtonVariant.ghost,
                            onPressed: () {
                              setState(() => _coverAssetId = null);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Text(
                  '可在舞台或资源库灯箱中任选一张满意插画，点击顶部「设为方案封面」一键绑定。',
                  style: VelaTypography.ui(fontSize: 12.5, color: p.mutedInk),
                ),
        ),
        const SizedBox(height: 12),

        AtelierSwitchRow(
          switchKey: const Key('vela_img_prof_default_switch'),
          title: '设为默认生图方案',
          subtitle: '划词配图默认选用此方案',
          value: _isDefault,
          onChanged: (v) {
            setState(() => _isDefault = v);
          },
        ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Divider(height: 1, color: p.divider),
        const SizedBox(height: 14),

        // 10. 底部取消 + 琥珀茶金主按钮「保存方案」
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              key: const Key('vela_img_prof_cancel_btn'),
              onPressed: _saving ? null : _requestBack,
              child: Text(
                '取消',
                style: VelaTypography.ui(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: p.labelInk,
                ),
              ),
            ),
            const SizedBox(width: 12),
            AtelierGoldActionButton(
              key: const Key('vela_img_prof_save_btn'),
              label: '保存方案',
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNaiParamsSection(AtelierPalette p, NaiSamplingParamsVm liveNai) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'NovelAI 参数',
          style: VelaTypography.ui(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<NaiModelVm>(
          fieldKey: const Key('vela_nai_model_dropdown'),
          label: '模型',
          value: _nai.model,
          items: NaiModelVm.values
              .map(
                (m) => DropdownMenuItem<NaiModelVm>(
                  value: m,
                  child: Text(m.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _nai = _nai.copyWith(model: v));
            }
          },
        ),
        const SizedBox(height: 14),
        // 折叠摘要胶囊：后端高级参数 · 23 步 · CFG 6 · Euler A · Karras · 多角色
        AtelierDisclosureCapsule(
          toggleKey: const Key('vela_nai_advanced_toggle'),
          summary: liveNai.advancedCapsuleSummary,
          expanded: _advancedExpanded,
          onToggle: () =>
              setState(() => _advancedExpanded = !_advancedExpanded),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AtelierTextField(
                fieldKey: const Key('vela_nai_steps_field'),
                label: '步数 (Steps)',
                controller: _stepsCtrl,
                helperText: '推荐 23 ~ 28',
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              AtelierTextField(
                fieldKey: const Key('vela_nai_cfg_field'),
                label: '引导 (CFG)',
                controller: _cfgCtrl,
                helperText: '推荐 5 ~ 6',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              AtelierTextField(
                fieldKey: const Key('vela_nai_rescale_field'),
                label: 'CFG Rescale',
                controller: _rescaleCtrl,
                helperText: '0 ~ 1',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              AtelierDropdownField<NaiSamplerVm>(
                fieldKey: const Key('vela_nai_sampler_dropdown'),
                label: '采样器',
                value: _nai.sampler,
                items: NaiSamplerVm.values
                    .map(
                      (s) => DropdownMenuItem<NaiSamplerVm>(
                        value: s,
                        child: Text(
                          s.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _nai = _nai.copyWith(sampler: v));
                  }
                },
              ),
              const SizedBox(height: 14),
              AtelierDropdownField<NaiNoiseScheduleVm>(
                fieldKey: const Key('vela_nai_noise_dropdown'),
                label: '噪声调度',
                value: _nai.noiseSchedule,
                items: NaiNoiseScheduleVm.values
                    .map(
                      (n) => DropdownMenuItem<NaiNoiseScheduleVm>(
                        value: n,
                        child: Text(n.label),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _nai = _nai.copyWith(noiseSchedule: v));
                  }
                },
              ),
              const SizedBox(height: 14),
              Divider(height: 1, color: p.divider),
              const SizedBox(height: 8),
              AtelierSwitchRow(
                switchKey: const Key('vela_nai_char_captions_switch'),
                title: '多角色分槽 (useCharCaptions)',
                subtitle: 'V4.5/V5 按角色独立下发位置与特征槽，防发色服饰互染',
                value: _nai.useCharCaptions,
                onChanged: (v) {
                  setState(() => _nai = _nai.copyWith(useCharCaptions: v));
                },
              ),
              AtelierSwitchRow(
                switchKey: const Key('vela_nai_legacy_uc_switch'),
                title: '旧版 UC 行为 (legacyUc)',
                value: _nai.legacyUc,
                onChanged: (v) {
                  setState(() => _nai = _nai.copyWith(legacyUc: v));
                },
              ),
              AtelierSwitchRow(
                switchKey: const Key('vela_nai_variety_switch'),
                title: '多样性增强 (varietyBoost)',
                value: _nai.varietyBoost,
                onChanged: (v) {
                  setState(() => _nai = _nai.copyWith(varietyBoost: v));
                },
              ),
              AtelierSwitchRow(
                switchKey: const Key('vela_nai_decrisper_switch'),
                title: '去噪清晰化 (decrisper)',
                value: _nai.decrisper,
                onChanged: (v) {
                  setState(() => _nai = _nai.copyWith(decrisper: v));
                },
              ),
              const SizedBox(height: 10),
              AtelierTextField(
                fieldKey: const Key('vela_nai_seed_field'),
                label: '固定种子 (Seed)',
                controller: _seedCtrl,
                hintText: '留空则每次随机生成',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: AtelierTextField(
                      fieldKey: const Key('vela_nai_edit_strength_field'),
                      label: 'img2img 强度',
                      controller: _editStrengthCtrl,
                      helperText: '默认 0.55',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AtelierTextField(
                      fieldKey: const Key('vela_nai_edit_noise_field'),
                      label: 'img2img 噪声',
                      controller: _editNoiseCtrl,
                      helperText: '默认 0.05',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildComfyParamsSection(AtelierPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'ComfyUI 工作流参数',
          style: VelaTypography.ui(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_comfy_workflow_field'),
          label: '自定义工作流 JSON（API Format）',
          controller: _comfyWorkflowCtrl,
          monospace: true,
          minLines: 6,
          maxLines: 14,
          hintText:
              '粘贴 ComfyUI API Workflow JSON，支持 {{positive}} / {{negative}} / {{width}} / {{height}} / {{seed}} 占位符',
        ),
      ],
    );
  }

  Widget _buildOpenAiParamsSection(AtelierPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'OpenAI 兼容生图参数',
          style: VelaTypography.ui(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_img_model_field'),
          label: '模型 ID (model)',
          controller: _oaiModelCtrl,
          hintText: '例如：gpt-image-1 / gemini-2.5-flash-image',
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<OpenAiImageApiModeVm>(
          fieldKey: const Key('vela_oai_img_api_mode'),
          label: '接口模式 (apiMode)',
          value: _oai.apiMode,
          items: OpenAiImageApiModeVm.values
              .map(
                (m) => DropdownMenuItem<OpenAiImageApiModeVm>(
                  value: m,
                  child: Text(m.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _oai = _oai.copyWith(apiMode: v));
            }
          },
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierDropdownField<OpenAiImageSizeParamVm>(
              fieldKey: const Key('vela_oai_img_size_param'),
              label: '尺寸参数',
              value: _oai.sizeParam,
              items: OpenAiImageSizeParamVm.values
                  .map(
                    (s) => DropdownMenuItem<OpenAiImageSizeParamVm>(
                      value: s,
                      child: Text(
                        s.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (v) {
                if (v != null) {
                  setState(() => _oai = _oai.copyWith(sizeParam: v));
                }
              },
            ),
            AtelierDropdownField<OpenAiImageResponseFormatVm>(
              fieldKey: const Key('vela_oai_img_resp_format'),
              label: '返回格式',
              value: _oai.responseFormat,
              items: OpenAiImageResponseFormatVm.values
                  .map(
                    (f) => DropdownMenuItem<OpenAiImageResponseFormatVm>(
                      value: f,
                      child: Text(f.label),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (v) {
                if (v != null) {
                  setState(() => _oai = _oai.copyWith(responseFormat: v));
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_img_quality_field'),
          label: '画质 (quality)',
          controller: _oaiQualityCtrl,
          hintText: '可选，如 high / medium / auto',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_img_extra_body_field'),
          label: '扩展请求体 JSON (extraBodyJson)',
          controller: _oaiExtraCtrl,
          monospace: true,
          minLines: 2,
          maxLines: 5,
          hintText: '可选 JSON 对象（严禁放入 API Key）',
        ),
      ],
    );
  }
}

/// 提示词写词预设编辑器（8 套内置 + 自定义）。
class _ImagePromptPresetEditor extends StatefulWidget {
  const _ImagePromptPresetEditor({
    super.key,
    required this.initial,
    required this.isNew,
    required this.settingsController,
    required this.onBack,
    required this.onSave,
    this.onDelete,
  });

  final ImagePromptPresetVm initial;
  final bool isNew;
  final SettingsController settingsController;
  final VoidCallback onBack;
  final Future<bool> Function(ImagePromptPresetVm next) onSave;
  final Future<void> Function()? onDelete;

  @override
  State<_ImagePromptPresetEditor> createState() =>
      _ImagePromptPresetEditorState();
}

class _ImagePromptPresetEditorState extends State<_ImagePromptPresetEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _systemRulesCtrl;
  late final TextEditingController _extraRulesCtrl;
  late final TextEditingController _contextTemplateCtrl;
  late ImageBackendKind _backendType;
  late bool _multiPanel;
  bool _saving = false;
  final VelaDirtyTracker _dirty = VelaDirtyTracker();
  bool _confirmingBack = false;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _noteCtrl.text,
    _backendType.name,
    _multiPanel,
    _systemRulesCtrl.text,
    _extraRulesCtrl.text,
    _contextTemplateCtrl.text,
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingBack || !mounted) return false;
    _confirmingBack = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingBack = false;
    }
  }

  Future<void> _requestBack() async {
    if (await _confirmLeave() && mounted) {
      widget.onBack();
    }
  }

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _nameCtrl = TextEditingController(text: i.name);
    _noteCtrl = TextEditingController(text: i.note);
    _systemRulesCtrl = TextEditingController(text: i.systemRules);
    _extraRulesCtrl = TextEditingController(text: i.extraRules);
    _contextTemplateCtrl = TextEditingController(text: i.contextTemplate);
    _backendType = i.backendType;
    _multiPanel = i.multiPanel;
    _dirty.bindSnapshot(_currentSnapshot);
    widget.settingsController.registerInlineEditorGuard(_confirmLeave);
  }

  @override
  void dispose() {
    widget.settingsController.unregisterInlineEditorGuard(_confirmLeave);
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    _systemRulesCtrl.dispose();
    _extraRulesCtrl.dispose();
    _contextTemplateCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final savingSnapshot = _dirty.captureSnapshot();
      final ok = await widget.onSave(
        widget.initial.copyWith(
          name: name,
          note: _noteCtrl.text.trim(),
          backendType: _backendType,
          multiPanel: _multiPanel,
          systemRules: _systemRulesCtrl.text,
          extraRules: _extraRulesCtrl.text,
          contextTemplate: _contextTemplateCtrl.text,
        ),
      );
      if (ok) {
        _dirty.commitSnapshot(savingSnapshot);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Column(
      key: const Key('vela_prompt_preset_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            InkWell(
              key: const Key('vela_prompt_preset_back'),
              onTap: _saving ? null : _requestBack,
              borderRadius: VelaRadius.smAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 19,
                      color: p.labelInk,
                    ),
                    Text(
                      '返回',
                      style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.isNew ? '新建提示词预设' : '编辑提示词预设',
                style: VelaTypography.editorialTitle(fontSize: 16, color: p.ink),
              ),
            ),
            if (widget.onDelete != null)
              VelaPillButton(
                key: const Key('vela_prompt_preset_delete_btn'),
                label: '删除',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.danger,
                onPressed: _saving ? null : widget.onDelete,
              ),
          ],
        ),
        const SizedBox(height: 14),
        AbsorbPointer(
          absorbing: _saving,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AtelierTextField(
                fieldKey: const Key('vela_prompt_name_field'),
                label: '预设名称',
                controller: _nameCtrl,
              ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_prompt_note_field'),
          label: '适用说明',
          controller: _noteCtrl,
          maxLines: 2,
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<ImageBackendKind>(
          fieldKey: const Key('vela_prompt_backend_dropdown'),
          label: '适用生图后端',
          value: _backendType,
          items: ImageBackendKind.values
              .map(
                (b) => DropdownMenuItem<ImageBackendKind>(
                  value: b,
                  child: Text(b.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _backendType = v);
            }
          },
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          title: '一图多格模式 (multiPanel)',
          subtitle: '用于原生多格漫画页排布',
          value: _multiPanel,
          onChanged: (v) {
            setState(() => _multiPanel = v);
          },
        ),
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_prompt_system_rules'),
          label: '系统写词规则 (systemRules)',
          controller: _systemRulesCtrl,
          monospace: true,
          minLines: 4,
          maxLines: 10,
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_prompt_extra_rules'),
          label: '附加规则 (extraRules)',
          controller: _extraRulesCtrl,
          minLines: 2,
          maxLines: 5,
          hintText: '可选个人偏好补充规则，会追加在系统规则后',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_prompt_context_template'),
          label: '上下文模板 (contextTemplate)',
          controller: _contextTemplateCtrl,
          minLines: 3,
          maxLines: 6,
        ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: _saving ? null : _requestBack,
              child: Text(
                '取消',
                style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
              ),
            ),
            const SizedBox(width: 10),
            AtelierGoldActionButton(
              key: const Key('vela_prompt_preset_save_btn'),
              label: '保存预设',
              loading: _saving,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

/// 画风预设编辑器（支持 positivePrefix / positiveSuffix / negativePrompt）。
class _ImageStylePresetEditor extends StatefulWidget {
  const _ImageStylePresetEditor({
    super.key,
    required this.initial,
    required this.isNew,
    required this.settingsController,
    required this.onBack,
    required this.onSave,
    this.onDelete,
  });

  final ImageStylePresetVm initial;
  final bool isNew;
  final SettingsController settingsController;
  final VoidCallback onBack;
  final Future<bool> Function(ImageStylePresetVm next) onSave;
  final Future<void> Function()? onDelete;

  @override
  State<_ImageStylePresetEditor> createState() =>
      _ImageStylePresetEditorState();
}

class _ImageStylePresetEditorState extends State<_ImageStylePresetEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _suffixCtrl;
  late final TextEditingController _negativeCtrl;
  late ImageBackendKind _backendType;
  late bool _isDefault;
  bool _saving = false;
  final VelaDirtyTracker _dirty = VelaDirtyTracker();
  bool _confirmingBack = false;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _backendType.name,
    _prefixCtrl.text,
    _suffixCtrl.text,
    _negativeCtrl.text,
    _isDefault,
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingBack || !mounted) return false;
    _confirmingBack = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingBack = false;
    }
  }

  Future<void> _requestBack() async {
    if (await _confirmLeave() && mounted) {
      widget.onBack();
    }
  }

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _nameCtrl = TextEditingController(text: i.name);
    _prefixCtrl = TextEditingController(text: i.positivePrefix);
    _suffixCtrl = TextEditingController(text: i.positiveSuffix);
    _negativeCtrl = TextEditingController(text: i.negativePrompt);
    _backendType = i.backendType;
    _isDefault = i.isDefault;
    _dirty.bindSnapshot(_currentSnapshot);
    widget.settingsController.registerInlineEditorGuard(_confirmLeave);
  }

  @override
  void dispose() {
    widget.settingsController.unregisterInlineEditorGuard(_confirmLeave);
    _nameCtrl.dispose();
    _prefixCtrl.dispose();
    _suffixCtrl.dispose();
    _negativeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final savingSnapshot = _dirty.captureSnapshot();
      final ok = await widget.onSave(
        widget.initial.copyWith(
          name: name,
          backendType: _backendType,
          positivePrefix: _prefixCtrl.text.trim(),
          positiveSuffix: _suffixCtrl.text.trim(),
          negativePrompt: _negativeCtrl.text.trim(),
          isDefault: _isDefault,
        ),
      );
      if (ok) {
        _dirty.commitSnapshot(savingSnapshot);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Column(
      key: const Key('vela_style_preset_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            InkWell(
              key: const Key('vela_style_preset_back'),
              onTap: _saving ? null : _requestBack,
              borderRadius: VelaRadius.smAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 19,
                      color: p.labelInk,
                    ),
                    Text(
                      '返回',
                      style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.isNew ? '新建画风预设' : '编辑画风预设',
                style: VelaTypography.editorialTitle(fontSize: 16, color: p.ink),
              ),
            ),
            if (widget.onDelete != null)
              VelaPillButton(
                key: const Key('vela_style_preset_delete_btn'),
                label: '删除',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.danger,
                onPressed: _saving ? null : widget.onDelete,
              ),
          ],
        ),
        const SizedBox(height: 14),
        AbsorbPointer(
          absorbing: _saving,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AtelierTextField(
                fieldKey: const Key('vela_style_name_field'),
                label: '画风名称',
                controller: _nameCtrl,
                hintText: '例如：二次元',
              ),
        const SizedBox(height: 12),
        AtelierDropdownField<ImageBackendKind>(
          fieldKey: const Key('vela_style_backend_dropdown'),
          label: '适用生图后端',
          value: _backendType,
          items: ImageBackendKind.values
              .map(
                (b) => DropdownMenuItem<ImageBackendKind>(
                  value: b,
                  child: Text(b.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _backendType = v);
            }
          },
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_style_prefix_field'),
          label: '正向画风前缀 (positivePrefix)',
          controller: _prefixCtrl,
          monospace: true,
          minLines: 2,
          maxLines: 5,
          hintText: '拼接在主提示词最前方，如画质/画师/光影风格词',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_style_suffix_field'),
          label: '正向画风后缀 (positiveSuffix)',
          controller: _suffixCtrl,
          monospace: true,
          minLines: 2,
          maxLines: 4,
          hintText: '拼接在主提示词末尾，如 no text 等',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_style_negative_field'),
          label: '通用负面底线 (negativePrompt)',
          controller: _negativeCtrl,
          monospace: true,
          minLines: 3,
          maxLines: 6,
          hintText: 'lowres, bad anatomy, worst quality, watermark...',
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          title: '设为该后端默认画风',
          value: _isDefault,
          onChanged: (v) {
            setState(() => _isDefault = v);
          },
        ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: _saving ? null : _requestBack,
              child: Text(
                '取消',
                style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
              ),
            ),
            const SizedBox(width: 10),
            AtelierGoldActionButton(
              key: const Key('vela_style_preset_save_btn'),
              label: '保存画风',
              loading: _saving,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

/// 一键导入画风 JSON 弹框（支持文件选择或直接粘贴 JSON）。
class _ImportStyleJsonModalBody extends StatefulWidget {
  const _ImportStyleJsonModalBody({
    required this.onImport,
    required this.onCancel,
  });

  final Future<void> Function(String json) onImport;
  final VoidCallback onCancel;

  @override
  State<_ImportStyleJsonModalBody> createState() =>
      _ImportStyleJsonModalBodyState();
}

class _ImportStyleJsonModalBodyState extends State<_ImportStyleJsonModalBody> {
  final TextEditingController _jsonCtrl = TextEditingController();
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _jsonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'JSON', extensions: <String>['json']),
        ],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _jsonCtrl.text = text;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '读取文件失败：$e');
    }
  }

  Future<void> _submit() async {
    final raw = _jsonCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请粘贴或选择画风 JSON');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onImport(raw);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final theme = VelaTheme.of(context);

    return Column(
      key: const Key('vela_import_style_json_modal'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            VelaPillButton(
              key: const Key('vela_import_style_pick_file'),
              label: '选择 JSON 文件',
              icon: Icons.folder_open_rounded,
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.secondary,
              onPressed: _pickFile,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '兼容 nai / comfy_ui / open_ai / openai',
                style: VelaTypography.ui(fontSize: 11.5, color: p.mutedInk),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_import_style_json_input'),
          label: '画风 JSON 内容',
          controller: _jsonCtrl,
          monospace: true,
          minLines: 6,
          maxLines: 10,
          hintText:
              '{"name":"二次元","backendType":"nai","positivePrefix":"...","positiveSuffix":"...","negativePrompt":"..."}',
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const Key('vela_import_style_json_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: widget.onCancel,
              child: Text(
                '取消',
                style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
              ),
            ),
            const SizedBox(width: 10),
            AtelierGoldActionButton(
              key: const Key('vela_import_style_json_confirm'),
              label: '立即导入',
              loading: _submitting,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

/// 侧边抽屉：生图连接管理（拼车 / NovelAI 官方 / ComfyUI / OpenAI）。
class _ImageConnectionsDrawerBody extends StatelessWidget {
  const _ImageConnectionsDrawerBody({required this.settingsController});

  final SettingsController settingsController;

  static const List<(String, ImageBackendKind, String)> _quickPresets =
      <(String, ImageBackendKind, String)>[
        ('拼车 (NAI)', ImageBackendKind.nai, 'https://api.nai-carpool.example'),
        ('NovelAI 官方', ImageBackendKind.nai, 'https://image.novelai.net'),
        ('ComfyUI 本地', ImageBackendKind.comfyUi, 'http://127.0.0.1:8188'),
        ('OpenAI 兼容', ImageBackendKind.openAi, 'https://api.openai.com/v1'),
      ];

  Future<void> _openEditor(
    BuildContext context,
    ImageConnectionVm initial,
  ) {
    final dirty = VelaDirtyTracker();
    return showVelaModal<void>(
      context: context,
      title: initial.id.isEmpty ? '新建生图连接' : '编辑生图连接',
      isDirty: () => dirty.isDirty,
      builder: (modalCtx) => _ImageConnectionFormModal(
        initial: initial,
        dirtyTracker: dirty,
        onSave: (conn, secret) async {
          final saved = await settingsController.saveImageConnection(
            conn,
            secretPlaintext: secret,
          );
          if (saved != null && modalCtx.mounted) {
            dirty.markClean();
            Navigator.of(modalCtx).pop();
          }
          return saved != null;
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return ListenableBuilder(
      listenable: settingsController,
      builder: (context, _) {
        final conns = settingsController.imageConnections;
        return ListView(
          key: const Key('vela_image_connections_drawer'),
          padding: const EdgeInsets.all(18),
          children: <Widget>[
            Text(
              '快速新建连接',
              style: VelaTypography.ui(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: p.labelInk,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _quickPresets.map((preset) {
                return VelaPillButton(
                  label: '+ ${preset.$1}',
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.secondary,
                  onPressed: () => _openEditor(
                    context,
                    ImageConnectionVm(
                      id: '',
                      name: preset.$1,
                      backendType: preset.$2,
                      endpoint: preset.$3,
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
            const SizedBox(height: 16),
            if (conns.isEmpty)
              const VelaEmptyState(
                icon: Icons.cable_rounded,
                title: '暂无生图连接',
              )
            else
              ...conns.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: p.activeTileBg,
                      borderRadius: VelaRadius.mdAll,
                      border: Border.all(color: p.fieldBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: <Widget>[
                                  Text(
                                    c.name,
                                    style: VelaTypography.ui(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: p.ink,
                                    ),
                                  ),
                                  VelaStatusBadge(
                                    label: c.backendType.shortTag,
                                    tone: VelaBadgeTone.entity,
                                  ),
                                  if (c.hasSecret)
                                    const VelaStatusBadge(
                                      label: '凭据已存',
                                      tone: VelaBadgeTone.success,
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '编辑连接',
                              onPressed: () => _openEditor(context, c),
                              icon: Icon(
                                Icons.edit_outlined,
                                size: 16,
                                color: p.labelInk,
                              ),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(30, 30),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                            IconButton(
                              key: Key('vela_delete_image_conn_${c.id}'),
                              tooltip: '删除连接',
                              onPressed: () async {
                                final confirmed = await showVelaConfirmModal(
                                  context: context,
                                  title: '删除生图连接？',
                                  message: '将永久删除连接「${c.name}」及其凭据绑定，此操作不可撤销。',
                                  confirmLabel: '确认删除',
                                  isDanger: true,
                                );
                                if (!confirmed) return;
                                await settingsController.deleteImageConnection(
                                  c.id,
                                );
                              },
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                                color: p.mutedInk,
                              ),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(30, 30),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          c.endpoint,
                          style: VelaTypography.mono(
                            fontSize: 11.5,
                            color: p.mutedInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ImageConnectionFormModal extends StatefulWidget {
  const _ImageConnectionFormModal({
    required this.initial,
    required this.onSave,
    required this.onCancel,
    this.dirtyTracker,
  });

  final ImageConnectionVm initial;
  final Future<bool> Function(
    ImageConnectionVm conn,
    String? secretPlaintext,
  )
  onSave;
  final VoidCallback onCancel;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_ImageConnectionFormModal> createState() =>
      _ImageConnectionFormModalState();
}

class _ImageConnectionFormModalState extends State<_ImageConnectionFormModal> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _authHeaderCtrl;
  late final TextEditingController _timeoutCtrl;
  final TextEditingController _secretCtrl = TextEditingController();
  late ImageBackendKind _backendType;
  late bool _autoAppendPath;
  bool _saving = false;
  String? _saveError;

  bool get _secretBindingInvalidated {
    if (widget.initial.id.isEmpty || !widget.initial.hasSecret) return false;
    return _backendType != widget.initial.backendType ||
        hasEndpointOriginChanged(widget.initial.endpoint, _endpointCtrl.text);
  }

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _backendType.name,
    _endpointCtrl.text,
    _authHeaderCtrl.text,
    _timeoutCtrl.text,
    _secretCtrl.text,
    _autoAppendPath,
  ]);

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _nameCtrl = TextEditingController(text: i.name);
    _endpointCtrl = TextEditingController(text: i.endpoint);
    _authHeaderCtrl = TextEditingController(text: i.authHeaderName ?? '');
    _timeoutCtrl = TextEditingController(text: '${i.timeoutMs}');
    _backendType = i.backendType;
    _autoAppendPath = i.autoAppendPath;
    widget.dirtyTracker?.bindSnapshot(_currentSnapshot);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _endpointCtrl.dispose();
    _authHeaderCtrl.dispose();
    _timeoutCtrl.dispose();
    _secretCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final savingSnapshot = widget.dirtyTracker?.captureSnapshot() ?? '';
      final rawSecret = _secretCtrl.text;
      final clearOldSecret = _secretBindingInvalidated && rawSecret.isEmpty;
      final timeout =
          int.tryParse(_timeoutCtrl.text.trim()) ?? widget.initial.timeoutMs;
      final ok = await widget.onSave(
        widget.initial.copyWith(
          name: name,
          backendType: _backendType,
          endpoint: _endpointCtrl.text.trim(),
          autoAppendPath: _autoAppendPath,
          authHeaderName: _authHeaderCtrl.text.trim(),
          clearAuthHeaderName: _authHeaderCtrl.text.trim().isEmpty,
          hasSecret: rawSecret.isNotEmpty
              ? true
              : (clearOldSecret ? false : widget.initial.hasSecret),
          secretMask: rawSecret.isNotEmpty
              ? '系统凭据已存'
              : (clearOldSecret ? '' : widget.initial.secretMask),
          timeoutMs: timeout.clamp(5000, 600000),
        ),
        rawSecret.isEmpty ? null : rawSecret,
      );
      if (ok) {
        widget.dirtyTracker?.commitSnapshot(savingSnapshot);
      } else if (mounted) {
        setState(() => _saveError = '保存连接失败，已保留当前输入，请检查地址与参数后重试。');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _saveError = '保存连接失败：$error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AbsorbPointer(
          absorbing: _saving,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AtelierTextField(
                fieldKey: const Key('vela_conn_name_field'),
                label: '连接名称',
                controller: _nameCtrl,
                hintText: '例如：拼车 / NovelAI 官方',
              ),
        const SizedBox(height: 12),
        AtelierDropdownField<ImageBackendKind>(
          fieldKey: const Key('vela_conn_backend_dropdown'),
          label: '后端类型',
          value: _backendType,
          items: ImageBackendKind.values
              .map(
                (b) => DropdownMenuItem<ImageBackendKind>(
                  value: b,
                  child: Text(b.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _backendType = v);
            }
          },
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_conn_endpoint_field'),
          label: '接口地址 (Endpoint)',
          controller: _endpointCtrl,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_conn_secret_field'),
          label: _secretBindingInvalidated
              ? 'API Token / 密钥（后端或主机已变更，请重新填写新密钥）'
              : (widget.initial.hasSecret
                    ? 'API Token / 密钥（已存入密钥库，留空不改）'
                    : 'API Token / 密钥（写入系统密钥库，本地 ComfyUI 可留空）'),
          controller: _secretCtrl,
          obscureText: true,
          onChanged: (_) => setState(() {}),
        ),
        if (_secretBindingInvalidated && _secretCtrl.text.isEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Container(
            key: const Key('vela_conn_secret_rebind_notice'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: p.activeTileBg,
              borderRadius: VelaRadius.smAll,
              border: Border.all(color: p.amber.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.key_off_rounded, size: 15, color: p.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已更改后端类型或接口主机，保存时将自动解除原密钥绑定，请填写新服务密钥。',
                    style: VelaTypography.ui(fontSize: 11.5, color: p.labelInk),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_saveError != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _saveError!,
            key: const Key('vela_conn_save_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 10),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              label: '自定义认证头（可选）',
              controller: _authHeaderCtrl,
              hintText: '默认 Authorization',
            ),
            AtelierTextField(
              label: '超时 (ms)',
              controller: _timeoutCtrl,
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          title: '自动拼接官方路径 (autoAppendPath)',
          value: _autoAppendPath,
          onChanged: (v) {
            setState(() => _autoAppendPath = v);
          },
        ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              onPressed: _saving ? null : widget.onCancel,
              child: Text(
                '取消',
                style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
              ),
            ),
            const SizedBox(width: 10),
            AtelierGoldActionButton(
              key: const Key('vela_conn_save_btn'),
              label: '保存连接',
              loading: _saving,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

/// 生图与语音全局行为设置编辑器（`MediaSettings`）。
class _MediaSettingsEditor extends StatefulWidget {
  const _MediaSettingsEditor({
    required this.settings,
    required this.onSave,
  });

  final MediaSettingsVm settings;
  final Future<void> Function(MediaSettingsVm next) onSave;

  @override
  State<_MediaSettingsEditor> createState() => _MediaSettingsEditorState();
}

class _MediaSettingsEditorState extends State<_MediaSettingsEditor> {
  late final TextEditingController _contextMsgsCtrl;
  late final TextEditingController _autoSelectMaxCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _rateCtrl;
  late final TextEditingController _directorRulesCtrl;
  late bool _autoGenerateAfterPrompt;
  late TtsScriptModeVm _ttsScriptMode;
  late bool _ttsAutoContinueNextFloor;
  bool _saving = false;

  static const List<double> _ratePresets = <double>[
    0.85,
    1.0,
    1.15,
    1.25,
    1.5,
  ];

  @override
  void initState() {
    super.initState();
    _syncFromWidget(widget.settings, initial: true);
  }

  @override
  void didUpdateWidget(_MediaSettingsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.settings;
    if (old != widget.settings &&
        _contextMsgsCtrl.text == '${old.contextPreviousMessages}' &&
        _autoSelectMaxCtrl.text == '${old.autoSelectMaxSentences}' &&
        _intervalCtrl.text == _fmt(old.imageRequestIntervalSec) &&
        _rateCtrl.text == _fmt(old.ttsPlaybackRate) &&
        _directorRulesCtrl.text == old.ttsDirectorExtraRules &&
        _autoGenerateAfterPrompt == old.autoGenerateAfterPrompt &&
        _ttsScriptMode == old.ttsScriptMode &&
        _ttsAutoContinueNextFloor == old.ttsAutoContinueNextFloor) {
      _syncFromWidget(widget.settings, initial: false);
    }
  }

  void _syncFromWidget(MediaSettingsVm s, {required bool initial}) {
    if (initial) {
      _contextMsgsCtrl = TextEditingController(
        text: '${s.contextPreviousMessages}',
      );
      _autoSelectMaxCtrl = TextEditingController(
        text: '${s.autoSelectMaxSentences}',
      );
      _intervalCtrl = TextEditingController(
        text: _fmt(s.imageRequestIntervalSec),
      );
      _rateCtrl = TextEditingController(text: _fmt(s.ttsPlaybackRate));
      _directorRulesCtrl = TextEditingController(text: s.ttsDirectorExtraRules);
    } else {
      _contextMsgsCtrl.text = '${s.contextPreviousMessages}';
      _autoSelectMaxCtrl.text = '${s.autoSelectMaxSentences}';
      _intervalCtrl.text = _fmt(s.imageRequestIntervalSec);
      _rateCtrl.text = _fmt(s.ttsPlaybackRate);
      _directorRulesCtrl.text = s.ttsDirectorExtraRules;
    }
    _autoGenerateAfterPrompt = s.autoGenerateAfterPrompt;
    _ttsScriptMode = s.ttsScriptMode;
    _ttsAutoContinueNextFloor = s.ttsAutoContinueNextFloor;
  }

  static String _fmt(double v) => v == v.roundToDouble()
      ? v.round().toString()
      : v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  @override
  void dispose() {
    _contextMsgsCtrl.dispose();
    _autoSelectMaxCtrl.dispose();
    _intervalCtrl.dispose();
    _rateCtrl.dispose();
    _directorRulesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final ctxMsgs =
          (int.tryParse(_contextMsgsCtrl.text.trim()) ?? 3).clamp(0, 20);
      final maxSent =
          (int.tryParse(_autoSelectMaxCtrl.text.trim()) ?? 2).clamp(1, 8);
      final interval =
          (double.tryParse(_intervalCtrl.text.trim()) ?? 0.0).clamp(0.0, 30.0);
      final rate =
          (double.tryParse(_rateCtrl.text.trim()) ?? 1.0).clamp(0.5, 2.5);
      await widget.onSave(
        MediaSettingsVm(
          contextPreviousMessages: ctxMsgs,
          autoSelectMaxSentences: maxSent,
          autoGenerateAfterPrompt: _autoGenerateAfterPrompt,
          imageRequestIntervalSec: interval,
          ttsScriptMode: _ttsScriptMode,
          ttsAutoContinueNextFloor: _ttsAutoContinueNextFloor,
          ttsPlaybackRate: rate,
          ttsDirectorExtraRules: _directorRulesCtrl.text.trim(),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final currentRate = double.tryParse(_rateCtrl.text.trim()) ?? 1.0;

    return Column(
      key: const Key('vela_media_settings_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: AtelierTextField(
                fieldKey: const Key('vela_ms_context_msgs'),
                label: '前文参考楼数',
                controller: _contextMsgsCtrl,
                helperText: '默认 3 楼',
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AtelierTextField(
                fieldKey: const Key('vela_ms_auto_select_max'),
                label: '自动挑句上限',
                controller: _autoSelectMaxCtrl,
                helperText: '默认 2 句',
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_ms_interval_sec'),
          label: '连图请求间隔（秒）',
          controller: _intervalCtrl,
          helperText: '0 表示无额外等待，拼车限流时可设 1 ~ 3 秒',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          switchKey: const Key('vela_ms_auto_gen_switch'),
          title: '写词完成后自动连生图片',
          subtitle: '关闭时先出提示词草稿，确认后再触发出图',
          value: _autoGenerateAfterPrompt,
          onChanged: (v) => setState(() => _autoGenerateAfterPrompt = v),
        ),
        const SizedBox(height: 10),
        Divider(height: 1, color: p.divider),
        const SizedBox(height: 12),
        AtelierDropdownField<TtsScriptModeVm>(
          fieldKey: const Key('vela_ms_tts_script_mode'),
          label: '语音切句与导演模式',
          value: _ttsScriptMode,
          items: TtsScriptModeVm.values
              .map(
                (m) => DropdownMenuItem<TtsScriptModeVm>(
                  value: m,
                  child: Text(
                    m.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) setState(() => _ttsScriptMode = v);
          },
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_ms_playback_rate'),
          label: '默认朗读倍速 (0.5x ~ 2.5x)',
          controller: _rateCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _ratePresets.map((r) {
            final active = (currentRate - r).abs() < 0.01;
            return VelaPillButton(
              key: Key('vela_ms_rate_${_fmt(r)}'),
              label: '${_fmt(r)}x',
              size: VelaButtonSize.sm,
              variant:
                  active ? VelaButtonVariant.gold : VelaButtonVariant.secondary,
              onPressed: () => setState(() => _rateCtrl.text = _fmt(r)),
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          switchKey: const Key('vela_ms_auto_continue_switch'),
          title: '跨楼自动连播下一段',
          subtitle: '播完本楼自动顺延至下一楼，舞台迷你播控条实时同步',
          value: _ttsAutoContinueNextFloor,
          onChanged: (v) => setState(() => _ttsAutoContinueNextFloor = v),
        ),
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_ms_director_rules'),
          label: '语音导演附加规则 (ttsDirectorExtraRules)',
          controller: _directorRulesCtrl,
          minLines: 2,
          maxLines: 4,
          hintText: '可选补充要求，如「旁白保持沉稳克制，角色情绪转折处适当留气口」',
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: AtelierGoldActionButton(
            key: const Key('vela_media_settings_save_btn'),
            label: '保存行为设置',
            loading: _saving,
            onPressed: _submit,
          ),
        ),
      ],
    );
  }
}
