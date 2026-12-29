import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/l10n.dart';
import '../app/theme.dart';
import 'vela_controls.dart';
import 'vela_haptics.dart';
import 'vela_surface.dart';

/// 轻量表单脏状态追踪器：基于「内容快照比对」配合 `showVelaSideSheet` / `showVelaModal`
/// 及内联编辑器实现未保存改动防丢拦截，避免光标移动误脏与异步保存覆写新输入。
class VelaDirtyTracker {
  String Function()? _snapshotBuilder;
  String? _savedSnapshot;
  bool _manualDirty = false;

  /// 绑定当前表单内容快照生成函数并记录初始基线。
  void bindSnapshot(String Function() builder) {
    _snapshotBuilder = builder;
    _savedSnapshot = builder();
    _manualDirty = false;
  }

  /// 发起异步保存前抓取提交时刻快照，仅在确认保存成功后回写基线。
  String captureSnapshot() => _snapshotBuilder?.call() ?? '';

  void commitSnapshot(String snapshot) {
    _savedSnapshot = snapshot;
    _manualDirty = false;
  }

  bool get isDirty {
    final builder = _snapshotBuilder;
    if (builder != null) {
      return builder() != _savedSnapshot;
    }
    return _manualDirty;
  }

  void markDirty() => _manualDirty = true;

  void markClean() {
    final builder = _snapshotBuilder;
    if (builder != null) {
      _savedSnapshot = builder();
    }
    _manualDirty = false;
  }
}

/// 统一「放弃未保存的改动？」轻确认弹框（供抽屉、弹框与内联编辑页共享同一文案与交互）。
Future<bool> confirmVelaDiscardChanges(BuildContext context) {
  return showVelaConfirmModal(
    context: context,
    title: '放弃未保存的改动？',
    message: '当前编辑内容尚未保存，关闭后将丢失修改。',
    confirmLabel: '放弃改动',
    cancelLabel: '继续编辑',
    isDanger: true,
  );
}

/// 检查当前焦点输入框是否处于 IME 组字态（如拼音选词中）。
/// 处于组字态时，Escape / 快捷键不得误关闭抽屉或弹框。
bool isVelaImeComposing() {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return false;

  EditableTextState? findEditable(BuildContext ctx) {
    if (ctx is StatefulElement && ctx.state is EditableTextState) {
      return ctx.state as EditableTextState;
    }
    final ancestor = ctx.findAncestorStateOfType<EditableTextState>();
    if (ancestor != null) return ancestor;

    EditableTextState? descendant;
    void visit(Element el) {
      if (descendant != null) return;
      if (el is StatefulElement && el.state is EditableTextState) {
        descendant = el.state as EditableTextState;
        return;
      }
      el.visitChildren(visit);
    }

    if (ctx is Element) {
      ctx.visitChildren(visit);
    }
    return descendant;
  }

  final editable = findEditable(focusContext);
  if (editable == null) return false;
  final composing = editable.textEditingValue.composing;
  return composing.isValid && !composing.isCollapsed;
}

