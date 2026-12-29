import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/engines/micro_frontend_bridge.dart';
import '../stage/stage_page.dart';
import 'authoring_fields.dart';
import 'scenario_draft.dart';
import 'scenario_editors.dart';
import 'scenario_files.dart';

Future<void> openScenarioWorkspace(
  BuildContext context,
  LibraryController lib,
  SettingsController? settings, {
  Scenario? scenario,
  sdk.Character? actor,
}) {
  final draft =
      scenario ??
      Scenario(
        workId: localId('work'),
        group:
            lib.section == LibrarySection.scenarios && lib.selectedGroup != '全部'
            ? lib.selectedGroup
            : null,
        title: actor?.name ?? '',
        cast: [?actor],
        leadCharacterId: actor?.id,
        openings: const [''],
      );
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ScenarioWorkspacePage(
        library: lib,
        settings: settings,
        initial: draft,
      ),
    ),
  );
}

class ScenarioWorkspacePage extends StatefulWidget {
  const ScenarioWorkspacePage({
    super.key,
    required this.library,
    required this.initial,
    this.settings,
  });
  final LibraryController library;
  final SettingsController? settings;
  final Scenario initial;
  @override
  State<ScenarioWorkspacePage> createState() => _ScenarioWorkspacePageState();
}

class _ScenarioWorkspacePageState extends State<ScenarioWorkspacePage> {
  static const nodes = ['概览与开幕', '出场演员', '活态世界', '玩法与界面', '校验与发布'];
  static const icons = [
    Icons.auto_stories_outlined,
    Icons.theater_comedy_outlined,
    Icons.public,
    Icons.tune,
    Icons.task_alt,
  ];
  late final draft = ScenarioDraft(widget.library, widget.initial);
  int node = 0;
  bool showTools = true,
      preview = false,
      busy = false,
      leaving = false,
      htmlLoading = false,
      htmlError = false;
  Fields? checked;
  List<ScenarioHealthIssue> issues = [];
  @override
  void initState() {
    super.initState();
    widget.library.workspaceDirty = () => draft.dirty;
    final id = widget.initial.uiBundleAssetId;
    if (id != null) loadHtml(id);
  }

  Future<void> loadHtml(String id) async {
    htmlLoading = true;
    try {
      final bytes = await widget.library.gateway.readAssetBytes(id);
      if (bytes == null) throw const FormatException();
      draft.originalHtml = utf8.decode(bytes);
    } catch (_) {
      htmlError = true;
    } finally {
      if (mounted) setState(() => htmlLoading = false);
    }
  }

  @override
  void dispose() {
    widget.library.workspaceDirty = null;
    draft.dispose();
    super.dispose();
  }

  Future<void> leave() async {
    if (leaving || busy || isVelaImeComposing()) return;
    leaving = true;
    final ok = !draft.dirty || await confirmVelaDiscardChanges(context);
    if (ok && mounted) Navigator.pop(context);
    leaving = false;
  }

