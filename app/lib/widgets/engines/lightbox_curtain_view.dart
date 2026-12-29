import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_sheet.dart';

/// 灯箱候选项纯视图模型。
@immutable
class LightboxImageItem {
  const LightboxImageItem({
    required this.id,
    required this.image,
    this.quote,
    this.positivePrompt,
    this.negativePrompt,
    this.modelName,
    this.styleName,
    this.seed,
    this.width,
    this.height,
    this.generationDuration,
    this.isStarred = false,
    this.isNsfw = false,
    this.lineageOperation,
    this.parentItemId,
    this.parentLabel,
  });

  final String id;
  final ImageProvider image;
  final String? quote;
  final String? positivePrompt;
  final String? negativePrompt;
  final String? modelName;
  final String? styleName;
  final int? seed;
  final int? width;
  final int? height;
  final Duration? generationDuration;
  final bool isStarred;
  final bool isNsfw;

  /// 如 `generate` / `img2img` / `inpaint` / `edit`
  final String? lineageOperation;
  final String? parentItemId;
  final String? parentLabel;
}

/// NSFW 柔雾保护罩：
/// **核心不变量：折叠态绝不调用 `childBuilder`（零解码 / 零纹理分配），一键掀开后才按需构建画面。**
class NsfwFrostedVeil extends StatefulWidget {
  const NsfwFrostedVeil({
    super.key,
    required this.childBuilder,
    this.initiallyFolded = true,
    this.folded,
    this.onFoldChanged,
    this.borderRadius = VelaRadius.md,
    this.showRefoldButton = true,
    this.compact = false,
  });

  final WidgetBuilder childBuilder;
  final bool initiallyFolded;

  /// 受控折叠态；若为 null 则由组件内部维护。
  final bool? folded;
  final ValueChanged<bool>? onFoldChanged;
  final double borderRadius;
  final bool showRefoldButton;
  final bool compact;

  @override
  State<NsfwFrostedVeil> createState() => _NsfwFrostedVeilState();
}

class _NsfwFrostedVeilState extends State<NsfwFrostedVeil> {
  late bool _internalFolded = widget.initiallyFolded;

  bool get _isFolded => widget.folded ?? _internalFolded;

