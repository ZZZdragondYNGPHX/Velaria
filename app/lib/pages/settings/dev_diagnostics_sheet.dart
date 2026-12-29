import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';

/// 只输出固定分类、数量和时延，不转发连接名、正文、异常消息或堆栈。
String diagnosticSummary(DiagnosticsSnapshot snapshot) => jsonEncode({
  'schemaVersion': snapshot.schemaVersion,
  'safeMode': snapshot.safeMode,
  'hasCrash': snapshot.lastCrashLog?.isNotEmpty == true,
  'activeTasks': [for (final t in snapshot.activeTasks) t.kind.value],
  'providers': [
    for (final p in snapshot.providerSummary)
      {'kind': p.kind, 'enabled': p.enabled},
  ],
  'recentLogs': [
    for (final e in snapshot.recentLogs.take(24))
      {
        'category': e.category.value,
        'level': e.level.value,
        'durationMs': e.durationMs,
      },
  ],
});

String redactDiagnosticQuestion(String input) => input.replaceAll(
  RegExp(
    r"""(?:["']?(?:x[-_])?(?:api[-_]?key|secret|(?:access[-_]?|refresh[-_]?)?token|password|authorization|key)["']?\s*[:=]\s*(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\r\n,}]+)|(?:https?://|sk-|Bearer\s+)\S+)""",
    caseSensitive: false,
  ),
  '[已隐藏]',
);

/// 格式化单条开发者诊断日志（完整保留后端已脱敏 key 后的详情，不做二次脱敏或截断）。
String formatDevLogEntryForExport(DevLogEntryVm entry) {
  final buf = StringBuffer()
    ..write('[${entry.formattedTime}] ${entry.levelLabel} ${entry.categoryLabel}');
  if (entry.traceId.isNotEmpty) {
    buf.write(' #${entry.traceId}');
  }
  if (entry.durationMs != null) {
    buf.write(' (${entry.durationMs}ms)');
  }
  buf.write(' ${entry.summary}');
  final details = entry.details;
  if (details != null && details.isNotEmpty) {
    buf.writeln();
    for (final line in details.split('\n')) {
      buf.writeln('  $line');
    }
  }
  return buf.toString().trimRight();
}

