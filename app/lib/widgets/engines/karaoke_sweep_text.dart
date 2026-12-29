import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/theme.dart';

final _space = RegExp(r'^\s', unicode: true);
final _latin = RegExp(r'^[\p{Script=Latin}\p{N}]', unicode: true);
final _punct = RegExp(r'^\p{P}', unicode: true);
double _weight(String cluster) {
  if (_space.hasMatch(cluster)) return 0.1;
  if (_latin.hasMatch(cluster)) return 0.45;
  if (_punct.hasMatch(cluster)) return 0.35;
  return 1.0;
}

List<double> computeKaraokeCharWeights(String text) =>
    text.characters.map(_weight).toList();

TextRange karaokeRange(String text, int? startChar, int? endChar) {
  if (startChar == null || endChar == null) {
    return TextRange(start: 0, end: text.length);
  }
  var scalar = 0, start = 0, end = 0;
  for (final rune in text.runes) {
    if (scalar >= endChar) break;
    end += rune > 0xffff ? 2 : 1;
    if (scalar++ < startChar) start = end;
  }
  return TextRange(start: start, end: end);
}

/// 标点加权扫光进度快照。
@immutable
class KaraokeProgress {
  const KaraokeProgress({
    required this.revealedGraphemes,
    required this.graphemeProgress,
    required this.revealedUtf16Offset,
    required this.nextUtf16Offset,
    required this.ratio,
  });

  static const KaraokeProgress zero = KaraokeProgress(
    revealedGraphemes: 0,
    graphemeProgress: 0,
    revealedUtf16Offset: 0,
    nextUtf16Offset: 0,
    ratio: 0,
  );

  final int revealedGraphemes;
  final double graphemeProgress;
  final int revealedUtf16Offset;
  final int nextUtf16Offset;
  final double ratio;
}

/// 标点加权时间轴模型：把音频位置平滑映射到字素级进度。
KaraokeProgress computeKaraokeProgress(
  String text,
  Duration currentTime,
  Duration duration, {
  double lead = 0.03,
  double tail = 0.02,
}) {
  return _KaraokeTimeline(text)
      .at(currentTime, duration, lead: lead, tail: tail);
}

/// 句子切换时一次性求出各字素的 UTF-16 边界与累计权重。
class _KaraokeTimeline {
  _KaraokeTimeline(String text) {
    for (final cluster in text.characters) {
      offsets.add(offsets.last + cluster.length);
      weights.add(weights.last + _weight(cluster));
    }
  }

  final offsets = <int>[0];
  final weights = <double>[0];

  KaraokeProgress at(
    Duration time,
    Duration duration, {
    double lead = 0.03,
    double tail = 0.02,
  }) {
    if (offsets.length == 1 ||
        duration <= Duration.zero ||
        time <= Duration.zero) {
      return KaraokeProgress.zero;
    }
    final elapsed = time.inMicroseconds / duration.inMicroseconds;
    final ratio = ((elapsed - lead) / math.max(1e-6, 1.0 - lead - tail)).clamp(
      0.0,
      1.0,
    );
    final target = ratio * weights.last;
    var low = 0, high = weights.length - 1;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (weights[mid] <= target + 1e-10) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    final end = low == weights.length - 1;
    return KaraokeProgress(
      revealedGraphemes: low,
      graphemeProgress: end
          ? 0
          : ((target - weights[low]) / (weights[low + 1] - weights[low])).clamp(
              0.0,
              1.0,
            ),
      revealedUtf16Offset: offsets[low],
      nextUtf16Offset: end ? offsets.last : offsets[low + 1],
      ratio: end ? 1.0 : ratio,
    );
  }
}

/// 本地 60Hz `Ticker` 时钟插值控制器：
/// 定期同步真实音频位置，帧间本地丝滑插值，零 Platform Channel 拥堵；静止时停表 0 CPU。
class KaraokeClockController extends ChangeNotifier {
  KaraokeClockController({
    Duration initialPosition = Duration.zero,
    Duration initialDuration = Duration.zero,
    double playbackRate = 1.0,
    this.onCompleted,
  }) : _position = initialPosition,
       _duration = initialDuration,
       _playbackRate = playbackRate > 0 ? playbackRate : 1.0;

  /// 当本段朗读播放到达末尾时触发一次（用于跨楼/跨句自动连播）。
  VoidCallback? onCompleted;

  Ticker? _ticker;
  Object? _tickerHost;
  bool _tickerPersistent = false;
  Duration _position;
  Duration _duration;
  Duration _anchorPosition = Duration.zero;
  Duration? _anchorTickElapsed;
  double _playbackRate;
  bool _isPlaying = false;
  bool _disposed = false;

