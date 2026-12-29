import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'authoring_fields.dart';

/// 资源库 · 世界分区：世界基调 `premise`、确定性历法、初始实体/事实/线索。
class WorldsSection extends StatelessWidget {
  const WorldsSection({
    super.key,
    required this.libraryController,
    this.compactMobile = false,
  });

  final LibraryController libraryController;
  final bool compactMobile;

  Future<void> _createNewWorld() async {
    if (!await libraryController.confirmLeaveEditor()) return;
    await libraryController.createNewWorld();
  }

  @override
  Widget build(BuildContext context) {
    final worlds = libraryController.filteredWorlds;
    final allWorlds = libraryController.worlds;
    final selectedId = libraryController.activeWorldId;
    final activeWorld = libraryController.resolveEditorItem(
      allWorlds.where((w) => w.id == selectedId).firstOrNull,
      worlds.firstOrNull,
    );

    return PersonalSection(
      library: libraryController,
      builder: (context, constraints, draftFor) {
        final isWide = constraints.maxWidth >= 820;
        final listPane = _WorldListPane(
          worlds: worlds,
          selectedId: activeWorld?.id,
          libraryController: libraryController,
          compactMobile: compactMobile,
          onOpenNarrow: isWide
              ? null
              : (w) {
                  final draft = draftFor(w.world.toJson());
                  showVelaSideSheet<void>(
                    context: context,
                    title: w.name,
                    subtitle: w.calendarLabel,
                    width: 500,
                    isDirty: () => draft.dirty.isDirty,
                    builder: (_) => _WorldDetailEditor(
                      key: ValueKey<String>(w.id),
                      libraryController: libraryController,
                      draft: draft,
                    ),
                  ).then((_) {
                    if (draft.dirty.isDirty) draft.discard();
                  });
                },
        );

        if (!isWide) return listPane;

        return Row(
          children: <Widget>[
            SizedBox(width: 300, child: listPane),
            const VelaHairlineDivider(axis: Axis.vertical),
            Expanded(
              child: activeWorld == null
                  ? VelaEmptyState(
                      icon: Icons.public_outlined,
                      title: '暂无匹配世界蓝本',
                      action: VelaPillButton(
                        label: '新建世界',
                        icon: Icons.add_rounded,
                        variant: VelaButtonVariant.primary,
                        onPressed: () => unawaited(_createNewWorld()),
                      ),
                    )
                  : _WorldDetailEditor(
                      key: ValueKey<String>(activeWorld.id),
                      draft: draftFor(activeWorld.world.toJson()),
                      libraryController: libraryController,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _WorldListPane extends StatelessWidget {
  const _WorldListPane({
    required this.worlds,
    required this.selectedId,
    required this.libraryController,
    required this.onOpenNarrow,
    this.compactMobile = false,
  });

  final List<WorldVm> worlds;
  final String? selectedId;
  final LibraryController libraryController;
  final ValueChanged<WorldVm>? onOpenNarrow;
  final bool compactMobile;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final batch = libraryController.batchMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: compactMobile
              ? const EdgeInsets.fromLTRB(16, 8, 16, 4)
              : const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: <Widget>[
              Text(
                '共 ${worlds.length} 个世界蓝本',
                style: VelaTypography.tabular(
                  fontSize: 12,
                  color: theme.inkSoft,
                ),
              ),
              if (!compactMobile) ...<Widget>[
                const Spacer(),
                VelaPillButton(
                  key: const Key('vela_lib_new_world'),
                  label: '新建世界',
                  icon: Icons.add_rounded,
                  variant: VelaButtonVariant.gold,
                  size: VelaButtonSize.sm,
                  onPressed: () => unawaited(() async {
                    if (await libraryController.confirmLeaveEditor()) {
                      await libraryController.createNewWorld();
                    }
                  }()),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
            itemCount: worlds.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final world = worlds[idx];
              final selected = batch
                  ? libraryController.selectedIds.contains(world.id)
                  : world.id == selectedId;
              return VelaPaperCard(
                key: Key('vela_lib_world_card_${world.id}'),
                padding: const EdgeInsets.all(13),
                borderRadius: VelaRadius.md,
                highlighted: selected,
                onTap: () {
                  if (batch) {
                    libraryController.toggleSelectItem(world.id);
                  } else if (onOpenNarrow != null) {
                    unawaited(() async {
                      if (world.id != selectedId &&
                          !await libraryController.confirmLeaveEditor()) {
                        return;
                      }
                      if (!context.mounted) return;
                      libraryController.selectWorld(world.id);
                      onOpenNarrow!.call(world);
                    }());
                  } else if (world.id != selectedId) {
                    unawaited(() async {
                      if (await libraryController.confirmLeaveEditor()) {
                        libraryController.selectWorld(world.id);
                      }
                    }());
                  }
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        if (batch) ...<Widget>[
                          Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 17,
                            color: selected ? theme.terracotta : theme.inkFaint,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            world.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.editorialTitle(
                              fontSize: 15,
                              color: theme.ink,
                            ),
                          ),
                        ),
                        VelaStatusBadge(
                          label: world.group.isEmpty
                              ? VelaL10n.library.ungrouped
                              : world.group,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      world.calendarLabel,
                      style: VelaTypography.ui(
                        fontSize: 11.5,
                        color: theme.teaGold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      world.premise,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: 12,
                        color: theme.inkSoft,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _WorldDetailEditor extends StatelessWidget {
  const _WorldDetailEditor({
    super.key,
    required this.draft,
    required this.libraryController,
  });
  final PersonalDraft draft;
  final LibraryController libraryController;
  @override
  Widget build(BuildContext context) => PersonalEditor(
    draft: draft,
    saveKey: const Key('vela_world_save_btn'),
    save: (data) => libraryController.saveWorld(WorldVm(World.fromJson(data))),
    builder: (f) => worldFields(f, personal: true),
  );
}
