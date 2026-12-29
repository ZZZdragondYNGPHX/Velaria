part of 'micro_frontend_bridge.dart';

/// 只在舞台端持有 VM。投影和流事件均独立于世界状态与高度测量。
typedef StoryFrame = ({
  StageStateVm stage,
  int storyEditRevision,
  bool immersive,
  bool generating,
  bool regenerating,
  bool canStop,
  bool canReroll,
  String? pendingUserMessage,
  String streaming,
  String? errorMessage,
});

Map<String, Object?> _storyWindow(List<PassageVm> passages, int end) {
  final start = (end - 40).clamp(0, end);
  return {
    'hasOlder': start > 0,
    'passages': [
      for (final p in passages.getRange(start, end))
        {
          'id': p.id,
          'floor': p.floor,
          'kind': p.kind.name,
          'speakerName': p.speakerName,
          'content': p.content,
          'cards': [
            for (final card in p.cards)
              {
                'id': card.id,
                'title': card.title,
                'badge': card.badge,
                'body': card.body,
                'collapsed': card.collapsed,
              },
          ],
        },
    ],
  };
}

extension on StoryFrame {
  Record get signature => (
    stage.session.id,
    stage.activeBranchId,
    stage.session.activeBranchName,
    stage.resolvedHeadCommitId,
    stage.passages.length,
    storyEditRevision,
    stage.passages.lastOrNull?.id,
    generating,
    regenerating,
    canStop,
    canReroll,
    pendingUserMessage,
    errorMessage,
    immersive,
  );

  Map<String, Object?> snapshot() => {
    'sessionId': stage.session.id,
    'branchId': stage.activeBranchId,
    'branchName': stage.session.activeBranchName,
    'headCommitId': stage.resolvedHeadCommitId,
    'viewMode': immersive ? 'immersive' : 'classic',
    ..._storyWindow(stage.passages, stage.passages.length),
    'generating': generating,
    'regenerating': regenerating,
    'canStop': canStop,
    'canReroll': canReroll,
    'pendingUserMessage': pendingUserMessage,
    'streaming': streaming,
    'errorMessage': errorMessage,
  };
}

/// 同一舞台在内联、抽屉与沉浸之间只挂载一个可见的剧本页面。
class VelariaStoryBridge {
  VelariaStoryBridge({
    required this.current,
    required this.generate,
    required this.stop,
    required this.setViewMode,
  });

  final StoryFrame? Function() current;
  final Future<void> Function(String? text) generate;
  final Future<bool> Function() stop;
  final ValueChanged<bool> setViewMode;
  ValueChanged<bool>? openBackstage;

  Map<String, Object?>? get snapshot => current()?.snapshot();

  Map<String, Object?> loadOlder(Object? beforeId) {
    final passages = current()?.stage.passages;
    if (passages == null) throw const FormatException('当前舞台不可用');
    final end = beforeId == null
        ? (passages.length - 40).clamp(0, passages.length)
        : passages.lastIndexWhere((p) => p.id == beforeId);
    if (end < 0) throw const FormatException('当前分支找不到指定段落，请刷新剧情');
    return _storyWindow(passages, end);
  }

  ValueChanged<String>? _emit;
  Record? _signature;
  Timer? _timer;
  String _latest = '';
  int _sent = 0;
  bool _generating = false;

  VoidCallback attach(ValueChanged<String> emit) {
    clear();
    _emit = emit;
    sync();
    return () {
      if (_emit != emit) return;
      _emit = null;
      clear();
    };
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _signature = null;
    _latest = '';
    _sent = 0;
    _generating = false;
  }

  void _stream(String type, [String text = '']) {
    final event = encodeSafeInlineJson({'type': type, 'text': text});
    _emit?.call(
      "window.dispatchEvent(new CustomEvent('velaria:story-stream', {detail: $event}));",
    );
  }

  void _flush() {
    _timer?.cancel();
    _timer = null;
    if (current() == null) {
      clear();
      return;
    }
    if (_latest.length > _sent) _stream('delta', _latest.substring(_sent));
    _sent = _latest.length;
  }

  void resetDraft() {
    _timer?.cancel();
    _timer = null;
    _latest = '';
    _sent = 0;
    if (_generating && current() != null) _stream('reset');
  }

  void sync() {
    if (_emit == null) return;
    final frame = current();
    if (frame == null) {
      clear();
      return;
    }
    final signature = frame.signature;
    if (_generating && !frame.generating) {
      _flush();
      _stream('end');
    } else if (_generating && _signature != signature) {
      // 停止按钮解锁等状态变化不能吞掉上次节流后积攒的尾段。
      _flush();
    } else if (!_generating && frame.generating && _signature != null) {
      _stream('reset');
    }
    _generating = frame.generating;
    if (_signature != signature) {
      _signature = signature;
      _timer?.cancel();
      _timer = null;
      _latest = frame.streaming;
      _sent = _latest.length;
      final data = encodeSafeInlineJson(frame.snapshot());
      _emit!(
        "window.dispatchEvent(new CustomEvent('velaria:story-change', {detail: $data}));",
      );
    } else if (_generating && frame.streaming.length > _latest.length) {
      _latest = frame.streaming;
      _timer ??= Timer(const Duration(milliseconds: 50), _flush);
    }
  }
}

String _storyShim(Map<String, Object?> state) =>
    '''
  var _story = ${encodeSafeInlineJson(state)};
  function _subscribeStory(event, cb) {
    if (typeof cb !== 'function') return function() {};
    function listener(e) { cb(_clone(e.detail)); }
    window.addEventListener(event, listener);
    return function() { window.removeEventListener(event, listener); };
  }
  window.addEventListener('velaria:story-change', function(e) {
    _story = _clone(e.detail);
  });
  window.addEventListener('velaria:story-stream', function(e) {
    var d = e.detail;
    _story.streaming = d.type === 'delta' ? _story.streaming + d.text : d.text;
  });
  function _storyAction(method, params) {
    return _scenarioCall(method, params).then(function() {});
  }
  api.story = Object.freeze({
    getState: function() { return _clone(_story); },
    onChange: function(cb) { return _subscribeStory('velaria:story-change', cb); },
    onStream: function(cb) { return _subscribeStory('velaria:story-stream', cb); },
    loadOlder: function(beforeId) { return _scenarioCall('story.loadOlder', {beforeId: beforeId}); },
    send: function(text) { return _storyAction('story.send', {text: text}); },
    stop: function() { return _storyAction('story.stop'); },
    reroll: function() { return _storyAction('story.reroll'); },
    openBranches: function() { return _storyAction('story.openBranches'); },
    openBackstage: function() { return _storyAction('story.openBackstage'); },
    setViewMode: function(mode) { return _storyAction('story.setViewMode', {mode: mode}); }
  });
''';