  Duration get position => _position;
  Duration get duration => _duration;
  double get playbackRate => _playbackRate;
  bool get isPlaying => _isPlaying;
  bool get hasActiveTicker => _ticker?.isActive ?? false;
  Object? get tickerHost => _tickerHost;

  double get progress {
    if (_duration <= Duration.zero) return 0;
    return (_position.inMicroseconds / _duration.inMicroseconds).clamp(0.0, 1.0);
  }

  /// 绑定宿主 `TickerProvider`，开始或恢复帧间 60Hz 插值。
  /// 传入 [host] 可明确当前时钟归属权；当舞台级宿主以 `persistent: true` 接管时，
  /// 虚拟列表内短暂挂载/滚出视口的 `KaraokeSweepText` 不会抢占或误停时钟。
  void attachTicker(
    TickerProvider vsync, {
    Object? host,
    bool persistent = false,
  }) {
    if (_disposed) return;
    final nextHost = host ?? vsync;
    if (_ticker != null && _tickerPersistent && !persistent) {
      _syncTickerState();
      return;
    }
    if (_ticker != null && identical(_tickerHost, nextHost)) {
      _tickerPersistent = _tickerPersistent || persistent;
      _syncTickerState();
      return;
    }
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = vsync.createTicker(_handleTick);
    _tickerHost = nextHost;
    _tickerPersistent = persistent;
    _anchorPosition = _position;
    _anchorTickElapsed = null;
    _syncTickerState();
  }

  /// 解绑时钟。若指定了 [host] 且当前时钟已移交给其他宿主，则安全忽略。
  void detachTicker({Object? host}) {
    if (host != null && !identical(_tickerHost, host)) {
      return;
    }
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
    _tickerHost = null;
    _tickerPersistent = false;
    _anchorTickElapsed = null;
  }

  /// 同步真实音频播放器的位置与总时长（例如每 250ms 一次）。
  void syncAudioPosition(
    Duration position,
    Duration duration, {
    bool playing = true,
    double? playbackRate,
  }) {
    if (_disposed) return;
    final clampedPos = position < Duration.zero
        ? Duration.zero
        : (duration > Duration.zero && position > duration
              ? duration
              : position);
    _position = clampedPos;
    _duration = duration < Duration.zero ? Duration.zero : duration;
    _anchorPosition = clampedPos;
    _anchorTickElapsed = null;
    if (playbackRate != null && playbackRate > 0) {
      _playbackRate = playbackRate;
    }
    _isPlaying = playing;
    _syncTickerState();
    notifyListeners();
  }

  /// 确定性推进时间（便于测试或外部无 Ticker 时钟驱动）。
  void advanceBy(Duration delta) {
    if (_disposed || !_isPlaying || delta <= Duration.zero) return;
    final scaledMicros = (delta.inMicroseconds * _playbackRate).round();
    final next = Duration(microseconds: _position.inMicroseconds + scaledMicros);
    var reachedEnd = false;
    if (_duration > Duration.zero && next >= _duration) {
      _position = _duration;
      _isPlaying = false;
      reachedEnd = true;
      _syncTickerState();
    } else {
      _position = next;
    }
    _anchorPosition = _position;
    _anchorTickElapsed = null;
    notifyListeners();
    if (reachedEnd && !_disposed) {
      onCompleted?.call();
    }
  }

  void pause() {
    if (_disposed || !_isPlaying) return;
    _isPlaying = false;
    _anchorPosition = _position;
    _anchorTickElapsed = null;
    _syncTickerState();
    notifyListeners();
  }

  void resume() {
    if (_disposed || _isPlaying) return;
    _isPlaying = true;
    _anchorPosition = _position;
    _anchorTickElapsed = null;
    _syncTickerState();
    notifyListeners();
  }

  void reset() {
    if (_disposed) return;
    _isPlaying = false;
    _position = Duration.zero;
    _anchorPosition = Duration.zero;
    _anchorTickElapsed = null;
    _syncTickerState();
    notifyListeners();
  }

  void _syncTickerState() {
    final ticker = _ticker;
    if (ticker == null) return;
    final shouldRun =
        _isPlaying && _duration > Duration.zero && _position < _duration;
    if (shouldRun && !ticker.isActive) {
      _anchorPosition = _position;
      _anchorTickElapsed = null;
      ticker.start();
    } else if (!shouldRun && ticker.isActive) {
      ticker.stop();
      _anchorTickElapsed = null;
    }
  }

