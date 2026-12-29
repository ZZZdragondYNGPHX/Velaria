import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import 'characters_section.dart';
import 'media_section.dart';
import 'styles_skills_section.dart';
import 'worlds_section.dart';
import 'library_shelves.dart';

/// 书架、身份、个人素材与回收站。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.libraryController,
    required this.stageController,
    required this.onJumpToStorageCleanup,
    this.settingsController,
    this.mobileLeadingActions = const <Widget>[],
  });

  final LibraryController libraryController;
  final StageSessionController stageController;
  final VoidCallback onJumpToStorageCleanup;
  final SettingsController? settingsController;
  final List<Widget> mobileLeadingActions;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final TextEditingController _searchController = TextEditingController();
  bool _mobileSearchOpen = false;
  bool _batchBusy = false;

  @override
  void initState() {
    super.initState();
    widget.libraryController.addListener(_syncSearchText);
  }

  @override
  void dispose() {
    widget.libraryController.removeListener(_syncSearchText);
    _searchController.dispose();
    super.dispose();
  }

  void _syncSearchText() {
    final q = widget.libraryController.searchQuery;
    if (_searchController.text != q) {
      _searchController.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
  }

  Future<void> _switchSection(
    LibraryController lib,
    LibrarySection next, {
    bool withHaptic = false,
  }) async {
    if (next == lib.section) return;
    if (!await lib.confirmLeaveEditor()) return;
    if (!mounted) return;
    if (withHaptic) VelaHaptics.selection();
    lib.setSection(next);
  }

  Future<void> _batch(Future<void> Function() action) async {
    if (_batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) widget.libraryController.shell.showNotice('批量操作失败 · $e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _openMoveGroupModal() {
    final existing = widget.libraryController.availableGroups
        .where((g) => g != '全部')
        .toList(growable: false);

    return showVelaModal<void>(
      context: context,
      title: VelaL10n.library.moveToGroup,
      subtitle: '已选 ${widget.libraryController.selectedIds.length} 项',
      builder: (modalCtx) => _MoveGroupModalBody(
        existingGroups: existing,
        onConfirm: (group) {
          Navigator.of(modalCtx).maybePop();
          _batch(() => widget.libraryController.batchMoveToGroup(group));
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  Future<void> _handleBatchSafeDelete(LibraryController lib) async {
    final selectedCount = lib.selectedIds.length;
    if (selectedCount == 0 || lib.isDeletingMedia) return;
    if (lib.section == LibrarySection.media) {
      final confirmed = await showVelaConfirmModal(
        context: context,
        title: '删除已选媒体？',
        message:
            '将删除所选 $selectedCount 项图片或音频记录（对应剧情段落中的该项插画或配音也会移除；角色头像与参考图原文件不受影响）。',
        confirmLabel: '确认删除',
        isDanger: true,
      );
      if (!confirmed || !mounted) return;
    }
    final editing = switch (lib.section) {
      LibrarySection.characters => lib.activeCharacterId,
      LibrarySection.worlds => lib.activeWorldId,
      LibrarySection.stylesAndSkills =>
        lib.stylesTabIsSkill ? lib.activeSkillId : lib.activeStyleId,
      _ => null,
    };
    if (lib.selectedIds.contains(editing) && !await lib.confirmLeaveEditor()) {
      return;
    }
    if (mounted) await _batch(lib.batchSafeDelete);
  }

  Widget _buildMobilePrimaryAction(
    BuildContext context,
    VelaTheme theme,
    LibraryController lib,
  ) {
    if (lib.section == LibrarySection.media) {
      return Padding(
        padding: const EdgeInsets.only(left: 2, right: 4),
        child: VelaPillButton(
          key: const Key('vela_media_storage_cleanup_btn'),
          label: '清理',
          icon: Icons.cleaning_services_outlined,
          variant: VelaButtonVariant.gold,
          size: VelaButtonSize.sm,
          onPressed: widget.onJumpToStorageCleanup,
        ),
      );
    }

    if (!materials.containsKey(lib.section)) return const SizedBox.shrink();
    final (Key key, VoidCallback onTap) = switch (lib.section) {
      LibrarySection.characters => (
        const Key('vela_lib_new_character'),
        () => unawaited(() async {
          if (await lib.confirmLeaveEditor()) {
            await lib.createNewCharacter();
          }
        }()),
      ),
      LibrarySection.worlds => (
        const Key('vela_lib_new_world'),
        () => unawaited(() async {
          if (await lib.confirmLeaveEditor()) {
            await lib.createNewWorld();
          }
        }()),
      ),
      LibrarySection.stylesAndSkills => (
        const Key('vela_lib_new_style_or_skill'),
        () => unawaited(StylesSkillsSection.createNewItem(context, lib)),
      ),
      _ => (
        const Key('vela_media_storage_cleanup_btn'),
        widget.onJumpToStorageCleanup,
      ),
    };

    return Padding(
      padding: const EdgeInsets.only(left: 2, right: 4),
      child: VelaPillButton(
        key: key,
        label: '新建',
        icon: Icons.add_rounded,
        variant: VelaButtonVariant.gold,
        size: VelaButtonSize.sm,
        onPressed: onTap,
      ),
    );
  }

  static const materials = {
    LibrarySection.characters: '演员',
    LibrarySection.worlds: '世界',
    LibrarySection.stylesAndSkills: '风格与技艺',
    LibrarySection.media: '图片与音频',
  };
  static const tabs = {
    LibrarySection.scenarios: '剧本',
    LibrarySection.profiles: '我的身份',
    LibrarySection.characters: '素材库',
    LibrarySection.trash: '回收站',
  };
  LibrarySection lastMaterial = LibrarySection.characters;

  Widget navigation(LibraryController lib, bool mobile, {bool sub = false}) {
    final theme = VelaTheme.of(context);
    final options = sub ? materials : tabs;
    final current = !sub && materials.containsKey(lib.section)
        ? LibrarySection.characters
        : lib.section;
    void select(LibrarySection section) {
      if (materials.containsKey(lib.section)) lastMaterial = lib.section;
      _switchSection(
        lib,
        !sub && section == LibrarySection.characters ? lastMaterial : section,
        withHaptic: mobile,
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: mobile || sub
          ? Row(
              children: [
                for (final item in options.entries)
                  Semantics(
                    selected: item.key == current,
                    button: true,
                    child: InkWell(
                      key: Key(
                        'vela_lib_tab_${item.value == '素材库' ? 'materials' : item.key.name}',
                      ),
                      onTap: () => select(item.key),
                      child: Container(
                        height: 38,
                        padding: EdgeInsets.symmetric(
                          horizontal: sub ? 10 : 14,
                        ),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: item.key == current
                                  ? theme.terracotta
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Text(
                          item.value,
                          style: VelaTypography.ui(
                            fontSize: sub ? 13 : 14,
                            fontWeight: item.key == current
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: item.key == current
                                ? theme.ink
                                : theme.inkSoft,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            )
          : VelaSegmentedSwitch<LibrarySection>(
              value: current,
              onChanged: select,
              options: [
                for (final item in options.entries)
                  VelaSegmentOption(value: item.key, label: item.value),
              ],
            ),
    );
  }

  Widget header(LibraryController lib, bool mobile) {
    final theme = VelaTheme.of(context);
    final groups = lib.availableGroups;
    final material = materials.containsKey(lib.section);
    final organize = material || lib.section == LibrarySection.scenarios;
    final searching = _mobileSearchOpen || lib.searchQuery.isNotEmpty;
    final count = lib.selectedIds.length;
    final search = SizedBox(
      height: 36,
      width: mobile ? double.infinity : 204,
      child: TextField(
        key: const Key('vela_lib_search_field'),
        controller: _searchController,
        autofocus: mobile && _mobileSearchOpen,
        onChanged: lib.setSearchQuery,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索当前分区',
          prefixIcon: const Icon(Icons.search, size: 16),
          contentPadding: const EdgeInsets.symmetric(vertical: 6),
          suffixIcon: lib.searchQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => lib.setSearchQuery(''),
                ),
        ),
      ),
    );
    final batch = IconButton(
      key: const Key('vela_lib_batch_toggle'),
      tooltip: lib.batchMode ? '完成整理' : '批量整理',
      onPressed: lib.toggleBatchMode,
      icon: Icon(
        lib.batchMode ? Icons.check_rounded : Icons.checklist_rounded,
        size: 20,
      ),
    );
    return Material(
      color: theme.surface,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: mobile ? 8 : 16,
          vertical: mobile ? 2 : 8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (mobile) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '资源库',
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.editorialTitle(
                        fontSize: 18,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  ...widget.mobileLeadingActions,
                  if (organize) ...[
                    IconButton(
                      key: const Key('vela_lib_mobile_search_toggle'),
                      tooltip: '搜索',
                      icon: Icon(
                        searching ? Icons.search_off : Icons.search,
                        size: 20,
                      ),
                      onPressed: () => setState(() {
                        _mobileSearchOpen = !searching;
                        if (searching) lib.setSearchQuery('');
                      }),
                    ),
                    batch,
                    if (material)
                      _buildMobilePrimaryAction(context, theme, lib),
                  ],
                ],
              ),
              if (organize && searching) search,
              navigation(lib, true),
            ] else
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  navigation(lib, false),
                  if (organize)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [search, batch],
                    ),
                ],
              ),
            if (material) navigation(lib, mobile, sub: true),
            if (groups.length > 2 ||
                groups.length == 2 && groups[1] != '未分组' ||
                lib.selectedGroup != '全部')
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final g in groups)
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 4),
                        child: VelaPillButton(
                          key: Key('vela_lib_group_$g'),
                          label: g,
                          size: VelaButtonSize.sm,
                          variant: g == lib.selectedGroup
                              ? VelaButtonVariant.gold
                              : VelaButtonVariant.ghost,
                          onPressed: () => lib.setGroup(g),
                        ),
                      ),
                  ],
                ),
              ),
            if (lib.batchMode)
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  VelaStatusBadge(
                    key: const Key('vela_lib_batch_count'),
                    label: '已选 $count 项',
                    tone: VelaBadgeTone.terracotta,
                  ),
                  VelaPillButton(
                    key: const Key('vela_lib_batch_move'),
                    label: VelaL10n.library.moveToGroup,
                    size: VelaButtonSize.sm,
                    onPressed: count == 0 || _batchBusy
                        ? null
                        : _openMoveGroupModal,
                  ),
                  VelaPillButton(
                    key: const Key('vela_lib_batch_delete'),
                    label: lib.section == LibrarySection.media
                        ? VelaL10n.library.safeDelete
                        : '移入回收站',
                    variant: VelaButtonVariant.danger,
                    size: VelaButtonSize.sm,
                    onPressed: count == 0 || _batchBusy || lib.isDeletingMedia
                        ? null
                        : () => _handleBatchSafeDelete(lib),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.libraryController;
    final isMobile = VelaRailShell.isNarrowOf(context);
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        return Column(
          key: const Key('vela_library_page'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header(lib, isMobile),
            const VelaHairlineDivider(),
            // 当前分区内容（零重叠 MD3 FadeThrough 顺序转场，严格遵循 reduceMotion 零动效降级）
            Expanded(
              child: AnimatedSwitcher(
                duration: velaDuration(context, VelaMotion.fadeThroughMs),
                reverseDuration: velaDuration(
                  context,
                  VelaMotion.fadeThroughReverseMs,
                ),
                switchInCurve: VelaMotion.fadeThroughInCurve,
                switchOutCurve: VelaMotion.fadeThroughOutCurve,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    for (final child in previousChildren)
                      IgnorePointer(child: child),
                    ?currentChild,
                  ],
                ),
                transitionBuilder: (child, animation) {
                  if (velaReduceMotion(context)) return child;
                  return VelaMotion.guardTransparentPointer(
                    animation: animation,
                    child: FadeTransition(opacity: animation, child: child),
                  );
                },
                child: switch (lib.section) {
                  LibrarySection.scenarios => ScenarioShelf(
                    lib,
                    widget.stageController,
                    widget.settingsController,
                  ),
                  LibrarySection.profiles => ProfileShelf(lib),
                  LibrarySection.trash => TrashShelf(
                    lib,
                    widget.stageController,
                  ),
                  LibrarySection.characters => CharactersSection(
                    key: const ValueKey<LibrarySection>(
                      LibrarySection.characters,
                    ),
                    libraryController: lib,
                    stageController: widget.stageController,
                    settingsController: widget.settingsController,
                    compactMobile: isMobile,
                  ),
                  LibrarySection.worlds => WorldsSection(
                    key: const ValueKey<LibrarySection>(LibrarySection.worlds),
                    libraryController: lib,
                    compactMobile: isMobile,
                  ),
                  LibrarySection.stylesAndSkills => StylesSkillsSection(
                    key: const ValueKey<LibrarySection>(
                      LibrarySection.stylesAndSkills,
                    ),
                    libraryController: lib,
                    compactMobile: isMobile,
                  ),
                  LibrarySection.media => MediaSection(
                    key: const ValueKey<LibrarySection>(LibrarySection.media),
                    libraryController: lib,
                    settingsController: widget.settingsController,
                    onJumpToStorageCleanup: widget.onJumpToStorageCleanup,
                    compactMobile: isMobile,
                  ),
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MoveGroupModalBody extends StatefulWidget {
  const _MoveGroupModalBody({
    required this.existingGroups,
    required this.onConfirm,
    required this.onCancel,
  });

  final List<String> existingGroups;
  final ValueChanged<String> onConfirm;
  final VoidCallback onCancel;

  @override
  State<_MoveGroupModalBody> createState() => _MoveGroupModalBodyState();
}

class _MoveGroupModalBodyState extends State<_MoveGroupModalBody> {
  final TextEditingController _groupCtrl = TextEditingController();

  @override
  void dispose() {
    _groupCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.existingGroups.isNotEmpty) ...<Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: widget.existingGroups
                .map((g) {
                  return VelaPillButton(
                    key: Key('vela_move_group_preset_$g'),
                    label: g,
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.secondary,
                    onPressed: () => widget.onConfirm(g),
                  );
                })
                .toList(growable: false),
          ),
          const SizedBox(height: 14),
        ],
        TextField(
          key: const Key('vela_move_group_input'),
          controller: _groupCtrl,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => widget.onConfirm(_groupCtrl.text),
          decoration: const InputDecoration(
            labelText: '或输入新分组名',
            hintText: '例如：雾港 / 悬疑 / 纯文学',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: widget.onCancel,
            ),
            const SizedBox(width: 8),
            VelaPillButton(
              key: const Key('vela_move_group_confirm'),
              label: VelaL10n.common.confirm,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: () => widget.onConfirm(_groupCtrl.text),
            ),
          ],
        ),
      ],
    );
  }
}
