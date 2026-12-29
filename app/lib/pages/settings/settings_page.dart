import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/llm_endpoint_preview.dart';
import '../../state/models.dart';
import 'dev_diagnostics_sheet.dart';
import 'extensions_scripts_section.dart';
import 'image_studio_section.dart';
import 'lan_sync_panel.dart';
import 'media_atelier_widgets.dart';
import 'quick_phrases_section.dart';
import 'tts_studio_section.dart';

/// 仅用于测试拦截外部浏览器跳转；生产环境直接走 `url_launcher`。
@visibleForTesting
Future<bool> Function(Uri uri)? debugLaunchExternalUrl;

Future<bool> _launchHttpsExternal(String rawUrl) async {
  if (!isSafeHttpsUrl(rawUrl)) return false;
  final uri = Uri.parse(rawUrl.trim());
  final override = debugLaunchExternalUrl;
  if (override != null) {
    return override(uri);
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// 域 3 · 设置工坊（强制采用 `VelaWorkshopScope` 冷静石膏浅色 / 黑曜石暗色材质）：
/// 设置目录与各分区详情。
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.shellController,
    required this.settingsController,
    this.onOpenTrash,
    this.mobileDirectoryActions = const <Widget>[],
  });

  final AppShellController shellController;
  final SettingsController settingsController;
  final VoidCallback? onOpenTrash;
  final List<Widget> mobileDirectoryActions;

  Future<void> _requestExitMobileDetail() async {
    if (!settingsController.mobileInDetail) return;
    if (!await settingsController.confirmLeaveInlineEditor()) return;
    settingsController.exitMobileDetail();
  }

  Future<void> _requestSwitchSection(
    SettingsSection next, {
    required bool isNarrow,
  }) async {
    if (settingsController.section == next &&
        (!isNarrow || settingsController.mobileInDetail)) {
      return;
    }
    if (!await settingsController.confirmLeaveInlineEditor()) return;
    settingsController.setSection(next);
  }

  String _sectionTitle(SettingsSection section) => switch (section) {
    SettingsSection.modelsAndMedia => VelaL10n.workshop.modelsAndMedia,
    SettingsSection.memoryAndNarrative => VelaL10n.workshop.memoryAndNarrative,
    SettingsSection.appearanceAndReading =>
      VelaL10n.workshop.appearanceAndReading,
    SettingsSection.backupAndStorage => VelaL10n.workshop.backupAndStorage,
    SettingsSection.extensionsAndScripts =>
      VelaL10n.workshop.extensionsAndScripts,
  };

  Widget _buildMobileDirectory(BuildContext context, VelaTheme theme) {
    final llms = settingsController.providersOf(ProviderKind.llm);
    final imgProfiles = settingsController.imageProfiles;
    final ttsProfiles = settingsController.ttsProfiles;
    final policy = settingsController.policy;
    final app = shellController.appearance;
    final dav = settingsController.webDav;
    final storage = settingsController.storage;
    final pluginCount = settingsController.plugins
        .where((p) => p.enabled)
        .length;

    final entries = <(SettingsSection, String, String, IconData, Color)>[
      (
        SettingsSection.modelsAndMedia,
        VelaL10n.workshop.modelsAndMedia,
        '${llms.length} 个文本模型 · ${imgProfiles.length} 个生图方案 · ${ttsProfiles.length} 个语音',
        Icons.hub_outlined,
        theme.teaGold,
      ),
      (
        SettingsSection.memoryAndNarrative,
        VelaL10n.workshop.memoryAndNarrative,
        '严格角色视角（防全知） · ${policy.defaultEpistemicStrict ? '已开' : '已关'}',
        Icons.auto_stories_outlined,
        theme.entity,
      ),
      (
        SettingsSection.appearanceAndReading,
        VelaL10n.workshop.appearanceAndReading,
        '${app.isDark ? VelaL10n.workshop.darkCurtain : VelaL10n.workshop.lightPaper} · ${app.useSerif ? VelaL10n.workshop.serifFont : VelaL10n.workshop.sansFont}',
        Icons.palette_outlined,
        theme.terracotta,
      ),
      (
        SettingsSection.backupAndStorage,
        VelaL10n.workshop.backupAndStorage,
        '${dav.enabled ? 'WebDAV 已配置' : '本地归档'} · 可回收 ${StorageStatsVm.formatBytes(storage.reclaimableCacheBytes)}',
        Icons.cloud_done_outlined,
        theme.success,
      ),
      (
        SettingsSection.extensionsAndScripts,
        VelaL10n.workshop.extensionsAndScripts,
        '已启用 ${policy.enabledModuleCount} 个官方模块 · $pluginCount 个第三方插件',
        Icons.extension_outlined,
        theme.teaGold,
      ),
    ];

    return Column(
      key: const Key('vela_settings_mobile_directory'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          height: 56,
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            color: theme.surface,
            border: Border(bottom: BorderSide(color: theme.border)),
          ),
          child: Row(
            children: <Widget>[
              Text(
                VelaL10n.nav.settings,
                style: VelaTypography.editorialTitle(
                  fontSize: 18,
                  color: theme.ink,
                ),
              ),
              const Spacer(),
              ...mobileDirectoryActions,
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: <Widget>[
              Material(
                color: theme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: theme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < entries.length; i++) ...<Widget>[
                      if (i > 0) const VelaHairlineDivider(indent: 62),
                      _MobileDirectoryTile(
                        tileKey: Key('vela_settings_tab_${entries[i].$1.name}'),
                        icon: entries[i].$4,
                        iconColor: entries[i].$5,
                        title: entries[i].$2,
                        subtitle: entries[i].$3,
                        onTap: () => unawaited(
                          _requestSwitchSection(entries[i].$1, isNarrow: true),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Material(
                color: theme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: theme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _MobileDirectoryTile(
                  tileKey: const Key('vela_settings_dev_diagnostics_tile'),
                  icon: Icons.terminal_rounded,
                  iconColor: theme.inkSoft,
                  title: '开发者诊断',
                  subtitle: '脱敏内存日志环',
                  onTap: () => showDevDiagnosticsSheet(
                    context,
                    settingsController: settingsController,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return VelaWorkshopScope(
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[
          shellController,
          settingsController,
        ]),
        builder: (context, _) {
          final theme = VelaTheme.of(context);
          final section = settingsController.section;

          final navItems = <(SettingsSection, String, IconData)>[
            (
              SettingsSection.modelsAndMedia,
              VelaL10n.workshop.modelsAndMedia,
              Icons.hub_outlined,
            ),
            (
              SettingsSection.memoryAndNarrative,
              VelaL10n.workshop.memoryAndNarrative,
              Icons.auto_stories_outlined,
            ),
            (
              SettingsSection.appearanceAndReading,
              VelaL10n.workshop.appearanceAndReading,
              Icons.palette_outlined,
            ),
            (
              SettingsSection.backupAndStorage,
              VelaL10n.workshop.backupAndStorage,
              Icons.cloud_done_outlined,
            ),
            (
              SettingsSection.extensionsAndScripts,
              VelaL10n.workshop.extensionsAndScripts,
              Icons.extension_outlined,
            ),
          ];

          return LayoutBuilder(
            key: const Key('vela_settings_page'),
            builder: (context, constraints) {
              final isNarrow = VelaRailShell.isNarrowOf(context);
              final isWide = !isNarrow && constraints.maxWidth >= 820;
              final isMobileCompact = isNarrow;

              final content = switch (section) {
                SettingsSection.modelsAndMedia => _ModelsAndMediaSection(
                  settingsController: settingsController,
                  isMobileCompact: isMobileCompact,
                ),
                SettingsSection.memoryAndNarrative =>
                  _MemoryAndNarrativeSection(
                    settingsController: settingsController,
                    isMobileCompact: isMobileCompact,
                  ),
                SettingsSection.appearanceAndReading =>
                  _AppearanceAndReadingSection(
                    settingsController: settingsController,
                    shellController: shellController,
                    isMobileCompact: isMobileCompact,
                  ),
                SettingsSection.backupAndStorage => _BackupAndStorageSection(
                  onOpenTrash: onOpenTrash,
                  settingsController: settingsController,
                  isMobileCompact: isMobileCompact,
                ),
                SettingsSection.extensionsAndScripts =>
                  ExtensionsScriptsSection(
                    settingsController: settingsController,
                    isMobileCompact: isMobileCompact,
                  ),
              };

              if (isNarrow) {
                final inDetail = settingsController.mobileInDetail;
                final interceptPop =
                    shellController.destination == VelaDestination.settings &&
                    inDetail;
                final reducedMotion = velaReduceMotion(context);
                final duration = velaDuration(
                  context,
                  VelaMotion.fadeThroughMs,
                );

                final Widget mobileView = !inDetail
                    ? KeyedSubtree(
                        key: const ValueKey<String>(
                          'vela_settings_mobile_dir_view',
                        ),
                        child: _buildMobileDirectory(context, theme),
                      )
                    : PopScope(
                        key: const ValueKey<String>(
                          'vela_settings_mobile_detail_view',
                        ),
                        canPop: !interceptPop,
                        onPopInvokedWithResult: (didPop, _) {
                          if (!didPop &&
                              shellController.destination ==
                                  VelaDestination.settings &&
                              settingsController.mobileInDetail) {
                            unawaited(_requestExitMobileDetail());
                          }
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Container(
                              height: 56,
                              padding: const EdgeInsets.only(
                                left: 4,
                                right: 16,
                              ),
                              decoration: BoxDecoration(
                                color: theme.surface,
                                border: Border(
                                  bottom: BorderSide(color: theme.border),
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  IconButton(
                                    key: const Key(
                                      'vela_settings_mobile_back',
                                    ),
                                    tooltip: VelaL10n.nav.settings,
                                    onPressed: () =>
                                        unawaited(_requestExitMobileDetail()),
                                    icon: Icon(
                                      Icons.arrow_back_rounded,
                                      size: 21,
                                      color: theme.ink,
                                    ),
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                      padding: EdgeInsets.zero,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      _sectionTitle(section),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.editorialTitle(
                                        fontSize: 17,
                                        color: theme.ink,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(child: content),
                          ],
                        ),
                      );

                return AnimatedSwitcher(
                  duration: duration,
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
                    if (reducedMotion) return child;
                    final isDetailChild =
                        child.key ==
                        const ValueKey<String>(
                          'vela_settings_mobile_detail_view',
                        );
                    final offset = isDetailChild
                        ? const Offset(0.03, 0)
                        : const Offset(-0.03, 0);
                    return VelaMotion.guardTransparentPointer(
                      animation: animation,
                      child: FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: offset,
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: mobileView,
                );
              }

              // 桌面较窄窗口（720–928px）：顶部横向分区条，绝不回落为移动端 AppBar 或重复搜索入口
              if (!isWide) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: theme.surface,
                        border: Border(
                          bottom: BorderSide(color: theme.border),
                        ),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: navItems.map((entry) {
                            final active = entry.$1 == section;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: VelaPillButton(
                                key: Key('vela_settings_tab_${entry.$1.name}'),
                                label: entry.$2,
                                icon: entry.$3,
                                size: VelaButtonSize.sm,
                                variant: active
                                    ? VelaButtonVariant.gold
                                    : VelaButtonVariant.ghost,
                                onPressed: () => unawaited(
                                  _requestSwitchSection(
                                    entry.$1,
                                    isNarrow: false,
                                  ),
                                ),
                              ),
                            );
                          }).toList(growable: false),
                        ),
                      ),
                    ),
                    Expanded(child: content),
                  ],
                );
              }

              return Row(
                children: <Widget>[
                  Container(
                    width: 224,
                    decoration: BoxDecoration(
                      color: theme.surface,
                      border: Border(right: BorderSide(color: theme.border)),
                    ),
                    padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                VelaL10n.nav.settings,
                                style: VelaTypography.editorialTitle(
                                  fontSize: 17,
                                  color: theme.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '精密工坊',
                                style: VelaTypography.ui(
                                  fontSize: 11.5,
                                  color: theme.inkFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ...navItems.map((entry) {
                          final active = entry.$1 == section;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Material(
                              color: active
                                  ? theme.teaGoldSoft
                                  : Colors.transparent,
                              borderRadius: VelaRadius.mdAll,
                              child: InkWell(
                                key: Key('vela_settings_tab_${entry.$1.name}'),
                                borderRadius: VelaRadius.mdAll,
                                onTap: () => unawaited(
                                  _requestSwitchSection(
                                    entry.$1,
                                    isNarrow: false,
                                  ),
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: VelaRadius.mdAll,
                                    border: active
                                        ? Border.all(color: theme.teaGoldBorder)
                                        : Border.all(color: Colors.transparent),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        entry.$3,
                                        size: 16,
                                        color: active
                                            ? theme.terracotta
                                            : theme.inkSoft,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          entry.$2,
                                          style: VelaTypography.ui(
                                            fontSize: 13,
                                            fontWeight: active
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: active
                                                ? theme.ink
                                                : theme.inkSoft,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                  Expanded(child: content),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _MobileDirectoryTile extends StatelessWidget {
  const _MobileDirectoryTile({
    required this.tileKey,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Key tileKey;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: tileKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: theme.isDark ? 0.18 : 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.tabular(
                        fontSize: 12,
                        color: theme.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: theme.inkFaint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSettingsGroup extends StatelessWidget {
  const _MobileSettingsGroup({
    required this.title,
    required this.child,
    this.trailing,
    this.padding = const EdgeInsets.all(14),
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 2, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.inkSoft,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        Material(
          color: theme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      ],
    );
  }
}

/// 分区 1：模型与媒体（LLM / 生图与画风 / 5 家 TTS / STT / 搜索源 / MCP）。
class _ModelsAndMediaSection extends StatelessWidget {
  const _ModelsAndMediaSection({
    required this.settingsController,
    this.isMobileCompact = false,
  });

  final SettingsController settingsController;
  final bool isMobileCompact;

  static const List<(String, String, String, String)> _llmPresets =
      <(String, String, String, String)>[
        ('OpenAI', 'openai', 'https://api.openai.com/v1', 'gpt-4.1'),
        (
          'Anthropic',
          'anthropic',
          'https://api.anthropic.com/v1',
          'claude-sonnet-4-5',
        ),
        (
          'Gemini',
          'gemini',
          'https://generativelanguage.googleapis.com',
          'gemini-2.5-pro',
        ),
        ('DeepSeek', 'deepseek', 'https://api.deepseek.com/v1', 'deepseek-chat'),
        ('Ollama', 'ollama', 'http://127.0.0.1:11434', 'qwen2.5:14b'),
      ];

  Future<void> _openProviderModal(
    BuildContext context, {
    required ProviderKind kind,
    ProviderVm? editing,
    String initialName = '',
    String presetKey = 'custom',
    String initialEndpoint = '',
    String initialModel = '',
  }) {
    final dirty = VelaDirtyTracker();
    final initialIsDefault =
        editing?.isDefault ??
        (kind == ProviderKind.llm &&
            settingsController.providersOf(ProviderKind.llm).isEmpty);
    return showVelaModal<void>(
      context: context,
      title: editing == null
          ? '添加${_kindTitle(kind)}'
          : '编辑${_kindTitle(kind)}',
      maxWidth: kind == ProviderKind.llm ? 560 : 520,
      isDirty: () => dirty.isDirty,
      builder: (modalCtx) => _ProviderEditorModalBody(
        kind: kind,
        kindTitle: _kindTitle(kind),
        editing: editing,
        presetKey: editing?.presetKey ?? presetKey,
        initialName: editing?.name ?? initialName,
        initialEndpoint: editing?.endpoint ?? initialEndpoint,
        initialModel: editing?.modelId ?? initialModel,
        initialIsDefault: initialIsDefault,
        dirtyTracker: dirty,
        onSave: (provider, apiKeyPlaintext) => settingsController.saveProvider(
          provider,
          apiKeyPlaintext: apiKeyPlaintext,
        ),
        onListProviderModels: kind == ProviderKind.llm
            ? settingsController.listProviderModels
            : null,
        onNotice: settingsController.shell.showNotice,
        onDelete: editing == null
            ? null
            : () => settingsController.deleteProvider(editing.id),
        onSaved: () {
          dirty.markClean();
          Navigator.of(modalCtx).pop();
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  String _formatLlmParamSummary(ProviderVm p) {
    final parts = <String>[];
    if (p.streamMode == LlmStreamModeVm.pseudoStream) parts.add('假流式');
    if (p.contextWindow != null && p.contextWindow != defaultLlmContextWindow) {
      parts.add('上下文 ${p.contextWindow}');
    }
    if (p.temperature != null) {
      parts.add('温度 ${_fmtNum(p.temperature!)}');
    }
    if (p.topP != null) {
      parts.add('Top-P ${_fmtNum(p.topP!)}');
    }
    if (p.maxOutputTokens != null) {
      parts.add('上限 ${p.maxOutputTokens}');
    }
    final backend = p.llmBackend;
    if (p.topK != null &&
        (backend == LlmBackendKindVm.gemini ||
            backend == LlmBackendKindVm.anthropic ||
            backend == LlmBackendKindVm.ollama)) {
      parts.add('Top-K ${p.topK}');
    }
    if (p.frequencyPenalty != null &&
        (backend == LlmBackendKindVm.openAiCompat ||
            backend == LlmBackendKindVm.gemini)) {
      parts.add('频率惩罚 ${_fmtNum(p.frequencyPenalty!)}');
    }
    if (p.presencePenalty != null &&
        (backend == LlmBackendKindVm.openAiCompat ||
            backend == LlmBackendKindVm.gemini)) {
      parts.add('存在惩罚 ${_fmtNum(p.presencePenalty!)}');
    }
    if (p.reasoningEffort != null &&
        (backend == LlmBackendKindVm.openAiCompat ||
            backend == LlmBackendKindVm.gemini)) {
      parts.add('推理 ${p.reasoningEffort!.label}');
    }
    if (p.thinkingBudget != null &&
        (backend == LlmBackendKindVm.gemini ||
            backend == LlmBackendKindVm.anthropic)) {
      parts.add('思考预算 ${p.thinkingBudget}');
    }
    if (p.extraHeaders.isNotEmpty) {
      parts.add('${p.extraHeaders.length} 个请求头');
    }
    if (p.extraBodyJson.trim().isNotEmpty) {
      parts.add('已设 JSON');
    }
    return parts.join(' · ');
  }

  static String _fmtNum(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _kindTitle(ProviderKind kind) => switch (kind) {
    ProviderKind.llm => '大语言模型',
    ProviderKind.image => '生图方案',
    ProviderKind.tts => '语音朗读 (TTS)',
    ProviderKind.stt => '语音转写 (STT)',
    ProviderKind.search => '联网搜索源',
    ProviderKind.mcp => '外部 MCP Server',
  };

  void _openLlmPresetSheet(BuildContext context) {
    showVelaSideSheet<void>(
      context: context,
      title: '添加文本模型',
      subtitle: '选择厂商预设快速填入连接参数',
      width: 400,
      builder: (sheetCtx) {
        final theme = VelaTheme.of(sheetCtx);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < _llmPresets.length; i += 2) ...<Widget>[
                if (i > 0) const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    for (var j = i; j < i + 2; j++) ...<Widget>[
                      if (j > i) const SizedBox(width: 10),
                      if (j < _llmPresets.length)
                        Expanded(
                          child: Material(
                            color: theme.surfaceAlt.withValues(alpha: 0.55),
                            borderRadius: VelaRadius.mdAll,
                            child: InkWell(
                              key: Key('vela_llm_preset_${_llmPresets[j].$2}'),
                              borderRadius: VelaRadius.mdAll,
                              onTap: () {
                                final preset = _llmPresets[j];
                                Navigator.of(sheetCtx).pop();
                                _openProviderModal(
                                  context,
                                  kind: ProviderKind.llm,
                                  initialName: preset.$1,
                                  presetKey: preset.$2,
                                  initialEndpoint: preset.$3,
                                  initialModel: preset.$4,
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: VelaRadius.mdAll,
                                  border: Border.all(color: theme.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      _llmPresets[j].$1,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.ui(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: theme.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _llmPresets[j].$4,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.mono(
                                        fontSize: 11,
                                        color: theme.inkSoft,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const Expanded(child: SizedBox.shrink()),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildLlmItemBody(
    BuildContext context,
    VelaTheme theme,
    ProviderVm p,
  ) {
    final duplicating = settingsController.isDuplicatingProfile(p.id);
    final defaultBtn = VelaPillButton(
      key: Key('vela_llm_default_${p.id}'),
      label: p.isDefault ? '默认正文' : '设为默认正文',
      icon: p.isDefault
          ? Icons.check_circle_rounded
          : Icons.star_outline_rounded,
      size: VelaButtonSize.sm,
      variant: p.isDefault ? VelaButtonVariant.gold : VelaButtonVariant.ghost,
      onPressed: () {
        if (!p.isDefault) {
          settingsController.setDefaultLlm(p.id);
        }
      },
    );
    final duplicateBtn = VelaPillButton(
      key: Key('vela_llm_profile_duplicate_${p.id}'),
      label: '复制',
      icon: Icons.copy_rounded,
      size: VelaButtonSize.sm,
      variant: VelaButtonVariant.ghost,
      loading: duplicating,
      onPressed: duplicating
          ? null
          : () async {
              final copy = await settingsController.duplicateModelProfile(p.id);
              if (copy != null && context.mounted) {
                await _openProviderModal(
                  context,
                  kind: ProviderKind.llm,
                  editing: copy,
                );
              }
            },
    );
    final editBtn = VelaPillButton(
      key: Key('vela_llm_edit_${p.id}'),
      label: '编辑',
      icon: Icons.tune_rounded,
      size: VelaButtonSize.sm,
      variant: VelaButtonVariant.ghost,
      onPressed: () => _openProviderModal(
        context,
        kind: ProviderKind.llm,
        editing: p,
      ),
    );
    final credBadge = p.hasApiKey
        ? VelaStatusBadge(
            label: p.apiKeyMask,
            tone: VelaBadgeTone.success,
          )
        : VelaStatusBadge(
            label: p.transportNote.isEmpty ? '本地无密钥' : p.transportNote,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (isMobileCompact) ...<Widget>[
          Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.ui(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: theme.ink,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                p.modelId,
                style: VelaTypography.mono(
                  fontSize: 11.5,
                  color: theme.inkSoft,
                ),
              ),
              credBadge,
            ],
          ),
        ] else
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${p.name} · ${p.modelId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              credBadge,
            ],
          ),
        const SizedBox(height: 3),
        Text(
          '${p.llmBackend.label} · ${p.endpoint}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: VelaTypography.mono(fontSize: 11, color: theme.inkFaint),
        ),
        if (_formatLlmParamSummary(p).isNotEmpty) ...<Widget>[
          const SizedBox(height: 3),
          Text(
            _formatLlmParamSummary(p),
            style: VelaTypography.tabular(fontSize: 11.5, color: theme.inkSoft),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[defaultBtn, duplicateBtn, editBtn],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final llms = settingsController.providersOf(ProviderKind.llm);
    final search = settingsController.providersOf(ProviderKind.search);
    final mcps = settingsController.providersOf(ProviderKind.mcp);

    if (isMobileCompact) {
      final searchAndMcps = <ProviderVm>[...search, ...mcps];
      return ListView(
        key: const Key('vela_settings_models_section'),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
        children: <Widget>[
          _MobileSettingsGroup(
            title: '大语言模型',
            trailing: VelaPillButton(
              key: const Key('vela_llm_mobile_add_btn'),
              label: '+ 添加模型',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.gold,
              onPressed: () => _openLlmPresetSheet(context),
            ),
            padding: EdgeInsets.zero,
            child: llms.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '暂无模型配置',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        color: theme.inkSoft,
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (var i = 0; i < llms.length; i++) ...<Widget>[
                        if (i > 0) const VelaHairlineDivider(indent: 14),
                        Padding(
                          padding: const EdgeInsets.all(13),
                          child: _buildLlmItemBody(context, theme, llms[i]),
                        ),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          ImageStudioSection(
            settingsController: settingsController,
            isMobileCompact: true,
          ),
          const SizedBox(height: 16),
          TtsStudioSection(
            settingsController: settingsController,
            isMobileCompact: true,
            onAddStt: () => _openProviderModal(
              context,
              kind: ProviderKind.stt,
              initialName: 'Whisper 语音转写',
              presetKey: 'openai_stt',
              initialEndpoint: 'https://api.openai.com/v1/audio/transcriptions',
              initialModel: 'whisper-1',
            ),
            onEditStt: (p) => _openProviderModal(
              context,
              kind: ProviderKind.stt,
              editing: p,
            ),
          ),
          const SizedBox(height: 16),
          _MobileSettingsGroup(
            title: VelaL10n.workshop.searchAndMcp,
            trailing: VelaPillButton(
              key: const Key('vela_add_mcp_btn'),
              label: '+ MCP',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.gold,
              onPressed: () => _openProviderModal(
                context,
                kind: ProviderKind.mcp,
                initialName: '自定义 MCP 工具',
                presetKey: 'http',
                initialEndpoint: 'http://127.0.0.1:8787/mcp',
                initialModel: 'streamable-http',
              ),
            ),
            padding: EdgeInsets.zero,
            child: searchAndMcps.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '暂无搜索源或外部 MCP',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        color: theme.inkSoft,
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (var i = 0; i < searchAndMcps.length; i++) ...<Widget>[
                        if (i > 0) const VelaHairlineDivider(indent: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: _CompactProviderRow(
                            provider: searchAndMcps[i],
                            flat: true,
                            onEdit: () => _openProviderModal(
                              context,
                              kind: searchAndMcps[i].kind,
                              editing: searchAndMcps[i],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      );
    }

    return ListView(
      key: const Key('vela_settings_models_section'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
      children: <Widget>[
        // 1. 大语言模型预设池 + 快速预设 + 默认正文 AI 指定
        VelaWorkshopPanel(
          title: '大语言模型（LLM）',
          subtitle: '一键套用主流或本地预设；各模块专用模型在「扩展与模块」中就近选择',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _llmPresets.map((p) {
                  return VelaPillButton(
                    key: Key('vela_llm_preset_${p.$2}'),
                    label: '+ ${p.$1}',
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.secondary,
                    onPressed: () => _openProviderModal(
                      context,
                      kind: ProviderKind.llm,
                      initialName: p.$1,
                      presetKey: p.$2,
                      initialEndpoint: p.$3,
                      initialModel: p.$4,
                    ),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 12),
              ...llms.map(
                (p) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.surfaceAlt.withValues(alpha: 0.45),
                      borderRadius: VelaRadius.mdAll,
                      border: Border.all(color: theme.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _buildLlmItemBody(context, theme, p),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. SceneWeave 生图核心配置区（3-Tab 模型方案 / 提示词预设 / 画风预设 + 连接抽屉 + 行为设置）
        ImageStudioSection(settingsController: settingsController),
        const SizedBox(height: 16),

        // 3. 语音与 5 家 TTS（OpenAI / Fish Audio / MiMo / MiniMax / GPT-SoVITS）+ STT
        TtsStudioSection(
          settingsController: settingsController,
          onAddStt: () => _openProviderModal(
            context,
            kind: ProviderKind.stt,
            initialName: 'Whisper 语音转写',
            presetKey: 'openai_stt',
            initialEndpoint: 'https://api.openai.com/v1/audio/transcriptions',
            initialModel: 'whisper-1',
          ),
          onEditStt: (p) => _openProviderModal(
            context,
            kind: ProviderKind.stt,
            editing: p,
          ),
        ),
        const SizedBox(height: 16),

        // 4. 联网搜索源 & 标准 MCP Server
        VelaWorkshopPanel(
          title: VelaL10n.workshop.searchAndMcp,
          subtitle: 'Tavily / SearXNG / Serper 联网搜索，以及标准 MCP 外部工具挂载',
          trailing: VelaPillButton(
            key: const Key('vela_add_mcp_btn'),
            label: '挂载 MCP',
            icon: Icons.extension_outlined,
            size: VelaButtonSize.sm,
            variant: VelaButtonVariant.gold,
            onPressed: () => _openProviderModal(
              context,
              kind: ProviderKind.mcp,
              initialName: '自定义 MCP 工具',
              presetKey: 'http',
              initialEndpoint: 'http://127.0.0.1:8787/mcp',
              initialModel: 'streamable-http',
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ...search.map(
                (p) => _CompactProviderRow(
                  provider: p,
                  onEdit: () => _openProviderModal(
                    context,
                    kind: p.kind,
                    editing: p,
                  ),
                ),
              ),
              ...mcps.map(
                (p) => _CompactProviderRow(
                  provider: p,
                  onEdit: () => _openProviderModal(
                    context,
                    kind: p.kind,
                    editing: p,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CompactProviderRow extends StatelessWidget {
  const _CompactProviderRow({
    required this.provider,
    this.flat = false,
    this.onEdit,
  });

  final ProviderVm provider;
  final bool flat;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final row = Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                provider.name,
                style: VelaTypography.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.ink,
                ),
              ),
              Text(
                '${provider.modelId} · ${provider.endpoint}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.mono(fontSize: 11, color: theme.inkSoft),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        VelaStatusBadge(
          label: provider.enabled ? '已启用' : '已停用',
          tone: provider.enabled
              ? VelaBadgeTone.success
              : VelaBadgeTone.neutral,
          dot: provider.enabled,
        ),
        if (onEdit != null) ...<Widget>[
          const SizedBox(width: 4),
          VelaPillButton(
            key: Key('vela_provider_edit_${provider.id}'),
            label: '编辑',
            icon: Icons.tune_rounded,
            size: VelaButtonSize.sm,
            variant: VelaButtonVariant.ghost,
            onPressed: onEdit,
          ),
        ],
      ],
    );
    if (flat) return row;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.surfaceAlt.withValues(alpha: 0.42),
          borderRadius: VelaRadius.smAll,
          border: Border.all(color: theme.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: row,
        ),
      ),
    );
  }
}

/// 叙事与视角仅保留视角偏好，官方模块统一在扩展中心管理。
class _MemoryAndNarrativeSection extends StatelessWidget {
  const _MemoryAndNarrativeSection({
    required this.settingsController,
    this.isMobileCompact = false,
  });

  final SettingsController settingsController;
  final bool isMobileCompact;

  @override
  Widget build(BuildContext context) {
    final p = settingsController.policy;

    final strict = SwitchListTile.adaptive(
      key: const Key('vela_policy_epistemic'),
      contentPadding: EdgeInsets.zero,
      title: const Text('严格角色视角（防全知）'),
      subtitle: const Text('角色仅能回忆亲见或被告知的事实'),
      value: p.defaultEpistemicStrict,
      onChanged: (v) {
        VelaHaptics.selection();
        settingsController.updatePolicy(p.copyWith(defaultEpistemicStrict: v));
      },
    );
    return ListView(
      key: const Key('vela_settings_memory_section'),
      padding: isMobileCompact
          ? const EdgeInsets.fromLTRB(14, 14, 14, 32)
          : const EdgeInsets.fromLTRB(22, 18, 22, 40),
      children: [
        VelaWorkshopPanel(child: strict),
        const SizedBox(height: 14),
        VelaWorkshopPanel(
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('官方扩展模块已收纳至「扩展与模块」'),
              VelaPillButton(
                label: '前往管理',
                size: VelaButtonSize.sm,
                onPressed: () => settingsController.setSection(
                  SettingsSection.extensionsAndScripts,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 分区 3：外观与阅读（暖绒纸页 / 暗场剧幕、衬线/无衬线、三档字号、减弱动效）。
class _AppearanceAndReadingSection extends StatelessWidget {
  final SettingsController settingsController;

  const _AppearanceAndReadingSection({
    required this.settingsController,
    required this.shellController,
    this.isMobileCompact = false,
  });

  final AppShellController shellController;
  final bool isMobileCompact;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final app = shellController.appearance;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            VelaSegmentedSwitch<bool>(
              value: app.isDark,
              onChanged: (dark) => shellController.updateAppearance(
                app.copyWith(isDark: dark),
              ),
              options: <VelaSegmentOption<bool>>[
                VelaSegmentOption(
                  value: false,
                  label: VelaL10n.workshop.lightPaper,
                  icon: Icons.wb_sunny_outlined,
                ),
                VelaSegmentOption(
                  value: true,
                  label: VelaL10n.workshop.darkCurtain,
                  icon: Icons.nights_stay_outlined,
                ),
              ],
            ),
            VelaSegmentedSwitch<bool>(
              value: app.useSerif,
              onChanged: (serif) => shellController.updateAppearance(
                app.copyWith(useSerif: serif),
              ),
              options: <VelaSegmentOption<bool>>[
                VelaSegmentOption(
                  value: true,
                  label: VelaL10n.workshop.serifFont,
                ),
                VelaSegmentOption(
                  value: false,
                  label: VelaL10n.workshop.sansFont,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Text(
              '正文阅读字号',
              style: VelaTypography.ui(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.ink,
              ),
            ),
            const Spacer(),
            VelaStatusBadge(
              label: app.fontScale < 0.96
                  ? '紧凑'
                  : (app.fontScale > 1.06 ? '舒适大字' : '标准 17px'),
              tone: VelaBadgeTone.gold,
            ),
          ],
        ),
        Slider(
          key: const Key('vela_font_scale_slider'),
          min: 0.92,
          max: 1.12,
          divisions: 10,
          value: app.fontScale.clamp(0.92, 1.12),
          onChanged: (v) =>
              shellController.previewAppearance(app.copyWith(fontScale: v)),
          onChangeEnd: (v) =>
              shellController.updateAppearance(app.copyWith(fontScale: v)),
        ),
        Text('行高 · ${app.lineHeight.toStringAsFixed(2)}'),
        Slider(
          key: const Key('vela_line_height'),
          min: 1.4,
          max: 2.4,
          divisions: 20,
          value: app.lineHeight,
          onChanged: (v) =>
              shellController.previewAppearance(app.copyWith(lineHeight: v)),
          onChangeEnd: (v) =>
              shellController.updateAppearance(app.copyWith(lineHeight: v)),
        ),
        Text('行宽 · ${app.lineWidth.round()}'),
        Slider(
          key: const Key('vela_line_width'),
          min: 480,
          max: 960,
          divisions: 24,
          value: app.lineWidth,
          onChanged: (v) =>
              shellController.previewAppearance(app.copyWith(lineWidth: v)),
          onChangeEnd: (v) =>
              shellController.updateAppearance(app.copyWith(lineWidth: v)),
        ),
        const SizedBox(height: 8),
        Theme(
          data: buildVelaThemeData(app.stageTheme),
          child: Builder(
            builder: (stageCtx) {
              final st = VelaTheme.of(stageCtx);
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: st.canvas,
                  borderRadius: VelaRadius.mdAll,
                  border: Border.all(color: st.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: app.lineWidth),
                        child: Text(
                          '铜铃在湿冷的海雾里轻响了一声。沈清梧用竹镇纸压住发潮的《潮汐志》，将青瓷茶盏往前推了半寸。',
                          style: VelaTypography.reading(
                            serif: app.useSerif,
                            scale: app.fontScale,
                            color: st.ink,
                        ).copyWith(height: app.lineHeight),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        SwitchListTile.adaptive(
          key: const Key('vela_reduce_motion_switch'),
          contentPadding: EdgeInsets.zero,
          title: Text(VelaL10n.workshop.reduceMotion),
          subtitle: const Text('关闭扫光、脉冲波纹与滑动过渡'),
          value: app.reduceMotion,
          onChanged: (v) {
            VelaHaptics.selection();
            shellController.updateAppearance(app.copyWith(reduceMotion: v));
          },
        ),
        if (isMobileCompact ||
            (!kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS))) ...<Widget>[
          const VelaHairlineDivider(),
          SwitchListTile.adaptive(
            key: const Key('vela_appearance_hide_status_bar'),
            contentPadding: EdgeInsets.zero,
            title: const Text('隐藏顶部状态栏'),
            subtitle: const Text('全屏沉浸阅读，灵动岛悬浮显示运行动态'),
            value: app.hideStatusBar,
            onChanged: (v) {
              VelaHaptics.selection();
              shellController.setHideStatusBar(v);
            },
          ),
        ],
        const VelaHairlineDivider(),
        QuickPhrasesSection(
          key: const Key('vela_quick_phrases_section'),
          settings: settingsController,
        ),
      ],
    );

    if (isMobileCompact) {
      return ListView(
        key: const Key('vela_settings_appearance_section'),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
        children: <Widget>[
          _MobileSettingsGroup(title: '剧幕明暗与正文排版', child: body),
        ],
      );
    }

    return ListView(
      key: const Key('vela_settings_appearance_section'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
      children: <Widget>[
        VelaWorkshopPanel(
          title: '剧幕明暗与正文排版',
          subtitle: '舞台采用暖绒纸页 / 暗场剧幕，设置自动切换石膏 / 黑曜石工坊材质',
          child: body,
        ),
      ],
    );
  }
}

/// 分区 4：备份与存储（可视化空间条 + 一键安全 GC + 本地/端到端加密全量备份 + 折叠 WebDAV 云端快照）。
class _BackupAndStorageSection extends StatefulWidget {
  const _BackupAndStorageSection({
    required this.settingsController,
    required this.onOpenTrash,
    this.isMobileCompact = false,
  });

  final VoidCallback? onOpenTrash;
  final SettingsController settingsController;
  final bool isMobileCompact;

  @override
  State<_BackupAndStorageSection> createState() =>
      _BackupAndStorageSectionState();
}

class _BackupAndStorageSectionState extends State<_BackupAndStorageSection> {
  final TextEditingController _passphraseCtrl = TextEditingController();
  final TextEditingController _passphraseConfirmCtrl = TextEditingController();
  final TextEditingController _webDavPassphraseCtrl = TextEditingController();
  late final TextEditingController _davUrlCtrl;
  late final TextEditingController _davUserCtrl;
  late final TextEditingController _davPassCtrl;
  late final TextEditingController _davPathCtrl;
  bool _webDavExpanded = false;
  bool _checkingGc = false;
  String? _encryptError;

  Future<void> _handleRunSafeGc() async {
    if (_checkingGc || widget.settingsController.isRunningGc) return;
    setState(() => _checkingGc = true);
    final StorageStatsVm? fresh;
    try {
      fresh = await widget.settingsController.refreshStorageStats();
    } finally {
      if (mounted) setState(() => _checkingGc = false);
    }
    if (!mounted) return;
    if (fresh == null) {
      widget.settingsController.shell.showNotice('读取存储统计失败，请稍后重试');
      return;
    }
    final reclaimable = fresh.reclaimableCacheBytes;
    if (reclaimable <= 0) {
      widget.settingsController.shell.showNotice(
        '当前空间已洁净，没有可回收的冗余缓存',
      );
      return;
    }
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: '一键安全清理？',
      message:
          '将清理约 ${StorageStatsVm.formatBytes(reclaimable)} 未被引用的冗余缓存，正在使用的角色、剧情与媒体库内容均不受影响。',
      confirmLabel: '开始清理',
    );
    if (!confirmed || !mounted) return;
    await widget.settingsController.runSafeGc();
  }

  @override
  void initState() {
    super.initState();
    final dav = widget.settingsController.webDav;
    _davUrlCtrl = TextEditingController(text: dav.serverUrl);
    _davUserCtrl = TextEditingController(text: dav.username);
    _davPassCtrl = TextEditingController();
    _davPathCtrl = TextEditingController(text: dav.remotePath);
    if (widget.settingsController.remoteMediaCache == null &&
        !widget.settingsController.remoteMediaCacheUnavailable) {
      unawaited(widget.settingsController.refreshRemoteMediaCacheStats());
    }
  }

  @override
  void dispose() {
    _passphraseCtrl.dispose();
    _passphraseConfirmCtrl.dispose();
    _webDavPassphraseCtrl.dispose();
    _davUrlCtrl.dispose();
    _davUserCtrl.dispose();
    _davPassCtrl.dispose();
    _davPathCtrl.dispose();
    super.dispose();
  }

  Widget _buildCheckUpdateButton() {
    final checking = widget.settingsController.checkingAppUpdate;
    return VelaPillButton(
      key: const Key('vela_check_app_update_btn'),
      label: checking ? '检查中…' : '检查更新',
      icon: Icons.system_update_alt_rounded,
      variant: VelaButtonVariant.secondary,
      size: VelaButtonSize.sm,
      loading: checking,
      onPressed: checking ? null : widget.settingsController.checkAppUpdate,
    );
  }

  Future<void> _exportEncrypted() async {
    // 加密口令严禁 .trim()，完整保留用户口令中的首尾空格
    final p1 = _passphraseCtrl.text;
    final p2 = _passphraseConfirmCtrl.text;
    if (p1.length < 6) {
      setState(() => _encryptError = '口令至少需要 6 位字符');
      return;
    }
    if (p1 != p2) {
      setState(() => _encryptError = '两次输入的口令不一致');
      return;
    }
    setState(() => _encryptError = null);
    try {
      await widget.settingsController.createLocalBackup(
        encrypted: true,
        passphrase: p1,
      );
      if (!mounted) return;
      // 仅当输入框仍是本次提交的值时清空，绝不误清用户新输入
      if (_passphraseCtrl.text == p1) {
        _passphraseCtrl.clear();
      }
      if (_passphraseConfirmCtrl.text == p2) {
        _passphraseConfirmCtrl.clear();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _encryptError = '导出失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final stats = widget.settingsController.storage;
    final remoteCache = widget.settingsController.remoteMediaCache;
    final remoteCacheUnavailable =
        widget.settingsController.remoteMediaCacheUnavailable;
    final clearingRemoteCache =
        widget.settingsController.isClearingRemoteMediaCache;
    final remoteCacheSubtitle = remoteCacheUnavailable
        ? '暂不可用'
        : remoteCache == null
        ? '加载中…'
        : (remoteCache.fileCount > 0 || remoteCache.totalBytes > 0
              ? '${remoteCache.fileCount} 项 · ${StorageStatsVm.formatBytes(remoteCache.totalBytes)}'
              : '0 项');
    final canClearRemoteCache =
        !clearingRemoteCache &&
        remoteCache != null &&
        (remoteCache.fileCount > 0 || remoteCache.totalBytes > 0);
    final dav = widget.settingsController.webDav;
    final total = math.max(1, stats.totalBytes);

    int flexOf(int bytes) =>
        bytes <= 0 ? 0 : ((bytes / total) * 100).round().clamp(4, 100);

    final isMobile = widget.isMobileCompact;
    final consumers = stats.topConsumers.toList()
      ..sort((a, b) => b.byteLength.compareTo(a.byteLength));
    final storageBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ClipRRect(
          borderRadius: VelaRadius.pillAll,
          child: SizedBox(
            height: 10,
            child: ColoredBox(
              color: theme.surfaceAlt,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (flexOf(stats.storyKnowledgeBytes) > 0)
                    Expanded(
                      flex: flexOf(stats.storyKnowledgeBytes),
                      child: ColoredBox(color: theme.entity),
                    ),
                  if (flexOf(stats.imageBytes) > 0)
                    Expanded(
                      flex: flexOf(stats.imageBytes),
                      child: ColoredBox(color: theme.teaGold),
                    ),
                  if (flexOf(stats.audioBytes) > 0)
                    Expanded(
                      flex: flexOf(stats.audioBytes),
                      child: ColoredBox(color: theme.terracotta),
                    ),
                  if (flexOf(stats.reclaimableCacheBytes) > 0)
                    Expanded(
                      flex: flexOf(stats.reclaimableCacheBytes),
                      child: ColoredBox(color: theme.inkFaint),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          children: <Widget>[
            _StorageLegend(
              color: theme.entity,
              label: '故事与认知',
              bytes: stats.storyKnowledgeBytes,
            ),
            _StorageLegend(
              color: theme.teaGold,
              label: '图片资产',
              bytes: stats.imageBytes,
            ),
            _StorageLegend(
              color: theme.terracotta,
              label: '音频资产',
              bytes: stats.audioBytes,
            ),
            _StorageLegend(
              color: theme.inkFaint,
              label: '可回收缓存',
              bytes: stats.reclaimableCacheBytes,
            ),
          ],
        ),
        if (consumers.isNotEmpty)
          ExpansionTile(
            title: const Text('空间占用前十'),
            tilePadding: EdgeInsets.zero,
            children: [
              for (final item in consumers.take(10))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    (item.kind == 'session' ? '会话 · ' : '剧本 · ') + item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(StorageStatsVm.formatBytes(item.byteLength)),
                  subtitle: LinearProgressIndicator(
                    value:
                        item.byteLength /
                        math.max(1, consumers.first.byteLength),
                    color: theme.teaGold,
                  ),
                ),
            ],
          ),
        ListTile(
          key: const Key('vela_remote_media_cache_row'),
          contentPadding: EdgeInsets.zero,
          title: const Text('远程图床缓存'),
          subtitle: Text(
            remoteCacheSubtitle,
            key: const Key('vela_remote_media_cache_stats'),
          ),
          trailing: VelaPillButton(
            key: const Key('vela_remote_media_cache_clear_btn'),
            label: clearingRemoteCache ? '清理中…' : '清理',
            icon: Icons.cleaning_services_outlined,
            variant: VelaButtonVariant.secondary,
            size: VelaButtonSize.sm,
            loading: clearingRemoteCache,
            onPressed: canClearRemoteCache
                ? widget.settingsController.clearRemoteMediaCache
                : null,
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('回收站 · 保留 30 天'),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onOpenTrash,
        ),
      ],
    );

    final backupBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (isMobile) ...<Widget>[
          SizedBox(
            width: double.infinity,
            child: VelaPillButton(
              key: const Key('vela_backup_standard_btn'),
              label: VelaL10n.workshop.standardBackup,
              icon: Icons.archive_outlined,
              variant: VelaButtonVariant.secondary,
              onPressed: () => widget.settingsController
                  .createLocalBackup(encrypted: false),
            ),
          ),
          if (widget.settingsController.lastBackupResult != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              widget.settingsController.lastBackupResult!,
              key: const Key('vela_backup_result_text'),
              style: VelaTypography.ui(fontSize: 12, color: theme.success),
            ),
          ],
        ] else
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              VelaPillButton(
                key: const Key('vela_backup_standard_btn'),
                label: VelaL10n.workshop.standardBackup,
                icon: Icons.archive_outlined,
                variant: VelaButtonVariant.secondary,
                onPressed: () => widget.settingsController
                    .createLocalBackup(encrypted: false),
              ),
              if (widget.settingsController.lastBackupResult != null)
                Text(
                  widget.settingsController.lastBackupResult!,
                  key: const Key('vela_backup_result_text'),
                  style: VelaTypography.ui(fontSize: 12, color: theme.success),
                ),
            ],
          ),
        const SizedBox(height: 14),
        const VelaHairlineDivider(label: '端到端加密全量含密钥备份'),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          breakpoint: 420,
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            TextField(
              key: const Key('vela_backup_passphrase_field'),
              controller: _passphraseCtrl,
              obscureText: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '加密口令（至少 6 位）',
              ),
            ),
            TextField(
              key: const Key('vela_backup_passphrase_confirm'),
              controller: _passphraseConfirmCtrl,
              obscureText: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _exportEncrypted(),
              decoration: const InputDecoration(labelText: '确认口令'),
            ),
          ],
        ),
        if (_encryptError != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            _encryptError!,
            key: const Key('vela_backup_encrypt_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 10),
        if (isMobile)
          SizedBox(
            width: double.infinity,
            child: VelaPillButton(
              key: const Key('vela_backup_encrypted_btn'),
              label: VelaL10n.workshop.encryptedBackup,
              icon: Icons.lock_outline_rounded,
              variant: VelaButtonVariant.primary,
              onPressed: _exportEncrypted,
            ),
          )
        else
          Align(
            alignment: Alignment.centerRight,
            child: VelaPillButton(
              key: const Key('vela_backup_encrypted_btn'),
              label: VelaL10n.workshop.encryptedBackup,
              icon: Icons.lock_outline_rounded,
              variant: VelaButtonVariant.primary,
              onPressed: _exportEncrypted,
            ),
          ),
      ],
    );

    final webDavBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InkWell(
          key: const Key('vela_webdav_toggle'),
          borderRadius: VelaRadius.smAll,
          onTap: () => setState(() {
            _webDavExpanded = !_webDavExpanded;
            if (_webDavExpanded &&
                _davUrlCtrl.text.isEmpty &&
                dav.serverUrl.isNotEmpty) {
              _davUrlCtrl.text = dav.serverUrl;
              _davUserCtrl.text = dav.username;
              _davPathCtrl.text = dav.remotePath;
            }
          }),
          child: Row(
            children: <Widget>[
              Icon(Icons.cloud_sync_outlined, size: 18, color: theme.teaGold),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      VelaL10n.workshop.webdavTitle,
                      style: VelaTypography.ui(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                    Text(
                      '上次同步：${dav.lastBackupLabel} · ${dav.snapshots.length} 个云端快照',
                      style: VelaTypography.tabular(
                        fontSize: 12,
                        color: theme.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                _webDavExpanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: theme.inkSoft,
              ),
            ],
          ),
        ),
        if (widget.settingsController.lastWebDavRestore case final result?)
          Text(
            result,
            key: const Key('vela_backup_result_text'),
            style: VelaTypography.ui(fontSize: 12, color: theme.success),
          ),
        if (_webDavExpanded) ...<Widget>[
          const SizedBox(height: 14),
          TextField(
            key: const Key('vela_webdav_url_field'),
            controller: _davUrlCtrl,
            decoration: const InputDecoration(labelText: 'WebDAV 服务器地址'),
          ),
          const SizedBox(height: 10),
          AtelierResponsiveRow(
            breakpoint: 480,
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              TextField(
                controller: _davUserCtrl,
                decoration: const InputDecoration(labelText: '用户名'),
              ),
              TextField(
                controller: _davPassCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: dav.hasPassword ? '密码（已保存，留空不改）' : '密码',
                ),
              ),
              TextField(
                controller: _davPathCtrl,
                decoration: const InputDecoration(labelText: '远端目录'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('vela_webdav_passphrase_field'),
            controller: _webDavPassphraseCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: '云端加密 / 解密口令（加密快照上传与恢复时使用）',
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              VelaPillButton(
                key: const Key('vela_webdav_save_btn'),
                label: '保存配置',
                variant: VelaButtonVariant.secondary,
                size: VelaButtonSize.sm,
                onPressed: () {
                  final rawPass = _davPassCtrl.text;
                  widget.settingsController.saveWebDav(
                    dav.copyWith(
                      enabled: true,
                      serverUrl: _davUrlCtrl.text.trim(),
                      username: _davUserCtrl.text.trim(),
                      remotePath: _davPathCtrl.text.trim(),
                      hasPassword: dav.hasPassword || rawPass.isNotEmpty,
                    ),
                    passwordPlaintext: rawPass.isEmpty ? null : rawPass,
                  );
                },
              ),
              VelaPillButton(
                key: const Key('vela_webdav_test_btn'),
                label: '测试连接',
                icon: Icons.wifi_tethering_rounded,
                variant: VelaButtonVariant.secondary,
                size: VelaButtonSize.sm,
                onPressed: widget.settingsController.testWebDav,
              ),
              VelaPillButton(
                key: const Key('vela_webdav_upload_btn'),
                label: '上传加密快照',
                icon: Icons.cloud_upload_outlined,
                variant: VelaButtonVariant.primary,
                size: VelaButtonSize.sm,
                onPressed: () {
                  final pass = _webDavPassphraseCtrl.text;
                  widget.settingsController.uploadWebDavSnapshot(
                    encrypted: true,
                    passphrase: pass.isEmpty ? null : pass,
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          const VelaHairlineDivider(label: '云端快照列表'),
          const SizedBox(height: 10),
          ...dav.snapshots.map(
            (snap) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.surfaceAlt.withValues(alpha: 0.45),
                  borderRadius: VelaRadius.smAll,
                  border: Border.all(color: theme.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        snap.encrypted
                            ? Icons.lock_rounded
                            : Icons.inventory_2_outlined,
                        size: 15,
                        color: snap.encrypted ? theme.teaGold : theme.inkSoft,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              snap.filename,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VelaTypography.mono(
                                fontSize: 12,
                                color: theme.ink,
                              ),
                            ),
                            Text(
                              '${snap.createdAtLabel} · ${StorageStatsVm.formatBytes(snap.sizeBytes)}',
                              style: VelaTypography.tabular(
                                fontSize: 11,
                                color: theme.inkSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                      VelaPillButton(
                        key: Key('vela_webdav_restore_${snap.id}'),
                        label: '恢复',
                        variant: VelaButtonVariant.gold,
                        size: VelaButtonSize.sm,
                        onPressed: () async {
                          final confirmed = await showVelaConfirmModal(
                            context: context,
                            title: '恢复云端快照？',
                            message: '将使用云端快照覆盖当前全部本地数据，恢复前会自动留存本地安全快照。',
                            confirmLabel: '确认恢复',
                            isDanger: true,
                          );
                          if (!confirmed || !mounted) return;
                          final pass = _webDavPassphraseCtrl.text;
                          await widget.settingsController.restoreWebDavSnapshot(
                            snap.id,
                            passphrase: (snap.encrypted && pass.isNotEmpty)
                                ? pass
                                : null,
                          );
                        },
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: '删除云端快照',
                        child: IconButton(
                          key: Key('vela_webdav_delete_${snap.id}'),
                          onPressed: () async {
                            final confirmed = await showVelaConfirmModal(
                              context: context,
                              title: '删除云端快照？',
                              message:
                                  '将永久删除云端快照「${snap.filename}」，此操作不可撤销。',
                              confirmLabel: '确认删除',
                              isDanger: true,
                            );
                            if (!confirmed || !mounted) return;
                            await widget.settingsController
                                .deleteWebDavSnapshot(snap.id);
                          },
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: theme.inkSoft,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(32, 32),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );

    if (isMobile) {
      return ListView(
        key: const Key('vela_settings_backup_section'),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
        children: <Widget>[
          _MobileSettingsGroup(
            title: '本地空间 · ${StorageStatsVm.formatBytes(stats.totalBytes)}',
            trailing: VelaPillButton(
              key: const Key('vela_storage_gc_btn'),
              label: VelaL10n.workshop.safeGcCleanup,
              icon: Icons.cleaning_services_outlined,
              variant: stats.reclaimableCacheBytes > 0
                  ? VelaButtonVariant.gold
                  : VelaButtonVariant.secondary,
              size: VelaButtonSize.sm,
              onPressed:
                  (_checkingGc || widget.settingsController.isRunningGc)
                  ? null
                  : _handleRunSafeGc,
            ),
            child: storageBody,
          ),
          const SizedBox(height: 16),
          _MobileSettingsGroup(
            title: '本地备份与加密归档',
            child: backupBody,
          ),
          const SizedBox(height: 16),
          _MobileSettingsGroup(title: '云端快照', child: webDavBody),
          const SizedBox(height: 16),
          _MobileSettingsGroup(
            title: '局域网同步',
            child: LanSyncPanel(controller: widget.settingsController),
          ),
          const SizedBox(height: 16),
          _MobileSettingsGroup(
            title: '版本与更新',
            trailing: _buildCheckUpdateButton(),
            child: _AppUpdateBody(
              settingsController: widget.settingsController,
            ),
          ),
        ],
      );
    }

    return ListView(
      key: const Key('vela_settings_backup_section'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
      children: <Widget>[
        // 1. 可视化空间占用条 + 一键安全 GC
        VelaWorkshopPanel(
          title: '本地空间占用与安全清理',
          subtitle:
              '共占用 ${StorageStatsVm.formatBytes(stats.totalBytes)} · 引用计数保护，绝不误删任何仍在使用的资产',
          trailing: VelaPillButton(
            key: const Key('vela_storage_gc_btn'),
            label: VelaL10n.workshop.safeGcCleanup,
            icon: Icons.cleaning_services_outlined,
            variant: stats.reclaimableCacheBytes > 0
                ? VelaButtonVariant.gold
                : VelaButtonVariant.secondary,
            size: VelaButtonSize.sm,
            onPressed: (_checkingGc || widget.settingsController.isRunningGc)
                ? null
                : _handleRunSafeGc,
          ),
          child: storageBody,
        ),
        const SizedBox(height: 14),

        // 2. 本地普通备份 & 口令端到端加密全量含密钥备份
        VelaWorkshopPanel(
          title: '本地备份与端到端加密归档',
          subtitle: '普通备份不含 API 密钥；端到端加密全量包采用用户口令本地加密，可安全携带全部密钥迁机',
          child: backupBody,
        ),
        const SizedBox(height: 14),

        // 3. 折叠区：极简 WebDAV 云端快照备份与列表恢复
        VelaWorkshopPanel(child: webDavBody),
        const SizedBox(height: 14),

        VelaWorkshopPanel(
          title: '局域网同步',
          child: LanSyncPanel(controller: widget.settingsController),
        ),
        const SizedBox(height: 14),
        // 4. 版本与更新（GitHub Releases 手动检查）
        VelaWorkshopPanel(
          title: '版本与更新',
          subtitle:
              '当前版本 ${formatAppVersionTag(widget.settingsController.appUpdateInfo?.currentVersion ?? kVelariaAppVersion)}',
          trailing: _buildCheckUpdateButton(),
          child: _AppUpdateBody(
            settingsController: widget.settingsController,
          ),
        ),
        const SizedBox(height: 14),
        // 5. 极克制「开发者诊断」入口（快捷键 Ctrl+Shift+D）
        VelaWorkshopPanel(
          title: '开发者诊断',
          subtitle: '查看脱敏 LLM / 工具 / 认知 / 媒体 / 备份内存日志环（Ctrl+Shift+D）',
          trailing: VelaPillButton(
            key: const Key('vela_open_dev_diagnostics_btn'),
            label: '打开诊断面板',
            icon: Icons.terminal_rounded,
            variant: VelaButtonVariant.secondary,
            size: VelaButtonSize.sm,
            onPressed: () => showDevDiagnosticsSheet(
              context,
              settingsController: widget.settingsController,
            ),
          ),
          child: Text(
            '日志仅保存在当前进程内存中（上限 500 条），密钥与二进制内容自动脱敏折叠，绝不写入数据库。',
            style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
          ),
        ),
      ],
    );
  }
}

class _ProviderEditorModalBody extends StatefulWidget {
  const _ProviderEditorModalBody({
    required this.kind,
    required this.kindTitle,
    required this.presetKey,
    required this.initialName,
    required this.initialEndpoint,
    required this.initialModel,
    this.initialIsDefault = false,
    required this.onSave,
    required this.onSaved,
    required this.onCancel,
    this.onListProviderModels,
    this.onNotice,
    this.editing,
    this.onDelete,
    this.dirtyTracker,
  });

  final ProviderKind kind;
  final String kindTitle;
  final ProviderVm? editing;
  final String presetKey;
  final String initialName;
  final String initialEndpoint;
  final String initialModel;
  final bool initialIsDefault;
  final Future<String?> Function(ProviderVm provider, String? apiKeyPlaintext)
  onSave;
  final Future<List<ProviderModelOptionVm>> Function({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders,
  })?
  onListProviderModels;
  final ValueChanged<String>? onNotice;
  final Future<bool> Function()? onDelete;
  final VoidCallback onSaved;
  final VoidCallback onCancel;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_ProviderEditorModalBody> createState() =>
      _ProviderEditorModalBodyState();
}

class _ProviderEditorModalBodyState extends State<_ProviderEditorModalBody> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _modelCtrl;
  final TextEditingController _keyCtrl = TextEditingController();

  late LlmBackendKindVm _backend;
  late final TextEditingController _tempCtrl;
  late final TextEditingController _topPCtrl;
  late final TextEditingController _contextCtrl;
  late LlmStreamModeVm _streamMode;
  late bool _isDefault;
  late final TextEditingController _maxTokensCtrl;
  late final TextEditingController _topKCtrl;
  late final TextEditingController _freqPenaltyCtrl;
  late final TextEditingController _presPenaltyCtrl;
  late final TextEditingController _thinkingBudgetCtrl;
  late final TextEditingController _extraBodyCtrl;
  int _nextHeaderRowId = 0;
  final _headerRows = <({
    int id,
    String? savedName,
    TextEditingController name,
    TextEditingController value,
  })>[];
  final List<TextEditingController> _retiredHeaderControllers =
      <TextEditingController>[];
  LlmReasoningEffortVm? _reasoningEffort;

  bool _advancedExpanded = false;
  bool _customParamsExpanded = false;
  bool _saving = false;
  bool _fetchingModels = false;
  String? _fetchModelsError;
  String? _extraBodyError;
  String? _error;

  bool get _isLlm => widget.kind == ProviderKind.llm;

  bool get _supportsTopK =>
      _backend == LlmBackendKindVm.gemini ||
      _backend == LlmBackendKindVm.anthropic ||
      _backend == LlmBackendKindVm.ollama;

  bool get _supportsPenalties =>
      _backend == LlmBackendKindVm.openAiCompat ||
      _backend == LlmBackendKindVm.gemini ||
      _backend == LlmBackendKindVm.ollama;

  bool get _supportsReasoningEffort =>
      _backend == LlmBackendKindVm.openAiCompat ||
      _backend == LlmBackendKindVm.gemini;

  bool get _supportsThinkingBudget =>
      _backend == LlmBackendKindVm.gemini ||
      _backend == LlmBackendKindVm.anthropic;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _backend.name,
    _nameCtrl.text,
    _endpointCtrl.text,
    _modelCtrl.text,
    _keyCtrl.text,
    _tempCtrl.text,
    _topPCtrl.text,
    _contextCtrl.text,
    _streamMode.name,
    _isDefault,
    _maxTokensCtrl.text,
    _topKCtrl.text,
    _freqPenaltyCtrl.text,
    _presPenaltyCtrl.text,
    _thinkingBudgetCtrl.text,
    _extraBodyCtrl.text,
    _reasoningEffort?.name,
    <List<String>>[
      for (final row in _headerRows) <String>[row.name.text, row.value.text],
    ],
  ]);

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _nameCtrl = TextEditingController(text: widget.initialName);
    _endpointCtrl = TextEditingController(text: widget.initialEndpoint);
    _modelCtrl = TextEditingController(text: widget.initialModel);
    _backend = e?.llmBackend ?? LlmBackendKindVm.fromPresetKey(widget.presetKey);

    String fmtDouble(double? v) {
      if (v == null) return '';
      if (v == v.roundToDouble()) return v.round().toString();
      return v.toString();
    }

    _tempCtrl = TextEditingController(text: fmtDouble(e?.temperature));
    _topPCtrl = TextEditingController(text: fmtDouble(e?.topP));
    _streamMode = e?.streamMode ?? LlmStreamModeVm.streaming;
    _isDefault = e?.isDefault ?? widget.initialIsDefault;
    _contextCtrl = TextEditingController(text: e?.contextWindow?.toString() ?? '');
    _maxTokensCtrl = TextEditingController(
      text: e?.maxOutputTokens?.toString() ?? '',
    );
    _topKCtrl = TextEditingController(text: e?.topK?.toString() ?? '');
    _freqPenaltyCtrl = TextEditingController(
      text: fmtDouble(e?.frequencyPenalty),
    );
    _presPenaltyCtrl = TextEditingController(
      text: fmtDouble(e?.presencePenalty),
    );
    _thinkingBudgetCtrl = TextEditingController(
      text: e?.thinkingBudget?.toString() ?? '',
    );
    _extraBodyCtrl = TextEditingController(text: e?.extraBodyJson ?? '');
    if (e != null && e.extraHeaders.isNotEmpty) {
      for (final entry in e.extraHeaders.entries) {
        final saved = isAuthHeader(entry.key) && entry.value == savedAuthHeader;
        _headerRows.add((
          id: _nextHeaderRowId++,
          savedName: saved ? entry.key.toLowerCase() : null,
          name: TextEditingController(text: entry.key),
          value: TextEditingController(text: saved ? '' : entry.value),
        ));
      }
    }
    _reasoningEffort = e?.reasoningEffort;
    widget.dirtyTracker?.bindSnapshot(_currentSnapshot);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _endpointCtrl.dispose();
    _modelCtrl.dispose();
    _keyCtrl.dispose();
    _tempCtrl.dispose();
    _topPCtrl.dispose();
    _contextCtrl.dispose();
    _maxTokensCtrl.dispose();
    _topKCtrl.dispose();
    _freqPenaltyCtrl.dispose();
    _presPenaltyCtrl.dispose();
    _thinkingBudgetCtrl.dispose();
    _extraBodyCtrl.dispose();
    for (final row in _headerRows) {
      row.name.dispose();
      row.value.dispose();
    }
    for (final ctrl in _retiredHeaderControllers) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _addHeaderRow() {
    setState(() {
      _headerRows.add((
        id: _nextHeaderRowId++,
        savedName: null,
        name: TextEditingController(),
        value: TextEditingController(),
      ));
      _error = null;
    });
  }

  void _removeHeaderRow(int index) {
    final removed = _headerRows.removeAt(index);
    _retiredHeaderControllers
      ..add(removed.name)
      ..add(removed.value);
    setState(() => _error = null);
  }

  String _customParamsCapsuleSummary() {
    final activeHeaderCount = _headerRows
        .where(
          (row) =>
              row.name.text.trim().isNotEmpty ||
              row.value.text.trim().isNotEmpty,
        )
        .length;
    final hasBody = _extraBodyCtrl.text.trim().isNotEmpty;
    final parts = <String>[
      if (activeHeaderCount > 0) '$activeHeaderCount 个请求头',
      if (hasBody) '已设 JSON',
    ];
    if (parts.isEmpty) return '自定义请求头与附加参数';
    return '自定义请求头与附加参数 · ${parts.join(' · ')}';
  }

  String _advancedCapsuleSummary() {
    final parts = <String>[];
    final temp = _tempCtrl.text.trim();
    if (temp.isNotEmpty) parts.add('温度 $temp');
    final topP = _topPCtrl.text.trim();
    if (topP.isNotEmpty) parts.add('Top-P $topP');
    final window = _contextCtrl.text.trim();
    if (window.isNotEmpty && window != '$defaultLlmContextWindow') {
      parts.add('上下文 $window');
    }
    final maxTok = _maxTokensCtrl.text.trim();
    if (maxTok.isNotEmpty) parts.add('最大输出 $maxTok');
    if (_supportsTopK && _topKCtrl.text.trim().isNotEmpty) {
      parts.add('Top-K ${_topKCtrl.text.trim()}');
    }
    if (_supportsPenalties) {
      if (_freqPenaltyCtrl.text.trim().isNotEmpty) {
        parts.add('频率惩罚 ${_freqPenaltyCtrl.text.trim()}');
      }
      if (_presPenaltyCtrl.text.trim().isNotEmpty) {
        parts.add('存在惩罚 ${_presPenaltyCtrl.text.trim()}');
      }
    }
    if (_supportsReasoningEffort && _reasoningEffort != null) {
      parts.add('推理 ${_reasoningEffort!.label}');
    }
    if (_supportsThinkingBudget && _thinkingBudgetCtrl.text.trim().isNotEmpty) {
      parts.add('思考预算 ${_thinkingBudgetCtrl.text.trim()}');
    }
    if (parts.isEmpty) return '高级采样与思考参数';
    return '高级采样与思考参数 · ${parts.join(' · ')}';
  }

  double? _parseOptionalDouble(String raw, String label) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final parsed = double.tryParse(t);
    if (parsed == null || !parsed.isFinite) {
      throw FormatException('$label 必须是有效数字');
    }
    return parsed;
  }

  int? _parseOptionalInt(String raw, String label) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final parsed = int.tryParse(t);
    if (parsed == null) {
      throw FormatException('$label 必须是整数');
    }
    return parsed;
  }

  LlmEndpointPreview get _preview => previewLlmEndpoint(
    endpoint: _endpointCtrl.text,
    backend: _backend,
    model: _modelCtrl.text,
    reasoningEffort: _reasoningEffort,
    streamMode: _streamMode,
  );

  bool get _secretWillUnbind {
    final existing = widget.editing;
    if (existing == null || !existing.hasApiKey || !_isLlm) return false;
    if (existing.llmBackend != _backend) return true;
    return hasEndpointOriginChanged(existing.endpoint, _endpointCtrl.text);
  }

  Map<String, String> _collectHeadersForFetch() {
    final headers = <String, String>{};
    for (final row in _headerRows) {
      final rawName = row.name.text.trim();
      final rawVal = row.value.text;
      if (row.savedName != null && rawVal.isEmpty) {
        if (row.savedName == rawName.toLowerCase()) {
          headers[rawName] = savedAuthHeader;
          continue;
        }
        throw FormatException('鉴权请求头「$rawName」已变更，请填写新值或删除该行');
      }
      if (rawName.isEmpty && rawVal.trim().isEmpty) continue;
      if (!isValidCustomHeaderName(rawName)) {
        throw FormatException(
          rawName.isEmpty ? '请填写请求头名称或删除空行' : '请求头名称「$rawName」包含非法字符',
        );
      }
      if (!isValidCustomHeaderValue(rawVal)) {
        throw FormatException('请求头「$rawName」的值包含非法控制字符');
      }
      headers[rawName] = rawVal;
    }
    return headers;
  }

  static String _formatFetchError(Object error) {
    if (error is FormatException) return error.message;
    final raw = error.toString().trim();
    if (raw.startsWith('Exception: ')) return raw.substring(11).trim();
    return raw;
  }

  String _fetchDraftSignature() => jsonEncode(<Object?>[
    _backend.name,
    _endpointCtrl.text.trim(),
    _keyCtrl.text,
    <List<String?>>[
      for (final row in _headerRows)
        <String?>[row.savedName, row.name.text.trim(), row.value.text],
    ],
  ]);

  Future<void> _handleFetchModels() async {
    final fetcher = widget.onListProviderModels;
    if (fetcher == null || _saving || _fetchingModels) return;
    final baseUrl = _endpointCtrl.text.trim();
    if (baseUrl.isEmpty) {
      setState(() => _fetchModelsError = '请先填写接口地址');
      return;
    }
    final Map<String, String> extraHeaders;
    try {
      extraHeaders = _collectHeadersForFetch();
    } on FormatException catch (e) {
      setState(() => _fetchModelsError = e.message);
      return;
    }
    final requestSignature = _fetchDraftSignature();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _fetchingModels = true;
      _fetchModelsError = null;
    });
    final List<ProviderModelOptionVm> models;
    try {
      final rawKey = _keyCtrl.text;
      models = await fetcher(
        backend: _backend,
        baseUrl: baseUrl,
        profileId: widget.editing?.id,
        apiKey: rawKey.isEmpty ? null : rawKey,
        extraHeaders: extraHeaders,
      );
    } catch (error) {
      if (!mounted) return;
      final isFresh =
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          _fetchDraftSignature() == requestSignature;
      setState(() {
        _fetchingModels = false;
        if (isFresh) {
          _fetchModelsError = _formatFetchError(error);
        }
      });
      return;
    }
    if (!mounted) return;
    final isFresh =
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        _fetchDraftSignature() == requestSignature;
    if (!isFresh) {
      setState(() => _fetchingModels = false);
      return;
    }
    setState(() => _fetchingModels = false);
    if (models.isEmpty) {
      setState(() => _fetchModelsError = '未拉取到可用模型，请手动填写');
      return;
    }
    final picked = await showVelaModal<String>(
      context: context,
      title: '选择模型',
      maxWidth: 460,
      builder: (pickerCtx) => _ProviderModelPickerBody(
        models: models,
        currentModelId: _modelCtrl.text.trim(),
        onSelect: (id) => Navigator.of(pickerCtx).pop(id),
      ),
    );
    if (!mounted || picked == null) return;
    final geminiSync = _backend == LlmBackendKindVm.gemini
        ? syncGeminiEndpointModel(_endpointCtrl.text, picked)
        : null;
    setState(() {
      _modelCtrl.text = picked;
      if (geminiSync != null && geminiSync.updated) {
        _endpointCtrl.text = geminiSync.baseUrl;
      }
      _error = null;
      _fetchModelsError = null;
    });
    if (geminiSync != null && geminiSync.lockedDirectWithModel) {
      widget.onNotice?.call('地址末尾带 # 已锁定直发，若路径包含模型名请手动修改');
    }
  }

  Future<void> _handleSave() async {
    if (_saving || _fetchingModels) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写方案名称');
      return;
    }

    double? temperature;
    double? topP;
    int? contextWindow;
    int? maxOutputTokens;
    int? topK;
    double? frequencyPenalty;
    double? presencePenalty;
    int? thinkingBudget;
    LlmReasoningEffortVm? reasoningEffort;
    final extraHeaders = <String, String>{};
    String extraBodyJson = '';

    if (_isLlm) {
      try {
        final endpointError = _preview.error;
        if (endpointError != null) throw FormatException(endpointError);
        if (_modelCtrl.text.trim().isEmpty) throw const FormatException('请填写模型 ID');
        contextWindow = _parseOptionalInt(_contextCtrl.text, '上下文窗口') ?? defaultLlmContextWindow;
        temperature = _parseOptionalDouble(_tempCtrl.text, '温度');
        topP = _parseOptionalDouble(_topPCtrl.text, 'Top-P');
        maxOutputTokens = _parseOptionalInt(_maxTokensCtrl.text, '最大输出长度');
        if (_supportsTopK) {
          topK = _parseOptionalInt(_topKCtrl.text, 'Top-K');
        }
        if (_supportsPenalties) {
          frequencyPenalty = _parseOptionalDouble(
            _freqPenaltyCtrl.text,
            '频率惩罚',
          );
          presencePenalty = _parseOptionalDouble(
            _presPenaltyCtrl.text,
            '存在惩罚',
          );
        }
        if (_supportsThinkingBudget) {
          thinkingBudget = _parseOptionalInt(_thinkingBudgetCtrl.text, '思考预算');
        }
        if (_supportsReasoningEffort) {
          reasoningEffort = _reasoningEffort;
        }
      } on FormatException catch (e) {
        setState(() {
          _extraBodyError = null;
          _error = e.message;
        });
        return;
      }

      for (final row in _headerRows) {
        final rawName = row.name.text.trim();
        final rawVal = row.value.text;
        if (row.savedName != null && rawVal.isEmpty) {
          if (row.savedName == rawName.toLowerCase() &&
              widget.editing?.endpoint == _endpointCtrl.text.trim()) {
            extraHeaders[rawName] = savedAuthHeader;
            continue;
          }
          setState(() {
            _customParamsExpanded = true;
            _error = '地址或鉴权头已变更，请填写新值或清除该行';
          });
          return;
        }
        if (rawName.isEmpty && rawVal.trim().isEmpty) continue;
        if (!isValidCustomHeaderName(rawName)) {
          setState(() {
            _customParamsExpanded = true;
            _extraBodyError = null;
            _error = rawName.isEmpty
                ? '请填写请求头名称或删除空行'
                : '请求头名称「$rawName」包含非法字符';
          });
          return;
        }
        if (!isValidCustomHeaderValue(rawVal)) {
          setState(() {
            _customParamsExpanded = true;
            _extraBodyError = null;
            _error = '请求头「$rawName」的值包含非法控制字符';
          });
          return;
        }
        extraHeaders[rawName] = rawVal;
      }

      extraBodyJson = _extraBodyCtrl.text.trim();
      final bodyErr = validateExtraBodyJsonObject(extraBodyJson);
      if (bodyErr != null) {
        setState(() {
          _customParamsExpanded = true;
          _extraBodyError = bodyErr;
          _error = bodyErr;
        });
        return;
      }
    }

    final rawKey = _keyCtrl.text;
    final existing = widget.editing;
    final nextHasKey = rawKey.isNotEmpty ||
        ((existing?.hasApiKey ?? false) && !_secretWillUnbind);
    final provider = ProviderVm(
      id: existing?.id ?? 'prov_${DateTime.now().millisecondsSinceEpoch}',
      kind: widget.kind,
      name: name,
      presetKey: _isLlm ? _backend.wireValue : widget.presetKey,
      endpoint: _endpointCtrl.text.trim(),
      modelId: _modelCtrl.text.trim(),
      hasApiKey: nextHasKey,
      apiKeyMask: rawKey.isNotEmpty
          ? '系统凭据已存'
          : (nextHasKey ? (existing?.apiKeyMask ?? '系统凭据已存') : ''),
      isDefault: _isLlm ? _isDefault : (existing?.isDefault ?? false),
      enabled: existing?.enabled ?? true,
      transportNote: _isLlm
          ? (_backend == LlmBackendKindVm.ollama ? '本机运行' : '')
          : (existing?.transportNote ?? ''),
      contextWindow: contextWindow,
      streamMode: _streamMode,
      temperature: temperature,
      topP: topP,
      maxOutputTokens: maxOutputTokens,
      topK: topK,
      frequencyPenalty: frequencyPenalty,
      presencePenalty: presencePenalty,
      thinkingBudget: thinkingBudget,
      reasoningEffort: reasoningEffort,
      extraHeaders: Map<String, String>.unmodifiable(extraHeaders),
      extraBodyJson: extraBodyJson,
    );

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _extraBodyError = null;
      _error = null;
    });

    final savingSnapshot = widget.dirtyTracker?.captureSnapshot() ?? '';
    final err = await widget.onSave(provider, rawKey.isEmpty ? null : rawKey);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    widget.dirtyTracker?.commitSnapshot(savingSnapshot);
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final palette = AtelierPalette.of(context);
    final preview = _isLlm ? _preview : null;
    final parsedAnthropicThinking = int.tryParse(
      _thinkingBudgetCtrl.text.trim(),
    );
    final showAnthropicThinkingHint =
        _isLlm &&
        _backend == LlmBackendKindVm.anthropic &&
        parsedAnthropicThinking != null &&
        parsedAnthropicThinking > 0;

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
              if (_isLlm) ...<Widget>[
          AtelierCardTraySelector<LlmBackendKindVm>(
            label: '模型后端',
            value: _backend,
            onChanged: (next) {
              setState(() {
                _backend = next;
                _error = null;
                _fetchModelsError = null;
              });
            },
            options: LlmBackendKindVm.values
                .map(
                  (b) => AtelierCardChoice<LlmBackendKindVm>(
                    key: Key('vela_llm_backend_${b.name}'),
                    value: b,
                    title: b.label,
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const Key('vela_provider_name_input'),
          controller: _nameCtrl,
          decoration: const InputDecoration(labelText: '方案名称'),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('vela_provider_endpoint_input'),
          controller: _endpointCtrl,
          onChanged: _isLlm
              ? (_) => setState(() {
                  _error = null;
                  _fetchModelsError = null;
                })
              : null,
          decoration: InputDecoration(
            labelText: widget.kind == ProviderKind.mcp
                ? '启动命令（stdio）或 HTTP 地址'
                : '接口地址',
            helperText: _isLlm
                ? '填到域名或 /v1、/api/v3 即可，无需填 /chat/completions；末尾加 # 可强制原样发送'
                : null,
            helperMaxLines: 4,
          ),
        ),
        if (preview != null) ...[
          const SizedBox(height: 6),
          Text(
            preview.displayText,
            key: const Key('vela_llm_endpoint_preview'),
            style: VelaTypography.mono(
              fontSize: 11.5,
              color: preview.error == null ? theme.inkSoft : palette.amber,
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (_isLlm && widget.onListProviderModels != null) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('vela_provider_model_input'),
                  controller: _modelCtrl,
                  onChanged: (_) => setState(() {
                    _error = null;
                    _fetchModelsError = null;
                  }),
                  decoration: const InputDecoration(labelText: '模型 ID'),
                ),
              ),
              const SizedBox(width: 8),
              VelaPillButton(
                key: const Key('vela_llm_fetch_models_btn'),
                label: _fetchingModels ? '拉取中' : '拉取模型',
                icon: Icons.cloud_download_outlined,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                loading: _fetchingModels,
                onPressed: (_saving || _fetchingModels)
                    ? null
                    : _handleFetchModels,
              ),
            ],
          ),
          if (_fetchModelsError != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _fetchModelsError!,
              key: const Key('vela_llm_fetch_models_error'),
              style: VelaTypography.ui(fontSize: 11.5, color: theme.danger),
            ),
          ],
        ] else
          TextField(
            key: const Key('vela_provider_model_input'),
            controller: _modelCtrl,
            onChanged: _isLlm ? (_) => setState(() => _error = null) : null,
            decoration: InputDecoration(
              labelText: widget.kind == ProviderKind.mcp
                  ? '传输方式（stdio / http）'
                  : '模型 ID',
            ),
          ),
        if (widget.kind != ProviderKind.mcp) ...<Widget>[
          const SizedBox(height: 10),
          TextField(
            key: const Key('vela_provider_key_input'),
            controller: _keyCtrl,
            obscureText: true,
            onChanged: _isLlm && _fetchModelsError != null
                ? (_) => setState(() => _fetchModelsError = null)
                : null,
            decoration: InputDecoration(
              labelText: (widget.editing?.hasApiKey ?? false) && !_secretWillUnbind
                  ? 'API 密钥（已保存，留空不改）'
                  : 'API 密钥（本地模型可留空）',
            ),
          ),
          if (_secretWillUnbind) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '切换后端或更改接口主机后，旧密钥将自动解绑；如需鉴权请重新填写。',
              key: const Key('vela_llm_secret_rebind_notice'),
              style: VelaTypography.ui(fontSize: 11.5, color: palette.amber),
            ),
          ],
        ],
        if (_isLlm) ...<Widget>[
          const SizedBox(height: 10),
          AtelierSwitchRow(
            switchKey: const Key('vela_llm_default_switch'),
            title: '设为默认正文 AI',
            value: _isDefault,
            onChanged: (v) => setState(() => _isDefault = v),
          ),
          const SizedBox(height: 12),
          AtelierCardTraySelector<LlmStreamModeVm>(
            key: const Key('vela_llm_stream_mode_selector'),
            label: '传输模式',
            value: _streamMode,
            onChanged: (value) => setState(() => _streamMode = value),
            options: const [
              AtelierCardChoice(
                key: Key('vela_llm_stream_streaming'),
                value: LlmStreamModeVm.streaming,
                title: '流式',
                subtitle: '实时逐字输出（SSE）',
              ),
              AtelierCardChoice(
                key: Key('vela_llm_stream_pseudoStream'),
                value: LlmStreamModeVm.pseudoStream,
                title: '假流式',
                subtitle: '整段接收后平滑呈现，抗中转断流',
              ),
            ],
          ),
          const SizedBox(height: 12),
          AtelierDisclosureCapsule(
            toggleKey: const Key('vela_llm_advanced_toggle'),
            summary: _advancedCapsuleSummary(),
            expanded: _advancedExpanded,
            onToggle: () =>
                setState(() => _advancedExpanded = !_advancedExpanded),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AtelierResponsiveRow(
                  breakpoint: 360,
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    AtelierTextField(
                      fieldKey: const Key('vela_llm_temp_field'),
                      label: _backend == LlmBackendKindVm.anthropic &&
                              ((int.tryParse(_thinkingBudgetCtrl.text.trim()) ??
                                      0) <=
                                  0)
                          ? '温度 (0–1)'
                          : '温度 (0–2)',
                      controller: _tempCtrl,
                      hintText: '默认',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    AtelierTextField(
                      fieldKey: const Key('vela_llm_top_p_field'),
                      label: 'Top-P (0–1]',
                      controller: _topPCtrl,
                      hintText: '默认',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                AtelierResponsiveRow(
                  breakpoint: 360,
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    AtelierTextField(
                      fieldKey: const Key('vela_llm_context_window_field'),
                      label: '上下文窗口',
                      controller: _contextCtrl,
                      onChanged: (_) => setState(() {}),
                      hintText: '留空默认 128000',
                      keyboardType: TextInputType.number,
                    ),
                    if (_supportsTopK)
                      AtelierTextField(
                        fieldKey: const Key('vela_llm_top_k_field'),
                        label: 'Top-K (>0)',
                        controller: _topKCtrl,
                        hintText: '默认',
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                AtelierTextField(
                  fieldKey: const Key('vela_llm_max_tokens_field'),
                  label: '最大输出长度',
                  controller: _maxTokensCtrl,
                  hintText: '留空自动（正文 16384 / 辅助 8192）',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
                if (_supportsPenalties) ...<Widget>[
                  const SizedBox(height: 10),
                  AtelierResponsiveRow(
                    breakpoint: 360,
                    spacing: 10,
                    runSpacing: 10,
                    children: <Widget>[
                      AtelierTextField(
                        fieldKey: const Key('vela_llm_freq_penalty_field'),
                        label: '频率惩罚 (-2–2)',
                        controller: _freqPenaltyCtrl,
                        hintText: '默认',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      AtelierTextField(
                        fieldKey: const Key('vela_llm_pres_penalty_field'),
                        label: '存在惩罚 (-2–2)',
                        controller: _presPenaltyCtrl,
                        hintText: '默认',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  ),
                ],
                if (_supportsReasoningEffort) ...<Widget>[
                  const SizedBox(height: 10),
                  AtelierCardTraySelector<LlmReasoningEffortVm?>(
                    label: '推理强度',
                    value: _reasoningEffort,
                    onChanged: (v) {
                      setState(() => _reasoningEffort = v);
                    },
                    options: [
                      const AtelierCardChoice<LlmReasoningEffortVm?>(
                        key: Key('vela_llm_effort_auto'),
                        value: null,
                        title: '自动',
                      ),
                      for (final effort in LlmReasoningEffortVm.values)
                        AtelierCardChoice<LlmReasoningEffortVm?>(
                          key: Key('vela_llm_effort_${effort.name}'),
                          value: effort,
                          title: effort.label,
                        ),
                    ],
                  ),
                ],
                if (_supportsThinkingBudget) ...<Widget>[
                  const SizedBox(height: 10),
                  AtelierTextField(
                    fieldKey: const Key('vela_llm_thinking_budget_field'),
                    label: _backend == LlmBackendKindVm.anthropic
                        ? '思考预算 (≥1024 且小于最大输出)'
                        : '思考预算 (Tokens，0 为关闭)',
                    controller: _thinkingBudgetCtrl,
                    hintText: '默认',
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                  ),
                  if (showAnthropicThinkingHint) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(
                      '开启思考时，Anthropic 官方接口将自动忽略温度与 Top-P/Top-K',
                      key: const Key('vela_llm_anthropic_thinking_hint'),
                      style: VelaTypography.ui(
                        fontSize: 11.5,
                        color: palette.amber,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          AtelierDisclosureCapsule(
            toggleKey: const Key('vela_llm_custom_params_toggle'),
            summary: _customParamsCapsuleSummary(),
            expanded: _customParamsExpanded,
            onToggle: () => setState(
              () => _customParamsExpanded = !_customParamsExpanded,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AtelierFieldLabel(
                  label: '自定义请求头',
                  trailing: VelaPillButton(
                    key: const Key('vela_llm_add_header_btn'),
                    label: '+ 添加请求头',
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.secondary,
                    onPressed: _addHeaderRow,
                  ),
                ),
                if (_headerRows.any((row) => row.savedName != null))
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('已保存凭据，留空保持不变，输入新值覆盖，点击清除删除'),
                  ),
                if (_headerRows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '如 HTTP-Referer、X-Title 等透传头',
                      style: VelaTypography.ui(
                        fontSize: 12,
                        color: palette.mutedInk,
                      ),
                    ),
                  )
                else
                  ...List<Widget>.generate(_headerRows.length, (idx) {
                    final row = _headerRows[idx];
                    final auth = isAuthHeader(row.name.text);
                    final saved = row.savedName == row.name.text.trim().toLowerCase();
                    return Padding(
                      key: Key('vela_llm_header_row_${row.id}'),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          Expanded(
                            flex: 4,
                            child: TextField(
                              key: Key('vela_llm_header_name_$idx'),
                              controller: row.name,
                              onChanged: (_) => setState(() => _error = null),
                              style: VelaTypography.mono(
                                fontSize: 12.5,
                                color: palette.ink,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: palette.fieldFill,
                                hintText: '请求头名（如 X-Title）',
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: VelaRadius.smAll,
                                  borderSide: BorderSide(
                                    color: palette.fieldBorder,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: VelaRadius.smAll,
                                  borderSide: BorderSide(
                                    color: palette.fieldBorder,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            flex: 5,
                            child: TextField(
                              key: Key('vela_llm_header_value_$idx'),
                              controller: row.value,
                              obscureText: auth,
                              enableSuggestions: !auth,
                              autocorrect: !auth,
                              onChanged: (_) => setState(() => _error = null),
                              style: VelaTypography.mono(
                                fontSize: 12.5,
                                color: palette.ink,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: palette.fieldFill,
                                hintText: saved ? '已保存凭据' : '值',
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: VelaRadius.smAll,
                                  borderSide: BorderSide(
                                    color: palette.fieldBorder,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: VelaRadius.smAll,
                                  borderSide: BorderSide(
                                    color: palette.fieldBorder,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            key: Key('vela_llm_header_remove_$idx'),
                            tooltip: row.savedName == null ? '删除请求头' : '清除已保存凭据',
                            onPressed: () => _removeHeaderRow(idx),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: theme.inkSoft,
                            ),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(30, 30),
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                const SizedBox(height: 6),
                AtelierTextField(
                  fieldKey: const Key('vela_llm_extra_body_field'),
                  label: '附加请求体 JSON',
                  controller: _extraBodyCtrl,
                  monospace: true,
                  minLines: 3,
                  maxLines: 6,
                  hintText: '{"min_p": 0.05, "repetition_penalty": 1.08}',
                  onChanged: (v) {
                    setState(() {
                      _extraBodyError = validateExtraBodyJsonObject(v);
                      if (_extraBodyError == null && _error != null) {
                        _error = null;
                      }
                    });
                  },
                ),
                if (_extraBodyError != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    _extraBodyError!,
                    key: const Key('vela_llm_extra_body_error'),
                    style: VelaTypography.ui(
                      fontSize: 11.5,
                      color: theme.danger,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            _error!,
            key: const Key('vela_provider_save_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            if (widget.editing != null && widget.onDelete != null)
              TextButton(
                key: const Key('vela_provider_delete_btn'),
                onPressed: _saving
                    ? null
                    : () async {
                        final confirmed = await showVelaConfirmModal(
                          context: context,
                          title: '删除${widget.kindTitle}？',
                          message:
                              '将永久删除「${widget.editing!.name}」及其凭据绑定，此操作不可撤销。',
                          confirmLabel: '确认删除',
                          isDanger: true,
                        );
                        if (!confirmed || !mounted) return;
                        setState(() {
                          _saving = true;
                          _error = null;
                        });
                        final ok = await widget.onDelete!();
                        if (!mounted) return;
                        if (!ok) {
                          setState(() {
                            _saving = false;
                            _error = '删除失败，已保留当前输入，请重试。';
                          });
                          return;
                        }
                        widget.dirtyTracker?.markClean();
                        widget.onSaved();
                      },
                style: TextButton.styleFrom(
                  foregroundColor: theme.danger,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                child: Text(
                  '删除',
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.danger,
                  ),
                ),
              ),
            const Spacer(),
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: _saving ? null : widget.onCancel,
            ),
            const SizedBox(width: 8),
            VelaPillButton(
              key: const Key('vela_provider_save_confirm'),
              label: VelaL10n.common.save,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: _saving ? null : _handleSave,
            ),
          ],
        ),
      ],
    );
  }
}

class _ProviderModelPickerBody extends StatefulWidget {
  const _ProviderModelPickerBody({
    required this.models,
    required this.currentModelId,
    required this.onSelect,
  });

  final List<ProviderModelOptionVm> models;
  final String currentModelId;
  final ValueChanged<String> onSelect;

  @override
  State<_ProviderModelPickerBody> createState() =>
      _ProviderModelPickerBodyState();
}

class _ProviderModelPickerBodyState extends State<_ProviderModelPickerBody> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? widget.models
        : widget.models
              .where((m) {
                if (m.id.toLowerCase().contains(query)) return true;
                final label = m.label?.toLowerCase();
                return label != null && label.contains(query);
              })
              .toList(growable: false);
    final countText = query.isEmpty
        ? '共 ${widget.models.length} 个模型'
        : '命中 ${filtered.length} / ${widget.models.length}';
    final listHeight = math.min(
      340.0,
      math.max(96.0, filtered.length * 56.0),
    );

    return Column(
      key: const Key('vela_provider_model_picker'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const Key('vela_provider_model_search'),
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: '搜索模型 ID 或名称',
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: theme.inkSoft,
            ),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: VelaL10n.common.clear,
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {});
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: theme.inkSoft,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          countText,
          key: const Key('vela_provider_model_count'),
          style: VelaTypography.tabular(fontSize: 11.5, color: theme.inkSoft),
        ),
        const SizedBox(height: 8),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                '没有匹配的模型',
                style: VelaTypography.ui(fontSize: 13, color: theme.inkSoft),
              ),
            ),
          )
        else
          SizedBox(
            height: listHeight,
            child: ListView.separated(
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final item = filtered[index];
                final selected =
                    widget.currentModelId.isNotEmpty &&
                    item.id == widget.currentModelId;
                return Material(
                  color: selected
                      ? theme.teaGoldSoft
                      : theme.surfaceAlt.withValues(alpha: 0.45),
                  shape: RoundedRectangleBorder(
                    borderRadius: VelaRadius.smAll,
                    side: BorderSide(
                      color: selected ? theme.teaGoldBorder : theme.border,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('vela_provider_model_option_${item.id}'),
                    onTap: () => widget.onSelect(item.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  item.id,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.mono(
                                    fontSize: 12.5,
                                    color: theme.ink,
                                  ).copyWith(
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                  ),
                                ),
                                if (item.hasDistinctLabel) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(
                                    item.label!.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: VelaTypography.ui(
                                      fontSize: 11.5,
                                      color: theme.inkSoft,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (selected) ...<Widget>[
                            const SizedBox(width: 8),
                            const VelaStatusBadge(
                              label: '当前',
                              tone: VelaBadgeTone.gold,
                            ),
                          ],
                        ],
                      ),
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

class _AppUpdateBody extends StatelessWidget {
  const _AppUpdateBody({required this.settingsController});

  final SettingsController settingsController;

  static String? _formatReleaseDate(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final match = RegExp(r'^(\d{4}-\d{2}-\d{2})').firstMatch(trimmed);
    return match != null ? match.group(1) : trimmed;
  }

  Future<void> _openExternalUrl(String url) async {
    try {
      final ok = await _launchHttpsExternal(url);
      if (!ok) {
        settingsController.shell.showNotice('无法打开外部链接');
      }
    } catch (_) {
      settingsController.shell.showNotice('无法打开外部链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final info = settingsController.appUpdateInfo;
    final error = settingsController.appUpdateError;
    final versionTag = formatAppVersionTag(
      info?.currentVersion ?? kVelariaAppVersion,
    );

    if (error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '当前版本 $versionTag',
            style: VelaTypography.tabular(fontSize: 12, color: theme.inkSoft),
          ),
          const SizedBox(height: 6),
          Text(
            error,
            key: const Key('vela_app_update_error'),
            style: VelaTypography.ui(fontSize: 12.5, color: theme.danger),
          ),
        ],
      );
    }

    if (info == null) {
      return Text(
        '当前版本 $versionTag · 仅手动检查 GitHub Releases',
        style: VelaTypography.ui(fontSize: 12.5, color: theme.inkSoft),
      );
    }

    return switch (info.status) {
      AppUpdateStatusVm.upToDate => Text(
        '当前已是最新版本（${formatAppVersionTag(info.currentVersion)}）',
        key: const Key('vela_app_update_status_text'),
        style: VelaTypography.ui(fontSize: 12.5, color: theme.success),
      ),
      AppUpdateStatusVm.noRelease => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '仓库尚未发布正式版本',
            key: const Key('vela_app_update_status_text'),
            style: VelaTypography.ui(fontSize: 12.5, color: theme.inkSoft),
          ),
          if (isSafeHttpsUrl(info.releaseUrl)) ...<Widget>[
            const SizedBox(height: 10),
            VelaPillButton(
              key: const Key('vela_app_update_release_btn'),
              label: '查看发布页',
              icon: Icons.open_in_new_rounded,
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.secondary,
              onPressed: () => unawaited(_openExternalUrl(info.releaseUrl)),
            ),
          ],
        ],
      ),
      AppUpdateStatusVm.updateAvailable => _buildAvailable(context, theme, info),
    };
  }

  Widget _buildAvailable(
    BuildContext context,
    VelaTheme theme,
    AppUpdateInfoVm info,
  ) {
    final currentTag = formatAppVersionTag(info.currentVersion);
    final latestTag = formatAppVersionTag(info.latestVersion ?? '');
    final dateLabel = _formatReleaseDate(info.publishedAt);
    final notes = info.notes.trim();
    final matchedAsset = info.preferredAssetFor(defaultTargetPlatform);
    final primaryUrl = matchedAsset?.downloadUrl ?? info.releaseUrl;
    final canDownload = isSafeHttpsUrl(primaryUrl);
    final showSecondaryRelease =
        matchedAsset != null &&
        primaryUrl != info.releaseUrl &&
        isSafeHttpsUrl(info.releaseUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            VelaStatusBadge(
              label: '$currentTag → $latestTag',
              tone: VelaBadgeTone.gold,
            ),
            if (dateLabel != null)
              Text(
                '发布于 $dateLabel',
                style: VelaTypography.tabular(
                  fontSize: 11.5,
                  color: theme.inkSoft,
                ),
              ),
          ],
        ),
        if (notes.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.surfaceAlt.withValues(alpha: 0.45),
              borderRadius: VelaRadius.smAll,
              border: Border.all(color: theme.border),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(10),
                child: SelectableText(
                  notes,
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    height: 1.55,
                    color: theme.inkSoft,
                  ),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            VelaPillButton(
              key: const Key('vela_app_update_download_btn'),
              label: '前往下载',
              icon: Icons.download_rounded,
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.primary,
              onPressed: canDownload
                  ? () => unawaited(_openExternalUrl(primaryUrl))
                  : null,
            ),
            if (showSecondaryRelease)
              VelaPillButton(
                key: const Key('vela_app_update_release_btn'),
                label: '查看发布页',
                icon: Icons.open_in_new_rounded,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: () => unawaited(_openExternalUrl(info.releaseUrl)),
              ),
            if (matchedAsset != null)
              Text(
                '${matchedAsset.name} · ${StorageStatsVm.formatBytes(matchedAsset.size)}',
                style: VelaTypography.mono(
                  fontSize: 11,
                  color: theme.inkFaint,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _StorageLegend extends StatelessWidget {
  const _StorageLegend({
    required this.color,
    required this.label,
    required this.bytes,
  });

  final Color color;
  final String label;
  final int bytes;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label ${StorageStatsVm.formatBytes(bytes)}',
          style: VelaTypography.tabular(fontSize: 12, color: theme.inkSoft),
        ),
      ],
    );
  }
}
