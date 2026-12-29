import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../stage/backstage_drawer.dart';
import 'authoring_fields.dart';
import 'scenario_files.dart';
import 'scenario_workspace_page.dart';

class ScenarioShelf extends StatefulWidget {
  const ScenarioShelf(this.lib, this.stage, this.settings, {super.key});
  final LibraryController lib;
  final StageSessionController stage;
  final SettingsController? settings;
  @override
  State<ScenarioShelf> createState() => _ScenarioShelfState();
}

class _ScenarioShelfState extends State<ScenarioShelf> {
  LibraryController get lib => widget.lib;
  bool busy = false;

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) feedback(context, '操作失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get _isScenarioShelfVisible =>
      lib.shell.destination == VelaDestination.library &&
      lib.section == LibrarySection.scenarios &&
      ModalRoute.of(context)?.isCurrent != false;

  static List<String> _remoteMediaHosts(List<String> origins) {
    final hosts = <String>[];
    final seen = <String>{};
    for (final raw in origins) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final uri = Uri.tryParse(trimmed);
      final label = (uri != null && uri.host.isNotEmpty)
          ? (uri.hasPort ? '${uri.host}:${uri.port}' : uri.host)
          : trimmed;
      if (seen.add(label)) hosts.add(label);
    }
    return hosts;
  }

  static String _formatMatchUpdatedAt(int ts) {
    if (ts <= 0) return '';
    final millis = ts > 100000000000 ? ts : ts * 1000;
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '${dt.year}-$mm-$dd $hh:$min';
  }

  Future<void> importPack() async {
    final picked = await pickScenarioPackagePath();
    if (picked == null) return;
    try {
      if (!mounted || !_isScenarioShelfVisible) return;
      final preview = await lib.inspectScenarioPackage(picked.path);
      if (!mounted || !_isScenarioShelfVisible) return;
      final matches = preview.existingMatches.isNotEmpty
          ? preview.existingMatches
          : (preview.existingScenarioId != null
                ? <ScenarioPackageMatch>[
                    ScenarioPackageMatch(
                      scenarioId: preview.existingScenarioId!,
                      title: preview.existingTitle ?? '',
                      version: preview.existingVersion ?? '',
                    ),
                  ]
                : const <ScenarioPackageMatch>[]);
      final isExisting = matches.isNotEmpty;
      final hasMultipleMatches = matches.length > 1;
      String? selectedTargetId = isExisting ? matches.first.scenarioId : null;
      final displayTitle = preview.title.trim().isEmpty
          ? '未命名剧本'
          : preview.title.trim();
      final matchSignatures = <(String, String), int>{};
      if (hasMultipleMatches) {
        for (final match in matches) {
          final title = match.title.trim().isEmpty
              ? displayTitle
              : match.title.trim();
          final subtitle = [
            if (match.version.trim().isNotEmpty) 'v${match.version.trim()}',
            if (match.updatedAt > 0)
              '更新于 ${_formatMatchUpdatedAt(match.updatedAt)}',
          ].join(' · ');
          final sig = (title, subtitle);
          matchSignatures[sig] = (matchSignatures[sig] ?? 0) + 1;
        }
      }
      final assetBadge = preview.totalAssetBytes > 0
          ? '资产 ${preview.assetCount} 项 · ${formatPackageBytes(preview.totalAssetBytes)}'
          : '资产 ${preview.assetCount} 项';
      final choice = await showVelaModal<
        ({ScenarioImportMode mode, String? targetScenarioId})
      >(
        context: context,
        title: isExisting ? '已有同作品剧本' : '导入剧本',
        builder: (ctx) {
          final theme = VelaTheme.of(ctx);
          return StatefulBuilder(
            builder: (ctx, setModalState) => VelaPaperCard(
              key: const Key('scenario_import_preview'),
              child: stackFields([
                VelaSectionTitle(
                  title: displayTitle,
                  subtitle: preview.version.trim().isEmpty
                      ? null
                      : 'v${preview.version.trim()}',
                ),
                if (preview.summary.trim().isNotEmpty)
                  Text(
                    preview.summary.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 13,
                      height: 1.5,
                      color: theme.inkSoft,
                    ),
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (preview.hasUi)
                      const VelaStatusBadge(
                        label: '自定义界面',
                        tone: VelaBadgeTone.gold,
                      ),
                    if (preview.scriptCount > 0 || preview.hasScripts)
                      VelaStatusBadge(
                        label: preview.scriptCount > 0
                            ? '脚本 ${preview.scriptCount} 个'
                            : '含脚本',
                        tone: VelaBadgeTone.gold,
                      ),
                    if (preview.dataAssetCount > 0)
                      VelaStatusBadge(
                        label: '数据表 ${preview.dataAssetCount} 份',
                      ),
                    VelaStatusBadge(label: assetBadge),
                  ],
                ),
                if (preview.hasScripts)
                  Text(
                    '含本局专属脚本，仅在关闭安全模式时运行',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: theme.teaGold,
                    ),
                  ),
                if (preview.mediaOrigins.isNotEmpty)
                  Container(
                    key: const Key('scenario_import_media_origins'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: theme.surfaceAlt,
                      borderRadius: VelaRadius.smAll,
                      border: Border.all(color: theme.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '外部图床 · ${_remoteMediaHosts(preview.mediaOrigins).join('、')}',
                          style: VelaTypography.ui(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: theme.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '按需缓存在本机独立目录，不进存档与同步',
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            color: theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (isExisting && !hasMultipleMatches)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.surfaceAlt,
                      borderRadius: VelaRadius.smAll,
                      border: Border.all(color: theme.border),
                    ),
                    child: Text(
                      '本地已有「${matches.first.title.trim().isEmpty ? displayTitle : matches.first.title.trim()}」'
                      '${matches.first.version.trim().isEmpty ? '' : ' v${matches.first.version.trim()}'}'
                      ' → ${preview.version.trim().isEmpty ? '新版' : 'v${preview.version.trim()}'}',
                      style: VelaTypography.ui(fontSize: 12.5, color: theme.ink),
                    ),
                  )
                else if (hasMultipleMatches)
                  Column(
                    key: const Key('scenario_import_target_picker'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '本地存在 ${matches.length} 个同作品副本，请选择原地升级目标：',
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: theme.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final match in matches)
                        Builder(
                          builder: (ctx) {
                            final matchTitle = match.title.trim().isEmpty
                                ? displayTitle
                                : match.title.trim();
                            final subtitleParts = [
                              if (match.version.trim().isNotEmpty)
                                'v${match.version.trim()}',
                              if (match.updatedAt > 0)
                                '更新于 ${_formatMatchUpdatedAt(match.updatedAt)}',
                            ];
                            final baseSubtitle = subtitleParts.join(' · ');
                            final isDuplicate =
                                (matchSignatures[(matchTitle, baseSubtitle)] ??
                                    0) >
                                1;
                            if (isDuplicate && match.scenarioId.isNotEmpty) {
                              final shortId = match.scenarioId.length <= 6
                                  ? match.scenarioId
                                  : match.scenarioId.substring(0, 6);
                              subtitleParts.add('#$shortId');
                            }
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: InkWell(
                                key: Key(
                                  'scenario_import_target_${match.scenarioId}',
                                ),
                                borderRadius: VelaRadius.smAll,
                                onTap: () => setModalState(
                                  () => selectedTargetId = match.scenarioId,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selectedTargetId == match.scenarioId
                                        ? theme.teaGoldSoft
                                        : theme.surfaceAlt,
                                    borderRadius: VelaRadius.smAll,
                                    border: Border.all(
                                      color:
                                          selectedTargetId == match.scenarioId
                                          ? theme.teaGold
                                          : theme.border,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        selectedTargetId == match.scenarioId
                                            ? Icons.radio_button_checked
                                            : Icons.radio_button_off,
                                        size: 16,
                                        color:
                                            selectedTargetId == match.scenarioId
                                            ? theme.teaGold
                                            : theme.inkFaint,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              matchTitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: VelaTypography.ui(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: theme.ink,
                                              ),
                                            ),
                                            Text(
                                              subtitleParts.join(' · '),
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
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
              ]),
            ),
          );
        },
        actionsBuilder: (ctx) => [
          VelaPillButton(
            key: const Key('scenario_import_cancel'),
            label: '取消',
            variant: VelaButtonVariant.ghost,
            size: VelaButtonSize.sm,
            onPressed: () => Navigator.pop(ctx),
          ),
          if (isExisting) ...[
            VelaPillButton(
              key: const Key('scenario_import_copy'),
              label: '另存副本',
              variant: VelaButtonVariant.secondary,
              size: VelaButtonSize.sm,
              onPressed: () => Navigator.pop(ctx, (
                mode: ScenarioImportMode.copy,
                targetScenarioId: null,
              )),
            ),
            VelaPillButton(
              key: const Key('scenario_import_upgrade'),
              label: '原地升级（保留存档）',
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: () => Navigator.pop(ctx, (
                mode: ScenarioImportMode.upgrade,
                targetScenarioId: selectedTargetId,
              )),
            ),
          ] else
            VelaPillButton(
              key: const Key('scenario_import_confirm'),
              label: '导入剧本',
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: () => Navigator.pop(ctx, (
                mode: ScenarioImportMode.copy,
                targetScenarioId: null,
              )),
            ),
        ],
      );
      if (choice == null || !mounted || !_isScenarioShelfVisible) return;
      final imported = await lib.importScenarioPackage(
        picked.path,
        mode: choice.mode,
        targetScenarioId: choice.mode == ScenarioImportMode.upgrade
            ? choice.targetScenarioId
            : null,
      );
      if (!mounted || !_isScenarioShelfVisible) return;
      lib.setGroup('全部');
      lib.setSearchQuery('');
      final importedTitle = imported.title.trim().isEmpty
          ? displayTitle
          : imported.title.trim();
      final notice = choice.mode == ScenarioImportMode.upgrade
          ? '已升级「$importedTitle」'
          : '已导入「$importedTitle」';
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            persist: false,
            content: Text(notice),
            action: SnackBarAction(
              label: '立即登台',
              onPressed: () {
                if (!mounted || !_isScenarioShelfVisible) return;
                ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
                unawaited(
                  showStageIdentity(
                    context,
                    lib,
                    widget.stage,
                    scenario: imported,
                  ),
                );
              },
            ),
          ),
        );
    } finally {
      await picked.cleanup?.call();
    }
  }

  Widget card(Scenario s) {
    final t = VelaTheme.of(context);
    final selected = lib.selectedIds.contains(s.id);
    return VelaPaperCard(
      key: Key('scenario_${s.id}'),
      highlighted: selected,
      onTap: lib.batchMode ? () => lib.toggleSelectItem(s.id) : null,
      child: stackFields([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AssetPortrait(lib, s.coverAssetId, s.title, width: 80, height: 112),
            const SizedBox(width: 14),
            Expanded(
              child: stackFields([
                Text(
                  s.title.isEmpty ? '未命名剧本' : s.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.editorialTitle(
                    fontSize: 20,
                    color: t.ink,
                  ),
                ),
                Text(
                  [
                    s.version,
                    s.author,
                    ?s.group,
                  ].where((v) => v.isNotEmpty).join(' · '),
                  style: VelaTypography.ui(fontSize: 12, color: t.teaGold),
                ),
                if (s.summary.isNotEmpty)
                  Text(s.summary, maxLines: 3, overflow: TextOverflow.ellipsis),
              ], gap: 6),
            ),
            if (lib.batchMode)
              Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
              ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final label in [
              '演员 ${s.cast.length}',
              if (s.world != null) '世界',
              '轨道 ${s.trackers.length}',
              '技艺 ${s.skills.length}',
              if (s.dataAssets.isNotEmpty) '数据表 ${s.dataAssets.length}',
              if (s.scripts.isNotEmpty) '脚本 ${s.scripts.length}',
              if (s.uiBundleAssetId != null) '自定义界面',
            ])
              VelaStatusBadge(label: label),
          ],
        ),
        if (!lib.batchMode)
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              smallButton(
                '立即登台',
                Icons.play_arrow,
                () =>
                    showStageIdentity(context, lib, widget.stage, scenario: s),
                primary: true,
              ),
              smallButton(
                '编辑',
                Icons.edit_outlined,
                () => openScenarioWorkspace(
                  context,
                  lib,
                  widget.settings,
                  scenario: s,
                ),
              ),
              actionIcon(
                '导出 .vela',
                Icons.file_download_outlined,
                () => run(() => exportDraft(context, lib, s, scenarioId: s.id)),
              ),
              actionIcon(
                '移入回收站',
                Icons.delete_outline,
                () => run(() => lib.removeScenarios([s.id])),
              ),
            ],
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scripts = lib.filteredScenarios;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!lib.batchMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                smallButton(
                  '新建剧本',
                  Icons.add,
                  () => openScenarioWorkspace(context, lib, widget.settings),
                  primary: true,
                ),
                smallButton(
                  '导入 .vela',
                  Icons.file_open_outlined,
                  busy ? null : () => run(importPack),
                ),
              ],
            ),
          ),
        Expanded(
          child: scripts.isEmpty
              ? VelaEmptyState(
                  icon: Icons.auto_stories_outlined,
                  title: lib.scenarios.isEmpty ? '书架空空' : '没有匹配的剧本',
                )
              : LayoutBuilder(
                  builder: (context, c) {
                    final columns = (c.maxWidth / 410).floor().clamp(1, 4);
                    return ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: (scripts.length / columns).ceil(),
                      itemBuilder: (_, row) => Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (int col = 0; col < columns; col++) ...[
                              if (col > 0) const SizedBox(width: 14),
                              Expanded(
                                child: row * columns + col < scripts.length
                                    ? card(scripts[row * columns + col])
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class ProfileShelf extends StatefulWidget {
  const ProfileShelf(this.lib, {super.key});
  final LibraryController lib;
  @override
  State<ProfileShelf> createState() => _ProfileShelfState();
}

class _ProfileShelfState extends State<ProfileShelf> {
  LibraryController get lib => widget.lib;
  bool busy = false;
  Future<void> update(PlayerProfile p, {bool remove = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (remove) {
        await lib.gateway.deletePlayerProfile(p.id);
        lib.shell.showNotice('已移入回收站');
      } else {
        await lib.gateway.putPlayerProfile(p);
      }
      await lib.refreshScenarios();
    } catch (e) {
      if (mounted) feedback(context, '身份更新失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit(PlayerProfile profile) async {
    final original = profile.toJson();
    var draft = original;
    bool saving = false;
    String? error;
    await showVelaModal<void>(
      context: context,
      title: profile.id.isEmpty ? '新建身份' : '编辑身份',
      isDirty: () => jsonEncode(original) != jsonEncode(draft),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => stackFields([
          AbsorbPointer(
            absorbing: saving,
            child: identityFields(
              FormFields(
                draft,
                (key, value) => refresh(() => draft = {...draft, key: value}),
                prefix: 'player.',
              ),
              lib,
            ),
          ),
          if (error != null) Text(error!),
          smallButton(
            '保存',
            Icons.check,
            saving || (draft['name'] as String).trim().isEmpty
                ? null
                : () async {
                    final submitted = draft;
                    refresh(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await lib.gateway.putPlayerProfile(
                        PlayerProfile.fromJson(submitted),
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                    } catch (e) {
                      if (ctx.mounted) {
                        refresh(() {
                          saving = false;
                          error = '保存失败 · $e';
                        });
                      }
                      return;
                    }
                    try {
                      await lib.refreshScenarios();
                    } catch (e) {
                      if (mounted) lib.shell.showNotice('身份已保存，刷新失败 · $e');
                    }
                  },
            primary: true,
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: smallButton(
          '新建身份',
          Icons.add,
          busy ? null : () => edit(const PlayerProfile()),
          primary: true,
        ),
      ),
      for (final p in lib.playerProfiles)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: VelaPaperCard(
            highlighted: p.isDefault,
            child: Row(
              children: [
                AssetPortrait(lib, p.avatarAssetId, p.name),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: busy ? null : () => edit(p),
                    child: VelaSectionTitle(title: p.name, subtitle: p.note),
                  ),
                ),
                actionIcon(
                  p.isDefault ? '默认身份' : '设为默认',
                  p.isDefault ? Icons.star : Icons.star_border,
                  busy || p.isDefault
                      ? null
                      : () => update(
                          PlayerProfile.fromJson({
                            ...p.toJson(),
                            'isDefault': true,
                          }),
                        ),
                  key: Key('default_${p.id}'),
                ),
                actionIcon(
                  '编辑',
                  Icons.edit_outlined,
                  busy ? null : () => edit(p),
                ),
                actionIcon(
                  '移入回收站',
                  Icons.delete_outline,
                  busy ? null : () => update(p, remove: true),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class TrashShelf extends StatefulWidget {
  const TrashShelf(this.lib, this.stage, {super.key});
  final LibraryController lib;
  final StageSessionController stage;
  @override
  State<TrashShelf> createState() => _TrashShelfState();
}

class _TrashShelfState extends State<TrashShelf> {
  LibraryController get lib => widget.lib;
  late Future<List<TrashItem>> entries = lib.gateway.listTrash();
  bool busy = false;
  @override
  void initState() {
    super.initState();
    destination = lib.shell.destination;
    lib.shell.addListener(destinationChanged);
    lib.addListener(onLibraryChanged);
  }

  late VelaDestination destination;
  void onLibraryChanged() {
    if (!busy && lib.section == LibrarySection.trash) refresh();
  }

  void destinationChanged() {
    final current = lib.shell.destination;
    if (destination != current && current == VelaDestination.library) refresh();
    destination = current;
  }

  @override
  void dispose() {
    lib.shell.removeListener(destinationChanged);
    lib.removeListener(onLibraryChanged);
    super.dispose();
  }

  void refresh() => setState(() {
    entries = lib.gateway.listTrash();
  });
  Future<void> change(TrashItem? item, {bool restore = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (!restore &&
          !await showVelaConfirmModal(
            context: context,
            title: item == null ? '清空回收站？' : '彻底删除？',
            message: '${item?.title ?? '全部项目'}将无法恢复。',
            isDanger: true,
            confirmLabel: '确认删除',
          )) {
        return;
      }
      if (!mounted) return;
      lib.shell.dismissUndo();
      if (restore) {
        await lib.gateway.restoreTrash(item!.kind, item.id);
        if (item.kind == TrashKind.session) {
          await widget.stage.loadSessions();
        } else {
          await lib.loadAll();
        }
      } else {
        await lib.gateway.purgeTrash(kind: item?.kind, id: item?.id);
      }
    } catch (e) {
      if (mounted) feedback(context, '操作失败 · $e');
    } finally {
      if (mounted) {
        busy = false;
        refresh();
      }
    }
  }

  Widget tile(TrashItem item) {
    final (label, icon) = switch (item.kind) {
      TrashKind.scenario => ('剧本', Icons.auto_stories),
      TrashKind.session => ('会话', Icons.forum_outlined),
      TrashKind.character => ('演员', Icons.theater_comedy_outlined),
      TrashKind.world => ('世界', Icons.public),
      TrashKind.narrativeStyle => ('风格', Icons.brush_outlined),
      TrashKind.skill => ('技艺', Icons.psychology_outlined),
      TrashKind.playerProfile => ('身份', Icons.badge_outlined),
    };
    final deleted = DateTime.fromMillisecondsSinceEpoch(item.deletedAt * 1000)
        .toString()
        .substring(0, 16);
    final days =
        ((item.expiresAt - DateTime.now().millisecondsSinceEpoch / 1000) /
                86400)
            .ceil()
            .clamp(0, 30);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(item.title),
      subtitle: Text('$label · $deleted 删除\n剩余 $days 天'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          actionIcon(
            '恢复',
            Icons.restore,
            busy ? null : () => change(item, restore: true),
          ),
          actionIcon(
            '彻底删除',
            Icons.delete_forever_outlined,
            busy ? null : () => change(item),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: entries,
    builder: (_, snapshot) {
      final items = snapshot.data ?? [];
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          VelaSectionTitle(
            title: '保留 30 天',
            trailing: smallButton(
              '清空回收站',
              Icons.delete_sweep_outlined,
              busy || items.isEmpty ? null : () => change(null),
            ),
          ),
          if (snapshot.hasError)
            TextButton(onPressed: refresh, child: const Text('读取失败，重试'))
          else if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator()
          else if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('回收站为空')),
            )
          else
            for (final item in items) tile(item),
        ],
      );
    },
  );
}
