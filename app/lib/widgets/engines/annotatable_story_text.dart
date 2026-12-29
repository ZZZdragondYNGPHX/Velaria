import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_surface.dart';

/// UTF-16 文本选区，始终对齐 `Characters` 字素簇边界以避免撕裂中文或 Emoji 代理对。
@immutable
class StoryTextRange {
  const StoryTextRange(this.start, this.end)
    : assert(start >= 0 && end >= start);

  final int start;
  final int end;

  bool get isEmpty => start >= end;
  int get length => end - start;

  String slice(String text) {
    final s = start.clamp(0, text.length);
    final e = end.clamp(s, text.length);
    return text.substring(s, e);
  }

  @override
  bool operator ==(Object other) =>
      other is StoryTextRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'StoryTextRange($start, $end)';
}

/// 文本中已保存或待确认的配图锚点。
@immutable
class StoryAnnotationAnchor {
  const StoryAnnotationAnchor({
    required this.id,
    required this.start,
    required this.end,
    this.isSaved = true,
    this.preview,
  });

  final String id;
  final int start;
  final int end;
  final bool isSaved;
  final String? preview;

  StoryTextRange get range => StoryTextRange(start, end);

  bool containsOffset(int offset) => offset >= start && offset < end;

  StoryAnnotationAnchor copyWith({
    String? id,
    int? start,
    int? end,
    bool? isSaved,
    String? preview,
  }) {
    return StoryAnnotationAnchor(
      id: id ?? this.id,
      start: start ?? this.start,
      end: end ?? this.end,
      isSaved: isSaved ?? this.isSaved,
      preview: preview ?? this.preview,
    );
  }
}

/// 划词配图生成体裁。
enum StoryGenerationIntent {
  illustration,
  comic,
  multiPanel,
}

/// 划词底部胶囊栏可选的生图模型方案（纯视图模型）。
@immutable
class StoryModelOption {
  const StoryModelOption({
    required this.id,
    required this.name,
    this.subtitle,
    this.supportsMultiPanel = true,
  });

  final String id;
  final String name;
  final String? subtitle;
  final bool supportsMultiPanel;
}

/// 将任意 UTF-16 偏移对齐到最近的字素簇（`Characters`）边界，杜绝 Emoji / 代理对撕裂。
int snapToGraphemeBoundary(
  String text,
  int utf16Offset, {
  bool preferEnd = false,
}) {
  if (text.isEmpty || utf16Offset <= 0) return 0;
  if (utf16Offset >= text.length) return text.length;

  var cursor = 0;
  for (final cluster in text.characters) {
    final next = cursor + cluster.length;
    if (utf16Offset == cursor) return cursor;
    if (utf16Offset == next) return next;
    if (utf16Offset > cursor && utf16Offset < next) {
      return preferEnd ? next : cursor;
    }
    cursor = next;
  }
  return text.length;
}

/// 夹紧拖动端点，确保新选区绝不越过或覆盖任何已保存锚点。
({int offset, bool blocked}) clampOffsetAgainstSaved(
  String text,
  int fixed,
  int desired,
  List<StoryAnnotationAnchor> savedAnchors,
) {
  final safeFixed = snapToGraphemeBoundary(text, fixed);
  var clamped = snapToGraphemeBoundary(
    text,
    desired,
    preferEnd: desired >= safeFixed,
  );
  var blocked = false;

  final saved = savedAnchors.where((a) => a.isSaved).toList(growable: false);
  if (clamped >= safeFixed) {
    for (final anchor in saved) {
      if (anchor.end <= safeFixed) continue;
      if (anchor.start >= safeFixed && anchor.start < clamped) {
        clamped = snapToGraphemeBoundary(text, anchor.start);
        blocked = true;
      } else if (anchor.start < safeFixed && anchor.end > safeFixed) {
        clamped = safeFixed;
        blocked = true;
      }
    }
  } else {
    for (final anchor in saved) {
      if (anchor.start >= safeFixed) continue;
      if (anchor.end <= safeFixed && anchor.end > clamped) {
        clamped = snapToGraphemeBoundary(text, anchor.end, preferEnd: true);
        blocked = true;
      } else if (anchor.start < safeFixed && anchor.end > safeFixed) {
        clamped = safeFixed;
        blocked = true;
      }
    }
  }

  return (offset: clamped.clamp(0, text.length), blocked: blocked);
}

final RegExp _sentenceStopPattern = RegExp(r'[。！？!?…\n]');
final RegExp _closingQuotePattern = RegExp(r'''[”’」』"'）\)]''');
final RegExp _whitespacePattern = RegExp(r'\s');
final RegExp _latinWordCharPattern = RegExp(r"[A-Za-z0-9_'-]");

@immutable
class _InlineStyledRun {
  const _InlineStyledRun({
    required this.text,
    required this.bold,
    required this.italic,
  });

  final String text;
  final bool bold;
  final bool italic;
}

/// 日常阅读态轻量行内 Markdown 解析结果（仅处理成对 `**加粗**` / `*斜体*` / `***粗斜体***`），
/// 同时保留原始 UTF-16 偏移到显示文本 UTF-16 偏移的精确映射表，确保引文高亮与呼吸脉冲零偏移。
class _ParsedStoryEmphasis {
  _ParsedStoryEmphasis._({
    required this.rawText,
    required this.displayText,
    required this.runs,
    required this.rawToDisplay,
  });

  final String rawText;
  final String displayText;
  final List<_InlineStyledRun> runs;
  final List<int>? rawToDisplay;

  bool get hasFormatting => rawToDisplay != null;

  int mapOffset(int rawOffset) {
    final map = rawToDisplay;
    if (map == null) return rawOffset.clamp(0, displayText.length);
    return map[rawOffset.clamp(0, rawText.length)];
  }

