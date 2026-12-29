import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../design/design.dart';
import '../state/app_controller.dart';
import '../state/models.dart';
import 'engines/desktop_micro_webview.dart';
import 'engines/micro_assets.dart';
import 'engines/micro_frontend_bridge.dart';
import 'engines/platform_micro_webview.dart';

/// 通用开放界面扩展视窗（侧抽屉 / 窄屏底抽屉）：
/// - 供壳层「独立扩展页 (`sidebarPage`)」、舞台「舞台侧面板 (`stagePanel`)」与设置页「打开预览」共用；
/// - 接入 `window.Velaria.dispatch` 异步桥与当前舞台实时状态（若位于舞台上下文）。
Future<void> showExtensionSlotSheet({
  required BuildContext context,
  required SettingsController settingsController,
  required List<ExtensionPackVm> extensions,
  String? initialExtensionId,
  String title = '扩展视窗',
  StageSessionController? stageController,
  ValueChanged<String>? onFillDraft,
  double width = 540,
  VelariaWebViewBuilder? platformWebViewBuilder,
}) {
  if (settingsController.safeMode) {
    return showVelaModal<void>(
      context: context,
      title: '安全模式已暂停扩展',
      maxWidth: 420,
      builder: (modalCtx) {
        final theme = VelaTheme.of(modalCtx);
        return Text(
          '当前处于安全模式，已暂停加载扩展界面与脚本。',
          key: const Key('vela_safe_mode_guide_modal'),
          style: VelaTypography.ui(
            fontSize: 13.5,
            height: 1.6,
            color: theme.inkSoft,
          ),
        );
      },
      actionsBuilder: (modalCtx) => <Widget>[
        VelaPillButton(
          label: '暂不',
          variant: VelaButtonVariant.ghost,
          size: VelaButtonSize.sm,
          onPressed: () => Navigator.of(modalCtx).pop(),
        ),
        VelaPillButton(
          key: const Key('vela_safe_mode_goto_settings'),
          label: '前往设置',
          icon: Icons.settings_outlined,
          variant: VelaButtonVariant.primary,
          size: VelaButtonSize.sm,
          onPressed: () {
            Navigator.of(modalCtx).pop();
            settingsController.openExtensionsAndScriptsSettings();
          },
        ),
      ],
    );
  }
  return showVelaSideSheet<void>(
    context: context,
    title: title,
    subtitle: extensions.length == 1
        ? extensions.first.name
        : '${extensions.length} 个可用扩展',
    width: width,
    sheetListenable: settingsController,
    widthBuilder: (maxWidth) => settingsController.extensionSheetWide
        ? math.min(maxWidth * 0.85, 1080.0)
        : width,
    headerTrailingBuilder: (headerCtx, isNarrow) {
      if (isNarrow) return null;
      final wide = settingsController.extensionSheetWide;
      final theme = VelaTheme.of(headerCtx);
      return IconButton(
        key: const Key('vela_ext_sheet_width_toggle'),
        tooltip: wide ? '切换标准宽度' : '切换宽屏',
        onPressed: () => settingsController.setExtensionSheetWide(!wide),
        icon: Icon(
          wide ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
          size: 17,
          color: theme.inkSoft,
        ),
        style: IconButton.styleFrom(
          minimumSize: const Size(34, 34),
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: VelaRadius.smAll),
        ),
      );
    },
    mobileMaxHeightFraction: 0.90,
    builder: (sheetCtx) => _ExtensionSlotSheetBody(
      settingsController: settingsController,
      extensions: extensions,
      initialExtensionId: initialExtensionId,
      stageController: stageController,
      onFillDraft: onFillDraft,
      platformWebViewBuilder: platformWebViewBuilder,
    ),
  );
}

class _ExtensionSlotSheetBody extends StatefulWidget {
  const _ExtensionSlotSheetBody({
    required this.settingsController,
    required this.extensions,
    this.initialExtensionId,
    this.stageController,
    this.onFillDraft,
    this.platformWebViewBuilder,
  });

  final SettingsController settingsController;
  final List<ExtensionPackVm> extensions;
  final String? initialExtensionId;
  final StageSessionController? stageController;
  final ValueChanged<String>? onFillDraft;
  final VelariaWebViewBuilder? platformWebViewBuilder;

  @override
  State<_ExtensionSlotSheetBody> createState() =>
      _ExtensionSlotSheetBodyState();
}

class _ExtensionSlotSheetBodyState extends State<_ExtensionSlotSheetBody> {
  late final _availability = VelariaDesktopWebView.unavailableReason();
  late String _activeId;
  late List<ExtensionPackVm> _inventory;
  late List<ExtensionPackVm> _extensions;
  late VelariaCardBridgeController _bridge;
  PanelAssets? _panelAssets;
  StageStateVm? _lastStage;