  void _handleTick(Duration elapsed) {
    if (_disposed || !_isPlaying) return;
    _anchorTickElapsed ??= elapsed;
    final deltaMicros = (elapsed - _anchorTickElapsed!).inMicroseconds;
    final interpolatedMicros =
        _anchorPosition.inMicroseconds + (deltaMicros * _playbackRate).round();
    final next = Duration(
      microseconds: interpolatedMicros.clamp(
        0,
        math.max(0, _duration.inMicroseconds),
      ),
    );
    if (next == _position) return;
    _position = next;
    var reachedEnd = false;
    if (_duration > Duration.zero && _position >= _duration) {
      _isPlaying = false;
      reachedEnd = true;
      _ticker?.stop();
    }
    notifyListeners();
    if (reachedEnd && !_disposed) {
      onCompleted?.call();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    detachTicker();
    super.dispose();
  }
}

/// 供性能监测与测试断言读取的零重排布局计数。
class KaraokeSweepDiagnostics {
  int layoutCount = 0;
  int paintCount = 0;
}

/// 60fps 零重排茶金扫光文本引擎：
/// - 缓存 `TextPainter`，文本与宽约束未变时播放全程零重排；
/// - 基于 `canvas.clipRect` 逐行精准茶金扫光，自动兼容折行与中英混排；
/// - 减动效模式下自动切换为安静的整句茶金高亮。
class KaraokeSweepText extends StatefulWidget {
  const KaraokeSweepText({
    super.key,
    required this.text,
    this.startChar,
    this.endChar,
    this.style,
    this.active = true,
    this.controller,
    this.position,
    this.duration,
    this.litColor,
    this.textAlign = TextAlign.start,
    this.maxLines,
    this.diagnostics,
  });

  final String text;
  final int? startChar, endChar;
  final TextStyle? style;
  final bool active;
  final KaraokeClockController? controller;
  final Duration? position;
  final Duration? duration;
  final Color? litColor;
  final TextAlign textAlign;
  final int? maxLines;
  final KaraokeSweepDiagnostics? diagnostics;

  @override
  State<KaraokeSweepText> createState() => _KaraokeSweepTextState();
}

class _KaraokeSweepTextState extends State<KaraokeSweepText>
    with TickerProviderStateMixin {
  final TextPainter _basePainter = TextPainter(
    textDirection: TextDirection.ltr,
  );
  final TextPainter _litPainter = TextPainter(
    textDirection: TextDirection.ltr,
  );

  String? _cachedText;
  TextStyle? _cachedBaseStyle;
  Color? _cachedLitColor;
  TextDirection? _cachedDirection;
  TextAlign? _cachedAlign;
  int? _cachedMaxLines;
  double _cachedMaxWidth = -1;

  @override
  void initState() {
    super.initState();
    widget.controller?.attachTicker(this, host: this);
  }

  @override
  void didUpdateWidget(KaraokeSweepText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detachTicker(host: this);
      widget.controller?.attachTicker(this, host: this);
    }
  }

  @override
  void dispose() {
    widget.controller?.detachTicker(host: this);
    _basePainter.dispose();
    _litPainter.dispose();
    super.dispose();
  }

  Size _ensureLayout({
    required double maxWidth,
    required TextStyle baseStyle,
    required Color litColor,
    required TextDirection direction,
  }) {
    final needsLayout =
        _cachedText != widget.text ||
        _cachedBaseStyle != baseStyle ||
        _cachedLitColor != litColor ||
        _cachedDirection != direction ||
        _cachedAlign != widget.textAlign ||
        _cachedMaxLines != widget.maxLines ||
        (_cachedMaxWidth - maxWidth).abs() > 0.5;

    if (needsLayout) {
      _cachedText = widget.text;
      _cachedBaseStyle = baseStyle;
      _cachedLitColor = litColor;
      _cachedDirection = direction;
      _cachedAlign = widget.textAlign;
      _cachedMaxLines = widget.maxLines;
      _cachedMaxWidth = maxWidth;

      _basePainter
        ..text = TextSpan(text: widget.text, style: baseStyle)
        ..textDirection = direction
        ..textAlign = widget.textAlign
        ..maxLines = widget.maxLines
        ..layout(maxWidth: maxWidth);

      _litPainter
        ..text = TextSpan(
          text: widget.text,
          style: baseStyle.copyWith(color: litColor),
        )
        ..textDirection = direction
        ..textAlign = widget.textAlign
        ..maxLines = widget.maxLines
        ..layout(maxWidth: maxWidth);

      if (widget.diagnostics != null) {
        widget.diagnostics!.layoutCount += 1;
      }
    }

    return _basePainter.size;
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final reducedMotion = velaReduceMotion(context);
    final baseStyle = widget.style ?? VelaTypography.reading(color: theme.ink);
    final litColor = widget.litColor ?? theme.teaGoldBright;
    final direction = Directionality.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final laidOutSize = _ensureLayout(
          maxWidth: maxWidth,
          baseStyle: baseStyle,
          litColor: litColor,
          direction: direction,
        );

        return Semantics(
          label: widget.text,
          child: CustomPaint(
            size: Size(
              constraints.maxWidth.isFinite ? maxWidth : laidOutSize.width,
              laidOutSize.height,
            ),
            painter: _KaraokeSweepPainter(
              text: widget.text,
              range: karaokeRange(
                widget.text,
                widget.startChar,
                widget.endChar,
              ),
              basePainter: _basePainter,
              litPainter: _litPainter,
              active: widget.active,
              reducedMotion: reducedMotion,
              controller: widget.controller,
              position: widget.position,
              duration: widget.duration,
              litColor: litColor,
              softGlowColor: theme.teaGoldSoft,
              diagnostics: widget.diagnostics,
            ),
          ),
        );
      },
    );
  }
}

