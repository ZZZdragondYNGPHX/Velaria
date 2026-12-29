import 'dart:async';
import 'dart:typed_data';

typedef MicroImage = ({String mimeType, Uint8List bytes});
typedef RemoteMediaReader =
    Future<MicroImage?> Function(String sessionId, String relPath);

const kAllowedMicroAssetMimes = <String>{
  'image/png',
  'image/svg+xml',
  'image/jpeg',
  'image/webp',
  'image/gif',
  'image/avif',
  'image/bmp',
  'audio/mpeg',
  'audio/ogg',
  'audio/wav',
  'audio/webm',
  'audio/mp4',
  'audio/aac',
  'audio/flac',
  'application/json',
};

/// 远程图床媒体允许的 11 种 MIME 类型（与 Rust `remote_media.rs` 严格一致）。
const kAllowedRemoteMediaMimes = <String>{
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
  'image/avif',
  'audio/mpeg',
  'audio/ogg',
  'audio/wav',
  'audio/mp4',
  'audio/flac',
  'application/json',
};

/// 远程媒体逻辑相对路径最大 Unicode 码点数（与 Rust `remote_media.rs` 对齐）。
const int kMaxRemoteMediaRelPathCodePoints = 256;

/// 远程媒体百分号编码后缀最大字节数（覆盖 256 个 UTF-8 百分号编码中文字符：256 × 9 = 2304）。
const int kMaxRemoteMediaRawSuffixBytes = 2304;

const _hostOnlyOperations = <String>{
  'export_scenario_pack',
  'export_plugin_pack',
  'inspect_scenario_package',
  'import_scenario_package',
  'export_scenario_package',
  'inspect_plugin_package',
  'import_plugin_package',
  'export_plugin_package',
  'check_plugin_update',
  'apply_plugin_update',
  'cancel_plugin_update',
  'reload_plugin_from_dir',
  'commit_scenario_state',
  'list_scenario_kv',
  'resolve_scenario_remote_media',
  'remote_media_cache_stats',
  'clear_remote_media_cache',
};

final _id = RegExp(r'^[0-9a-f]{64}$');
bool isMicroAssetId(String id) => _id.hasMatch(id);

/// 校验已解码的远程媒体逻辑相对路径（不做 URL 百分号解码）。
///
/// 校验非空、长度 ≤ 256 个 Unicode 码点，按 `/` 分段拒绝空段、`.`、`..`、
/// 反斜杠、`?`、`#` 与控制字符。
bool isValidRemoteMediaRelPath(String relPath) {
  if (relPath.isEmpty) return false;
  var codePoints = 0;
  for (final rune in relPath.runes) {
    codePoints++;
    if (codePoints > kMaxRemoteMediaRelPathCodePoints) return false;
    if (rune <= 0x1F || (rune >= 0x7F && rune <= 0x9F)) return false;
  }
  if (relPath.contains('\\') ||
      relPath.contains('?') ||
      relPath.contains('#')) {
    return false;
  }
  final segments = relPath.split('/');
  if (segments.isEmpty) return false;
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..') return false;
  }
  return true;
}