  @override
  void initState() {
    super.initState();
    _inventory = widget.settingsController.extensions;
    _extensions = widget.extensions;
    _activeId =
        widget.initialExtensionId ??
        (_extensions.isEmpty ? '' : _extensions.first.id);
    _bridge = _createBridge();
    widget.stageController?.addListener(_syncStageState);
    widget.settingsController.addListener(_syncExtensions);
  }

  VelariaCardBridgeController _createBridge() {
    _panelAssets?.dispose();
    final readOnly = _currentExtension?.enabled != true;
    final stage = widget.stageController;
    final panel = PanelAssets(
      pluginId: _currentExtension?.namespace ?? '',
      assetIds: _currentExtension?.assetIds ?? const [],
      sessionId: () => widget.stageController?.activeStage?.session.id,
      headCommitId: () =>
          widget.stageController?.activeStage?.resolvedHeadCommitId,
      dispatchRaw: widget.settingsController.dispatchRawRequest,
      read: widget.settingsController.gateway.readMicroImage,
      pluginKvChanges: widget.settingsController.gateway.pluginKvChanges,
    );
    _panelAssets = panel;
    return VelariaCardBridgeController(
      assetAccess: panel.access,
      initialSessionId: _currentExtension?.namespace,
      initialState: _buildContextState(),
      actionBlockReason: ({required draft}) {
        if (widget.settingsController.safeMode) return '安全模式已开启';
        if (readOnly) return '扩展已停用，仅可预览';
        if (stage == null) return '当前面板未连接舞台';
        return stage.cardActionBlockReason(draft: draft);
      },
      onSendAction: stage?.sendMessage,
      onFillDraft: readOnly || widget.onFillDraft == null
          ? null
          : (text) {
              if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
              Navigator.pop(context);
              widget.onFillDraft!(text);
            },
      onDispatchRequest: (request) {
        if (readOnly && !isReadOnlyExtensionQuery(request, panel.pluginId)) {
          throw const FormatException('只读预览，仅允许本地只读查询和读取本插件的存储');
        }
        return panel.dispatch(request);
      },
    );
  }

