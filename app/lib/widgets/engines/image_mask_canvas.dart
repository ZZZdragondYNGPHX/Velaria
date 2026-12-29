import 'dart:io' show zlib;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart'
    show
        Drag,
        ImmediateMultiDragGestureRecognizer,
        PointerDeviceKind,
        TapGestureRecognizer,
        kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_surface.dart';

/// 遮罩绘制工具模式。
enum ImageMaskMode {
  /// 涂抹重绘区域
  paint,

  /// 擦除已涂区域
  erase,
}

/// 归一化坐标点（0.0..1.0，独立于画布尺寸）。
@immutable
class ImageMaskPoint {
  const ImageMaskPoint(this.x, this.y);

  final double x;
  final double y;
}

/// 单笔遮罩路径记录（纯 Dart，零外部 SDK 依赖）。
@immutable
class ImageMaskStroke {
  const ImageMaskStroke({
    required this.points,
    required this.radius,
    required this.mode,
  });

  final List<ImageMaskPoint> points;
  final double radius;
  final ImageMaskMode mode;
}

/// 茶金遮罩画布控制器：
/// - 归一化笔触存储、撤销/重做栈、笔刷半径、涂抹/橡皮切换；
/// - `hasPaint == false` 时上层自动走 `img2img`，`hasPaint == true` 时走局部重绘 `inpaint`。
class ImageMaskController extends ChangeNotifier {
  final List<ImageMaskStroke> _strokes = <ImageMaskStroke>[];
  final List<ImageMaskStroke> _redone = <ImageMaskStroke>[];
  final ValueNotifier<int> repaint = ValueNotifier<int>(0);

  List<ImageMaskPoint>? _active;
  double _radius = 0.06;
  ImageMaskMode _mode = ImageMaskMode.paint;
  ImageMaskMode? _activeMode;
  double? _activeRadius;
  Offset _cursor = const Offset(0.5, 0.5);
  int? _pointer;

  List<ImageMaskStroke> get strokes => List<ImageMaskStroke>.unmodifiable(_strokes);
  List<ImageMaskPoint>? get activePoints => _active;
  ImageMaskMode get mode => _mode;
  ImageMaskMode? get activeMode => _activeMode;
  double get radius => _radius;
  double? get activeRadius => _activeRadius;
  Offset get cursor => _cursor;
  int? get pointer => _pointer;

  static const int _coverageGridSize = 96;
  bool _hasMask = false;

  bool get canUndo => _strokes.isNotEmpty;
  bool get canRedo => _redone.isNotEmpty;
  bool get hasMask => _hasMask;
  bool get hasPaint => _hasMask;