  List<StoryAnnotationAnchor> mapAnchors(List<StoryAnnotationAnchor> anchors) {
    if (!hasFormatting || anchors.isEmpty) return anchors;
    return anchors
        .map(
          (a) => a.copyWith(
            start: mapOffset(a.start),
            end: mapOffset(a.end),
          ),
        )
        .toList(growable: false);
  }

  TextSpan buildTextSpan(TextStyle baseStyle) {
    if (!hasFormatting || runs.isEmpty) {
      return TextSpan(text: rawText, style: baseStyle);
    }
    return TextSpan(
      style: baseStyle,
      children: runs
          .map((run) {
            if (!run.bold && !run.italic) {
              return TextSpan(text: run.text);
            }
            return TextSpan(
              text: run.text,
              style: TextStyle(
                fontWeight: run.bold ? FontWeight.w700 : null,
                fontStyle: run.italic ? FontStyle.italic : null,
              ),
            );
          })
          .toList(growable: false),
    );
  }

  static bool _isWs(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D ||
      codeUnit == 0x3000;

  static _ParsedStoryEmphasis parse(String raw) {
    if (!raw.contains('*')) {
      return _ParsedStoryEmphasis._(
        rawText: raw,
        displayText: raw,
        runs: const <_InlineStyledRun>[],
        rawToDisplay: null,
      );
    }

    final map = List<int>.filled(raw.length + 1, 0);
    final displayBuf = StringBuffer();
    final runs = <_InlineStyledRun>[];
    final runBuf = StringBuffer();
    var runBold = false;
    var runItalic = false;
    var displayOffset = 0;
    var strippedAny = false;

    void flushRun() {
      if (runBuf.isEmpty) return;
      runs.add(
        _InlineStyledRun(
          text: runBuf.toString(),
          bold: runBold,
          italic: runItalic,
        ),
      );
      runBuf.clear();
    }

    void emitChar(int rawIdx, bool bold, bool italic) {
      if (bold != runBold || italic != runItalic) {
        flushRun();
        runBold = bold;
        runItalic = italic;
      }
      map[rawIdx] = displayOffset;
      final ch = raw[rawIdx];
      runBuf.write(ch);
      displayBuf.write(ch);
      displayOffset += 1;
    }

    void skipMarkers(int from, int to) {
      strippedAny = true;
      for (var k = from; k < to; k++) {
        map[k] = displayOffset;
      }
    }

    int findClosingTriple(int from, int end) {
      var k = from;
      while (k + 2 < end) {
        if (raw.codeUnitAt(k) == 0x2A &&
            raw.codeUnitAt(k + 1) == 0x2A &&
            raw.codeUnitAt(k + 2) == 0x2A) {
          if (raw.substring(from, k).trim().isNotEmpty) {
            return k;
          }
        }
        k += 1;
      }
      return -1;
    }

    int findClosingDouble(int from, int end) {
      var k = from;
      while (k + 1 < end) {
        if (raw.codeUnitAt(k) == 0x2A && raw.codeUnitAt(k + 1) == 0x2A) {
          // 若遇到 `***` 结尾，让首枚 `*` 归属内层斜体闭合，后两枚 `**` 闭合粗体
          if (k + 2 < end && raw.codeUnitAt(k + 2) == 0x2A) {
            if (raw.substring(from, k + 1).trim().isNotEmpty) {
              return k + 1;
            }
          }
          if (raw.substring(from, k).trim().isNotEmpty) {
            return k;
          }
        }
        k += 1;
      }
      return -1;
    }

    int findClosingSingle(int from, int end) {
      var k = from;
      while (k < end) {
        if (raw.codeUnitAt(k) == 0x2A) {
          if (k + 1 < end && raw.codeUnitAt(k + 1) == 0x2A) {
            // 跳过内部成对 `**` 标记，不拆散内部粗体
            while (k < end && raw.codeUnitAt(k) == 0x2A) {
              k += 1;
            }
            continue;
          }
          if (k > from && !_isWs(raw.codeUnitAt(k - 1))) {
            return k;
          }
        }
        k += 1;
      }
      return -1;
    }

    void parseLineSegment(
      int start,
      int end, {
      required bool bold,
      required bool italic,
    }) {
      var i = start;
      while (i < end) {
        final cu = raw.codeUnitAt(i);
        if (cu == 0x2A) {
          if (!bold &&
              !italic &&
              i + 3 < end &&
              raw.codeUnitAt(i + 1) == 0x2A &&
              raw.codeUnitAt(i + 2) == 0x2A) {
            final close = findClosingTriple(i + 3, end);
            if (close > i + 3) {
              skipMarkers(i, i + 3);
              parseLineSegment(i + 3, close, bold: true, italic: true);
              skipMarkers(close, close + 3);
              i = close + 3;
              continue;
            }
          }
          if (!bold && i + 2 < end && raw.codeUnitAt(i + 1) == 0x2A) {
            final close = findClosingDouble(i + 2, end);
            if (close > i + 2) {
              skipMarkers(i, i + 2);
              parseLineSegment(i + 2, close, bold: true, italic: italic);
              skipMarkers(close, close + 2);
              i = close + 2;
              continue;
            }
          }
          if (!italic &&
              i + 1 < end &&
              raw.codeUnitAt(i + 1) != 0x2A &&
              !_isWs(raw.codeUnitAt(i + 1))) {
            final close = findClosingSingle(i + 1, end);
            if (close > i + 1) {
              skipMarkers(i, i + 1);
              parseLineSegment(i + 1, close, bold: bold, italic: true);
              skipMarkers(close, close + 1);
              i = close + 1;
              continue;
            }
          }
        }
        emitChar(i, bold, italic);
        i += 1;
      }
    }

    // 按行扫描，避免孤立星号跨段落误配对
    var cursor = 0;
    while (cursor < raw.length) {
      final nl = raw.indexOf('\n', cursor);
      if (nl < 0) {
        parseLineSegment(cursor, raw.length, bold: false, italic: false);
        break;
      }
      parseLineSegment(cursor, nl, bold: false, italic: false);
      emitChar(nl, false, false);
      cursor = nl + 1;
    }
    flushRun();
    map[raw.length] = displayOffset;

    if (!strippedAny) {
      return _ParsedStoryEmphasis._(
        rawText: raw,
        displayText: raw,
        runs: const <_InlineStyledRun>[],
        rawToDisplay: null,
      );
    }

    return _ParsedStoryEmphasis._(
      rawText: raw,
      displayText: displayBuf.toString(),
      runs: runs,
      rawToDisplay: map,
    );
  }
}

/// 基于 `Characters` 的整句提取（移动端轻触选句核心算法），自动避开已有标注。
StoryTextRange? findSentenceRange(
  String text,
  int utf16Offset, {
  List<StoryAnnotationAnchor> savedAnchors = const <StoryAnnotationAnchor>[],
}) {
  if (text.isEmpty) return null;
  final clusters = text.characters.toList(growable: false);
  if (clusters.isEmpty) return null;

  final boundaries = <int>[0];
  for (final cluster in clusters) {
    boundaries.add(boundaries.last + cluster.length);
  }

  final targetUtf16 = utf16Offset.clamp(0, text.length);
  var idx = 0;
  for (var i = 0; i < clusters.length; i++) {
    if (targetUtf16 < boundaries[i + 1]) {
      idx = i;
      break;
    }
    idx = clusters.length - 1;
  }

  // 若点击处正好在已有标注内，返回 null 交由锚点选中逻辑处理。
  final saved = savedAnchors.where((a) => a.isSaved).toList(growable: false);
  for (final anchor in saved) {
    if (boundaries[idx] >= anchor.start && boundaries[idx] < anchor.end) {
      return null;
    }
  }

  var startIdx = idx;
  while (startIdx > 0) {
    final prev = clusters[startIdx - 1];
    if (_sentenceStopPattern.hasMatch(prev)) break;
    startIdx--;
  }

  var endIdx = idx + 1;
  while (endIdx < clusters.length) {
    final cur = clusters[endIdx - 1];
    if (_sentenceStopPattern.hasMatch(cur)) break;
    endIdx++;
  }

  // 吸收紧随句末的右引号/括弧
  while (endIdx < clusters.length &&
      _closingQuotePattern.hasMatch(clusters[endIdx])) {
    endIdx++;
  }

  // 裁去首尾空白
  while (startIdx < endIdx && _whitespacePattern.hasMatch(clusters[startIdx])) {
    startIdx++;
  }
  while (endIdx > startIdx &&
      _whitespacePattern.hasMatch(clusters[endIdx - 1])) {
    endIdx--;
  }

  if (startIdx >= endIdx) return null;

  var rawStart = boundaries[startIdx];
  var rawEnd = boundaries[endIdx];
  final anchorPoint = boundaries[idx];

  // 与已保存标注求差夹紧
  for (final anchor in saved) {
    if (anchor.end <= anchorPoint && anchor.end > rawStart) {
      rawStart = snapToGraphemeBoundary(text, anchor.end, preferEnd: true);
    }
    if (anchor.start >= anchorPoint && anchor.start < rawEnd) {
      rawEnd = snapToGraphemeBoundary(text, anchor.start);
    }
  }

  if (rawEnd <= rawStart) return null;
  return StoryTextRange(rawStart, rawEnd);
}

/// 基于 `Characters` 的短词/短语提取（移动端 300ms 长按起手选词）。
StoryTextRange? findWordRange(
  String text,
  int utf16Offset, {
  List<StoryAnnotationAnchor> savedAnchors = const <StoryAnnotationAnchor>[],
}) {
  if (text.isEmpty) return null;
  final clusters = text.characters.toList(growable: false);
  if (clusters.isEmpty) return null;

  final boundaries = <int>[0];
  for (final cluster in clusters) {
    boundaries.add(boundaries.last + cluster.length);
  }

  final targetUtf16 = utf16Offset.clamp(0, text.length);
  var idx = 0;
  for (var i = 0; i < clusters.length; i++) {
    if (targetUtf16 < boundaries[i + 1]) {
      idx = i;
      break;
    }
    idx = clusters.length - 1;
  }

  var startIdx = idx;
  var endIdx = idx + 1;
  if (_latinWordCharPattern.hasMatch(clusters[idx])) {
    while (startIdx > 0 && _latinWordCharPattern.hasMatch(clusters[startIdx - 1])) {
      startIdx--;
    }
    while (endIdx < clusters.length &&
        _latinWordCharPattern.hasMatch(clusters[endIdx])) {
      endIdx++;
    }
  } else {
    // 中文 / Emoji：起手选 2 个字素簇（不跨标点与换行）
    if (endIdx < clusters.length &&
        !_sentenceStopPattern.hasMatch(clusters[endIdx]) &&
        !_whitespacePattern.hasMatch(clusters[endIdx])) {
      endIdx++;
    }
  }

  final fixed = boundaries[startIdx];
  final clamped = clampOffsetAgainstSaved(
    text,
    fixed,
    boundaries[endIdx],
    savedAnchors,
  );
  if (clamped.offset <= fixed) return null;
  return StoryTextRange(fixed, clamped.offset);
}

/// 原位荧光笔划词引擎：
/// - 阅读态零交互负担，仍支持已配图引文回跳的 1.2s 茶金呼吸高亮；
/// - 划词态基于原生 `RenderParagraph.getPositionForOffset` / `getBoxesForSelection` 绘制半透明茶金荧光底纹；
/// - 桌面支持鼠标平滑拖选，移动端支持轻触选整句 + 300ms 长按扩词拖拽（绝不拦截原生滚屏）+ 44×44pt 水滴拖拽手柄。
class AnnotatableStoryText extends StatefulWidget {
  const AnnotatableStoryText({
    super.key,
    required this.text,
    this.style,
    this.annotationMode = false,
    this.savedAnchors = const <StoryAnnotationAnchor>[],
    this.pendingSelections = const <StoryAnnotationAnchor>[],
    this.activeSelectionId,
    this.highlightedAnchorId,
    this.longPressDuration = const Duration(milliseconds: 300),
    this.onAddSelection,
    this.onUpdateSelection,
    this.onSelectAnchor,
    this.onBlockedNotice,
  });