  Future<void> perform(Future<void> Function(Scenario, Fields) action) async {
    if (busy) return;
    setState(() => busy = true);
    final snapshot = draft.data;
    try {
      final materialized = await draft.materialize(snapshot);
      if (mounted) await action(materialized, snapshot);
    } catch (e) {
      if (mounted) feedback(context, '操作失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void save() => perform((s, snapshot) async {
    final saved = await widget.library.gateway.putScenario(s);
    if (!mounted) return;
    draft.markSaved(snapshot, saved);
    await widget.library.refreshScenarios();
    if (mounted) feedback(context, '剧本已保存');
  });
  void export() =>
      perform((s, _) => exportDraft(context, widget.library, s));
  void rehearse() => perform(
    (s, _) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _Rehearsal(
          s,
          widget.library,
          widget.settings,
          draft.preserveAssetIds,
        ),
      ),
    ),
  );
  String get status {
    if (checked != draft.data) return '0-Token 体检';
    final errors = issues.where((e) => e.severity == 'error').length;
    return '$errors 错误 · ${issues.length - errors} 警告';
  }

  void jump(ScenarioHealthIssue issue) {
    final field = issue.path.split(RegExp(r'[\[.]')).first;
    final target = switch (field) {
      'cast' || 'leadCharacterId' => 1,
      'world' => 2,
      'trackers' ||
          'style' ||
          'skills' ||
          'uiBundleAssetId' ||
          'uiAssets' ||
          'dataAssets' ||
          'scripts' =>
        3,
      _ => 0,
    };
    setState(() => node = target);
  }

  Widget report({BuildContext? modal}) => stackFields([
    if (issues.isEmpty) const Text('未发现问题'),
    for (final issue in issues)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          issue.severity == 'error'
              ? Icons.error_outline
              : Icons.warning_amber_outlined,
        ),
        title: Text(issue.message),
        subtitle: Text(issue.path),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          if (modal != null) Navigator.pop(modal);
          jump(issue);
        },
      ),
  ]);
  void check({bool modal = false}) => perform((s, snapshot) async {
    final result = await widget.library.gateway.checkScenarioHealth(s);
    if (!mounted || draft.data != snapshot) return;
    setState(() {
      checked = snapshot;
      issues = result;
    });
    if (modal) {
      await showVelaModal<void>(
        context: context,
        title: '0-Token 体检',
        subtitle: status,
        builder: (ctx) => report(modal: ctx),
      );
    }
  });
  Widget publish() {
    final s = draft.scenario;
    final assets = s.assetIds..remove(s.uiBundleAssetId);
    final hasHtml = draft.data.containsKey('html')
        ? draft.html.trim().isNotEmpty
        : s.uiBundleAssetId != null;
    return stackFields([
      const VelaSectionTitle(title: '交付清单', icon: Icons.inventory_2_outlined),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final label in [
            '演员 ${s.cast.length}',
            '轨道 ${s.trackers.length}',
            '技艺 ${s.skills.length}',
            if (s.dataAssets.isNotEmpty) '数据表 ${s.dataAssets.length}',
            if (s.scripts.isNotEmpty) '脚本 ${s.scripts.length}',
            if (s.mediaOrigins.isNotEmpty) '外部图床 ${s.mediaOrigins.length}',
            '资产 ${assets.length + (hasHtml ? 1 : 0)}',
            '世界 ${s.world == null ? '无' : '有'}',
            '风格 ${s.style == null ? '无' : '有'}',
            '自定义界面 ${hasHtml ? '有' : '无'}',
          ])
            VelaStatusBadge(label: label),
        ],
      ),
      smallButton('执行 0-Token 体检', Icons.task_alt, busy ? null : check),
      if (draft.data == checked) report(),
      smallButton(
        '导出 .vela 文件',
        Icons.download,
        busy ? null : export,
        primary: true,
      ),
    ]);
  }

  Widget toolbar(BuildContext context, bool wide, bool compact) {
    final theme = VelaTheme.of(context);
    final commands = [
      actionIcon(
        '撤销',
        Icons.undo,
        busy || draft.history.isEmpty ? null : draft.undo,
        key: const Key('draft_undo'),
      ),
      smallButton('保存', Icons.check, busy ? null : save, primary: true),
      const SizedBox(width: 6),
      smallButton('试演草稿', Icons.play_arrow, busy ? null : rehearse),
      actionIcon(
        '导出 .vela',
        Icons.file_download_outlined,
        busy ? null : export,
        key: const Key('draft_export'),
      ),
      actionIcon(
        wide ? (showTools ? '收起侧栏' : '打开侧栏') : 'AI 共创',
        wide ? Icons.view_sidebar_outlined : Icons.auto_awesome_outlined,
        () => wide
            ? setState(() => showTools = !showTools)
            : showVelaSideSheet<void>(
                context: context,
                width: 356,
                builder: (_) => CoCreatorPane(draft),
              ),
      ),
    ];
    return ColoredBox(
      color: theme.surface,
      child: Column(
        children: [
          Row(
            children: [
              BackButton(onPressed: leave),
              Expanded(
                child: Text(
                  draft.title.isEmpty ? '未命名剧本' : draft.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.editorialTitle(
                    fontSize: 18,
                    color: theme.ink,
                  ),
                ),
              ),
              if (draft.dirty)
                Tooltip(
                  message: '未保存',
                  child: Icon(Icons.circle, size: 9, color: theme.terracotta),
                ),
              const SizedBox(width: 8),
              smallButton(
                status,
                Icons.fact_check_outlined,
                busy ? null : () => check(modal: true),
              ),
              const SizedBox(width: 8),
              if (!compact) ...commands,
            ],
          ),
          if (compact)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: commands),
            ),
          const VelaHairlineDivider(),
        ],
      ),
    );
  }

  bool get _safeMode =>
      widget.settings?.safeMode ?? widget.library.gateway.safeMode;

  Future<void> _openSafetySettings(BuildContext sheetContext) async {
    final settings = widget.settings;
    if (settings == null) return;
    await confirmDisableSafeModeInPlace(
      sheetContext,
      () => settings.setSafeMode(false),
    );
  }

  Widget previewPane(BuildContext paneContext) => htmlLoading
      ? const Center(child: CircularProgressIndicator())
      : HtmlPreview(
          draft.html,
          draft.scenario,
          draft.lib.gateway.readMicroImage,
          safeMode: _safeMode,
          onOpenSafetySettings: widget.settings == null
              ? null
              : () => unawaited(_openSafetySettings(paneContext)),
        );

  void openPreview(bool wide) {
    if (wide) {
      setState(() {
        showTools = true;
        preview = true;
      });
      return;
    }
    showVelaSideSheet<void>(
      context: context,
      title: '实时预览',
      width: 540,
      builder: (sheetCtx) => ListenableBuilder(
        listenable: Listenable.merge([draft, ?widget.settings]),
        builder: (_, _) => previewPane(sheetCtx),
      ),
    );
  }

  Widget tools(VelaTheme theme) => SizedBox(
    key: const Key('workspace_tools'),
    width: preview ? 420 : 336,
    child: ColoredBox(
      color: theme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: VelaSegmentedSwitch<bool>(
              value: preview,
              options: const [
                VelaSegmentOption(
                  value: false,
                  label: 'AI 共创',
                  icon: Icons.auto_awesome_outlined,
                ),
                VelaSegmentOption(
                  value: true,
                  label: '实时预览',
                  icon: Icons.visibility_outlined,
                ),
              ],
              onChanged: (value) => setState(() => preview = value),
            ),
          ),
          Expanded(
            child: preview ? previewPane(context) : CoCreatorPane(draft),
          ),
        ],
      ),
    ),
  );

  Widget outline(BuildContext context, bool compact) {
    final theme = VelaTheme.of(context);
    final items = [
      for (final (i, label) in nodes.indexed)
        if (compact)
          VelaPillButton(
            key: Key('node_$i'),
            label: label,
            size: VelaButtonSize.sm,
            variant: i == node
                ? VelaButtonVariant.gold
                : VelaButtonVariant.ghost,
            onPressed: () => setState(() => node = i),
          )
        else
          ListTile(
            key: Key('node_$i'),
            title: Text(label),
            leading: Icon(icons[i], size: 19),
            selected: i == node,
            selectedColor: theme.terracotta,
            selectedTileColor: theme.terracottaSoft,
            onTap: () => setState(() => node = i),
          ),
    ];
    if (compact) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(6),
        child: Row(children: items),
      );
    }
    return SizedBox(
      width: 208,
      child: Material(
        color: theme.surface,
        child: ListView(
          padding: const EdgeInsets.only(top: 14),
          children: items,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => VelaWorkshopScope(
    child: ListenableBuilder(
      listenable: Listenable.merge([draft, ?widget.settings]),
      builder: (context, _) {
        final theme = VelaTheme.of(context);
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (ok, _) {
            if (!ok) leave();
          },
          child: Scaffold(
            backgroundColor: theme.canvas,
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, c) {
                  final compact = c.maxWidth < 850;
                  final wide = c.maxWidth >= 1120;
                  return Column(
                    children: [
                      toolbar(context, wide, compact),
                      if (compact) outline(context, true),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!compact) ...[
                              outline(context, false),
                              const VelaHairlineDivider(axis: Axis.vertical),
                            ],
                            Expanded(
                              child: SingleChildScrollView(
                                key: ValueKey('workspace_$node'),
                                padding: EdgeInsets.all(compact ? 14 : 26),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 740,
                                    ),
                                    child: stackFields([
                                      Text(
                                        nodes[node],
                                        style: VelaTypography.editorialTitle(
                                          fontSize: 23,
                                          color: theme.ink,
                                        ),
                                      ),
                                      if (node == 4)
                                        publish()
                                      else
                                        ScenarioEditor(
                                          draft,
                                          node,
                                          key: ValueKey(node),
                                          onPreview: () => openPreview(wide),
                                          htmlLoading: htmlLoading,
                                          htmlError: htmlError,
                                        ),
                                    ], gap: 18),
                                  ),
                                ),
                              ),
                            ),
                            if (wide && showTools) ...[
                              const VelaHairlineDivider(axis: Axis.vertical),
                              tools(theme),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _Rehearsal extends StatefulWidget {
  const _Rehearsal(
    this.scenario,
    this.lib,
    this.settings,
    this.preserveAssetIds,
  );
  final List<String> preserveAssetIds;
  final Scenario scenario;
  final LibraryController lib;
  final SettingsController? settings;
  @override
  State<_Rehearsal> createState() => _RehearsalState();
}

class _RehearsalState extends State<_Rehearsal> {
  late final shell = AppShellController(gateway: widget.lib.gateway)
    ..previewAppearance(widget.lib.shell.appearance);
  late final stage = StageSessionController(
    gateway: widget.lib.gateway,
    shell: shell,
  );
  late final settings =
      widget.settings ??
      SettingsController(gateway: widget.lib.gateway, shell: shell);
  late final Future<void> opening;
  bool closing = false;
  String? error;

  void _syncPolicy() => stage.syncNarrativePolicy(settings.policy);

  @override
  void initState() {
    super.initState();
    _syncPolicy();
    settings.addListener(_syncPolicy);
    stage.syncProviders(settings.providers);
    stage.syncMediaSettings(settings.mediaSettings);
    stage.syncImageProfiles(settings.imageProfiles);
    opening = start();
    widget.lib.finishRehearsal = finish;
  }

  Future<void> start() async {
    try {
      await stage.startRehearsal(
        widget.scenario,
        preserveAssetIds: widget.preserveAssetIds,
      );
    } catch (e) {
      error = '试演失败 · $e';
    }
    if (mounted) setState(() {});
  }

  Future<void> finish() async {
    await opening;
    await stage.finishRehearsal();
  }

  Future<void> leave() async {
    if (closing) return;
    setState(() => closing = true);
    try {
      await finish();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => closing = false);
        feedback(context, '清理失败，请重试 · $e');
      }
    }
  }

  @override
  void dispose() {
    widget.lib.finishRehearsal = null;
    settings.removeListener(_syncPolicy);
    stage.dispose();
    if (widget.settings == null) settings.dispose();
    shell.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (ok, _) {
        if (!ok) leave();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              ListenableBuilder(
                listenable: stage,
                builder: (_, child) =>
                    stage.immersiveActive ? const SizedBox.shrink() : child!,
                child: Container(
                  color: theme.teaGoldSoft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      const Expanded(child: Text('试演模式 · 退出即清理，不写入正式列表')),
                      smallButton(
                        '返回编辑',
                        Icons.arrow_back,
                        closing ? null : leave,
                      ),
                    ],
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: shell,
                builder: (_, _) => shell.statusToast == null
                    ? const SizedBox.shrink()
                    : Text(shell.statusToast!),
              ),
              Expanded(
                child: closing
                    ? const Center(child: CircularProgressIndicator())
                    : error != null
                    ? Center(child: Text(error!))
                    : stage.activeStage == null
                    ? const Center(child: CircularProgressIndicator())
                    : StagePage(
                        shellController: shell,
                        stageController: stage,
                        libraryController: widget.lib,
                        settingsController: settings,
                        onExitRehearsal: leave,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