/// 格式化排障日志纯文本导出包（完整输出每条日志的 summary 与 details，不附带原始搜索文本）。
String formatDevLogsForExport(
  List<DevLogEntryVm> entries, {
  DiagnosticsSnapshot? snapshot,
  DevLogCategoryVm? categoryFilter,
  DevLogLevelVm? levelFilter,
  String? traceIdFilter,
}) {
  final buf = StringBuffer()..writeln('# Velaria 开发者诊断日志');
  if (snapshot != null) {
    final tasks = snapshot.activeTasks.isEmpty
        ? 'none'
        : snapshot.activeTasks.map((t) => t.kind.value).join(',');
    buf.writeln(
      'schemaVersion=${snapshot.schemaVersion} '
      'safeMode=${snapshot.safeMode} '
      'activeTasks=$tasks '
      'hasCrash=${snapshot.lastCrashLog?.isNotEmpty == true}',
    );
  }
  final filters = <String>[
    if (categoryFilter != null) 'category=${categoryFilter.name}',
    if (levelFilter != null) 'level=${levelFilter.name}',
    if (traceIdFilter != null && traceIdFilter.isNotEmpty)
      'trace=$traceIdFilter',
  ];
  if (filters.isNotEmpty) {
    buf.writeln('filter=${filters.join(' ')}');
  }
  buf.writeln('count=${entries.length}');
  if (entries.isNotEmpty) {
    final sorted = List<DevLogEntryVm>.of(entries)
      ..sort((a, b) {
        final byTime = b.timestampMs.compareTo(a.timestampMs);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
    for (final entry in sorted) {
      buf
        ..writeln()
        ..writeln(formatDevLogEntryForExport(entry));
    }
  }
  return buf.toString().trimRight();
}

/// 精密暗调「开发者诊断」侧抽屉（`Ctrl+Shift+D` 或「设置 → 备份与存储」底部入口打开）：
/// - 实时读取原生纯内存脱敏诊断日志环 `listDevLogs`；
/// - 支持按分类（LLM / 工具 / 认知 / 媒体 / 备份 / 系统）、级别、`trace_id` 与关键字筛选；
/// - 展开查看脱敏详情、耗时与 TTFT，一键复制脱敏诊断包或清空日志环。
Future<void> showDevDiagnosticsSheet(
  BuildContext context, {
  required SettingsController settingsController,
}) {
  final isNarrow = VelaRailShell.isNarrowOf(context);
  return showVelaSideSheet<void>(
    context: context,
    title: '开发者诊断',
    subtitle: isNarrow ? '纯内存脱敏诊断环' : '纯内存脱敏诊断环 · 快捷键 Ctrl+Shift+D',
    width: 540,
    themeOverride: VelaTheme.workshopDark,
    builder: (sheetCtx) =>
        _DevDiagnosticsBody(settingsController: settingsController),
  );
}

class _DevDiagnosticsBody extends StatefulWidget {
  const _DevDiagnosticsBody({required this.settingsController});

  final SettingsController settingsController;

  @override
  State<_DevDiagnosticsBody> createState() => _DevDiagnosticsBodyState();
}

class _DevDiagnosticsBodyState extends State<_DevDiagnosticsBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  DevLogCategoryVm? _category;
  DevLogLevelVm? _level;
  String? _traceIdFilter;
  List<DevLogEntryVm> _entries = const <DevLogEntryVm>[];
  final Set<int> _expandedIds = <int>{};
  int _queryEpoch = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final epoch = ++_queryEpoch;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.settingsController.listDevLogs(
        category: _category,
        level: _level,
        traceId: _traceIdFilter,
        search: _searchCtrl.text.trim().isEmpty
            ? null
            : _searchCtrl.text.trim(),
        limit: 500,
      );
      if (!mounted || epoch != _queryEpoch) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || epoch != _queryEpoch) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _clear() async {
    final epoch = ++_queryEpoch;
    try {
      await widget.settingsController.clearDevLogs();
      if (!mounted || epoch != _queryEpoch) return;
      setState(() {
        _entries = const <DevLogEntryVm>[];
        _expandedIds.clear();
        _traceIdFilter = null;
        _loading = false;
        _error = null;
      });
      widget.settingsController.shell.showNotice('已清空开发者诊断日志');
    } catch (error) {
      if (!mounted) return;
      widget.settingsController.shell.showNotice('清空日志失败：$error');
    }
  }

  Future<void> _copyDiagnosticBundle() async {
    if (_loading || _error != null) return;
    final entriesSnapshot = List<DevLogEntryVm>.of(_entries);
    final categorySnapshot = _category;
    final levelSnapshot = _level;
    final traceIdSnapshot = _traceIdFilter;
    try {
      if (entriesSnapshot.isEmpty) {
        final snapshot = await widget.settingsController.gateway
            .diagnosticsSnapshot();
        await Clipboard.setData(ClipboardData(text: diagnosticSummary(snapshot)));
        if (mounted) {
          widget.settingsController.shell.showNotice('已复制脱敏诊断摘要');
        }
        return;
      }
      DiagnosticsSnapshot? snapshot;
      try {
        snapshot = await widget.settingsController.gateway
            .diagnosticsSnapshot();
      } catch (_) {}
      final exported = formatDevLogsForExport(
        entriesSnapshot,
        snapshot: snapshot,
        categoryFilter: categorySnapshot,
        levelFilter: levelSnapshot,
        traceIdFilter: traceIdSnapshot,
      );
      await Clipboard.setData(ClipboardData(text: exported));
      if (mounted) {
        widget.settingsController.shell.showNotice(
          '已复制排障日志（${entriesSnapshot.length} 条）',
        );
      }
    } catch (e) {
      if (mounted) widget.settingsController.shell.showNotice('复制失败：$e');
    }
  }

  Future<void> _copySingleEntry(DevLogEntryVm entry) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: formatDevLogEntryForExport(entry)),
      );
      if (mounted) {
        widget.settingsController.shell.showNotice('已复制该条日志');
      }
    } catch (e) {
      if (mounted) widget.settingsController.shell.showNotice('复制失败：$e');
    }
  }

  Future<void> _showCrashLog() async {
    try {
      final snapshot = await widget.settingsController.gateway
          .diagnosticsSnapshot();
    if (!mounted) return;
      final log = snapshot.lastCrashLog?.trim();
      await showVelaModal<void>(
        context: context,
        title: '崩溃日志',
        builder: (_) =>
            SelectableText(log == null || log.isEmpty ? '暂无崩溃记录' : log),
      );
    } catch (e) {
      if (mounted) widget.settingsController.shell.showNotice('读取失败：$e');
    }
  }

  Future<void> _showAssistant() async {
    var question = '';
    var answer = '';
    var loading = false;
    await showVelaModal<void>(
      context: context,
      title: '诊断助手',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              maxLines: 2,
              maxLength: 400,
              onChanged: (v) => question = v,
              decoration: const InputDecoration(labelText: '问题（可选，请勿填写密钥）'),
            ),
            if (answer.isNotEmpty) SelectableText(answer),
            TextButton(
              onPressed: loading
                  ? null
                  : () async {
                      refresh(() => loading = true);
                      try {
                        final gateway = widget.settingsController.gateway;
                        final summary = diagnosticSummary(
                          await gateway.diagnosticsSnapshot(),
                        );
                        if (!ctx.mounted) return;
                        final clean = redactDiagnosticQuestion(question);
                        final confirm = await showVelaConfirmModal(
                          context: ctx,
                          title: '发送给诊断助手？',
                          message: [
                            if (clean != question) '已隐藏疑似凭据或网址，请核对后发送。',
                            if (clean.isNotEmpty) clean,
                            summary,
                          ].join('\n\n'),
                          confirmLabel: '确认发送',
                        );
                        if (!confirm || !ctx.mounted) return;
                        final result = await gateway.assistText(
                          mode: AssistTextMode.diagnose,
                          prompt: clean,
                          context: summary,
                        );
                        answer = result.text.trim().isEmpty
                            ? '没有返回建议'
                            : result.text;
                      } catch (e) {
                        answer = '诊断失败：$e';
                      } finally {
                        if (ctx.mounted) refresh(() => loading = false);
                      }
                    },
              child: Text(loading ? '处理中…' : '预览脱敏摘要与问题'),
            ),
          ],
        ),
      ),
    );
  }

  VelaBadgeTone _toneForLevel(DevLogLevelVm level) => switch (level) {
    DevLogLevelVm.info => VelaBadgeTone.entity,
    DevLogLevelVm.warn => VelaBadgeTone.loop,
    DevLogLevelVm.error => VelaBadgeTone.danger,
  };

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final categories = <(DevLogCategoryVm?, String)>[
      (null, '全部'),
      (DevLogCategoryVm.llm, 'LLM'),
      (DevLogCategoryVm.agentTool, '工具'),
      (DevLogCategoryVm.cognition, '认知'),
      (DevLogCategoryVm.media, '媒体'),
      (DevLogCategoryVm.backup, '备份'),
      (DevLogCategoryVm.system, '系统'),
    ];
    final levels = <(DevLogLevelVm?, String)>[
      (null, '全部级别'),
      (DevLogLevelVm.info, 'INFO'),
      (DevLogLevelVm.warn, 'WARN'),
      (DevLogLevelVm.error, 'ERROR'),
    ];

    return ColoredBox(
      key: const Key('vela_dev_diagnostics_sheet'),
      color: theme.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _showCrashLog,
                  child: const Text('崩溃日志'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: _showAssistant,
                  child: const Text('诊断助手'),
                ),
              ),
            ],
          ),
          // 筛选与操作控制区
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(
              color: theme.surface,
              border: Border(bottom: BorderSide(color: theme.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: TextField(
                          key: const Key('vela_devlog_search_field'),
                          controller: _searchCtrl,
                          onSubmitted: (_) => _load(),
                          onChanged: (_) => _load(),
                          style: VelaTypography.mono(
                            fontSize: 12.5,
                            color: theme.ink,
                          ),
                          decoration: InputDecoration(
                            hintText: '搜索关键字或 trace_id…',
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 16,
                              color: theme.inkFaint,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    VelaPillButton(
                      key: const Key('vela_devlog_refresh_btn'),
                      label: '刷新',
                      icon: Icons.refresh_rounded,
                      size: VelaButtonSize.sm,
                      variant: VelaButtonVariant.secondary,
                      onPressed: _load,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: categories.map((entry) {
                      final active = _category == entry.$1;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: VelaPillButton(
                          key: Key(
                            'vela_devlog_cat_${entry.$1?.name ?? 'all'}',
                          ),
                          label: entry.$2,
                          size: VelaButtonSize.sm,
                          variant: active
                              ? VelaButtonVariant.gold
                              : VelaButtonVariant.ghost,
                          onPressed: () {
                            setState(() => _category = entry.$1);
                            _load();
                          },
                        ),
                      );
                    }).toList(growable: false),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    ...levels.map((entry) {
                      final active = _level == entry.$1;
                      return VelaPillButton(
                        key: Key(
                          'vela_devlog_lvl_${entry.$1?.name ?? 'all'}',
                        ),
                        label: entry.$2,
                        size: VelaButtonSize.sm,
                        variant: active
                            ? VelaButtonVariant.secondary
                            : VelaButtonVariant.ghost,
                        onPressed: () {
                          setState(() => _level = entry.$1);
                          _load();
                        },
                      );
                    }),
                    if (_traceIdFilter != null)
                      VelaPillButton(
                        key: const Key('vela_devlog_clear_trace'),
                        label: 'trace: $_traceIdFilter ×',
                        size: VelaButtonSize.sm,
                        variant: VelaButtonVariant.gold,
                        onPressed: () {
                          setState(() => _traceIdFilter = null);
                          _load();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),

          // 日志条目列表
          Expanded(
            child: _loading
                ? Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.teaGold,
                    ),
                  )
                : _error != null
                    ? VelaEmptyState(
                        icon: Icons.error_outline_rounded,
                        title: '读取诊断日志失败',
                        description: _error,
                        action: VelaPillButton(
                          label: VelaL10n.common.retry,
                          onPressed: _load,
                        ),
                      )
                    : _entries.isEmpty
                        ? const VelaEmptyState(
                            icon: Icons.terminal_rounded,
                            title: '暂无匹配的诊断日志',
                            description: '当前日志环为空或被筛选条件过滤',
                          )
                        : ListView.separated(
                            key: const Key('vela_devlog_list'),
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                            itemCount: _entries.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, idx) {
                              final entry = _entries[idx];
                              final expanded = _expandedIds.contains(entry.id);
                              final hasDetails =
                                  entry.details != null &&
                                  entry.details!.trim().isNotEmpty;

                              return VelaPaperCard(
                                key: Key('vela_devlog_item_${entry.id}'),
                                padding: const EdgeInsets.all(11),
                                borderRadius: VelaRadius.md,
                                onTap: hasDetails
                                    ? () => setState(() {
                                          if (!_expandedIds.remove(entry.id)) {
                                            _expandedIds.add(entry.id);
                                          }
                                        })
                                    : null,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: <Widget>[
                                        Text(
                                          entry.formattedTime,
                                          style: VelaTypography.mono(
                                            fontSize: 11,
                                            color: theme.inkFaint,
                                          ),
                                        ),
                                        VelaStatusBadge(
                                          label: entry.categoryLabel,
                                          tone: VelaBadgeTone.gold,
                                        ),
                                        VelaStatusBadge(
                                          label: entry.levelLabel,
                                          tone: _toneForLevel(entry.level),
                                        ),
                                        if (entry.durationMs != null)
                                          VelaStatusBadge(
                                            label: '${entry.durationMs} ms',
                                            tone: VelaBadgeTone.neutral,
                                          ),
                                        if (entry.traceId.isNotEmpty)
                                          InkWell(
                                            onTap: () {
                                              setState(
                                                () => _traceIdFilter =
                                                    entry.traceId,
                                              );
                                              _load();
                                            },
                                            child: Text(
                                              '#${entry.traceId.length > 10 ? entry.traceId.substring(0, 10) : entry.traceId}',
                                              style: VelaTypography.mono(
                                                fontSize: 10.5,
                                                color: theme.teaGold,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Expanded(
                                          child: Text(
                                            entry.summary,
                                            style: VelaTypography.ui(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: theme.ink,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          key: Key(
                                            'vela_devlog_copy_item_${entry.id}',
                                          ),
                                          tooltip: '复制本条详情',
                                          visualDensity: VisualDensity.compact,
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 28,
                                                height: 28,
                                              ),
                                          padding: EdgeInsets.zero,
                                          icon: Icon(
                                            Icons.content_copy_rounded,
                                            size: 14,
                                            color: theme.inkSoft,
                                          ),
                                          onPressed: () =>
                                              _copySingleEntry(entry),
                                        ),
                                        if (hasDetails)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 6,
                                            ),
                                            child: Icon(
                                              expanded
                                                  ? Icons.expand_less_rounded
                                                  : Icons.expand_more_rounded,
                                              size: 16,
                                              color: theme.inkFaint,
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (expanded && hasDetails) ...<Widget>[
                                      const SizedBox(height: 8),
                                      Container(
                                        width: double.infinity,
                                        constraints: const BoxConstraints(
                                          maxHeight: 360,
                                        ),
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: theme.canvas,
                                          borderRadius: VelaRadius.smAll,
                                          border: Border.all(
                                            color: theme.border,
                                          ),
                                        ),
                                        child: SingleChildScrollView(
                                          key: Key(
                                            'vela_devlog_detail_scroll_${entry.id}',
                                          ),
                                          child: SelectableText(
                                            entry.details!,
                                            style: VelaTypography.mono(
                                              fontSize: 11,
                                              height: 1.45,
                                              color: theme.inkSoft,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
          ),

          // 底部操作栏：复制排障日志 / 清空
          const VelaHairlineDivider(),
          Container(
            color: theme.surface,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '共 ${_entries.length} 条',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.tabular(
                      fontSize: 12,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                VelaPillButton(
                  key: const Key('vela_devlog_copy_btn'),
                  label: '复制排障日志',
                  icon: Icons.copy_all_rounded,
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.gold,
                  onPressed: (_loading || _error != null)
                      ? null
                      : _copyDiagnosticBundle,
                ),
                const SizedBox(width: 8),
                VelaPillButton(
                  key: const Key('vela_devlog_clear_btn'),
                  label: VelaL10n.common.clear,
                  icon: Icons.delete_sweep_outlined,
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.danger,
                  onPressed: _entries.isEmpty ? null : _clear,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