  final String text;
  final TextStyle? style;
  final bool annotationMode;
  final List<StoryAnnotationAnchor> savedAnchors;
  final List<StoryAnnotationAnchor> pendingSelections;
  final String? activeSelectionId;
  final String? highlightedAnchorId;
  final Duration longPressDuration;
  final ValueChanged<StoryTextRange>? onAddSelection;
  final void Function(String selectionId, StoryTextRange range)?
  onUpdateSelection;
  final ValueChanged<String>? onSelectAnchor;
  final ValueChanged<String>? onBlockedNotice;

  @override
  State<AnnotatableStoryText> createState() => _AnnotatableStoryTextState();
}

class _AnnotatableStoryTextState extends State<AnnotatableStoryText>
    with SingleTickerProviderStateMixin {
  final GlobalKey _richTextKey = GlobalKey();
  late final AnimationController _pulseController;

  // 拖动中的实时预览选区（桌面鼠标拖选或移动端长按扩选）
  StoryTextRange? _liveDragRange;
  int? _dragAnchorStart;
  int? _dragAnchorEnd;
  bool _dragBlockedNotified = false;

  // 44x44 水滴手柄定位缓存
  Rect? _startHandleBox;
  Rect? _endHandleBox;
  double _lastLayoutWidth = -1;
  _ParsedStoryEmphasis? _cachedEmphasis;

  _ParsedStoryEmphasis _emphasisForCurrentText() {
    final existing = _cachedEmphasis;
    if (existing != null && existing.rawText == widget.text) {
      return existing;
    }
    final parsed = _ParsedStoryEmphasis.parse(widget.text);
    _cachedEmphasis = parsed;
    return parsed;
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: VelaMotion.anchorPulseMs),
    );
    if (widget.highlightedAnchorId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _triggerAnchorPulse();
      });
    }
    _scheduleHandleSync();
  }

  @override
  void didUpdateWidget(AnnotatableStoryText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlightedAnchorId != oldWidget.highlightedAnchorId &&
        widget.highlightedAnchorId != null) {
      _triggerAnchorPulse();
    } else if (widget.highlightedAnchorId == null &&
        _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 0;
    }

    if (widget.text != oldWidget.text ||
        (!widget.annotationMode && oldWidget.annotationMode)) {
      _liveDragRange = null;
      _dragAnchorStart = null;
      _dragAnchorEnd = null;
      _dragBlockedNotified = false;
      if (widget.text != oldWidget.text || !widget.annotationMode) {
        _startHandleBox = null;
        _endHandleBox = null;
      }
    }

    if (widget.text != oldWidget.text ||
        widget.activeSelectionId != oldWidget.activeSelectionId ||
        widget.pendingSelections != oldWidget.pendingSelections ||
        widget.annotationMode != oldWidget.annotationMode) {
      _scheduleHandleSync();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  void _triggerAnchorPulse() {
    if (!mounted) return;
    if (velaReduceMotion(context)) {
      _pulseController.value = 0.5;
      return;
    }
    _pulseController.forward(from: 0);
  }

  RenderParagraph? get _renderParagraph {
    final obj = _richTextKey.currentContext?.findRenderObject();
    return obj is RenderParagraph ? obj : null;
  }

  int? _offsetFromLocal(Offset localPosition) {
    final paragraph = _renderParagraph;
    if (paragraph == null || !paragraph.hasSize) return null;
    final clamped = Offset(
      localPosition.dx.clamp(0.0, paragraph.size.width),
      localPosition.dy.clamp(0.0, paragraph.size.height),
    );
    final pos = paragraph.getPositionForOffset(clamped);
    return snapToGraphemeBoundary(widget.text, pos.offset);
  }

  StoryAnnotationAnchor? get _activePending {
    if (widget.pendingSelections.isEmpty) return null;
    if (widget.activeSelectionId != null) {
      for (final item in widget.pendingSelections) {
        if (item.id == widget.activeSelectionId) return item;
      }
    }
    return widget.pendingSelections.last;
  }

  void _scheduleHandleSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncHandleBoxes();
    });
  }

  void _syncHandleBoxes() {
    final active = widget.annotationMode ? _activePending : null;
    final paragraph = _renderParagraph;
    if (active == null || paragraph == null || !paragraph.hasSize) {
      if (_startHandleBox != null || _endHandleBox != null) {
        setState(() {
          _startHandleBox = null;
          _endHandleBox = null;
        });
      }
      return;
    }

    final safeStart = snapToGraphemeBoundary(widget.text, active.start);
    final safeEnd = snapToGraphemeBoundary(
      widget.text,
      active.end,
      preferEnd: true,
    );
    if (safeEnd <= safeStart) return;

    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: safeStart, extentOffset: safeEnd),
    );
    if (boxes.isEmpty) return;

    final nextStart = boxes.first.toRect();
    final nextEnd = boxes.last.toRect();
    if (nextStart != _startHandleBox || nextEnd != _endHandleBox) {
      setState(() {
        _startHandleBox = nextStart;
        _endHandleBox = nextEnd;
      });
    }
  }

  StoryAnnotationAnchor? _findAnchorAt(
    int offset,
    List<StoryAnnotationAnchor> list,
  ) {
    for (final anchor in list) {
      if (anchor.containsOffset(offset)) return anchor;
    }
    return null;
  }

  void _handleTapAt(Offset localPosition) {
    final offset = _offsetFromLocal(localPosition);
    if (offset == null) return;

    final savedHit = _findAnchorAt(offset, widget.savedAnchors);
    if (savedHit != null) {
      widget.onSelectAnchor?.call(savedHit.id);
      return;
    }

    final pendingHit = _findAnchorAt(offset, widget.pendingSelections);
    if (pendingHit != null) {
      widget.onSelectAnchor?.call(pendingHit.id);
      return;
    }

    final sentence = findSentenceRange(
      widget.text,
      offset,
      savedAnchors: widget.savedAnchors,
    );
    if (sentence != null && !sentence.isEmpty) {
      widget.onAddSelection?.call(sentence);
    }
  }

  void _startLongPressAt(Offset localPosition) {
    final offset = _offsetFromLocal(localPosition);
    if (offset == null) return;

    final savedHit = _findAnchorAt(offset, widget.savedAnchors);
    if (savedHit != null) {
      widget.onSelectAnchor?.call(savedHit.id);
      return;
    }

    final word = findWordRange(
      widget.text,
      offset,
      savedAnchors: widget.savedAnchors,
    );
    if (word == null || word.isEmpty) return;

    HapticFeedback.selectionClick();
    setState(() {
      _dragAnchorStart = word.start;
      _dragAnchorEnd = word.end;
      _liveDragRange = word;
      _dragBlockedNotified = false;
    });
  }

  void _updateLongPressAt(Offset localPosition) {
    final anchorStart = _dragAnchorStart;
    final anchorEnd = _dragAnchorEnd;
    if (anchorStart == null || anchorEnd == null) return;

    final offset = _offsetFromLocal(localPosition);
    if (offset == null) return;

    final fixed = offset >= anchorStart ? anchorStart : anchorEnd;
    final desired = offset >= anchorStart
        ? math.max(anchorEnd, offset)
        : offset;
    final clamped = clampOffsetAgainstSaved(
      widget.text,
      fixed,
      desired,
      widget.savedAnchors,
    );
    if (clamped.blocked) {
      if (!_dragBlockedNotified) {
        _dragBlockedNotified = true;
        widget.onBlockedNotice?.call(VelaL10n.stage.cannotCrossSaved);
      }
    } else {
      _dragBlockedNotified = false;
    }

    final start = math.min(fixed, clamped.offset);
    final end = math.max(fixed, clamped.offset);
    if (end > start) {
      setState(() => _liveDragRange = StoryTextRange(start, end));
    }
  }

  void _finishLiveDrag() {
    final committed = _liveDragRange;
    setState(() {
      _liveDragRange = null;
      _dragAnchorStart = null;
      _dragAnchorEnd = null;
      _dragBlockedNotified = false;
    });
    if (committed != null &&
        !committed.isEmpty &&
        committed.end <= widget.text.length) {
      widget.onAddSelection?.call(committed);
    }
  }

  void _cancelLiveDrag() {
    if (_liveDragRange == null &&
        _dragAnchorStart == null &&
        _dragAnchorEnd == null &&
        !_dragBlockedNotified) {
      return;
    }
    setState(() {
      _liveDragRange = null;
      _dragAnchorStart = null;
      _dragAnchorEnd = null;
      _dragBlockedNotified = false;
    });
  }

  void _startMouseDragAt(Offset localPosition) {
    final offset = _offsetFromLocal(localPosition);
    if (offset == null) return;
    if (_findAnchorAt(offset, widget.savedAnchors) != null) return;
    setState(() {
      _dragAnchorStart = offset;
      _dragAnchorEnd = offset;
      _liveDragRange = null;
      _dragBlockedNotified = false;
    });
  }

  void _updateMouseDragAt(Offset localPosition) {
    final fixed = _dragAnchorStart;
    if (fixed == null) return;
    final offset = _offsetFromLocal(localPosition);
    if (offset == null) return;

    final clamped = clampOffsetAgainstSaved(
      widget.text,
      fixed,
      offset,
      widget.savedAnchors,
    );
    if (clamped.blocked) {
      if (!_dragBlockedNotified) {
        _dragBlockedNotified = true;
        widget.onBlockedNotice?.call(VelaL10n.stage.cannotCrossSaved);
      }
    } else {
      _dragBlockedNotified = false;
    }

    final start = math.min(fixed, clamped.offset);
    final end = math.max(fixed, clamped.offset);
    if (end > start) {
      setState(() => _liveDragRange = StoryTextRange(start, end));
    }
  }

  void _dragActiveHandle({
    required bool isStartHandle,
    required Offset globalPosition,
  }) {
    final active = _activePending;
    final paragraph = _renderParagraph;
    if (active == null || paragraph == null) return;

    final local = paragraph.globalToLocal(globalPosition);
    final offset = _offsetFromLocal(local);
    if (offset == null) return;

    final fixed = isStartHandle ? active.end : active.start;
    final clamped = clampOffsetAgainstSaved(
      widget.text,
      fixed,
      offset,
      widget.savedAnchors,
    );
    if (clamped.blocked) {
      if (!_dragBlockedNotified) {
        _dragBlockedNotified = true;
        widget.onBlockedNotice?.call(VelaL10n.stage.cannotCrossSaved);
      }
    } else {
      _dragBlockedNotified = false;
    }

    final nextStart = isStartHandle ? clamped.offset : active.start;
    final nextEnd = isStartHandle ? active.end : clamped.offset;
    if (nextEnd > nextStart) {
      widget.onUpdateSelection?.call(
        active.id,
        StoryTextRange(nextStart, nextEnd),
      );
      _scheduleHandleSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final textStyle =
        widget.style ?? VelaTypography.reading(color: theme.ink);
    final parsed = widget.annotationMode ? null : _emphasisForCurrentText();
    final renderText = parsed?.displayText ?? widget.text;
    final renderSpan = parsed != null
        ? parsed.buildTextSpan(textStyle)
        : TextSpan(text: widget.text, style: textStyle);
    final renderSavedAnchors = parsed != null
        ? parsed.mapAnchors(widget.savedAnchors)
        : widget.savedAnchors;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth != _lastLayoutWidth) {
          _lastLayoutWidth = constraints.maxWidth;
          _scheduleHandleSync();
        }

        Widget textLayer = CustomPaint(
          painter: _StoryHighlightPainter(
            richTextKey: _richTextKey,
            text: renderText,
            savedAnchors: renderSavedAnchors,
            pendingSelections: widget.pendingSelections,
            liveDragRange: _liveDragRange,
            activeSelectionId: widget.activeSelectionId,
            highlightedAnchorId: widget.highlightedAnchorId,
            pulseAnimation: _pulseController,
            reducedMotion: velaReduceMotion(context),
            theme: theme,
          ),
          child: RichText(
            key: _richTextKey,
            text: renderSpan,
          ),
        );

        if (widget.annotationMode) {
          textLayer = RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: <Type, GestureRecognizerFactory>{
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (instance) {
                      instance.onTapUp = (details) =>
                          _handleTapAt(details.localPosition);
                    },
                  ),
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(
                      duration: widget.longPressDuration,
                    ),
                    (instance) {
                      instance.onLongPressStart = (details) =>
                          _startLongPressAt(details.localPosition);
                      instance.onLongPressMoveUpdate = (details) =>
                          _updateLongPressAt(details.localPosition);
                      instance.onLongPressEnd = (_) => _finishLiveDrag();
                      instance.onLongPressCancel = _cancelLiveDrag;
                    },
                  ),
              PanGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                    () => PanGestureRecognizer(
                      supportedDevices: const <PointerDeviceKind>{
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                        PointerDeviceKind.stylus,
                      },
                    ),
                    (instance) {
                      instance.onStart = (details) =>
                          _startMouseDragAt(details.localPosition);
                      instance.onUpdate = (details) =>
                          _updateMouseDragAt(details.localPosition);
                      instance.onEnd = (_) => _finishLiveDrag();
                      instance.onCancel = _cancelLiveDrag;
                    },
                  ),
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: textLayer,
            ),
          );
        }

        final showHandles =
            widget.annotationMode &&
            _activePending != null &&
            _startHandleBox != null &&
            _endHandleBox != null;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.only(bottom: showHandles ? 24 : 0),
              child: textLayer,
            ),
            if (showHandles) ...<Widget>[
              Positioned(
                left: (_startHandleBox!.left - 22).clamp(
                  -12.0,
                  math.max(0.0, constraints.maxWidth - 32),
                ),
                top: _startHandleBox!.bottom - 6,
                child: _TeardropDragHandle(
                  key: const Key('vela_ann_handle_start'),
                  isStart: true,
                  color: theme.teaGold,
                  onDragUpdate: (globalPos) => _dragActiveHandle(
                    isStartHandle: true,
                    globalPosition: globalPos,
                  ),
                  onDragEnd: () => _dragBlockedNotified = false,
                ),
              ),
              Positioned(
                left: (_endHandleBox!.right - 22).clamp(
                  -12.0,
                  math.max(0.0, constraints.maxWidth - 32),
                ),
                top: _endHandleBox!.bottom - 6,
                child: _TeardropDragHandle(
                  key: const Key('vela_ann_handle_end'),
                  isStart: false,
                  color: theme.teaGold,
                  onDragUpdate: (globalPos) => _dragActiveHandle(
                    isStartHandle: false,
                    globalPosition: globalPos,
                  ),
                  onDragEnd: () => _dragBlockedNotified = false,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _StoryHighlightPainter extends CustomPainter {
  _StoryHighlightPainter({
    required this.richTextKey,
    required this.text,
    required this.savedAnchors,
    required this.pendingSelections,
    required this.liveDragRange,
    required this.activeSelectionId,
    required this.highlightedAnchorId,
    required this.pulseAnimation,
    required this.reducedMotion,
    required this.theme,
  }) : super(repaint: pulseAnimation);

  final GlobalKey richTextKey;
  final String text;
  final List<StoryAnnotationAnchor> savedAnchors;
  final List<StoryAnnotationAnchor> pendingSelections;
  final StoryTextRange? liveDragRange;
  final String? activeSelectionId;
  final String? highlightedAnchorId;
  final Animation<double> pulseAnimation;
  final bool reducedMotion;
  final VelaTheme theme;

  void _paintRange(
    Canvas canvas,
    RenderParagraph paragraph,
    int start,
    int end, {
    required Color fillColor,
    required Color underlineColor,
    double underlineWidth = 1.6,
    bool glow = false,
  }) {
    final safeStart = snapToGraphemeBoundary(text, start);
    final safeEnd = snapToGraphemeBoundary(text, end, preferEnd: true);
    if (safeEnd <= safeStart) return;

    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: safeStart, extentOffset: safeEnd),
    );
    if (boxes.isEmpty) return;

    final fillPaint = Paint()..color = fillColor;
    final linePaint = Paint()
      ..color = underlineColor
      ..strokeWidth = underlineWidth
      ..strokeCap = StrokeCap.round;

    for (final box in boxes) {
      final rect = box.toRect().inflate(1.2);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
      if (glow) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.inflate(2), const Radius.circular(6)),
          Paint()
            ..color = underlineColor.withValues(alpha: 0.22)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
      }
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawLine(
        Offset(rect.left + 1, rect.bottom - 0.5),
        Offset(rect.right - 1, rect.bottom - 0.5),
        linePaint,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final obj = richTextKey.currentContext?.findRenderObject();
    if (obj is! RenderParagraph || !obj.hasSize) return;

    // 1. 已保存配图锚点（克制茶金淡纹；若命中回跳高亮则触发 1.2s 呼吸脉冲）
    for (final anchor in savedAnchors) {
      final isPulsing =
          highlightedAnchorId != null && anchor.id == highlightedAnchorId;
      if (isPulsing) {
        final wave = reducedMotion
            ? 0.85
            : math.sin(pulseAnimation.value * math.pi * 2).abs();
        final fillAlpha = 0.16 + wave * 0.24;
        _paintRange(
          canvas,
          obj,
          anchor.start,
          anchor.end,
          fillColor: theme.teaGold.withValues(alpha: fillAlpha),
          underlineColor: theme.teaGoldBright,
          underlineWidth: 2.2,
          glow: !reducedMotion && wave > 0.15,
        );
      } else {
        _paintRange(
          canvas,
          obj,
          anchor.start,
          anchor.end,
          fillColor: theme.teaGold.withValues(alpha: theme.isDark ? 0.12 : 0.10),
          underlineColor: theme.teaGold.withValues(alpha: 0.48),
          underlineWidth: 1.2,
        );
      }
    }

    // 2. 待确认荧光笔选区
    for (final sel in pendingSelections) {
      final isActive = sel.id == activeSelectionId;
      _paintRange(
        canvas,
        obj,
        sel.start,
        sel.end,
        fillColor: theme.teaGold.withValues(
          alpha: isActive
              ? (theme.isDark ? 0.30 : 0.26)
              : (theme.isDark ? 0.20 : 0.18),
        ),
        underlineColor: isActive ? theme.teaGoldBright : theme.teaGold,
        underlineWidth: isActive ? 2.0 : 1.5,
      );
    }

    // 3. 拖动中的实时高亮
    if (liveDragRange != null && !liveDragRange!.isEmpty) {
      _paintRange(
        canvas,
        obj,
        liveDragRange!.start,
        liveDragRange!.end,
        fillColor: theme.teaGold.withValues(alpha: theme.isDark ? 0.34 : 0.28),
        underlineColor: theme.teaGoldBright,
        underlineWidth: 2.0,
      );
    }
  }

  @override
  bool shouldRepaint(_StoryHighlightPainter oldDelegate) =>
      text != oldDelegate.text ||
      savedAnchors != oldDelegate.savedAnchors ||
      pendingSelections != oldDelegate.pendingSelections ||
      liveDragRange != oldDelegate.liveDragRange ||
      activeSelectionId != oldDelegate.activeSelectionId ||
      highlightedAnchorId != oldDelegate.highlightedAnchorId ||
      reducedMotion != oldDelegate.reducedMotion ||
      theme != oldDelegate.theme;
}

/// 44×44pt 左右水滴拖拽手柄，确保触控精准且视觉精致。
class _TeardropDragHandle extends StatelessWidget {
  const _TeardropDragHandle({
    super.key,
    required this.isStart,
    required this.color,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final bool isStart;
  final Color color;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) => onDragUpdate(details.globalPosition),
      onPanEnd: (_) => onDragEnd(),
      onPanCancel: onDragEnd,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: CustomPaint(
              size: const Size(16, 20),
              painter: _TeardropPainter(color: color, isStart: isStart),
            ),
          ),
        ),
      ),
    );
  }
}