class _KaraokeSweepPainter extends CustomPainter {
  _KaraokeSweepPainter({
    required this.text,
    required this.basePainter,
    required this.range,
    required this.litPainter,
    required this.active,
    required this.reducedMotion,
    required this.controller,
    required this.position,
    required this.duration,
    required this.litColor,
    required this.softGlowColor,
    required this.diagnostics,
  }) : super(repaint: reducedMotion ? null : controller);

  late final _timeline = _KaraokeTimeline(range.textInside(text));

  final String text;
  final TextRange range;
  final TextPainter basePainter;
  final TextPainter litPainter;
  final bool active;
  final bool reducedMotion;
  final KaraokeClockController? controller;
  final Duration? position;
  final Duration? duration;
  final Color litColor;
  final Color softGlowColor;
  final KaraokeSweepDiagnostics? diagnostics;

  @override
  void paint(Canvas canvas, Size size) {
    if (diagnostics != null) {
      diagnostics!.paintCount += 1;
    }

    if (!active || text.isEmpty) {
      basePainter.paint(canvas, Offset.zero);
      return;
    }

    basePainter.paint(canvas, Offset.zero);
    if (range.isCollapsed) return;
    final effectivePos = controller?.position ?? position ?? Duration.zero;
    final effectiveDur = controller?.duration ?? duration ?? Duration.zero;
    final progress = reducedMotion
        ? KaraokeProgress.zero
        : _timeline.at(effectivePos, effectiveDur);
    if (!reducedMotion && progress.ratio <= 0) return;
    final offset = range.start;
    final extent = reducedMotion
        ? range.end
        : offset + progress.revealedUtf16Offset;
    // 1. 已完整点亮片段：逐行裁剪绘制
    if (extent > offset) {
      final litBoxes = basePainter.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: extent),
      );
      for (final box in litBoxes) {
        final rect = box.toRect();
        canvas.save();
        canvas.clipRect(rect);
        litPainter.paint(canvas, Offset.zero);
        canvas.restore();
      }
    }

    // 2. 当前正在扫过的单字素簇：按 charProgress 精准水平裁剪 + 微柔茶金扫光锋
    if (!reducedMotion &&
        progress.nextUtf16Offset > progress.revealedUtf16Offset &&
        progress.graphemeProgress > 0) {
      final headBoxes = basePainter.getBoxesForSelection(
        TextSelection(
          baseOffset: offset + progress.revealedUtf16Offset,
          extentOffset: offset + progress.nextUtf16Offset,
        ),
      );
      for (final box in headBoxes) {
        final rect = box.toRect();
        final sweepX = rect.left + rect.width * progress.graphemeProgress;
        final clip = Rect.fromLTRB(
          rect.left,
          rect.top - 0.5,
          sweepX,
          rect.bottom + 0.5,
        );
        canvas.save();
        canvas.clipRect(clip);
        litPainter.paint(canvas, Offset.zero);
        canvas.restore();

        // 纤细扫光锋微晕
        final glintRect = Rect.fromLTWH(
          sweepX - 5,
          rect.top,
          8,
          rect.height,
        );
        canvas.drawRect(
          glintRect.intersect(rect),
          Paint()
            ..shader = LinearGradient(
              colors: <Color>[
                litColor.withValues(alpha: 0),
                litColor.withValues(alpha: 0.24),
                litColor.withValues(alpha: 0),
              ],
            ).createShader(glintRect),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_KaraokeSweepPainter oldDelegate) =>
      text != oldDelegate.text ||
      range != oldDelegate.range ||
      active != oldDelegate.active ||
      reducedMotion != oldDelegate.reducedMotion ||
      position != oldDelegate.position ||
      duration != oldDelegate.duration ||
      litColor != oldDelegate.litColor ||
      softGlowColor != oldDelegate.softGlowColor;
}