  void _recomputeHasMask() {
    if (_strokes.isEmpty || !_strokes.any((s) => s.mode == ImageMaskMode.paint)) {
      _hasMask = false;
      return;
    }
    const n = _coverageGridSize;
    final grid = Uint8List(n * n);
    for (final stroke in _strokes) {
      final pts = stroke.points;
      if (pts.isEmpty) continue;
      final r = math.max(stroke.radius, 0.012);
      final rSq = r * r;
      final fillVal = stroke.mode == ImageMaskMode.paint ? 1 : 0;

      var minX = 1.0;
      var maxX = 0.0;
      var minY = 1.0;
      var maxY = 0.0;
      for (final p in pts) {
        if (p.x < minX) minX = p.x;
        if (p.x > maxX) maxX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.y > maxY) maxY = p.y;
      }
      final gx0 = ((minX - r) * n).floor().clamp(0, n - 1);
      final gx1 = ((maxX + r) * n).ceil().clamp(0, n - 1);
      final gy0 = ((minY - r) * n).floor().clamp(0, n - 1);
      final gy1 = ((maxY + r) * n).ceil().clamp(0, n - 1);

      for (var gy = gy0; gy <= gy1; gy++) {
        final py = (gy + 0.5) / n;
        final row = gy * n;
        for (var gx = gx0; gx <= gx1; gx++) {
          final px = (gx + 0.5) / n;
          if (_pointHitsStroke(px, py, pts, rSq)) {
            grid[row + gx] = fillVal;
          }
        }
      }
    }
    var any = false;
    for (var i = 0; i < grid.length; i++) {
      if (grid[i] != 0) {
        any = true;
        break;
      }
    }
    _hasMask = any;
  }

  static bool _pointHitsStroke(
    double px,
    double py,
    List<ImageMaskPoint> pts,
    double rSq,
  ) {
    if (pts.length == 1) {
      final dx = px - pts[0].x;
      final dy = py - pts[0].y;
      return dx * dx + dy * dy <= rSq;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final ax = pts[i].x;
      final ay = pts[i].y;
      final bx = pts[i + 1].x;
      final by = pts[i + 1].y;
      final abx = bx - ax;
      final aby = by - ay;
      final lenSq = abx * abx + aby * aby;
      final t = lenSq <= 1e-12
          ? 0.0
          : (((px - ax) * abx + (py - ay) * aby) / lenSq).clamp(0.0, 1.0);
      final cx = ax + abx * t;
      final cy = ay + aby * t;
      final dx = px - cx;
      final dy = py - cy;
      if (dx * dx + dy * dy <= rSq) return true;
    }
    return false;
  }

  /// 导出供后端局部重绘（inpaint）使用的真实黑白 PNG 遮罩字节（白=重绘区，黑=保留区）。
  /// 纯 Dart 确定性光栅化与标准 RGBA PNG 编码，零 GPU 依赖且在桌面/移动/无头测试下均毫秒完成。
  /// 未涂抹或已全部擦空时返回 `null`。
  Future<Uint8List?> exportMaskPngBytes({
    required int width,
    required int height,
  }) async {
    if (!_hasMask || width <= 0 || height <= 0) return null;
    final mask = Uint8List(width * height);
    final shortest = math.min(width, height).toDouble();

    for (final stroke in _strokes) {
      final pts = stroke.points;
      if (pts.isEmpty) continue;
      final rPx = math.max(stroke.radius, 0.008) * shortest;
      final rPxSq = rPx * rPx;
      final fillVal = stroke.mode == ImageMaskMode.paint ? 255 : 0;

      final pxPts = <Offset>[
        for (final p in pts) Offset(p.x * width, p.y * height),
      ];
      var minX = width.toDouble();
      var maxX = 0.0;
      var minY = height.toDouble();
      var maxY = 0.0;
      for (final p in pxPts) {
        if (p.dx < minX) minX = p.dx;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dy > maxY) maxY = p.dy;
      }
      final x0 = (minX - rPx).floor().clamp(0, width - 1);
      final x1 = (maxX + rPx).ceil().clamp(0, width - 1);
      final y0 = (minY - rPx).floor().clamp(0, height - 1);
      final y1 = (maxY + rPx).ceil().clamp(0, height - 1);

      for (var y = y0; y <= y1; y++) {
        final py = y + 0.5;
        final row = y * width;
        for (var x = x0; x <= x1; x++) {
          final px = x + 0.5;
          if (_pixelHitsStroke(px, py, pxPts, rPxSq)) {
            mask[row + x] = fillVal;
          }
        }
      }
    }

    return _encodeMaskAsRgbaPng(mask, width, height);
  }

  static bool _pixelHitsStroke(
    double px,
    double py,
    List<Offset> pts,
    double rSq,
  ) {
    if (pts.length == 1) {
      final dx = px - pts[0].dx;
      final dy = py - pts[0].dy;
      return dx * dx + dy * dy <= rSq;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final ax = pts[i].dx;
      final ay = pts[i].dy;
      final bx = pts[i + 1].dx;
      final by = pts[i + 1].dy;
      final abx = bx - ax;
      final aby = by - ay;
      final lenSq = abx * abx + aby * aby;
      final t = lenSq <= 1e-12
          ? 0.0
          : (((px - ax) * abx + (py - ay) * aby) / lenSq).clamp(0.0, 1.0);
      final cx = ax + abx * t;
      final cy = ay + aby * t;
      final dx = px - cx;
      final dy = py - cy;
      if (dx * dx + dy * dy <= rSq) return true;
    }
    return false;
  }

  static Uint8List _encodeMaskAsRgbaPng(
    Uint8List mask,
    int width,
    int height,
  ) {
    final stride = 1 + width * 4;
    final raw = Uint8List(height * stride);
    for (var y = 0; y < height; y++) {
      final dstRow = y * stride;
      raw[dstRow] = 0; // PNG filter type: None
      final srcRow = y * width;
      for (var x = 0; x < width; x++) {
        final v = mask[srcRow + x];
        final p = dstRow + 1 + x * 4;
        raw[p] = v;
        raw[p + 1] = v;
        raw[p + 2] = v;
        raw[p + 3] = 255;
      }
    }
    final compressed = Uint8List.fromList(zlib.encode(raw));

    final ihdr = Uint8List(13);
    final ihdrView = ByteData.sublistView(ihdr);
    ihdrView.setUint32(0, width, Endian.big);
    ihdrView.setUint32(4, height, Endian.big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type: RGBA
    ihdr[10] = 0; // compression
    ihdr[11] = 0; // filter
    ihdr[12] = 0; // interlace

    final out = BytesBuilder(copy: false)
      ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      ..add(_pngChunk('IHDR', ihdr))
      ..add(_pngChunk('IDAT', compressed))
      ..add(_pngChunk('IEND', Uint8List(0)));
    return out.takeBytes();
  }

  static Uint8List _pngChunk(String type, Uint8List data) {
    final len = data.length;
    final chunk = Uint8List(12 + len);
    final view = ByteData.sublistView(chunk);
    view.setUint32(0, len, Endian.big);
    for (var i = 0; i < 4; i++) {
      chunk[4 + i] = type.codeUnitAt(i);
    }
    chunk.setRange(8, 8 + len, data);
    final crc = _crc32(chunk, 4, 4 + len);
    view.setUint32(8 + len, crc, Endian.big);
    return chunk;
  }

  static final List<int> _crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c;
  }, growable: false);

  static int _crc32(Uint8List bytes, int start, int length) {
    var crc = 0xFFFFFFFF;
    for (var i = start; i < start + length; i++) {
      crc = _crcTable[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  void setMode(ImageMaskMode value) {
    if (_active != null) finish();
    if (_mode == value) return;
    _mode = value;
    notifyListeners();
  }

  void setBrushRadius(double value) {
    final clamped = value.clamp(0.015, 0.20);
    if ((clamped - _radius).abs() < 1e-6) return;
    _radius = clamped;
    notifyListeners();
    repaint.value++;
  }

  void begin(Offset position, int pointerId) {
    if (_pointer != null) return;
    _pointer = pointerId;
    _activeMode = _mode;
    _activeRadius = _radius;
    _active = <ImageMaskPoint>[];
    move(position);
  }

  void move(Offset position) {
    _cursor = Offset(position.dx.clamp(0.0, 1.0), position.dy.clamp(0.0, 1.0));
    final points = _active;
    if (points != null) {
      final prev = points.isEmpty ? null : points.last;
      if (prev == null ||
          (Offset(prev.x, prev.y) - _cursor).distance > 0.0015) {
        points.add(ImageMaskPoint(_cursor.dx, _cursor.dy));
      }
    }
    repaint.value++;
  }

  void finish({bool cancel = false}) {
    final points = _active;
    if (points != null && !cancel && points.isNotEmpty) {
      _strokes.add(
        ImageMaskStroke(
          points: List<ImageMaskPoint>.unmodifiable(points),
          radius: _activeRadius ?? _radius,
          mode: _activeMode ?? _mode,
        ),
      );
      _redone.clear();
      _recomputeHasMask();
    }
    _active = null;
    _activeMode = null;
    _activeRadius = null;
    _pointer = null;
    repaint.value++;
    notifyListeners();
  }

  void undo() {
    if (_active != null) finish(cancel: true);
    if (_strokes.isEmpty) return;
    _redone.add(_strokes.removeLast());
    _recomputeHasMask();
    repaint.value++;
    notifyListeners();
  }

  void redo() {
    if (_active != null) finish(cancel: true);
    if (_redone.isEmpty) return;
    _strokes.add(_redone.removeLast());
    _recomputeHasMask();
    repaint.value++;
    notifyListeners();
  }

  void clear() {
    if (_active != null) finish(cancel: true);
    if (_strokes.isEmpty && _redone.isEmpty) return;
    _strokes.clear();
    _redone.clear();
    _hasMask = false;
    repaint.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    repaint.dispose();
    super.dispose();
  }
}

/// 茶金质感局部重绘遮罩画布（优雅升级自旧遮罩编辑器，零外部 SDK 依赖）。
class ImageMaskCanvas extends StatefulWidget {
  const ImageMaskCanvas({
    super.key,
    required this.image,
    required this.controller,
    this.aspectRatio = 16 / 10,
    this.maxHeight = 280,
    this.onImageSizeResolved,
  });

  final ImageProvider image;
  final ImageMaskController controller;
  final double aspectRatio;
  final double maxHeight;
  final ValueChanged<Size>? onImageSizeResolved;

  @override
  State<ImageMaskCanvas> createState() => _ImageMaskCanvasState();
}

class _ImageMaskCanvasState extends State<ImageMaskCanvas> {
  final FocusNode _focusNode = FocusNode();
  final GlobalKey _canvasBoxKey = GlobalKey();
  bool _focused = false;
  bool _hoveringCanvas = false;
  int _strokeSeq = 0;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  Size? _resolvedImageSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImageStream();
  }

  @override
  void didUpdateWidget(ImageMaskCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolvedImageSize = null;
      _resolveImageStream();
    }
  }

  void _resolveImageStream() {
    final nextStream = widget.image.resolve(
      createLocalImageConfiguration(context),
    );
    if (nextStream.key == _imageStream?.key) return;
    _detachImageStream();
    _imageStream = nextStream;
    final listener = ImageStreamListener(
      _onImageInfo,
      onError: (_, _) {},
    );
    _imageStreamListener = listener;
    nextStream.addListener(listener);
  }

  void _detachImageStream() {
    final stream = _imageStream;
    final listener = _imageStreamListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  void _onImageInfo(ImageInfo info, bool synchronousCall) {
    final w = info.image.width.toDouble();
    final h = info.image.height.toDouble();
    info.dispose();
    if (w <= 0 || h <= 0) return;
    final next = Size(w, h);
    if (_resolvedImageSize == next) return;
    _resolvedImageSize = next;
    void notify() {
      if (!mounted) return;
      setState(() {});
      widget.onImageSizeResolved?.call(next);
    }

    if (synchronousCall) {
      WidgetsBinding.instance.addPostFrameCallback((_) => notify());
    } else {
      notify();
    }
  }

  @override
  void dispose() {
    _detachImageStream();
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    final c = widget.controller;

    if (ctrl && event.logicalKey == LogicalKeyboardKey.keyZ) {
      keys.isShiftPressed ? c.redo() : c.undo();
      return KeyEventResult.handled;
    }
    if (ctrl && event.logicalKey == LogicalKeyboardKey.keyY) {
      c.redo();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyB) {
      c.setMode(ImageMaskMode.paint);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyE) {
      c.setMode(ImageMaskMode.erase);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      c.begin(c.cursor, -1);
      c.finish();
      return KeyEventResult.handled;
    }

    final step = keys.isShiftPressed ? 0.05 : 0.015;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (delta != null) {
      c.move(c.cursor + delta);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final c = widget.controller;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final modeBadge = c.hasPaint
            ? const VelaStatusBadge(
                key: Key('vela_mask_mode_inpaint'),
                label: '已涂遮罩 · 局部重绘',
                icon: Icons.auto_fix_high_rounded,
                tone: VelaBadgeTone.gold,
              )
            : const VelaStatusBadge(
                key: Key('vela_mask_mode_img2img'),
                label: '未涂遮罩 · 以图生图',
                icon: Icons.image_outlined,
                tone: VelaBadgeTone.neutral,
              );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                VelaSegmentedSwitch<ImageMaskMode>(
                  compact: true,
                  value: c.mode,
                  onChanged: c.setMode,
                  options: const <VelaSegmentOption<ImageMaskMode>>[
                    VelaSegmentOption(
                      value: ImageMaskMode.paint,
                      label: '涂抹',
                      icon: Icons.brush_rounded,
                    ),
                    VelaSegmentOption(
                      value: ImageMaskMode.erase,
                      label: '橡皮',
                      icon: Icons.cleaning_services_outlined,
                    ),
                  ],
                ),
                modeBadge,
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Text(
                  '笔刷',
                  style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: theme.teaGold,
                      inactiveTrackColor: theme.surfaceAlt,
                      thumbColor: theme.teaGoldBright,
                      overlayColor: theme.teaGoldSoft,
                      trackHeight: 2.5,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                    ),
                    child: Slider(
                      key: const Key('vela_mask_radius_slider'),
                      value: c.radius,
                      min: 0.015,
                      max: 0.20,
                      onChanged: c.setBrushRadius,
                    ),
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: Text(
                    '${(c.radius * 500).round()}%',
                    textAlign: TextAlign.right,
                    style: VelaTypography.tabular(
                      fontSize: 11.5,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _MaskToolbarButton(
                  key: const Key('vela_mask_undo'),
                  icon: Icons.undo_rounded,
                  tooltip: VelaL10n.common.undo,
                  onTap: c.canUndo ? c.undo : null,
                ),
                _MaskToolbarButton(
                  key: const Key('vela_mask_redo'),
                  icon: Icons.redo_rounded,
                  tooltip: '重做',
                  onTap: c.canRedo ? c.redo : null,
                ),
                _MaskToolbarButton(
                  key: const Key('vela_mask_clear'),
                  icon: Icons.delete_sweep_outlined,
                  tooltip: VelaL10n.common.clear,
                  onTap: c.canUndo ? c.clear : null,
                ),
              ],
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final availW = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : 320.0;
                final effectiveRatio =
                    (_resolvedImageSize != null &&
                        _resolvedImageSize!.width > 0 &&
                        _resolvedImageSize!.height > 0)
                    ? _resolvedImageSize!.width / _resolvedImageSize!.height
                    : (widget.aspectRatio > 0 ? widget.aspectRatio : 16 / 10);
                final desiredH = availW / effectiveRatio;
                final canvasH = math.min(desiredH, widget.maxHeight);
                final canvasW = math.min(availW, canvasH * effectiveRatio);
                final size = Size(canvasW, canvasH);

                Offset normalize(Offset local) => Offset(
                  (local.dx / math.max(1.0, size.width)).clamp(0.0, 1.0),
                  (local.dy / math.max(1.0, size.height)).clamp(0.0, 1.0),
                );

                return Center(
                  child: Focus(
                    focusNode: _focusNode,
                    onKeyEvent: _handleKey,
                    onFocusChange: (v) => setState(() => _focused = v),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: VelaRadius.mdAll,
                        border: Border.all(
                          color: _focused || c.hasPaint
                              ? theme.teaGoldBorder
                              : theme.border,
                          width: _focused ? 1.5 : 1.0,
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: theme.shadowColor,
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: VelaRadius.mdAll,
                        child: SizedBox.fromSize(
                          size: size,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.precise,
                            onEnter: (_) =>
                                setState(() => _hoveringCanvas = true),
                            onExit: (_) =>
                                setState(() => _hoveringCanvas = false),
                            onHover: (event) =>
                                c.move(normalize(event.localPosition)),
                            child: RawGestureDetector(
                              key: const Key('vela_image_mask_canvas'),
                              behavior: HitTestBehavior.opaque,
                              gestures: <Type, GestureRecognizerFactory>{
                                TapGestureRecognizer:
                                    GestureRecognizerFactoryWithHandlers<
                                      TapGestureRecognizer
                                    >(
                                      TapGestureRecognizer.new,
                                      (instance) {
                                        instance.onTapUp = (details) {
                                          if (c.pointer != null) return;
                                          final box =
                                              _canvasBoxKey.currentContext
                                                      ?.findRenderObject()
                                                  as RenderBox?;
                                          if (box == null || !box.hasSize) {
                                            return;
                                          }
                                          final token = ++_strokeSeq;
                                          _focusNode.requestFocus();
                                          c.begin(
                                            normalize(
                                              box.globalToLocal(
                                                details.globalPosition,
                                              ),
                                            ),
                                            token,
                                          );
                                          c.finish();
                                        };
                                      },
                                    ),
                                _PrimaryMaskDragGestureRecognizer:
                                    GestureRecognizerFactoryWithHandlers<
                                      _PrimaryMaskDragGestureRecognizer
                                    >(
                                      _PrimaryMaskDragGestureRecognizer.new,
                                      (instance) {
                                        instance.onStart = (globalPosition) {
                                          if (c.pointer != null) return null;
                                          final box =
                                              _canvasBoxKey.currentContext
                                                      ?.findRenderObject()
                                                  as RenderBox?;
                                          if (box == null || !box.hasSize) {
                                            return null;
                                          }
                                          final token = ++_strokeSeq;
                                          _focusNode.requestFocus();
                                          c.begin(
                                            normalize(
                                              box.globalToLocal(globalPosition),
                                            ),
                                            token,
                                          );
                                          return _MaskDragHandle(
                                            onUpdate: (details) {
                                              if (c.pointer != token) return;
                                              final liveBox =
                                                  _canvasBoxKey.currentContext
                                                          ?.findRenderObject()
                                                      as RenderBox?;
                                              if (liveBox == null ||
                                                  !liveBox.hasSize) {
                                                return;
                                              }
                                              c.move(
                                                normalize(
                                                  liveBox.globalToLocal(
                                                    details.globalPosition,
                                                  ),
                                                ),
                                              );
                                            },
                                            onEnd: (_) {
                                              if (c.pointer == token) {
                                                c.finish();
                                              }
                                            },
                                            onCancel: () {
                                              if (c.pointer == token) {
                                                c.finish(cancel: true);
                                              }
                                            },
                                          );
                                        };
                                      },
                                    ),
                              },
                              child: Stack(
                                key: _canvasBoxKey,
                                fit: StackFit.expand,
                                children: <Widget>[
                                  Image(
                                    image: widget.image,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                  ),
                                  RepaintBoundary(
                                    child: CustomPaint(
                                      painter: _VelaMaskPainter(
                                        controller: c,
                                        maskColor: theme.teaGoldBright,
                                        cursorColor: theme.terracotta,
                                        showCursor: _focused || _hoveringCanvas,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            VelaHairlineDivider(
              color: theme.border.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 6),
            Text(
              '涂抹需要重绘的区域；不涂抹时直接基于原图润色。支持 B 笔刷 / E 橡皮 / Ctrl+Z 撤销。',
              style: VelaTypography.ui(fontSize: 11.5, color: theme.inkFaint),
            ),
          ],
        );
      },
    );
  }
}

class _PrimaryMaskDragGestureRecognizer
    extends ImmediateMultiDragGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != 0 &&
        (event.buttons & kPrimaryButton) == 0) {
      return false;
    }
    return super.isPointerAllowed(event);
  }
}

class _MaskDragHandle extends Drag {
  _MaskDragHandle({
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  final void Function(DragUpdateDetails details) onUpdate;
  final void Function(DragEndDetails details) onEnd;
  final VoidCallback onCancel;

  @override
  void update(DragUpdateDetails details) => onUpdate(details);

  @override
  void end(DragEndDetails details) => onEnd(details);

  @override
  void cancel() => onCancel();
}

class _MaskToolbarButton extends StatelessWidget {
  const _MaskToolbarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(
          icon,
          size: 16,
          color: onTap == null ? theme.inkFaint.withValues(alpha: 0.45) : theme.inkSoft,
        ),
        style: IconButton.styleFrom(
          minimumSize: const Size(30, 30),
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: VelaRadius.smAll),
        ),
      ),
    );
  }
}

class _VelaMaskPainter extends CustomPainter {
  _VelaMaskPainter({
    required this.controller,
    required this.maskColor,
    required this.cursorColor,
    required this.showCursor,
  }) : super(repaint: controller.repaint);

  final ImageMaskController controller;
  final Color maskColor;
  final Color cursorColor;
  final bool showCursor;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.saveLayer(
      bounds,
      Paint()..color = Colors.white.withValues(alpha: 0.46),
    );

    void drawStroke(
      List<ImageMaskPoint> points,
      double radius,
      ImageMaskMode mode,
    ) {
      final strokeRadius = math.max(radius, 0.008) * size.shortestSide;
      final paint = Paint()
        ..color = maskColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeRadius * 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..blendMode = mode == ImageMaskMode.paint
            ? BlendMode.src
            : BlendMode.clear;

      final first = points.first;
      if (points.length == 1) {
        canvas.drawCircle(
          Offset(first.x * size.width, first.y * size.height),
          strokeRadius,
          paint..style = PaintingStyle.fill,
        );
      } else {
        final path = Path()
          ..moveTo(first.x * size.width, first.y * size.height);
        for (final pt in points.skip(1)) {
          path.lineTo(pt.x * size.width, pt.y * size.height);
        }
        canvas.drawPath(path, paint);
      }
    }

    for (final s in controller.strokes) {
      if (s.points.isNotEmpty) {
        drawStroke(s.points, s.radius, s.mode);
      }
    }
    final active = controller.activePoints;
    if (active != null && active.isNotEmpty) {
      drawStroke(
        active,
        controller.activeRadius ?? controller.radius,
        controller.activeMode ?? controller.mode,
      );
    }

    canvas.restore();

    if (showCursor) {
      final center = Offset(
        controller.cursor.dx * size.width,
        controller.cursor.dy * size.height,
      );
      final r = math.max(controller.radius, 0.008) * size.shortestSide;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = controller.mode == ImageMaskMode.paint
              ? maskColor
              : cursorColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_VelaMaskPainter oldDelegate) =>
      maskColor != oldDelegate.maskColor ||
      cursorColor != oldDelegate.cursorColor ||
      showCursor != oldDelegate.showCursor ||
      controller != oldDelegate.controller;
}