class _TeardropPainter extends CustomPainter {
  const _TeardropPainter({required this.color, required this.isStart});

  final Color color;
  final bool isStart;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    final tipX = isStart ? size.width * 0.72 : size.width * 0.28;
    final cx = size.width * 0.5;
    final cy = size.height * 0.62;
    final r = size.width * 0.38;

    path.moveTo(tipX, 1);
    path.quadraticBezierTo(cx + r * 1.1, cy - r * 0.6, cx + r, cy);
    path.arcToPoint(
      Offset(cx - r, cy),
      radius: Radius.circular(r),
      clockwise: true,
    );
    path.quadraticBezierTo(cx - r * 1.1, cy - r * 0.6, tipX, 1);
    path.close();

    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.35), 3, false);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(
      Offset(cx, cy),
      2.2,
      Paint()..color = Colors.white.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(_TeardropPainter oldDelegate) =>
      color != oldDelegate.color || isStart != oldDelegate.isStart;
}

/// 划词待确认底部胶囊栏：
/// - 切换 `插画 / 多格漫画 / 一图多格`
/// - 单次生图模型方案切换槽
/// - 未划词自动切「AI 挑句一键生成」，划 N 句切「生成提示词 (N)」
class AnnotationConfirmBar extends StatefulWidget {
  const AnnotationConfirmBar({
    super.key,
    required this.selections,
    required this.intent,
    required this.onIntentChanged,
    required this.onConfirm,
    required this.onAutoGenerate,
    required this.onClear,
    required this.onCancel,
    this.activeSelectionId,
    this.onSelectChip,
    this.onRemoveSelection,
    this.models = const <StoryModelOption>[],
    this.selectedModelId,
    this.onModelChanged,
    this.isMobileHint = false,
  });