  void _setFolded(bool next) {
    if (widget.folded == null) {
      setState(() => _internalFolded = next);
    }
    widget.onFoldChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final radius = BorderRadius.circular(widget.borderRadius);

    if (_isFolded) {
      return ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          key: const Key('vela_nsfw_veil'),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: theme.teaGoldBorder),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                const Color(0xFF1A1B22),
                Color.alphaBlend(
                  theme.teaGold.withValues(alpha: 0.10),
                  const Color(0xFF131419),
                ),
              ],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final useCompact =
                  widget.compact ||
                  constraints.maxHeight < 130 ||
                  constraints.maxWidth < 150;
              if (useCompact) {
                return Center(
                  child: InkWell(
                    key: const Key('vela_nsfw_reveal'),
                    borderRadius: VelaRadius.smAll,
                    onTap: () => _setFolded(false),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(
                            Icons.visibility_off_rounded,
                            size: 16,
                            color: Color(0xFFDDA958),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '已折叠',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.ui(
                              fontSize: 10,
                              color: const Color(0xFFEFEAE1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0x24DDA958),
                          border: Border.all(color: const Color(0x55DDA958)),
                        ),
                        child: const Icon(
                          Icons.visibility_off_rounded,
                          size: 20,
                          color: Color(0xFFDDA958),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        VelaL10n.gallery.nsfwFoldedTitle,
                        style: VelaTypography.editorialTitle(
                          fontSize: 15,
                          color: const Color(0xFFEFEAE1),
                        ),
                      ),
                      const SizedBox(height: 14),
                      VelaPillButton(
                        key: const Key('vela_nsfw_reveal'),
                        label: VelaL10n.gallery.nsfwReveal,
                        icon: Icons.visibility_rounded,
                        variant: VelaButtonVariant.gold,
                        size: VelaButtonSize.sm,
                        onPressed: () => _setFolded(false),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.childBuilder(context),
        if (widget.showRefoldButton)
          Positioned(
            top: 10,
            right: 10,
            child: VelaPillButton(
              key: const Key('vela_nsfw_refold'),
              label: VelaL10n.gallery.nsfwRefold,
              icon: Icons.visibility_off_outlined,
              variant: VelaButtonVariant.secondary,
              size: VelaButtonSize.sm,
              onPressed: () => _setFolded(true),
            ),
          ),
      ],
    );
  }
}

/// 全屏剧场灯箱 + 茶金拉帘双图对比视图：
/// - 深炭暗幕 `rgba(10,11,15,0.92)` + 极简顶部浮动操作栏
/// - 单图平滑缩放拖拽 / 对比模式垂直琥珀茶金拉帘线 + 居中圆形抓手
/// - 右侧滑出参数与血缘谱系卡（Seed 一键复制、父图跳转）
class LightboxCurtainView extends StatefulWidget {
  const LightboxCurtainView({
    super.key,
    required this.items,
    this.initialIndex = 0,
    this.initialCompareMode = false,
    this.initialInspectorOpen = false,
    this.initialSplitRatio = 0.5,
    this.onClose,
    this.onToggleFavorite,
    this.onSetAsAvatar,
    this.onSetAsReference,
    this.onSetAsProfileCover,
    this.onOpenWorkshop,
    this.onJumpToParent,
  });

  final List<LightboxImageItem> items;
  final int initialIndex;
  final bool initialCompareMode;
  final bool initialInspectorOpen;
  final double initialSplitRatio;
  final VoidCallback? onClose;
  final ValueChanged<LightboxImageItem>? onToggleFavorite;
  final ValueChanged<LightboxImageItem>? onSetAsAvatar;
  final ValueChanged<LightboxImageItem>? onSetAsReference;
  final ValueChanged<LightboxImageItem>? onSetAsProfileCover;
  final ValueChanged<LightboxImageItem>? onOpenWorkshop;
  final ValueChanged<String>? onJumpToParent;

  @override
  State<LightboxCurtainView> createState() => _LightboxCurtainViewState();
}

class _LightboxCurtainViewState extends State<LightboxCurtainView>
    with SingleTickerProviderStateMixin {
  static const Color _backdropColor = Color.fromRGBO(10, 11, 15, 0.92);
  static const Color _teaGold = Color(0xFFDDA958);
  static const Color _ivory = Color(0xFFEFEAE1);
  static const Color _ivoryMuted = Color(0xFF9B958C);

  late int _currentIndex;
  late int _compareRightIndex;
  late bool _compareMode;
  late bool _inspectorOpen;
  late double _splitRatio;
  late PageController _pageController;
  final TransformationController _zoomController = TransformationController();
  late final AnimationController _zoomAnimController;
  Animation<Matrix4>? _zoomAnimation;
  Offset? _lastDoubleTapLocalPos;
  bool _isZoomed = false;
  double _dismissDragOffset = 0;
  final Map<String, bool> _nsfwRevealed = <String, bool>{};
  String? _copiedBadgeKey;
  Timer? _copiedResetTimer;

  double get _currentScale => _zoomController.value.getMaxScaleOnAxis();

  bool get _canCompare => widget.items.length >= 2;

  LightboxImageItem? get _currentItem {
    if (widget.items.isEmpty) return null;
    final idx = _currentIndex.clamp(0, widget.items.length - 1);
    return widget.items[idx];
  }

  LightboxImageItem? get _rightItem {
    if (!_canCompare) return null;
    final idx = _compareRightIndex.clamp(0, widget.items.length - 1);
    return widget.items[idx];
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.items.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.items.length - 1);
    _compareRightIndex = _defaultRightIndex(_currentIndex);
    _compareMode = widget.initialCompareMode && _canCompare;
    _inspectorOpen = widget.initialInspectorOpen;
    _splitRatio = widget.initialSplitRatio.clamp(0.05, 0.95);
    _pageController = PageController(initialPage: _currentIndex);
    _zoomController.addListener(_onZoomChanged);
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: VelaMotion.microMs),
    )..addListener(() {
        final anim = _zoomAnimation;
        if (anim != null) {
          _zoomController.value = anim.value;
        }
      });
  }

  void _onZoomChanged() {
    final zoomed = _currentScale > 1.02;
    if (zoomed != _isZoomed && mounted) {
      setState(() {
        _isZoomed = zoomed;
        if (zoomed) _dismissDragOffset = 0;
      });
    }
  }

  void _resetZoomImmediate() {
    _zoomAnimController.stop();
    _zoomAnimation = null;
    _zoomController.value = Matrix4.identity();
    _isZoomed = false;
    _dismissDragOffset = 0;
  }

  void _toggleDoubleTapZoom() {
    final target = Matrix4.identity();
    if (_currentScale <= 1.02) {
      const scale = 2.2;
      final focal = _lastDoubleTapLocalPos ?? Offset.zero;
      final tx = focal.dx * (1 - scale);
      final ty = focal.dy * (1 - scale);
      target
        ..setEntry(0, 0, scale)
        ..setEntry(1, 1, scale)
        ..setEntry(0, 3, tx)
        ..setEntry(1, 3, ty);
    }
    final dur = velaDuration(context, VelaMotion.microMs);
    if (dur == Duration.zero) {
      _zoomAnimController.stop();
      _zoomAnimation = null;
      _zoomController.value = target;
      return;
    }
    _zoomAnimController.duration = dur;
    _zoomAnimation = Matrix4Tween(
      begin: _zoomController.value.clone(),
      end: target,
    ).animate(CurvedAnimation(
      parent: _zoomAnimController,
      curve: VelaMotion.curve,
    ));
    _zoomAnimController.forward(from: 0);
  }

  void _recreatePageController(int page) {
    final old = _pageController;
    _pageController = PageController(initialPage: page);
    old.dispose();
  }

  @override
  void didUpdateWidget(LightboxCurtainView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final prevCurrentId =
        oldWidget.items.isNotEmpty &&
            _currentIndex >= 0 &&
            _currentIndex < oldWidget.items.length
        ? oldWidget.items[_currentIndex].id
        : null;
    final prevRightId =
        oldWidget.items.isNotEmpty &&
            _compareRightIndex >= 0 &&
            _compareRightIndex < oldWidget.items.length
        ? oldWidget.items[_compareRightIndex].id
        : null;

    if (widget.items.isEmpty) {
      _currentIndex = 0;
      _compareRightIndex = 0;
      _compareMode = false;
      _inspectorOpen = false;
      _resetZoomImmediate();
      return;
    }

    int nextCurrentIndex;
    if (prevCurrentId != null) {
      final keptIndex = widget.items.indexWhere(
        (item) => item.id == prevCurrentId,
      );
      nextCurrentIndex = keptIndex >= 0
          ? keptIndex
          : _currentIndex.clamp(0, widget.items.length - 1);
    } else {
      nextCurrentIndex = widget.initialIndex.clamp(0, widget.items.length - 1);
    }

    final nextCurrentId = widget.items[nextCurrentIndex].id;
    final indexChanged = nextCurrentIndex != _currentIndex;
    _currentIndex = nextCurrentIndex;
    if (nextCurrentId != prevCurrentId) {
      _resetZoomImmediate();
    }
    if (indexChanged || widget.items.length != oldWidget.items.length) {
      if (_pageController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !_compareMode &&
              _pageController.hasClients &&
              _currentIndex < widget.items.length) {
            _pageController.jumpToPage(_currentIndex);
          }
        });
      } else {
        _recreatePageController(_currentIndex);
      }
    }

    if (!_canCompare) {
      if (_compareMode) {
        _compareMode = false;
        _recreatePageController(_currentIndex);
      }
      _compareRightIndex = 0;
      return;
    }

    int nextRightIndex = -1;
    if (prevRightId != null) {
      final keptRight = widget.items.indexWhere(
        (item) => item.id == prevRightId,
      );
      if (keptRight >= 0 && keptRight != _currentIndex) {
        nextRightIndex = keptRight;
      }
    }
    _compareRightIndex = nextRightIndex >= 0
        ? nextRightIndex
        : _defaultRightIndex(_currentIndex);
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _zoomController.removeListener(_onZoomChanged);
    _zoomAnimController.dispose();
    _pageController.dispose();
    _zoomController.dispose();
    super.dispose();
  }

  int _defaultRightIndex(int leftIndex) {
    if (widget.items.length < 2) return 0;
    return (leftIndex + 1) % widget.items.length;
  }

  void _stepCandidate(int delta) {
    if (widget.items.length <= 1) return;
    final next =
        (_currentIndex + delta + widget.items.length) % widget.items.length;
    setState(() {
      _currentIndex = next;
      if (_compareRightIndex == _currentIndex) {
        _compareRightIndex = _defaultRightIndex(_currentIndex);
      }
      _resetZoomImmediate();
    });
    if (!_compareMode && _pageController.hasClients) {
      _pageController.jumpToPage(next);
    }
  }

  void _jumpToItemId(String targetId) {
    final idx = widget.items.indexWhere((item) => item.id == targetId);
    if (idx >= 0) {
      final wasCompare = _compareMode;
      setState(() {
        _currentIndex = idx;
        _compareMode = false;
        _resetZoomImmediate();
        if (wasCompare) {
          _recreatePageController(idx);
        }
      });
      if (!wasCompare && _pageController.hasClients) {
        _pageController.jumpToPage(idx);
      }
    }
    widget.onJumpToParent?.call(targetId);
  }

  void _nudgeSplit(double delta) {
    setState(() {
      _splitRatio = (_splitRatio + delta).clamp(0.04, 0.96);
    });
  }

  Future<void> _copyText(String key, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _copiedResetTimer?.cancel();
    setState(() => _copiedBadgeKey = key);
    _copiedResetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted && _copiedBadgeKey == key) {
        setState(() => _copiedBadgeKey = null);
      }
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (isVelaImeComposing()) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_inspectorOpen) {
        setState(() => _inspectorOpen = false);
      } else {
        widget.onClose?.call();
      }
      return KeyEventResult.handled;
    }

    if (_compareMode) {
      if (event.logicalKey == LogicalKeyboardKey.bracketLeft) {
        _nudgeSplit(-0.05);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.bracketRight) {
        _nudgeSplit(0.05);
        return KeyEventResult.handled;
      }
    } else {
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        _stepCandidate(-1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        _stepCandidate(1);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final item = _currentItem;
    if (item == null) {
      return Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Material(
          color: _backdropColor,
          child: SafeArea(
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                  child: Row(
                    children: <Widget>[
                      _TheaterIconButton(
                        key: const Key('vela_lightbox_close'),
                        icon: Icons.arrow_back_rounded,
                        tooltip: VelaL10n.gallery.exitLightbox,
                        onTap: widget.onClose,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Theme(
                    data: buildVelaThemeData(VelaTheme.stageDark),
                    child: VelaEmptyState(
                      key: const Key('vela_lightbox_empty'),
                      icon: Icons.photo_library_outlined,
                      title: VelaL10n.gallery.emptyLightbox,
                      action: VelaPillButton(
                        key: const Key('vela_lightbox_empty_close'),
                        label: VelaL10n.gallery.exitLightbox,
                        icon: Icons.arrow_back_rounded,
                        variant: VelaButtonVariant.gold,
                        onPressed: widget.onClose,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final dragFade = (1.0 - (_dismissDragOffset / 340.0)).clamp(0.42, 1.0);
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Material(
        color: _backdropColor.withValues(alpha: _backdropColor.a * dragFade),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 760;
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      _buildTopBar(context, item),
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: _compareMode && _rightItem != null
                                  ? _buildCurtainCompareStage(item, _rightItem!)
                                  : _buildSingleStage(item),
                            ),
                            if (!isNarrow)
                              AnimatedContainer(
                                duration: velaDuration(
                                  context,
                                  VelaMotion.drawerMs,
                                ),
                                curve: VelaMotion.curve,
                                width: _inspectorOpen ? 330 : 0,
                                child: _inspectorOpen
                                    ? _buildInspectorCard(item)
                                    : const SizedBox.shrink(),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (isNarrow && _inspectorOpen)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      height: constraints.maxHeight * 0.52,
                      child: ClipRRect(
                        borderRadius: VelaRadius.lgAll,
                        child: _buildInspectorCard(item),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, LightboxImageItem item) {
    final isCurrentFolded = item.isNsfw && !(_nsfwRevealed[item.id] ?? false);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 600;
        final hasQuote = item.quote != null && item.quote!.trim().isNotEmpty;

        final actionControls = <Widget>[
          if (widget.onOpenWorkshop != null && !isCurrentFolded)
            isCompact
                ? _TheaterIconButton(
                    key: const Key('vela_lightbox_workshop'),
                    icon: Icons.auto_fix_high_outlined,
                    tooltip: VelaL10n.stage.imageWorkshop,
                    onTap: () => widget.onOpenWorkshop?.call(item),
                  )
                : _TheaterActionChip(
                    key: const Key('vela_lightbox_workshop'),
                    icon: Icons.auto_fix_high_outlined,
                    label: VelaL10n.stage.imageWorkshop,
                    active: false,
                    onTap: () => widget.onOpenWorkshop?.call(item),
                  ),
          if (_canCompare)
            isCompact
                ? _TheaterIconButton(
                    key: const Key('vela_lightbox_compare'),
                    icon: Icons.compare_rounded,
                    tooltip: _compareMode
                        ? VelaL10n.gallery.exitCompare
                        : VelaL10n.gallery.compare,
                    active: _compareMode,
                    onTap: () => setState(() {
                      _compareMode = !_compareMode;
                      if (!_compareMode) {
                        _resetZoomImmediate();
                        _recreatePageController(_currentIndex);
                      }
                    }),
                  )
                : _TheaterActionChip(
                    key: const Key('vela_lightbox_compare'),
                    icon: Icons.compare_rounded,
                    label: _compareMode
                        ? VelaL10n.gallery.exitCompare
                        : VelaL10n.gallery.compare,
                    active: _compareMode,
                    onTap: () => setState(() {
                      _compareMode = !_compareMode;
                      if (!_compareMode) {
                        _resetZoomImmediate();
                        _recreatePageController(_currentIndex);
                      }
                    }),
                  ),
          _TheaterIconButton(
            key: const Key('vela_lightbox_favorite'),
            icon: item.isStarred
                ? Icons.star_rounded
                : Icons.star_outline_rounded,
            tooltip: item.isStarred
                ? VelaL10n.gallery.favorited
                : VelaL10n.gallery.favorite,
            active: item.isStarred,
            onTap: () => widget.onToggleFavorite?.call(item),
          ),
          if (!isCurrentFolded) ...<Widget>[
            _TheaterIconButton(
              key: const Key('vela_lightbox_set_avatar'),
              icon: Icons.account_circle_outlined,
              tooltip: VelaL10n.gallery.setAsAvatar,
              onTap: () => widget.onSetAsAvatar?.call(item),
            ),
            _TheaterIconButton(
              key: const Key('vela_lightbox_set_reference'),
              icon: Icons.style_outlined,
              tooltip: VelaL10n.gallery.setAsReference,
              onTap: () => widget.onSetAsReference?.call(item),
            ),
            if (widget.onSetAsProfileCover != null)
              _TheaterIconButton(
                key: const Key('vela_lightbox_set_profile_cover'),
                icon: Icons.photo_album_outlined,
                tooltip: VelaL10n.gallery.setAsProfileCover,
                onTap: () => widget.onSetAsProfileCover?.call(item),
              ),
          ],
          _TheaterIconButton(
            key: const Key('vela_lightbox_inspector_toggle'),
            icon: Icons.info_outline_rounded,
            tooltip: VelaL10n.gallery.detailsDrawer,
            active: _inspectorOpen,
            onTap: () => setState(() => _inspectorOpen = !_inspectorOpen),
          ),
        ];

        return Padding(
          padding: EdgeInsets.fromLTRB(isCompact ? 10 : 14, 10, isCompact ? 10 : 14, 8),
          child: Row(
            children: <Widget>[
              _TheaterIconButton(
                key: const Key('vela_lightbox_close'),
                icon: Icons.arrow_back_rounded,
                tooltip: VelaL10n.common.close,
                onTap: widget.onClose,
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0x1FFFFFFF),
                  borderRadius: VelaRadius.pillAll,
                  border: Border.all(color: const Color(0x26FFFFFF)),
                ),
                child: Text(
                  VelaL10n.gallery.counter(_currentIndex + 1, widget.items.length),
                  style: VelaTypography.tabular(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _ivory,
                  ),
                ),
              ),
              if (!isCompact && hasQuote) ...<Widget>[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.quote!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(fontSize: 12.5, color: _ivoryMuted),
                  ),
                ),
                const SizedBox(width: 8),
              ] else
                const Spacer(),
              Flexible(
                flex: isCompact ? 2 : 0,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (var i = 0; i < actionControls.length; i++) ...<Widget>[
                        if (i > 0) const SizedBox(width: 6),
                        actionControls[i],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSingleStage(LightboxImageItem item) {
    Widget buildPage(LightboxImageItem pageItem, bool isCurrent) {
      final isFolded =
          pageItem.isNsfw && !(_nsfwRevealed[pageItem.id] ?? false);
      return Padding(
        padding: const EdgeInsets.all(16),
        child: NsfwFrostedVeil(
          folded: isFolded,
          showRefoldButton: pageItem.isNsfw,
          onFoldChanged: (folded) {
            setState(() {
              _nsfwRevealed[pageItem.id] = !folded;
              if (folded && isCurrent) {
                _resetZoomImmediate();
              }
            });
          },
          childBuilder: (_) => GestureDetector(
            onDoubleTapDown: isCurrent
                ? (details) => _lastDoubleTapLocalPos = details.localPosition
                : null,
            onDoubleTap: isCurrent ? _toggleDoubleTapZoom : null,
            child: InteractiveViewer(
              key: isCurrent ? const Key('vela_lightbox_viewer') : null,
              transformationController: isCurrent ? _zoomController : null,
              panEnabled: isCurrent && _isZoomed,
              minScale: 1.0,
              maxScale: 4.0,
              child: Center(
                child: Image(
                  image: pageItem.image,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final Widget stageContent = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: _isZoomed
          ? null
          : (details) {
              final next = (_dismissDragOffset + details.delta.dy).clamp(
                0.0,
                320.0,
              );
              if (next != _dismissDragOffset) {
                setState(() => _dismissDragOffset = next);
              }
            },
      onVerticalDragEnd: _isZoomed
          ? null
          : (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (_dismissDragOffset > 90 || velocity > 650) {
                setState(() => _dismissDragOffset = 0);
                widget.onClose?.call();
              } else if (_dismissDragOffset != 0) {
                setState(() => _dismissDragOffset = 0);
              }
            },
      onVerticalDragCancel: _isZoomed
          ? null
          : () {
              if (_dismissDragOffset != 0) {
                setState(() => _dismissDragOffset = 0);
              }
            },
      child: Transform.translate(
        offset: Offset(0, _isZoomed ? 0 : _dismissDragOffset),
        child: PageView.builder(
          key: const Key('vela_lightbox_pageview'),
          controller: _pageController,
          itemCount: widget.items.length,
          physics: _isZoomed
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          onPageChanged: (index) {
            if (index == _currentIndex) return;
            setState(() {
              _currentIndex = index;
              if (_compareRightIndex == _currentIndex) {
                _compareRightIndex = _defaultRightIndex(_currentIndex);
              }
              _resetZoomImmediate();
            });
          },
          itemBuilder: (context, index) {
            final pageItem = widget.items[index];
            return buildPage(pageItem, index == _currentIndex);
          },
        ),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        stageContent,
        if (widget.items.length > 1) ...<Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: _TheaterIconButton(
                key: const Key('vela_lightbox_prev'),
                icon: Icons.chevron_left_rounded,
                tooltip: '上一张',
                onTap: () => _stepCandidate(-1),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _TheaterIconButton(
                key: const Key('vela_lightbox_next'),
                icon: Icons.chevron_right_rounded,
                tooltip: '下一张',
                onTap: () => _stepCandidate(1),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCurtainCompareStage(
    LightboxImageItem left,
    LightboxImageItem right,
  ) {
    final eitherFolded =
        (left.isNsfw && !(_nsfwRevealed[left.id] ?? false)) ||
        (right.isNsfw && !(_nsfwRevealed[right.id] ?? false));

    if (eitherFolded) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: NsfwFrostedVeil(
          folded: true,
          onFoldChanged: (folded) {
            if (!folded) {
              setState(() {
                _nsfwRevealed[left.id] = true;
                _nsfwRevealed[right.id] = true;
              });
            }
          },
          childBuilder: (_) => const SizedBox.shrink(),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final dividerX = (width * _splitRatio).clamp(0.0, width);

          void updateFromDx(double dx) {
            if (width <= 0) return;
            setState(() {
              _splitRatio = (dx / width).clamp(0.04, 0.96);
            });
          }

          return GestureDetector(
            key: const Key('vela_curtain_stage'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragDown: (d) => updateFromDx(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => updateFromDx(d.localPosition.dx),
            child: ClipRRect(
              borderRadius: VelaRadius.mdAll,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // 右侧底图（完整展示）
                  ColoredBox(
                    color: const Color(0xFF0E1015),
                    child: Image(
                      key: const Key('vela_curtain_right_image'),
                      image: right.image,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                  // 左侧拉帘图（按 splitRatio 裁剪）
                  ClipRect(
                    key: const Key('vela_curtain_left_clip'),
                    clipper: _CurtainSplitClipper(_splitRatio),
                    child: ColoredBox(
                      color: const Color(0xFF0E1015),
                      child: Image(
                        key: const Key('vela_curtain_left_image'),
                        image: left.image,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                  // 垂直琥珀茶金拉帘线
                  Positioned(
                    left: dividerX - 1,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        width: 2,
                        decoration: const BoxDecoration(
                          color: _teaGold,
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: Color(0x88DDA958),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 居中茶金圆形抓手
                  Positioned(
                    left: (dividerX - 20).clamp(0.0, width - 40),
                    top: (height * 0.5 - 20).clamp(0.0, height - 40),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: Container(
                        key: const Key('vela_curtain_handle'),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xE614151B),
                          border: Border.all(color: _teaGold, width: 1.6),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 12,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.compare_arrows_rounded,
                          size: 19,
                          color: _teaGold,
                        ),
                      ),
                    ),
                  ),
                  // 左右图角标与百分比
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _CurtainCornerTag(
                      label:
                          '${VelaL10n.gallery.leftImage} #${_currentIndex + 1}',
                    ),
                  ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: _CurtainCornerTag(
                      label:
                          '${VelaL10n.gallery.rightImage} #${_compareRightIndex + 1}',
                    ),
                  ),
                  Positioned(
                    bottom: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _CurtainCornerTag(
                        key: const Key('vela_curtain_ratio_badge'),
                        label: '${(_splitRatio * 100).round()}%',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInspectorCard(LightboxImageItem item) {
    final operationLabel = switch (item.lineageOperation) {
      'img2img' => VelaL10n.gallery.opImg2Img,
      'inpaint' => VelaL10n.gallery.opInpaint,
      'edit' => VelaL10n.gallery.opEdit,
      'generate' => VelaL10n.gallery.opGenerate,
      _ => item.lineageOperation,
    };

    return ClipRect(
      key: const Key('vela_lightbox_inspector'),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Color(0xEB151821),
            border: Border(left: BorderSide(color: Color(0x18FFFFFF))),
          ),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    VelaL10n.gallery.detailsDrawer,
                    style: VelaTypography.editorialTitle(
                      fontSize: 15,
                      color: _ivory,
                    ),
                  ),
                  const Spacer(),
                  _TheaterIconButton(
                    icon: Icons.close_rounded,
                    tooltip: VelaL10n.common.close,
                    onTap: () => setState(() => _inspectorOpen = false),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _MetaRow(
                label: VelaL10n.gallery.modelLabel,
                value: item.modelName ?? '—',
              ),
              if (item.styleName != null)
                _MetaRow(
                  label: VelaL10n.gallery.styleLabel,
                  value: item.styleName!,
                ),
              if (item.width != null && item.height != null)
                _MetaRow(
                  label: VelaL10n.gallery.resolutionLabel,
                  value: '${item.width} × ${item.height}',
                  tabular: true,
                ),
              if (item.generationDuration != null)
                _MetaRow(
                  label: VelaL10n.gallery.durationLabel,
                  value:
                      '${(item.generationDuration!.inMilliseconds / 1000).toStringAsFixed(1)}s',
                  tabular: true,
                ),
              if (item.seed != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: <Widget>[
                      Text(
                        VelaL10n.gallery.seedLabel,
                        style: VelaTypography.ui(
                          fontSize: 12,
                          color: _ivoryMuted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${item.seed}',
                        style: VelaTypography.tabular(
                          fontSize: 12.5,
                          color: _ivory,
                          monospace: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        key: const Key('vela_lightbox_copy_seed'),
                        borderRadius: VelaRadius.pillAll,
                        onTap: () => _copyText('seed', '${item.seed}'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x22DDA958),
                            borderRadius: VelaRadius.pillAll,
                            border: Border.all(color: const Color(0x4ADDA958)),
                          ),
                          child: Text(
                            _copiedBadgeKey == 'seed'
                                ? VelaL10n.common.copied
                                : VelaL10n.common.copy,
                            style: VelaTypography.ui(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _teaGold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (operationLabel != null || item.parentItemId != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0x14FFFFFF),
                    borderRadius: VelaRadius.mdAll,
                    border: Border.all(color: const Color(0x1EFFFFFF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Text(
                            VelaL10n.gallery.lineageTitle,
                            style: VelaTypography.ui(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _ivory,
                            ),
                          ),
                          const Spacer(),
                          if (operationLabel != null)
                            VelaStatusBadge(
                              label: operationLabel,
                              tone: VelaBadgeTone.gold,
                            ),
                        ],
                      ),
                      if (item.parentItemId != null) ...<Widget>[
                        const SizedBox(height: 10),
                        VelaPillButton(
                          key: const Key('vela_lightbox_parent_jump'),
                          label: item.parentLabel ?? VelaL10n.gallery.jumpToParent,
                          icon: Icons.account_tree_outlined,
                          variant: VelaButtonVariant.gold,
                          size: VelaButtonSize.sm,
                          onPressed: () => _jumpToItemId(item.parentItemId!),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (item.positivePrompt != null &&
                  item.positivePrompt!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 14),
                _PromptBlock(
                  title: VelaL10n.gallery.positivePrompt,
                  content: item.positivePrompt!,
                  copied: _copiedBadgeKey == 'pos',
                  onCopy: () => _copyText('pos', item.positivePrompt!),
                ),
              ],
              if (item.negativePrompt != null &&
                  item.negativePrompt!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                _PromptBlock(
                  title: VelaL10n.gallery.negativePrompt,
                  content: item.negativePrompt!,
                  copied: _copiedBadgeKey == 'neg',
                  onCopy: () => _copyText('neg', item.negativePrompt!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CurtainSplitClipper extends CustomClipper<Rect> {
  const _CurtainSplitClipper(this.ratio);

  final double ratio;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * ratio.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(_CurtainSplitClipper oldClipper) =>
      oldClipper.ratio != ratio;
}

class _CurtainCornerTag extends StatelessWidget {
  const _CurtainCornerTag({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xB80A0B0F),
        borderRadius: VelaRadius.pillAll,
        border: Border.all(color: const Color(0x38DDA958)),
      ),
      child: Text(
        label,
        style: VelaTypography.tabular(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFEFEAE1),
        ),
      ),
    );
  }
}

class _TheaterIconButton extends StatelessWidget {
  const _TheaterIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? const Color(0x30DDA958) : const Color(0x1CFFFFFF),
        shape: const CircleBorder(
          side: BorderSide(color: Color(0x26FFFFFF)),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 18,
              color: active ? const Color(0xFFDDA958) : const Color(0xFFEFEAE1),
            ),
          ),
        ),
      ),
    );
  }
}

class _TheaterActionChip extends StatelessWidget {
  const _TheaterActionChip({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? const Color(0x33DDA958) : const Color(0x1CFFFFFF),
      shape: StadiumBorder(
        side: BorderSide(
          color: active ? const Color(0x80DDA958) : const Color(0x26FFFFFF),
        ),
      ),
      child: InkWell(
        borderRadius: VelaRadius.pillAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: active
                    ? const Color(0xFFDDA958)
                    : const Color(0xFFEFEAE1),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: VelaTypography.ui(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? const Color(0xFFDDA958)
                      : const Color(0xFFEFEAE1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
    this.tabular = false,
  });

  final String label;
  final String value;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Text(
            label,
            style: VelaTypography.ui(
              fontSize: 12,
              color: const Color(0xFF9B958C),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tabular
                  ? VelaTypography.tabular(
                      fontSize: 12.5,
                      color: const Color(0xFFEFEAE1),
                    )
                  : VelaTypography.ui(
                      fontSize: 12.5,
                      color: const Color(0xFFEFEAE1),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PromptBlock extends StatelessWidget {
  const _PromptBlock({
    required this.title,
    required this.content,
    required this.copied,
    required this.onCopy,
  });

  final String title;
  final String content;
  final bool copied;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x12FFFFFF),
        borderRadius: VelaRadius.mdAll,
        border: Border.all(color: const Color(0x1CFFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                title,
                style: VelaTypography.ui(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFEFEAE1),
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onCopy,
                child: Text(
                  copied ? VelaL10n.common.copied : VelaL10n.common.copy,
                  style: VelaTypography.ui(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFDDA958),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            content,
            style: VelaTypography.mono(
              fontSize: 11.5,
              color: const Color(0xFFD2CDC5),
            ),
          ),
        ],
      ),
    );
  }
}