/// 在 WebView 路由边界对 `/remote/<mountNonce>/<rawRelPath>` 执行单次 URL 百分号解码并校验。
///
/// 去掉 query/fragment 后按 `/` 分段执行一次 `Uri.decodeComponent`，
/// 拒绝段内斜杠/反斜杠、非法编码、原始编码超过 2,304 字节，以及逻辑路径不满足
/// [isValidRemoteMediaRelPath]（≤ 256 Unicode 码点）的路径。
String? parseRemoteMediaRelPath(
  String rawSuffix, {
  bool stripQueryAndFragment = true,
}) {
  var suffix = rawSuffix;
  if (stripQueryAndFragment) {
    final q = suffix.indexOf('?');
    final h = suffix.indexOf('#');
    var cut = suffix.length;
    if (q >= 0 && q < cut) cut = q;
    if (h >= 0 && h < cut) cut = h;
    suffix = suffix.substring(0, cut);
  } else if (suffix.contains('?') || suffix.contains('#')) {
    return null;
  }
  if (suffix.isEmpty || suffix.length > kMaxRemoteMediaRawSuffixBytes) {
    return null;
  }
  final rawSegments = suffix.split('/');
  final decoded = <String>[];
  for (final raw in rawSegments) {
    if (raw.isEmpty) return null;
    final String seg;
    try {
      seg = Uri.decodeComponent(raw);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
    if (seg.isEmpty || seg == '.' || seg == '..') return null;
    if (seg.contains('/') || seg.contains('\\')) return null;
    decoded.add(seg);
  }
  if (decoded.isEmpty) return null;
  final joined = decoded.join('/');
  return isValidRemoteMediaRelPath(joined) ? joined : null;
}

/// 授权只来自宿主持有的快照。网页提交的状态和资源路径不能授予读取权。
class MicroAssetAccess {
  MicroAssetAccess({
    required this.allowedAssetIds,
    required this.read,
    this.snapshotKey,
    this.kvAssetIds,
    this.kvCacheKey,
    this.onMount,
  });

  final Set<String> Function() allowedAssetIds;
  final Object? Function()? snapshotKey;
  final Future<Set<String>> Function()? kvAssetIds;
  final Object? Function()? kvCacheKey;
  final void Function()? onMount;
  final Future<MicroImage?> Function(String id) read;

  Set<String>? _cachedAllowed;
  Object? _lastSnapshotKey;
  bool _hasAllowedCache = false;

  Set<String>? _cachedKv;
  Object? _lastKvKey;
  bool _hasKvCache = false;
  int _kvEpoch = 0;
  Future<Set<String>>? _inFlightKv;
  int _inFlightKvEpoch = -1;
  Object? _inFlightKvKey;

  void invalidateAllowed() {
    _hasAllowedCache = false;
    _cachedAllowed = null;
    _lastSnapshotKey = null;
  }

  void invalidateKv() {
    _kvEpoch++;
    _hasKvCache = false;
    _cachedKv = null;
    _lastKvKey = null;
    _inFlightKv = null;
  }

  void invalidate() {
    invalidateAllowed();
    invalidateKv();
  }

  Set<String> _currentAllowed() {
    final keyFn = snapshotKey;
    if (keyFn != null) {
      final key = keyFn();
      if (_hasAllowedCache &&
          (identical(key, _lastSnapshotKey) || key == _lastSnapshotKey)) {
        return _cachedAllowed!;
      }
      _lastSnapshotKey = key;
      _cachedAllowed = allowedAssetIds();
      _hasAllowedCache = true;
      return _cachedAllowed!;
    }
    if (!_hasAllowedCache) {
      _cachedAllowed = allowedAssetIds();
      _hasAllowedCache = true;
    }
    return _cachedAllowed!;
  }

  Future<Set<String>> _currentKv([int retry = 0]) async {
    final fetcher = kvAssetIds;
    if (fetcher == null) return const {};
    final key = kvCacheKey?.call();
    if (_hasKvCache && (identical(key, _lastKvKey) || key == _lastKvKey)) {
      return _cachedKv!;
    }
    final epoch = _kvEpoch;
    final existing = _inFlightKv;
    if (existing != null &&
        _inFlightKvEpoch == epoch &&
        (identical(key, _inFlightKvKey) || key == _inFlightKvKey)) {
      final result = await existing;
      if (_kvEpoch != epoch || (kvCacheKey != null && kvCacheKey!() != key)) {
        return retry < 2 ? _currentKv(retry + 1) : const {};
      }
      return result;
    }
    late final Future<Set<String>> pending;
    pending = () async {
      try {
        final fetched = await fetcher();
        if (_kvEpoch == epoch && (kvCacheKey == null || kvCacheKey!() == key)) {
          _lastKvKey = key;
          _cachedKv = fetched;
          _hasKvCache = true;
        }
        return fetched;
      } finally {
        if (identical(_inFlightKv, pending)) {
          _inFlightKv = null;
        }
      }
    }();
    _inFlightKv = pending;
    _inFlightKvEpoch = epoch;
    _inFlightKvKey = key;
    final result = await pending;
    if (_kvEpoch != epoch || (kvCacheKey != null && kvCacheKey!() != key)) {
      return retry < 2 ? _currentKv(retry + 1) : const {};
    }
    return result;
  }

  Future<bool> allows(String id) async =>
      isMicroAssetId(id) &&
      (_currentAllowed().contains(id) ||
          (kvAssetIds != null && (await _currentKv()).contains(id)));

  Future<MicroImage?> resolve(String id) async {
    try {
      if (!await allows(id)) return null;
      final image = await read(id);
      if (image == null ||
          image.bytes.isEmpty ||
          !kAllowedMicroAssetMimes.contains(image.mimeType)) {
        return null;
      }
      return image;
    } catch (_) {
      // 资源已回收、会话已关闭或存储读取失败均按缺失处理。
      return null;
    }
  }
}

/// 与 SQLite asset_usage 一致，只遍历 KV 的值，不能将外层存储键当作引用。
Iterable<String> pluginImageReferences(Object? value) sync* {
  if (value is List) {
    for (final item in value) {
      yield* pluginImageReferences(item);
    }
  } else if (value is Map) {
    for (final entry in value.entries) {
      final key = entry.key;
      final item = entry.value;
      if (key is String &&
          (key == 'assetId' || key.endsWith('AssetId')) &&
          item is String &&
          isMicroAssetId(item)) {
        yield item;
      } else {
        yield* pluginImageReferences(item);
      }
    }
  }
}

/// 只把当前面板成功上传的 ID 临时加入白名单。重新挂载时由持久 KV 接续。
class PanelAssets {
  PanelAssets({
    required this.pluginId,
    required this.sessionId,
    this.headCommitId,
    required this.assetIds,
    required this.dispatchRaw,
    required this.read,
    Stream<({String? pluginId, String? sessionId})>? pluginKvChanges,
  }) {
    _lastStageKey = _currentStageKey();
    if (pluginKvChanges != null) {
      _kvSub = pluginKvChanges.listen(_onPluginKvChanged);
    }
  }

  final String pluginId;
  final String? Function() sessionId;
  final String? Function()? headCommitId;
  final List<String> assetIds;
  final Future<Object?> Function(Map<String, Object?> request) dispatchRaw;
  final Future<MicroImage?> Function(String id) read;
  late Set<String> _allowed = assetIds.toSet();
  (String?, String?)? _lastStageKey;
  StreamSubscription<({String? pluginId, String? sessionId})>? _kvSub;

  void _onPluginKvChanged(({String? pluginId, String? sessionId}) event) {
    if (event.pluginId != null && event.pluginId != pluginId) return;
    if (event.sessionId != null && event.sessionId != sessionId()) return;
    access.invalidateKv();
  }

  void dispose() {
    _kvSub?.cancel();
    _kvSub = null;
  }

  (String?, String?) _currentStageKey() =>
      (sessionId(), headCommitId?.call());

  /// 当舞台会话或提交头变化时递增缓存代次并失效 KV 资产引用缓存。
  void syncStageState() {
    final next = _currentStageKey();
    if (next != _lastStageKey) {
      _lastStageKey = next;
      access.invalidateKv();
    }
  }

  late final MicroAssetAccess access = MicroAssetAccess(
    // 同一抽屉可能先让出桌面 WebView，稍后重新挂载。旧上传只写回旧集合。
    onMount: () {
      _allowed = assetIds.toSet();
      _lastStageKey = _currentStageKey();
      access.invalidate();
    },
    allowedAssetIds: () => _allowed,
    kvAssetIds: _kvIds,
    kvCacheKey: _currentStageKey,
    read: read,
  );

  Future<Set<String>> _kvIds() async {
    final ids = <String>{};
    for (final sid in [null, ?sessionId()]) {
      final entries = await dispatchRaw({
        'type': 'query',
        'query': {
          'type': 'list_plugin_kv',
          'pluginId': pluginId,
          'sessionId': ?sid,
        },
      });
      if (entries is Map) {
        for (final value in entries.values) {
          ids.addAll(pluginImageReferences(value));
        }
      }
    }
    return ids;
  }

  Future<Object?> dispatch(Map<String, Object?> request) async {
    final payload = request[request['type']];
    if (payload is! Map) throw const FormatException('扩展请求无效');
    final type = payload['type'];
    if (const {
          'put_plugin_kv',
          'delete_plugin_kv',
          'get_plugin_kv',
          'list_plugin_kv',
        }.contains(type) &&
        payload['pluginId'] != pluginId) {
      throw StateError('只能访问本插件的存储');
    }
    // 禁止通过写入猜测的哈希自行授权，或绕过宿主执行包导入导出、插件更新与剧本私有局内状态读写。
    if (_hostOnlyOperations.contains(type)) {
      throw StateError('请在工作台或插件管理中操作');
    }
    if (type == 'send_message') {
      final kvPatch = payload['scenarioKvPatch'];
      if (kvPatch != null && (kvPatch is! List || kvPatch.isNotEmpty)) {
        throw StateError('扩展面板无权提交剧本局内状态');
      }
    }
    if (type == 'put_plugin_kv' || type == 'put_extension') {
      final value = payload['value'];
      final refs = type == 'put_plugin_kv'
          ? pluginImageReferences(value)
          : ((value as Map)['assetIds'] as List? ?? const [])
                .whereType<String>();
      for (final id in refs.toSet()) {
        if (!await access.allows(id)) throw StateError('未授权的资产引用');
      }
    }
    final allowed = _allowed;
    final result = await dispatchRaw(request);
    if (type == 'upload_asset' && result is Map && result['id'] is String) {
      allowed.add(result['id'] as String);
      if (identical(allowed, _allowed)) {
        access.invalidateAllowed();
      }
    } else if (type == 'put_plugin_kv' || type == 'delete_plugin_kv') {
      access.invalidateKv();
    }
    return result;
  }
}