  void _syncExtensions() {
    if (!mounted) return;
    final settings = widget.settingsController;
    if (!settings.safeMode) {
      if (identical(_inventory, settings.extensions)) return;
      _inventory = settings.extensions;
      final previous = _currentExtension;
      final byId = {for (final ext in _inventory) ext.id: ext};
      // 保持标签顺序，已停用的散件仍可在编辑时预览。
      final next = <ExtensionPackVm>[
        for (final old in _extensions)
          if (byId[old.id] case final ext?
              when old.slot == ext.slot &&
                  old.namespace == ext.namespace &&
                  (!old.enabled || ext.enabled))
            ext,
      ];
      if (next.any((ext) => ext.id == _activeId)) {
        setState(() => _extensions = next);
        if (_currentExtension?.enabled != previous?.enabled ||
            _currentExtension?.entryHtml != previous?.entryHtml ||
            !listEquals(_currentExtension?.assetIds, previous?.assetIds) ||
            _currentExtension?.version != previous?.version ||
            _currentExtension?.updatedAt != previous?.updatedAt) {
          _bridge.dispose();
          _bridge = _createBridge();
        } else {
          _bridge.updateState(_buildContextState());
        }
        return;
      }
    }
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  void dispose() {
    widget.settingsController.removeListener(_syncExtensions);
    widget.stageController?.removeListener(_syncStageState);
    _panelAssets?.dispose();
    _panelAssets = null;
    _bridge.dispose();
    super.dispose();
  }

  Map<String, Object?> _buildContextState() {
    final stage = _lastStage = widget.stageController?.activeStage;
    final ids = _currentExtension?.assetIds ?? const <String>[];
    final assets = {
      'assetIds': ids,
      'assets': {for (final (i, id) in ids.indexed) '$i': id},
    };
    if (stage == null) {
      return <String, Object?>{
        ...assets,
        'pluginId': _currentExtension?.namespace,
        'slot': _currentExtension?.slot.wireValue ?? 'sidebar_page',
        'enabledExtensions': _extensions.length,
      };
    }
    return <String, Object?>{
      ...stage.microFrontendState,
      'sessionId': stage.session.id,
      'title': stage.session.title,
      'character': stage.session.characterName,
      'clock': stage.session.clockLabel,
      'floors': stage.passages.length,
      ...assets,
      'pluginId': _currentExtension?.namespace,
    };
  }

  void _syncStageState() {
    // 流式正文增量只改变生成缓冲，同一舞台快照无需重新编码。
    if (!mounted || identical(_lastStage, widget.stageController?.activeStage)) {
      return;
    }
    _panelAssets?.syncStageState();
    _bridge.updateState(_buildContextState());
  }

  ExtensionPackVm? get _currentExtension {
    if (_extensions.isEmpty) return null;
    return _extensions.where((e) => e.id == _activeId).firstOrNull ??
        _extensions.first;
  }

  Map<String, Object?> _sampleRequestFor(ExtensionPackVm ext) {
    final sid = widget.stageController?.activeStage?.session.id;
    if (ext.slot == ExtensionSlotVm.stagePanel &&
        sid != null &&
        sid.isNotEmpty) {
      return <String, Object?>{
        'type': 'query',
        'query': <String, Object?>{'type': 'stage_state', 'sessionId': sid},
      };
    }
    return const <String, Object?>{
      'type': 'query',
      'query': <String, Object?>{'type': 'list_sessions'},
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final current = _currentExtension;
    if (current == null) {
      return const VelaEmptyState(
        icon: Icons.extension_off_outlined,
        title: '暂无可运行扩展',
      );
    }

    final metaParts = <String>[
      if (!current.enabled) '已停用 · 只读预览',
      if (current.version.trim().isNotEmpty) 'v${current.version.trim()}',
      if (current.author.trim().isNotEmpty) current.author.trim(),
    ];

    final header = <Widget>[
      if (_extensions.length > 1) ...<Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _extensions
                .map((ext) {
                  final selected = ext.id == current.id;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: VelaPillButton(
                      key: Key('vela_ext_slot_tab_${ext.id}'),
                      label: ext.name,
                      size: VelaButtonSize.sm,
                      variant: selected
                          ? VelaButtonVariant.gold
                          : VelaButtonVariant.secondary,
                      onPressed: () {
                        if (selected) return;
                        setState(() => _activeId = ext.id);
                        _bridge.dispose();
                        _bridge = _createBridge();
                      },
                    ),
                  );
                })
                .toList(growable: false),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (metaParts.isNotEmpty) ...<Widget>[
        Text(
          metaParts.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
        ),
        const SizedBox(height: 8),
      ],
    ];
    final desktop =
        widget.platformWebViewBuilder == null &&
        isVelariaDesktopWebViewPlatform;
    final platformBuilder = desktop
        ? null
        : widget.platformWebViewBuilder ??
              resolveVelariaPlatformWebViewBuilder();
    Widget card({double? fixedHeight, bool pending = false}) =>
        MicroFrontendCardHost(
          height: fixedHeight,
          key: ValueKey((current.id, current.version, current.updatedAt)),
          title: current.name,
          description: current.description,
          slotBadgeLabel: current.slot.label,
          htmlSource: current.entryHtml,
          bridge: _bridge,
          enableDispatchApi: true,
          platformWebViewBuilder: pending
              ? null
              : desktop
              ? (_, config) => VelariaDesktopWebView(
                  config: config,
                  availability: _availability,
                )
              : platformBuilder,
          sampleDispatchRequest: _sampleRequestFor(current),
          sampleDispatchLabel:
              current.slot == ExtensionSlotVm.stagePanel &&
                  widget.stageController?.activeStage != null
              ? '试跑 dispatch（读取舞台状态）'
              : '试跑 dispatch（读取剧目列表）',
        );
    const key = Key('vela_extension_slot_sheet');
    final isNarrow = MediaQuery.sizeOf(context).width < 720;
    final padding = isNarrow
        ? const EdgeInsets.fromLTRB(12, 10, 12, 12)
        : const EdgeInsets.fromLTRB(16, 14, 16, 24);
    Widget scrollable({bool pending = false}) => ListView(
      key: key,
      padding: padding,
      children: [
        ...header,
        card(pending: pending),
      ],
    );
    Widget fixedSlot() => LayoutBuilder(
      builder: (_, outer) {
        final compact = outer.maxHeight < 180;
        final slotPadding = compact
            ? const EdgeInsets.fromLTRB(12, 6, 12, 8)
            : padding;
        return Padding(
          padding: slotPadding,
          key: key,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...header,
              Expanded(
                child: LayoutBuilder(
                  builder: (_, bounds) => card(fixedHeight: bounds.maxHeight),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!desktop) {
      return platformBuilder != null ? fixedSlot() : scrollable();
    }
    return FutureBuilder<String?>(
      future: _availability,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return scrollable(pending: true);
        }
        if (snapshot.data != null) return scrollable();
        return fixedSlot();
      },
    );
  }
}