/// 宽屏右侧滑出抽屉 / 窄屏圆角底部抽屉；内置 Escape 关闭、IME 组字保护与可选未保存改动拦截。
Future<T?> showVelaSideSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  String? subtitle,
  Widget? headerLeading,
  Widget? headerTrailing,
  Widget? Function(BuildContext context, bool isNarrow)? headerTrailingBuilder,
  double width = 400,
  double Function(double maxWidth)? widthBuilder,
  Listenable? sheetListenable,
  double mobileMaxHeightFraction = 0.86,
  bool barrierDismissible = true,
  bool showCloseButton = true,
  double narrowBreakpoint = 720,
  VelaTheme? themeOverride,
  bool Function()? isDirty,
}) {
  final theme = VelaTheme.of(context);
  final reducedMotion = velaReduceMotion(context);
  final transitionDuration = reducedMotion
      ? Duration.zero
      : const Duration(milliseconds: VelaMotion.drawerMs);
  var confirmingDismiss = false;

  Future<void> requestDismiss(BuildContext ctx, {T? result}) async {
    if (confirmingDismiss) return;
    if (isDirty == null || !isDirty()) {
      if (ctx.mounted) {
        Navigator.of(ctx).pop(result);
      }
      return;
    }
    confirmingDismiss = true;
    try {
      final discard = await confirmVelaDiscardChanges(ctx);
      if (discard && ctx.mounted) {
        Navigator.of(ctx).pop();
      }
    } finally {
      confirmingDismiss = false;
    }
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: VelaL10n.common.close,
    barrierColor: theme.scrim,
    transitionDuration: transitionDuration,
    pageBuilder: (dialogContext, _, _) {
      return PopScope<T>(
        canPop: isDirty == null,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          unawaited(requestDismiss(dialogContext, result: result));
        },
        child: _VelaEscapeGuard(
          enabled: barrierDismissible,
          onEscape: () => unawaited(requestDismiss(dialogContext)),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < narrowBreakpoint;
              final panelTheme = themeOverride ?? VelaTheme.of(context);

              Widget buildPanel(BuildContext scopedContext) {
                final trailing = headerTrailingBuilder != null
                    ? headerTrailingBuilder(scopedContext, isNarrow)
                    : headerTrailing;
                final header = _buildSheetHeader(
                  context: scopedContext,
                  theme: panelTheme,
                  title: title,
                  subtitle: subtitle,
                  leading: headerLeading,
                  trailing: trailing,
                  showCloseButton: showCloseButton,
                  onClose: () => unawaited(requestDismiss(dialogContext)),
                );

                if (isNarrow) {
                  final viewInsets = MediaQuery.viewInsetsOf(scopedContext);
                  final availHeight = math.max(
                    180.0,
                    constraints.maxHeight - viewInsets.bottom,
                  );
                  return Padding(
                    padding: EdgeInsets.only(bottom: viewInsets.bottom),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: availHeight * mobileMaxHeightFraction,
                          minWidth: constraints.maxWidth,
                        ),
                        child: Material(
                          color: panelTheme.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(VelaRadius.lg),
                            ),
                            side: BorderSide(color: panelTheme.border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: SafeArea(
                            top: false,
                            bottom: viewInsets.bottom == 0,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Center(
                                  child: Container(
                                    margin: const EdgeInsets.only(
                                      top: 10,
                                      bottom: 4,
                                    ),
                                    width: 36,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: panelTheme.borderStrong,
                                      borderRadius: VelaRadius.pillAll,
                                    ),
                                  ),
                                ),
                                if (header != null) ...<Widget>[
                                  header,
                                  const VelaHairlineDivider(),
                                ],
                                Flexible(child: builder(scopedContext)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }

                final rawWidth = widthBuilder != null
                    ? widthBuilder(constraints.maxWidth)
                    : width;
                final resolvedWidth = rawWidth.clamp(
                  280.0,
                  constraints.maxWidth * 0.9,
                );
                return Align(
                  alignment: Alignment.centerRight,
                  child: AnimatedContainer(
                    duration: (widthBuilder != null && !reducedMotion)
                        ? const Duration(milliseconds: VelaMotion.drawerMs)
                        : Duration.zero,
                    curve: VelaMotion.curve,
                    width: resolvedWidth,
                    height: constraints.maxHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: panelTheme.surface,
                        border: Border(
                          left: BorderSide(color: panelTheme.border),
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: panelTheme.shadowColor,
                            blurRadius: 32,
                            offset: const Offset(-8, 0),
                          ),
                        ],
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SafeArea(
                          left: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              if (header != null) ...<Widget>[
                                header,
                                const VelaHairlineDivider(),
                              ],
                              Expanded(child: builder(scopedContext)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              Widget buildWrapped(BuildContext ctx) {
                if (themeOverride != null) {
                  return Theme(
                    data: buildVelaThemeData(themeOverride),
                    child: Builder(builder: buildPanel),
                  );
                }
                return buildPanel(ctx);
              }

              if (sheetListenable != null) {
                return ListenableBuilder(
                  listenable: sheetListenable,
                  builder: (ctx, _) => buildWrapped(ctx),
                );
              }
              return buildWrapped(dialogContext);
          },
        ),
      ),
      );
    },
    transitionBuilder: (context, animation, _, child) {
      if (velaReduceMotion(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: VelaMotion.curve,
        reverseCurve: Curves.easeInCubic,
      );
      final isNarrow = MediaQuery.sizeOf(context).width < narrowBreakpoint;
      final beginOffset = isNarrow
          ? const Offset(0, 0.14)
          : const Offset(0.12, 0);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: beginOffset,
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 统一精致的非默认 Material 弹框容器（纸页 / 剧幕材质、1px 细边、Escape 与 IME 保护、可选未保存改动拦截）。
Future<T?> showVelaModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  String? subtitle,
  Widget? headerLeading,
  List<Widget>? actions,
  List<Widget> Function(BuildContext dialogContext)? actionsBuilder,
  double maxWidth = 520,
  bool barrierDismissible = true,
  bool showCloseButton = true,
  EdgeInsetsGeometry contentPadding = const EdgeInsets.fromLTRB(22, 18, 22, 20),
  bool Function()? isDirty,
}) {
  final theme = VelaTheme.of(context);
  final reducedMotion = velaReduceMotion(context);
  final transitionDuration = reducedMotion
      ? Duration.zero
      : const Duration(milliseconds: VelaMotion.drawerMs);
  var confirmingDismiss = false;

  Future<void> requestDismiss(BuildContext ctx, {T? result}) async {
    if (confirmingDismiss) return;
    if (isDirty == null || !isDirty()) {
      if (ctx.mounted) {
        Navigator.of(ctx).pop(result);
      }
      return;
    }
    confirmingDismiss = true;
    try {
      final discard = await confirmVelaDiscardChanges(ctx);
      if (discard && ctx.mounted) {
        Navigator.of(ctx).pop();
      }
    } finally {
      confirmingDismiss = false;
    }
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: VelaL10n.common.close,
    barrierColor: theme.scrim,
    transitionDuration: transitionDuration,
    pageBuilder: (dialogContext, _, _) {
      final modalTheme = VelaTheme.of(dialogContext);
      final resolvedActions = actionsBuilder != null
          ? actionsBuilder(dialogContext)
          : actions;
      final header = _buildSheetHeader(
        context: dialogContext,
        theme: modalTheme,
        title: title,
        subtitle: subtitle,
        leading: headerLeading,
        trailing: null,
        showCloseButton: showCloseButton,
        horizontalPadding: 22,
        onClose: () => unawaited(requestDismiss(dialogContext)),
      );

      final modalInsets = MediaQuery.viewInsetsOf(dialogContext);
      final modalAvailHeight = math.max(
        220.0,
        MediaQuery.sizeOf(dialogContext).height - modalInsets.bottom,
      );
      return PopScope<T>(
        canPop: isDirty == null,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          unawaited(requestDismiss(dialogContext, result: result));
        },
        child: _VelaEscapeGuard(
          enabled: barrierDismissible,
          onEscape: () => unawaited(requestDismiss(dialogContext)),
          child: Padding(
          padding: EdgeInsets.only(bottom: modalInsets.bottom),
          child: SafeArea(
            bottom: modalInsets.bottom == 0,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: maxWidth,
                    maxHeight: modalAvailHeight * 0.88,
                  ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: modalTheme.surface,
                    borderRadius: VelaRadius.lgAll,
                    border: Border.all(color: modalTheme.border),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: modalTheme.shadowColor,
                        blurRadius: 36,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: VelaRadius.lgAll,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (header != null) ...<Widget>[
                            header,
                            const VelaHairlineDivider(),
                          ],
                          Flexible(
                            child: SingleChildScrollView(
                              padding: contentPadding,
                              child: builder(dialogContext),
                            ),
                          ),
                          if (resolvedActions != null &&
                              resolvedActions.isNotEmpty) ...<Widget>[
                            const VelaHairlineDivider(),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                12,
                                20,
                                14,
                              ),
                              child: Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 10,
                                runSpacing: 8,
                                children: resolvedActions,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
      );
    },
    transitionBuilder: (context, animation, _, child) {
      if (velaReduceMotion(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: VelaMotion.curve,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 极简通用 Velaria 确认弹框（复用 `showVelaModal`，绝不使用裸 `AlertDialog`）。
Future<bool> showVelaConfirmModal({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = '取消',
  bool isDanger = false,
}) async {
  final confirmed = await showVelaModal<bool>(
    context: context,
    title: title,
    maxWidth: 420,
    builder: (dialogCtx) {
      final theme = VelaTheme.of(dialogCtx);
      return Text(
        message,
        style: VelaTypography.ui(
          fontSize: 13.5,
          height: 1.6,
          color: theme.inkSoft,
        ),
      );
    },
    actionsBuilder: (dialogCtx) => <Widget>[
      VelaPillButton(
        key: const Key('vela_confirm_cancel'),
        label: cancelLabel,
        variant: VelaButtonVariant.ghost,
        size: VelaButtonSize.sm,
        onPressed: () => Navigator.of(dialogCtx).pop(false),
      ),
      VelaPillButton(
        key: const Key('vela_confirm_ok'),
        label: confirmLabel,
        variant: isDanger
            ? VelaButtonVariant.danger
            : VelaButtonVariant.primary,
        size: VelaButtonSize.sm,
        onPressed: () {
          if (isDanger) {
            VelaHaptics.medium();
          }
          Navigator.of(dialogCtx).pop(true);
        },
      ),
    ],
  );
  return confirmed ?? false;
}

Widget? _buildSheetHeader({
  required BuildContext context,
  required VelaTheme theme,
  String? title,
  String? subtitle,
  Widget? leading,
  Widget? trailing,
  required bool showCloseButton,
  double horizontalPadding = 18,
  VoidCallback? onClose,
}) {
  if (title == null &&
      subtitle == null &&
      leading == null &&
      trailing == null &&
      !showCloseButton) {
    return null;
  }
  return Padding(
    padding: EdgeInsets.fromLTRB(horizontalPadding, 14, 12, 13),
    child: Row(
      children: <Widget>[
        if (leading != null) ...<Widget>[
          leading,
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (title != null)
                Text(
                  title,
                  style: VelaTypography.editorialTitle(
                    fontSize: 16.5,
                    color: theme.ink,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...<Widget>[
          const SizedBox(width: 8),
          trailing,
        ],
        if (showCloseButton)
          IconButton(
            tooltip: VelaL10n.common.close,
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.close_rounded, size: 18, color: theme.inkSoft),
            style: IconButton.styleFrom(
              minimumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(borderRadius: VelaRadius.smAll),
            ),
          ),
      ],
    ),
  );
}

class _VelaEscapeGuard extends StatelessWidget {
  const _VelaEscapeGuard({
    required this.enabled,
    required this.onEscape,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onEscape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: <Type, Action<Intent>>{
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) {
            if (!enabled || isVelaImeComposing()) {
              return null;
            }
            onEscape();
            return null;
          },
        ),
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            // 正在 IME 组字时跳过其余 Flutter 处理器并将按键交还给底层输入法取消候选
            if (isVelaImeComposing()) {
              return KeyEventResult.skipRemainingHandlers;
            }
            if (!enabled) {
              return KeyEventResult.handled;
            }
            onEscape();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: child,
      ),
    );
  }
}