  final List<StoryAnnotationAnchor> selections;
  final StoryGenerationIntent intent;
  final ValueChanged<StoryGenerationIntent> onIntentChanged;
  final VoidCallback onConfirm;
  final VoidCallback onAutoGenerate;
  final VoidCallback onClear;
  final VoidCallback onCancel;
  final String? activeSelectionId;
  final ValueChanged<String>? onSelectChip;
  final ValueChanged<String>? onRemoveSelection;
  final List<StoryModelOption> models;
  final String? selectedModelId;
  final ValueChanged<String>? onModelChanged;
  final bool isMobileHint;

  @override
  State<AnnotationConfirmBar> createState() => _AnnotationConfirmBarState();
}

class _AnnotationConfirmBarState extends State<AnnotationConfirmBar> {
  StoryModelOption? get _selectedModel {
    if (widget.models.isEmpty) return null;
    for (final m in widget.models) {
      if (m.id == widget.selectedModelId) return m;
    }
    return widget.models.first;
  }

  bool get _isMultiPanelUnsupported =>
      widget.intent == StoryGenerationIntent.multiPanel &&
      _selectedModel != null &&
      !_selectedModel!.supportsMultiPanel;

  String get _primaryLabel {
    final n = widget.selections.length;
    if (n == 0) {
      return switch (widget.intent) {
        StoryGenerationIntent.illustration => VelaL10n.stage.autoPickGenerate,
        StoryGenerationIntent.comic => VelaL10n.stage.autoPickComic,
        StoryGenerationIntent.multiPanel => VelaL10n.stage.autoPickMultiPanel,
      };
    }
    return switch (widget.intent) {
      StoryGenerationIntent.illustration => VelaL10n.stage.generatePrompts(n),
      StoryGenerationIntent.comic => VelaL10n.stage.generateComic(n),
      StoryGenerationIntent.multiPanel => VelaL10n.stage.generateMultiPanel(n),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final hasSelections = widget.selections.isNotEmpty;
    final model = _selectedModel;

    return VelaFrostedBar(
      key: const Key('vela_annotation_confirm_bar'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      borderColor: theme.teaGoldBorder,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  VelaStatusBadge(
                    label: VelaL10n.stage.selectedSegments(
                      widget.selections.length,
                    ),
                    tone: VelaBadgeTone.gold,
                    icon: Icons.edit_rounded,
                  ),
                  if (model != null)
                    PopupMenuButton<String>(
                      key: const Key('vela_ann_model_picker'),
                      tooltip: VelaL10n.stage.modelForThisRunHint,
                      onSelected: (id) => widget.onModelChanged?.call(id),
                      itemBuilder: (context) => widget.models
                          .map(
                            (opt) => PopupMenuItem<String>(
                              value: opt.id,
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          opt.name,
                                          style: VelaTypography.ui(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: theme.ink,
                                          ),
                                        ),
                                        if (opt.subtitle != null)
                                          Text(
                                            opt.subtitle!,
                                            style: VelaTypography.ui(
                                              fontSize: 11.5,
                                              color: theme.inkSoft,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (opt.id == model.id)
                                    Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: theme.teaGold,
                                    ),
                                ],
                              ),
                            ),
                          )
                          .toList(growable: false),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.surface,
                          borderRadius: VelaRadius.pillAll,
                          border: Border.all(color: theme.border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                model.name,
                                style: VelaTypography.ui(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: theme.ink,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 15,
                                color: theme.inkSoft,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              VelaSegmentedSwitch<StoryGenerationIntent>(
                compact: true,
                value: widget.intent,
                onChanged: widget.onIntentChanged,
                options: <VelaSegmentOption<StoryGenerationIntent>>[
                  VelaSegmentOption(
                    value: StoryGenerationIntent.illustration,
                    label: VelaL10n.stage.intentIllustration,
                  ),
                  VelaSegmentOption(
                    value: StoryGenerationIntent.comic,
                    label: VelaL10n.stage.intentComic,
                  ),
                  VelaSegmentOption(
                    value: StoryGenerationIntent.multiPanel,
                    label: VelaL10n.stage.intentMultiPanel,
                  ),
                ],
              ),
            ],
          ),
          if (hasSelections) ...<Widget>[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List<Widget>.generate(widget.selections.length, (i) {
                  final item = widget.selections[i];
                  final isActive = item.id == widget.activeSelectionId;
                  return Padding(
                    padding: EdgeInsets.only(
                      right: i == widget.selections.length - 1 ? 0 : 8,
                    ),
                    child: GestureDetector(
                      onTap: () => widget.onSelectChip?.call(item.id),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: isActive ? theme.teaGoldSoft : theme.surface,
                          borderRadius: VelaRadius.pillAll,
                          border: Border.all(
                            color: isActive
                                ? theme.teaGoldBorder
                                : theme.border,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(9, 4, 6, 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                '${i + 1}',
                                style: VelaTypography.tabular(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: theme.teaGold,
                                ),
                              ),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: Text(
                                  item.preview ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 12,
                                    color: theme.ink,
                                  ),
                                ),
                              ),
                              if (widget.onRemoveSelection != null) ...<Widget>[
                                const SizedBox(width: 4),
                                InkWell(
                                  borderRadius: VelaRadius.pillAll,
                                  onTap: () =>
                                      widget.onRemoveSelection!(item.id),
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 13,
                                      color: theme.inkSoft,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _isMultiPanelUnsupported
                  ? VelaL10n.stage.multiPanelUnsupported
                  : (widget.isMobileHint
                        ? VelaL10n.stage.mobileSelectHint
                        : VelaL10n.stage.desktopSelectHint),
              style: VelaTypography.ui(
                fontSize: 12,
                color: _isMultiPanelUnsupported ? theme.danger : theme.inkSoft,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              VelaPillButton(
                label: VelaL10n.common.clear,
                variant: VelaButtonVariant.ghost,
                size: VelaButtonSize.sm,
                onPressed: hasSelections ? widget.onClear : null,
              ),
              const SizedBox(width: 6),
              VelaPillButton(
                label: VelaL10n.common.cancel,
                variant: VelaButtonVariant.secondary,
                size: VelaButtonSize.sm,
                onPressed: widget.onCancel,
              ),
              const Spacer(),
              VelaPillButton(
                key: const Key('vela_ann_primary_cta'),
                label: _primaryLabel,
                icon: Icons.auto_awesome_rounded,
                variant: VelaButtonVariant.primary,
                size: VelaButtonSize.sm,
                onPressed: _isMultiPanelUnsupported
                    ? null
                    : (hasSelections ? widget.onConfirm : widget.onAutoGenerate),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
