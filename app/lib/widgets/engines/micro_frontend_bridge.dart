import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_sheet.dart';
import '../../design/vela_surface.dart';
import '../../state/models.dart' show PassageVm, StageStateVm;
import 'micro_assets.dart';

part 'story_bridge.dart';


/// 在工作台预览或试演等临时覆盖层中原位关闭安全模式，避免退出试演或丢失草稿。
Future<bool> confirmDisableSafeModeInPlace(
  BuildContext context,
  Future<void> Function() disableSafeMode,
) async {
  final confirmed = await showVelaConfirmModal(
    context: context,
    title: '关闭安全模式',
    message: '关闭安全模式后即可运行剧本互动界面与扩展，是否关闭？',
    confirmLabel: '立即关闭',
    cancelLabel: '暂不',
  );
  if (!confirmed || !context.mounted) return false;
  await disableSafeMode();
  return true;
}

/// B 层安全模式门控占位卡：安全模式下禁止挂载剧本 HTML WebView，保留直达关闭入口。
class SafeModeHtmlPlaceholder extends StatelessWidget {
  const SafeModeHtmlPlaceholder({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return VelaPaperCard(
      key: const Key('vela_safe_mode_html_placeholder'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Icon(Icons.lock_outline_rounded, size: 18, color: theme.inkSoft),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '互动界面已暂停',
                  style: VelaTypography.ui(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '当前处于安全模式，仅显示原生状态条。',
                  style: VelaTypography.ui(
                    fontSize: 12,
                    color: theme.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          if (onOpenSettings != null) ...<Widget>[
            const SizedBox(width: 10),
            VelaPillButton(
              key: const Key('vela_safe_mode_open_settings_btn'),
              label: '前往关闭',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.secondary,
              onPressed: onOpenSettings,
            ),
          ],
        ],
      ),
    );
  }
}

/// 原生沙箱 WebView 自适应高度默认边界（未指定固定高度或局部边界时生效）。
const double kVelariaWebViewMinHeight = 240.0;
const double kVelariaWebViewMaxHeight = 640.0;
const double kVelariaWebViewDefaultHeight = 300.0;

/// 舞台内联互动卡片紧凑自适应高度边界：首帧紧凑，测量后平滑贴合内容，兼顾不留白与不裁切高卡。
const double kVelariaInlineCardMinHeight = 100.0;
const double kVelariaInlineCardMaxHeight = 380.0;
const double kVelariaInlineCardDefaultHeight = 156.0;

/// 解析微前端注入脚本发回的 `__velariaResize` 消息；非 resize 消息返回 `handled: false`。
({bool handled, double? height}) tryParseVelariaResizeMessage(String rawJson) {
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      return (handled: false, height: null);
    }
    if (decoded['type'] != '__velariaResize') {
      return (handled: false, height: null);
    }
    final raw = decoded['height'];
    double? parsed;
    if (raw is num) {
      parsed = raw.toDouble();
    } else if (raw is String) {
      final cleaned = raw.trim().replaceAll('"', '').replaceAll("'", '');
      parsed = double.tryParse(cleaned);
    }
    final valid = parsed != null && parsed.isFinite && parsed > 0
        ? parsed
        : null;
    return (handled: true, height: valid);
  } catch (_) {
    return (handled: false, height: null);
  }
}

/// 统一计算非固定高度沙箱 WebView 的最终生效高度（安全处理上下界与父容器最大高度约束）。
double resolveVelariaAdaptiveWebViewHeight({
  required double? measuredHeight,
  double minHeight = kVelariaWebViewMinHeight,
  double maxHeight = kVelariaWebViewMaxHeight,
  double initialHeight = kVelariaWebViewDefaultHeight,
  double? maxConstraint,
}) {
  var upper = maxHeight;
  if (maxConstraint != null &&
      maxConstraint.isFinite &&
      maxConstraint > 0 &&
      maxConstraint < upper) {
    upper = maxConstraint;
  }
  final lower = minHeight <= upper ? minHeight : upper;
  final target = measuredHeight ?? initialHeight;
  return target.clamp(lower, upper);
}

/// 沙箱微前端核心安全策略（总纲 B 层严格 CSP 基底）。
const String kVelariaCardCspBase =
    "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self' data: blob:; media-src 'self' data: blob:;";

/// 构造完整 CSP 策略字符串：彻底封死外网请求、本地文件逃逸、嵌入外框与表单跳转。
String buildVelariaCardCspHeader({bool includeFrameAncestors = false}) {
  const hardening =
      " worker-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';";
  if (includeFrameAncestors) {
    return "$kVelariaCardCspBase$hardening frame-ancestors 'none';";
  }
  return '$kVelariaCardCspBase$hardening';
}

final RegExp _safeAssetIdPattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$',
);

/// 校验并清理内容寻址资产 ID，拒绝路径穿越、协议注入与非法字符。
String? sanitizeVelariaAssetId(String assetId) {
  final trimmed = assetId.trim();
  if (trimmed.isEmpty || trimmed.contains('..')) return null;
  if (!_safeAssetIdPattern.hasMatch(trimmed)) return null;
  return trimmed;
}

/// 将内容寻址资产 ID 转换为沙箱专用 `velaria-asset://asset/<id>` URI。
String resolveVelariaAssetUrl(
  String assetId, {
  String schemePrefix = 'velaria-asset://asset/',
}) {
  final clean = sanitizeVelariaAssetId(assetId);
  if (clean == null) return '';
  return '$schemePrefix${Uri.encodeComponent(clean)}';
}

/// 桌面只允许两个固定虚拟文档。保留移动端内存文档与资产 URI。
bool isVelariaAllowedCardUrl(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'velaria-app' || scheme == 'https') {
    final origin = scheme == 'https'
        ? 'https://velaria.local'
        : 'velaria-app://local';
    return uri.toString() == '$origin/index.html' ||
        uri.toString() == '$origin/';
  }
  if (scheme == 'about') {
    return uri.path.toLowerCase() == 'blank';
  }
  if (scheme == 'data' || scheme == 'blob') {
    return true;
  }
  if (scheme == 'velaria-asset') {
    if (uri.host != 'asset') return false;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length != 1) return false;
    return sanitizeVelariaAssetId(segments.first) != null;
  }
  return false;
}

String _colorToCss(Color color) {
  final r = (color.r * 255.0).round().clamp(0, 255);
  final g = (color.g * 255.0).round().clamp(0, 255);
  final b = (color.b * 255.0).round().clamp(0, 255);
  final a = color.a;
  if (a >= 0.999) {
    String hex(int v) => v.toRadixString(16).padLeft(2, '0');
    return '#${hex(r)}${hex(g)}${hex(b)}';
  }
  return 'rgba($r, $g, $b, ${a.toStringAsFixed(3)})';
}

/// 将当前 `VelaTheme` 映射为微前端标准 CSS 变量表。
Map<String, String> buildVelariaThemeCssVars(VelaTheme theme) {
  return <String, String>{
    '--vela-bg': _colorToCss(theme.canvas),
    '--vela-surface': _colorToCss(theme.canvas),
    '--vela-paper': _colorToCss(theme.surface),
    '--vela-paper-alt': _colorToCss(theme.surfaceAlt),
    '--vela-border': _colorToCss(theme.border),
    '--vela-ink': _colorToCss(theme.ink),
    '--vela-ink-soft': _colorToCss(theme.inkSoft),
    '--vela-muted': _colorToCss(theme.inkSoft),
    '--vela-accent': _colorToCss(theme.terracotta),
    '--vela-gold': _colorToCss(theme.teaGold),
    '--vela-gold-soft': _colorToCss(theme.teaGoldSoft),
    '--vela-success': _colorToCss(theme.success),
    '--vela-danger': _colorToCss(theme.danger),
  };
}

/// 将 JSON 安全编码为可嵌入 `<script>` 标签的字面量，防止 `</script>` 逃逸注入。
String encodeSafeInlineJson(Object? value) {
  return jsonEncode(value)
      .replaceAll('<', r'\u003c')
      .replaceAll('>', r'\u003e')
      .replaceAll('&', r'\u0026')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
}

/// 停用预览与桌面后台共用。新增查询默认拒绝，直到确认仅在本地读取。
bool isReadOnlyExtensionQuery(Map<String, Object?> request, String? pluginId) {
  final query = request['query'];
  if (request['type'] != 'query' || query is! Map) return false;
  final type = query['type'];
  if (type == 'get_plugin_kv' || type == 'list_plugin_kv') {
    return pluginId != null &&
        pluginId.isNotEmpty &&
        query['pluginId'] == pluginId;
  }
  return const {
    'status',
    'app_settings',
    'list_sessions',
    'get_session',
    'story',
    'refs',
    'stage_state',
    'list_scenarios',
    'list_characters',
    'list_worlds',
    'list_styles',
    'list_narrative_styles',
    'get_style_catalog',
    'list_skills',
    'list_player_profiles',
    'storage_stats',
    'list_plugins',
    'list_extensions',
  }.contains(type);
}

/// 扩展包异步 `window.Velaria.dispatch(request)` 回调签名。
typedef VelariaDispatchHandler = Future<Object?> Function(
  Map<String, Object?> request,
);

/// 剧本 B 层读取本局专属 KV 快照的回调签名。
typedef ScenarioListKvHandler = Future<Map<String, Object?>> Function();

/// 剧本 B 层零 Token 原子提交状态（认知补丁 + 局内 KV 补丁）的回调签名。
typedef ScenarioCommitStateHandler = Future<Map<String, Object?>> Function({
  sdk.CognitivePatch? patch,
  List<sdk.KvPatchItem> kvPatch,
});

/// 剧本 B 层单事务提交行动与状态并触发 AI 续写的回调签名。
typedef ScenarioCommitAndSendHandler = Future<void> Function({
  required String text,
  sdk.CognitivePatch? patch,
  List<sdk.KvPatchItem> kvPatch,
  String? outcomeBrief,
  bool skipReply,
});

/// 剧本 B 层请求展开大屏或直达指定 Tab 的回调签名（返回 null 表示受理，非空字符串表示拒绝原因）。
typedef ScenarioRequestExpandHandler = String? Function(String? tab);

const Set<String> _kCognitivePatchKeys = <String>{
  'advanceMinutes',
  'claims',
  'edges',
  'entities',
  'invalidateEdgeIds',
  'knowledge',
  'threads',
};

const Set<String> _kClaimKeys = <String>{
  'confirmed',
  'depth',
  'elapsedMinutes',
  'eventTimeOffset',
  'evidence',
  'evidenceStale',
  'evidences',
  'id',
  'kind',
  'modality',
  'objectEntityId',
  'participants',
  'predicate',
  'quote',
  'relativeTime',
  'salience',
  'sceneTag',
  'sequence',
  'spanIds',
  'subjectEntityId',
  'value',
  'visibility',
};

const Set<String> _kEvidenceKeys = <String>{
  'endChar',
  'nodeId',
  'quote',
  'startChar',
};

const Set<String> _kClaimParticipantKeys = <String>{'entityId', 'role'};

const Set<String> _kClaimEdgeKeys = <String>{
  'depth',
  'fromClaimId',
  'id',
  'kind',
  'toClaimId',
  'weight',
};

const Set<String> _kEntityKeys = <String>{
  'aliases',
  'characterId',
  'depth',
  'description',
  'id',
  'kind',
  'name',
  'visibility',
};

const Set<String> _kKnowledgePatchKeys = <String>{
  'aboutEntityId',
  'action',
  'attitude',
  'belief',
  'believedValue',
  'claimId',
  'deceptiveClaim',
  'entityId',
  'sequence',
  'sourceEntityId',
  'spanIds',
  'via',
};

const Set<String> _kThreadPatchKeys = <String>{
  'clockKind',
  'dueWorldTime',
  'evidenceClaimIds',
  'id',
  'involvedEntityIds',
  'kind',
  'ownerEntityId',
  'pressureDelta',
  'pressureMax',
  'status',
  'summary',
  'title',
  'triggerCondition',
  'visibility',
};

const Set<String> _kClaimNullableKeys = <String>{
  'eventTimeOffset',
  'evidence',
  'objectEntityId',
  'sceneTag',
};

const Set<String> _kEntityNullableKeys = <String>{'characterId'};

const Set<String> _kKnowledgePatchNullableKeys = <String>{
  'aboutEntityId',
  'action',
  'belief',
  'believedValue',
  'deceptiveClaim',
  'sourceEntityId',
  'via',
};

const Set<String> _kThreadPatchNullableKeys = <String>{
  'clockKind',
  'dueWorldTime',
  'ownerEntityId',
  'pressureDelta',
  'pressureMax',
};

const Set<String> _kKvPatchItemKeys = <String>{'key', 'value'};
const Set<String> _kCommitStateParamKeys = <String>{'patch', 'kvPatch'};
const Set<String> _kCommitAndSendParamKeys = <String>{
  'text',
  'patch',
  'kvPatch',
  'outcomeBrief',
  'skipReply',
};

void _assertValidJsonValue(Object? value, String path) {
  if (value == null || value is bool || value is String) return;
  if (value is num) {
    if (!value.isFinite) {
      throw FormatException('$path 不能包含 NaN 或 Infinity');
    }
    return;
  }
  if (value is List) {
    for (var i = 0; i < value.length; i++) {
      _assertValidJsonValue(value[i], '$path[$i]');
    }
    return;
  }
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw FormatException('$path 的键必须为字符串');
      }
      _assertValidJsonValue(entry.value, '$path.${entry.key}');
    }
    return;
  }
  throw FormatException('$path 包含不支持的值类型');
}

Map<String, Object?> _normalizeWhitelistedMap(
  Object? raw,
  Set<String> allowedKeys,
  String path, {
  Set<String> nullableKeys = const <String>{},
}) {
  if (raw is! Map) {
    throw FormatException('$path 必须为对象');
  }
  final out = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('$path 的键必须为字符串');
    }
    if (!allowedKeys.contains(key)) {
      throw FormatException('$path 包含未知字段：$key');
    }
    if (entry.value == null && !nullableKeys.contains(key)) {
      throw FormatException('$path.$key 不能为 null');
    }
    _assertValidJsonValue(entry.value, '$path.$key');
    out[key] = entry.value;
  }
  return out;
}

void _validateStringListField(
  Map<String, Object?> map,
  String field,
  String path,
) {
  if (!map.containsKey(field)) return;
  final raw = map[field];
  if (raw is! List) {
    throw FormatException('$path.$field 必须为字符串数组');
  }
  for (var i = 0; i < raw.length; i++) {
    if (raw[i] is! String) {
      throw FormatException('$path.$field[$i] 必须为字符串');
    }
  }
}

List<Map<String, Object?>> _normalizeWhitelistedList(
  Object? raw,
  Set<String> allowedKeys,
  String path, {
  Set<String> nullableKeys = const <String>{},
  void Function(Map<String, Object?> item, String itemPath)? validateItem,
}) {
  if (raw is! List) {
    throw FormatException('$path 必须为数组');
  }
  final out = <Map<String, Object?>>[];
  for (var i = 0; i < raw.length; i++) {
    final itemPath = '$path[$i]';
    final normalized = _normalizeWhitelistedMap(
      raw[i],
      allowedKeys,
      itemPath,
      nullableKeys: nullableKeys,
    );
    validateItem?.call(normalized, itemPath);
    out.add(normalized);
  }
  return out;
}

/// 将剧本前端传入的 `kvPatch`（支持 `[{key, value}]` 数组或 `{[key]: value}` 对象）规范化为 `List<KvPatchItem>`。
/// 数组项必须显式包含 `key` 与 `value` 且禁止任何未知字段，发现畸形整批拒绝。
List<sdk.KvPatchItem> parseScenarioKvPatch(Object? raw) {
  if (raw == null) return const <sdk.KvPatchItem>[];
  if (raw is List) {
    final result = <sdk.KvPatchItem>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw FormatException('kvPatch[$i] 必须为包含 key 与 value 的对象');
      }
      for (final rawKey in item.keys) {
        if (rawKey is! String || !_kKvPatchItemKeys.contains(rawKey)) {
          throw FormatException('kvPatch[$i] 包含未知字段：$rawKey');
        }
      }
      final key = item['key'];
      if (key is! String || key.trim().isEmpty) {
        throw FormatException('kvPatch[$i] 缺少有效的字符串 key');
      }
      if (!item.containsKey('value')) {
        throw FormatException('kvPatch[$i] 缺少必填字段 value（如需删除请显式传入 null）');
      }
      final value = item['value'];
      _assertValidJsonValue(value, 'kvPatch[$i].value');
      result.add(sdk.KvPatchItem(key: key, value: value));
    }
    return result;
  }
  if (raw is Map) {
    final result = <sdk.KvPatchItem>[];
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String || key.trim().isEmpty) {
        throw const FormatException('kvPatch 键必须为非空字符串');
      }
      _assertValidJsonValue(entry.value, 'kvPatch.$key');
      result.add(sdk.KvPatchItem(key: key, value: entry.value));
    }
    return result;
  }
  throw const FormatException('kvPatch 必须为数组或键值对象');
}

/// 将剧本前端传入的 `patch` 对象严格白名单校验并解析为 `CognitivePatch`。
/// 发现任何顶层或嵌套未知字段或非法类型均整批拒绝，绝不静默丢弃。
sdk.CognitivePatch? parseScenarioCognitivePatch(Object? raw) {
  if (raw == null) return null;
  final top = _normalizeWhitelistedMap(raw, _kCognitivePatchKeys, 'patch');
  final advance = top['advanceMinutes'];
  if (advance != null && advance is! int) {
    throw const FormatException('patch.advanceMinutes 必须为整数');
  }
  _validateStringListField(top, 'invalidateEdgeIds', 'patch');
  final normalized = <String, Object?>{
    if (top.containsKey('advanceMinutes')) 'advanceMinutes': advance,
    if (top.containsKey('invalidateEdgeIds'))
      'invalidateEdgeIds': top['invalidateEdgeIds'],
  };
  if (top.containsKey('claims')) {
    normalized['claims'] = _normalizeWhitelistedList(
      top['claims'],
      _kClaimKeys,
      'patch.claims',
      nullableKeys: _kClaimNullableKeys,
      validateItem: (item, itemPath) {
        _validateStringListField(item, 'spanIds', itemPath);
        if (item['evidence'] != null) {
          item['evidence'] = _normalizeWhitelistedMap(
            item['evidence'],
            _kEvidenceKeys,
            '$itemPath.evidence',
          );
        }
        if (item.containsKey('evidences')) {
          item['evidences'] = _normalizeWhitelistedList(
            item['evidences'],
            _kEvidenceKeys,
            '$itemPath.evidences',
          );
        }
        if (item.containsKey('participants')) {
          item['participants'] = _normalizeWhitelistedList(
            item['participants'],
            _kClaimParticipantKeys,
            '$itemPath.participants',
          );
        }
      },
    );
  }
  if (top.containsKey('edges')) {
    normalized['edges'] = _normalizeWhitelistedList(
      top['edges'],
      _kClaimEdgeKeys,
      'patch.edges',
    );
  }
  if (top.containsKey('entities')) {
    normalized['entities'] = _normalizeWhitelistedList(
      top['entities'],
      _kEntityKeys,
      'patch.entities',
      nullableKeys: _kEntityNullableKeys,
      validateItem: (item, itemPath) {
        _validateStringListField(item, 'aliases', itemPath);
      },
    );
  }
  if (top.containsKey('knowledge')) {
    normalized['knowledge'] = _normalizeWhitelistedList(
      top['knowledge'],
      _kKnowledgePatchKeys,
      'patch.knowledge',
      nullableKeys: _kKnowledgePatchNullableKeys,
      validateItem: (item, itemPath) {
        _validateStringListField(item, 'spanIds', itemPath);
      },
    );
  }
  if (top.containsKey('threads')) {
    normalized['threads'] = _normalizeWhitelistedList(
      top['threads'],
      _kThreadPatchKeys,
      'patch.threads',
      nullableKeys: _kThreadPatchNullableKeys,
      validateItem: (item, itemPath) {
        _validateStringListField(item, 'evidenceClaimIds', itemPath);
        _validateStringListField(item, 'involvedEntityIds', itemPath);
      },
    );
  }
  try {
    return sdk.CognitivePatch.fromJson(normalized);
  } catch (error) {
    throw FormatException('状态补丁格式无效：$error');
  }
}

/// 状态推送也按 JSON 解析，保留名为 __proto__ 的自有属性。
String statePushScript(String encodedState) =>
    'window.__velariaDispatchState?.(JSON.parse(${encodeSafeInlineJson(encodedState)}));';

/// 最近一次扩展 `dispatch` 调用的快照，供预览态与调试态展示。
@immutable
class ExtensionDispatchRecord {
  const ExtensionDispatchRecord({
    required this.request,
    this.result,
    this.error,
    this.isPending = false,
  });

  final Map<String, Object?> request;
  final Object? result;
  final String? error;
  final bool isPending;

  String get formattedResult {
    if (error != null) return error!;
    try {
      return const JsonEncoder.withIndent('  ').convert(result);
    } catch (_) {
      return '$result';
    }
  }
}

/// 回执只表示宿主是否受理，不等待模型生成结束。
@immutable
class ActionReceipt {
  const ActionReceipt(this.text, [this.error]);

  final String text;
  final String? error;
  bool get ok => error == null;

  String get script {
    final payload = encodeSafeInlineJson({
      'text': text,
      'ok': ok,
      'error': error,
    });
    return "window.dispatchEvent(new CustomEvent('velaria:action', {detail: $payload}));";
  }
}

/// 剧本与插件面板共用状态、动作、资产和主题桥。
/// 剧本可接入剧情与局内状态，插件通过 dispatch 调用获准的宿主接口。
abstract interface class VelariaCardBridgeContract {
  MicroAssetAccess? get assetAccess;
  RemoteMediaReader? get remoteMediaReader;
  bool get hasRemoteMediaOrigins;
  VelariaStoryBridge? get story;
  String? get sessionId;

  Map<String, Object?> getState();

  String get encodedState;

  ValueListenable<ActionReceipt?> get actionReceipt;

  /// 宿主主动推送的桥接控制脚本（如切分支时立即结束遗留悬空 Promise）。
  ValueListenable<({int seq, String script})?> get hostScriptListenable;

  VoidCallback onStateChange(ValueChanged<Map<String, Object?>> listener);

  void sendAction(String text);

  String assetUrl(String assetId);

  Map<String, String> themeCssVars(VelaTheme theme);

  ValueListenable<Map<String, Object?>> get stateListenable;

  ValueListenable<String?> get lastActionListenable;

  ValueListenable<ExtensionDispatchRecord?> get lastDispatchListenable;

  String? get lastDispatchedAction;

  bool handleBridgeMessage(String rawJson);

  Future<Object?> dispatchRequest(Map<String, Object?> request);

  Future<String?> handleAsyncBridgeMessage(
    String rawJson, {
    bool allowDispatch = true,
    bool foreground = true,
  });
}

/// 处理 WebView 消息并同步当前会话的面板状态。
class VelariaCardBridgeController implements VelariaCardBridgeContract {
  VelariaCardBridgeController({
    String? initialSessionId,
    Map<String, Object?> initialState = const <String, Object?>{},
    this.onSendAction,
    this.onFillDraft,
    this.onRequestExpand,
    this.actionBlockReason,
    this.scenarioBlockReason,
    this.story,
    Duration Function()? elapsed,
    this.onDispatchRequest,
    this.onScenarioListKv,
    this.onScenarioCommitState,
    this.onScenarioCommitAndSend,
    this.onEvaluateJs,
    this.customAssetUrlResolver,
    this.assetAccess,
    this.remoteMediaReader,
    this.checkRemoteMediaOrigins,
  }) : _elapsed = elapsed ?? _clockElapsed(),
       _sessionId = initialSessionId,
       _rawState = Map<String, Object?>.from(initialState),
       _stateNotifier = ValueNotifier<Map<String, Object?>>(
         Map<String, Object?>.unmodifiable(
           Map<String, Object?>.from(initialState),
         ),
       );

  static const int maxActionHistory = 50;

  final String? Function({required bool draft})? actionBlockReason;
  final String? Function()? scenarioBlockReason;
  @override
  final VelariaStoryBridge? story;
  static Duration Function() _clockElapsed() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final Duration Function() _elapsed;
  final _recentActions = <Duration>[];
  static const _cooldown = '行动冷却中，请稍后再试';
  static const _branchSwitched = '会话分支已切换，操作已取消';
  final _receipt = ValueNotifier<ActionReceipt?>(null);
  final ValueNotifier<({int seq, String script})?> _hostScriptNotifier =
      ValueNotifier<({int seq, String script})?>(null);
  int _hostScriptSeq = 0;
  @override
  ValueListenable<ActionReceipt?> get actionReceipt => _receipt;
  @override
  ValueListenable<({int seq, String script})?> get hostScriptListenable =>
      _hostScriptNotifier;
  @override
  String get encodedState => _encodedState;
  String? get actionError => _receipt.value?.error;
  late String _encodedState = encodeSafeInlineJson(_stateNotifier.value);
  final ValueChanged<String>? onSendAction;
  ValueChanged<String>? onFillDraft;
  ScenarioRequestExpandHandler? onRequestExpand;
  final VelariaDispatchHandler? onDispatchRequest;
  final ScenarioListKvHandler? onScenarioListKv;
  final ScenarioCommitStateHandler? onScenarioCommitState;
  final ScenarioCommitAndSendHandler? onScenarioCommitAndSend;
  final ValueChanged<String>? onEvaluateJs;
  @override
  final MicroAssetAccess? assetAccess;
  @override
  final RemoteMediaReader? remoteMediaReader;
  final bool Function()? checkRemoteMediaOrigins;
  @override
  bool get hasRemoteMediaOrigins => checkRemoteMediaOrigins?.call() ?? false;
  final String Function(String assetId)? customAssetUrlResolver;
  String? _sessionId;
  Map<String, Object?> _rawState;
  bool _hasPresentationOverride = false;
  String? _presentationOverride;
  String? _initialTabOverride;
  final ValueNotifier<Map<String, Object?>> _stateNotifier;
  final ValueNotifier<String?> _lastActionNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<int> _actionSeqNotifier = ValueNotifier<int>(0);
  final ValueNotifier<ExtensionDispatchRecord?> _lastDispatchNotifier =
      ValueNotifier<ExtensionDispatchRecord?>(null);
  final List<ValueChanged<Map<String, Object?>>> _listeners =
      <ValueChanged<Map<String, Object?>>>[];
  final List<String> _actionLog = <String>[];
  final Set<String> _pendingScenarioIds = <String>{};
  final Set<String> _pendingDispatchIds = <String>{};
  Future<void> _stateWriteTail = Future<void>.value();
  bool _commitAndSendInFlight = false;
  int _resetEpoch = 0;
  bool _disposed = false;

  @override
  String? get sessionId => _sessionId;

  @override
  ValueListenable<Map<String, Object?>> get stateListenable => _stateNotifier;

  @override
  ValueListenable<String?> get lastActionListenable => _lastActionNotifier;

  ValueListenable<int> get actionSeqListenable => _actionSeqNotifier;

  @override
  ValueListenable<ExtensionDispatchRecord?> get lastDispatchListenable =>
      _lastDispatchNotifier;

  @override
  String? get lastDispatchedAction => _lastActionNotifier.value;

  ExtensionDispatchRecord? get lastDispatchRecord =>
      _lastDispatchNotifier.value;

  List<String> get actionHistory => List<String>.unmodifiable(_actionLog);

  void _emitHostScript(String script) {
    if (_disposed || script.isEmpty) return;
    onEvaluateJs?.call(script);
    _hostScriptNotifier.value = (seq: ++_hostScriptSeq, script: script);
  }

  Map<String, Object?> _mergePresentation(Map<String, Object?> base) {
    if (!_hasPresentationOverride) {
      return Map<String, Object?>.unmodifiable(Map<String, Object?>.from(base));
    }
    return Map<String, Object?>.unmodifiable(<String, Object?>{
      ...base,
      'presentation': _presentationOverride,
      'initialTab': _initialTabOverride,
    });
  }

  void _commitMergedState() {
    final snapshot = _mergePresentation(_rawState);
    final encoded = encodeSafeInlineJson(snapshot);
    if (_encodedState == encoded) return;
    _encodedState = encoded;
    _stateNotifier.value = snapshot;
    final copy = List<ValueChanged<Map<String, Object?>>>.from(_listeners);
    for (final cb in copy) {
      cb(Map<String, Object?>.from(snapshot));
    }
  }

  /// 更新当前宿主展示形态与一次性初始 Tab，并覆盖同步到活跃微前端快照（绝不被同名 Tracker 覆盖）。
  void setPresentation(String presentation, {String? initialTab}) {
    if (_disposed) return;
    _hasPresentationOverride = true;
    _presentationOverride = presentation;
    _initialTabOverride = initialTab;
    _commitMergedState();
  }

  /// 清空暂存的 `initialTab`（如切换会话或关闭抽屉时调用）。
  void clearInitialTab() {
    if (_disposed) return;
    if (_hasPresentationOverride) {
      if (_initialTabOverride == null) return;
      _initialTabOverride = null;
      _commitMergedState();
      return;
    }
    if (_rawState['initialTab'] == null) return;
    _rawState['initialTab'] = null;
    _commitMergedState();
  }

  /// 向当前已挂载的大屏或移动抽屉微前端派发轻量导航事件 `velaria:navigate`。
  void dispatchNavigate(String? tab) {
    if (_disposed) return;
    final payload = encodeSafeInlineJson(<String, Object?>{'tab': tab});
    _emitHostScript(
      "window.dispatchEvent(new CustomEvent('velaria:navigate', {detail: $payload}));",
    );
  }

  /// 同会话分支切换或状态回退时，主动向 WebView 中旧代次的未完成异步请求发送明确 reject 回执。
  void cancelPendingCalls([String reason = _branchSwitched]) {
    if (_disposed) return;
    _resetEpoch++;
    final statements = <String>[
      for (final id in _pendingScenarioIds)
        _buildScenarioResolveScript(id, false, reason),
      for (final id in _pendingDispatchIds)
        _buildDispatchResolveScript(id, false, reason),
      'window.__velariaRejectPendingScenario && '
          'window.__velariaRejectPendingScenario(${encodeSafeInlineJson(reason)});',
      'window.__velariaRejectPendingDispatch && '
          'window.__velariaRejectPendingDispatch(${encodeSafeInlineJson(reason)});',
    ];
    _pendingScenarioIds.clear();
    _pendingDispatchIds.clear();
    _emitHostScript(statements.join('\n'));
  }

  /// 切换剧目/会话/分支时清空动作日志与旧态；同会话切分支时先主动 reject 旧 Promise 再推送新快照。
  void resetForSession({
    String? sessionId,
    Map<String, Object?> initialState = const <String, Object?>{},
    String cancelReason = _branchSwitched,
  }) {
    if (_disposed) return;
    story?.clear();
    final sameSession = _sessionId != null && _sessionId == sessionId;
    if (_sessionId != sessionId) _recentActions.clear();
    if (sameSession ||
        _pendingScenarioIds.isNotEmpty ||
        _pendingDispatchIds.isNotEmpty) {
      cancelPendingCalls(cancelReason);
    } else {
      _resetEpoch++;
    }
    if (!sameSession) {
      _hasPresentationOverride = false;
      _presentationOverride = 'inline';
    }
    _sessionId = sessionId;
    _initialTabOverride = null;
    _actionLog.clear();
    _receipt.value = null;
    _lastActionNotifier.value = null;
    _lastDispatchNotifier.value = null;
    updateState(initialState);
  }

  @override
  Map<String, Object?> getState() =>
      Map<String, Object?>.from(_stateNotifier.value);

  /// 推送最新活态世界状态快照到所有订阅者。
  void updateState(Map<String, Object?> nextState) {
    if (_disposed) return;
    _rawState = Map<String, Object?>.from(nextState);
    _commitMergedState();
  }

  @override
  VoidCallback onStateChange(ValueChanged<Map<String, Object?>> listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  bool get _coolingDown {
    final now = _elapsed();
    _recentActions.removeWhere((t) => now - t >= const Duration(seconds: 10));
    return _recentActions.length >= 5 ||
        (_recentActions.isNotEmpty &&
            now - _recentActions.last < const Duration(milliseconds: 1200));
  }

  @override
  void sendAction(String text) {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (actionBlockReason?.call(draft: false) case final reason?) {
      _receipt.value = ActionReceipt(trimmed, reason);
      return;
    }
    if (_coolingDown) {
      _receipt.value = ActionReceipt(trimmed, _cooldown);
      return;
    }
    _receipt.value = ActionReceipt(trimmed);
    _recentActions.add(_elapsed());
    _actionLog.add(trimmed);
    while (_actionLog.length > maxActionHistory) {
      _actionLog.removeAt(0);
    }
    _lastActionNotifier.value = trimmed;
    onSendAction?.call(trimmed);
    _actionSeqNotifier.value += 1;
  }

  @override
  String assetUrl(String assetId) {
    final clean = sanitizeVelariaAssetId(assetId);
    if (clean == null) return '';
    if (customAssetUrlResolver != null) {
      return customAssetUrlResolver!(clean);
    }
    return resolveVelariaAssetUrl(clean);
  }

  @override
  Map<String, String> themeCssVars(VelaTheme theme) =>
      buildVelariaThemeCssVars(theme);

  /// 解析来自 WebView 的 JSON 消息，仅放行白名单 `sendAction` 协议。
  @override
  bool handleBridgeMessage(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      return decoded is Map && _handleAction(decoded)?.ok == true;
    } catch (_) {
      return false;
    }
  }

  static const _hidden = '互动面板不在前台，请返回面板后重试';

  ActionReceipt? _handleAction(Map message, {bool foreground = true}) {
    final text = message['text'];
    if (_disposed || text is! String || text.trim().isEmpty) return null;
    switch (message['type']) {
      case 'fillDraft':
        final error = !foreground
            ? _hidden
            : actionBlockReason?.call(draft: true) ??
                  (onFillDraft == null ? '当前面板未连接输入舱' : null);
        _receipt.value = ActionReceipt(text.trim(), error);
        if (error == null) onFillDraft!(text.trim());
      case 'sendAction':
        if (foreground) {
          sendAction(text);
        } else {
          _receipt.value = ActionReceipt(text.trim(), _hidden);
        }
      case 'actionCooldown':
        // JS 本地限流也记录回执，绝不进入发送路径。
        _receipt.value = ActionReceipt(text.trim(), _cooldown);
      default:
        return null;
    }
    return _receipt.value;
  }

  /// 通过宿主网关执行标准 `api-v1.json` 扩展分发请求。
  @override
  Future<Object?> dispatchRequest(Map<String, Object?> request) async {
    if (_disposed) {
      throw StateError('扩展桥已销毁。');
    }
    final epoch = _resetEpoch;
    final handler = onDispatchRequest;
    if (handler == null) {
      const msg = '当前上下文未启用扩展 dispatch 桥。';
      _lastDispatchNotifier.value = ExtensionDispatchRecord(
        request: request,
        error: msg,
      );
      throw StateError(msg);
    }
    _lastDispatchNotifier.value = ExtensionDispatchRecord(
      request: request,
      isPending: true,
    );
    try {
      final result = await handler(request);
      if (!_disposed && epoch == _resetEpoch) {
        _lastDispatchNotifier.value = ExtensionDispatchRecord(
          request: request,
          result: result,
        );
      }
      return result;
    } catch (error) {
      final errMsg = error is FormatException ? error.message : '$error';
      if (!_disposed && epoch == _resetEpoch) {
        _lastDispatchNotifier.value = ExtensionDispatchRecord(
          request: request,
          error: errMsg,
        );
      }
      rethrow;
    }
  }

  String _buildScenarioResolveScript(
    String id,
    bool ok,
    Object? payload,
  ) =>
      'window.__velariaResolveScenario && window.__velariaResolveScenario('
      '${encodeSafeInlineJson(id)}, $ok, ${encodeSafeInlineJson(payload)});';

  String _buildDispatchResolveScript(
    String id,
    bool ok,
    Object? payload,
  ) =>
      'window.__velariaResolveDispatch && window.__velariaResolveDispatch('
      '${encodeSafeInlineJson(id)}, $ok, ${encodeSafeInlineJson(payload)});';

  static String _formatBridgeError(Object error) => switch (error) {
    FormatException(:final message) => message,
    StateError(:final message) => message,
    sdk.ApiFailure(:final error) =>
      error.message.trim().isNotEmpty ? error.message.trim() : error.code,
    _ => '$error',
  };

  /// 零 Token 状态写入按 FIFO 轻量串行化（不走 1.2s 冷却），防止连点竞态且切分支自动熔断。
  Future<T> _runSerializedStateWrite<T>(
    int epoch,
    Future<T> Function() action,
  ) {
    final prev = _stateWriteTail;
    final completer = Completer<T>();
    _stateWriteTail = prev.whenComplete(() async {
      if (_disposed || epoch != _resetEpoch) {
        completer.completeError(const FormatException(_branchSwitched));
        return;
      }
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, st) {
        completer.completeError(error, st);
      }
    });
    return completer.future;
  }

  Future<Object?> _readScenarioDataAsset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final rawMap = _stateNotifier.value['dataAssets'];
    if (rawMap is! Map || !rawMap.containsKey(name)) return null;
    final assetId = rawMap[name];
    if (assetId is! String || assetId.isEmpty) return null;
    final asset = await assetAccess?.resolve(assetId);
    if (asset == null || asset.mimeType != 'application/json') return null;
    return jsonDecode(utf8.decode(asset.bytes));
  }

  Future<Object?> _handleStoryCall(
    String method,
    Map<String, Object?> params,
    int epoch,
  ) async {
    final bridge = story;
    final frame = bridge?.current();
    if (bridge == null ||
        frame == null ||
        frame.stage.session.id != _sessionId) {
      throw const FormatException('当前未连接剧本舞台');
    }
    switch (method) {
      case 'story.loadOlder':
        return bridge.loadOlder(params['beforeId']);
      case 'story.send':
      case 'story.reroll':
        final reroll = method == 'story.reroll';
        final raw = params['text'];
        final text = raw is String ? raw.trim() : '';
        if (!reroll && text.isEmpty) throw const FormatException('行动内容不能为空');
        if (actionBlockReason?.call(draft: false) case final reason?) {
          throw FormatException(reason);
        }
        if (reroll && !frame.canReroll) {
          throw FormatException(frame.errorMessage ?? '当前没有可重写的模型回复');
        }
        if (_coolingDown) throw const FormatException(_cooldown);
        await bridge.generate(reroll ? null : text);
        if (!_disposed && epoch == _resetEpoch) _recentActions.add(_elapsed());
      case 'story.stop':
        if (!frame.generating || !frame.canStop) {
          throw const FormatException('当前无法停止生成，请稍后重试');
        }
        if (!await bridge.stop()) throw const FormatException('停止生成失败，请重试');
      case 'story.openBranches':
      case 'story.openBackstage':
        final open = bridge.openBackstage;
        if (open == null) throw const FormatException('幕后面板尚未就绪');
        open(method == 'story.openBranches');
      case 'story.setViewMode':
        final mode = params['mode'];
        if (mode != 'classic' && mode != 'immersive') {
          throw const FormatException('舞台模式必须为 classic 或 immersive');
        }
        bridge.setViewMode(mode == 'immersive');
      default:
        throw const FormatException('不支持的剧情接口');
    }
    return null;
  }

  Future<String?> _handleScenarioCall(
    Map<String, dynamic> decoded, {
    required bool foreground,
    required int epoch,
    required String? sessionAtStart,
  }) async {
    final id = decoded['id'];
    final method = decoded['method'];
    if (id is! String || id.isEmpty || method is! String || method.isEmpty) {
      return null;
    }
    final rawParams = decoded['params'];
    if (rawParams != null && rawParams is! Map) {
      final errJs = _buildScenarioResolveScript(id, false, '参数必须为对象');
      if (!_disposed && epoch == _resetEpoch) {
        onEvaluateJs?.call(errJs);
        return errJs;
      }
      return _buildScenarioResolveScript(id, false, _branchSwitched);
    }
    final params = rawParams is Map
        ? rawParams.map((k, v) => MapEntry(k.toString(), v as Object?))
        : const <String, Object?>{};

    _pendingScenarioIds.add(id);
    String? actionText;
    ActionReceipt? receipt;
    String callbackJs;
    try {
      if (scenarioBlockReason?.call() case final reason?) {
        if (method == 'requestExpand') {
          return _buildScenarioResolveScript(id, true, {
            'ok': false,
            'error': reason,
          });
        }
        throw FormatException(reason);
      }
      switch (method) {
        case _ when method.startsWith('story.'):
          if (!foreground) throw const FormatException(_hidden);
          final result = await _handleStoryCall(method, params, epoch);
          callbackJs = _buildScenarioResolveScript(id, true, result);
        case 'data.get':
          final name = params['name'];
          final data = name is String ? await _readScenarioDataAsset(name) : null;
          callbackJs = _buildScenarioResolveScript(id, true, data);
        case 'state.list':
          final handler = onScenarioListKv;
          final map = handler == null
              ? const <String, Object?>{}
              : await handler();
          callbackJs = _buildScenarioResolveScript(id, true, map);
        case 'state.get':
          final key = params['key'];
          if (key is! String || key.isEmpty) {
            callbackJs = _buildScenarioResolveScript(id, true, null);
            break;
          }
          final handler = onScenarioListKv;
          if (handler == null) {
            callbackJs = _buildScenarioResolveScript(id, true, null);
            break;
          }
          final map = await handler();
          callbackJs = _buildScenarioResolveScript(
            id,
            true,
            map.containsKey(key) ? map[key] : null,
          );
        case 'state.set':
        case 'state.delete':
          if (!foreground) throw const FormatException(_hidden);
          if (actionBlockReason?.call(draft: false) case final reason?) {
            throw FormatException(reason);
          }
          final handler = onScenarioCommitState;
          if (handler == null) {
            throw const FormatException('当前为只读预览，无法修改局内状态');
          }
          final key = params['key'];
          if (key is! String || key.trim().isEmpty) {
            throw const FormatException('状态键不能为空');
          }
          if (method == 'state.set') {
            if (!params.containsKey('value')) {
              throw const FormatException(
                'state.set 必须显式提供 value（如需删除请传入 null 或调用 state.delete）',
              );
            }
            _assertValidJsonValue(params['value'], 'value');
          }
          await _runSerializedStateWrite<void>(epoch, () async {
            await handler(
              kvPatch: <sdk.KvPatchItem>[
                sdk.KvPatchItem(
                  key: key,
                  value: method == 'state.delete' ? null : params['value'],
                ),
              ],
            );
          });
          callbackJs = _buildScenarioResolveScript(id, true, null);
        case 'commitState':
          if (!foreground) throw const FormatException(_hidden);
          if (actionBlockReason?.call(draft: false) case final reason?) {
            throw FormatException(reason);
          }
          final handler = onScenarioCommitState;
          if (handler == null) {
            throw const FormatException('当前为只读预览，无法提交局内状态');
          }
          for (final k in params.keys) {
            if (!_kCommitStateParamKeys.contains(k)) {
              throw FormatException('commitState 包含未知字段：$k');
            }
          }
          final patch = parseScenarioCognitivePatch(params['patch']);
          final kvPatch = parseScenarioKvPatch(params['kvPatch']);
          final result = await _runSerializedStateWrite<Map<String, Object?>>(
            epoch,
            () => handler(patch: patch, kvPatch: kvPatch),
          );
          callbackJs = _buildScenarioResolveScript(id, true, <String, Object?>{
            'ok': true,
            ...result,
          });
        case 'commitAndSend':
          final rawText = params['text'];
          final trimmed = rawText is String ? rawText.trim() : '';
          actionText = trimmed;
          if (trimmed.isEmpty) {
            throw const FormatException('行动内容不能为空');
          }
          if (!foreground) throw const FormatException(_hidden);
          if (actionBlockReason?.call(draft: false) case final reason?) {
            throw FormatException(reason);
          }
          final handler = onScenarioCommitAndSend;
          if (handler == null) {
            throw const FormatException('当前为只读预览，无法发送行动');
          }
          if (_commitAndSendInFlight) {
            throw const FormatException('行动提交中，请稍候');
          }
          if (_coolingDown) throw const FormatException(_cooldown);
          for (final k in params.keys) {
            if (!_kCommitAndSendParamKeys.contains(k)) {
              throw FormatException('commitAndSend 包含未知字段：$k');
            }
          }
          final patch = parseScenarioCognitivePatch(params['patch']);
          final kvPatch = parseScenarioKvPatch(params['kvPatch']);
          final rawBrief = params['outcomeBrief'];
          if (rawBrief != null && rawBrief is! String) {
            throw const FormatException('outcomeBrief 必须为字符串');
          }
          if (params.containsKey('skipReply') && params['skipReply'] is! bool) {
            throw const FormatException('skipReply 必须为布尔值');
          }
          final rawSkip = params['skipReply'];
          _commitAndSendInFlight = true;
          try {
            await handler(
              text: trimmed,
              patch: patch,
              kvPatch: kvPatch,
              outcomeBrief: rawBrief as String?,
              skipReply: (rawSkip as bool?) ?? false,
            );
          } finally {
            _commitAndSendInFlight = false;
          }
          if (!_disposed && epoch == _resetEpoch) {
            // 仅在原生真正受理成功后计入冷却配额，被拒/报错绝不扣冷却。
            _recentActions.add(_elapsed());
            _actionLog.add(trimmed);
            while (_actionLog.length > maxActionHistory) {
              _actionLog.removeAt(0);
            }
            _lastActionNotifier.value = trimmed;
            receipt = ActionReceipt(trimmed);
            _receipt.value = receipt;
            _actionSeqNotifier.value += 1;
          }
          callbackJs = _buildScenarioResolveScript(id, true, const {
            'ok': true,
          });
        case 'requestExpand':
          if (!foreground) {
            callbackJs = _buildScenarioResolveScript(id, true, const {
              'ok': false,
              'error': _hidden,
            });
            break;
          }
          if (actionBlockReason?.call(draft: true) case final reason?) {
            callbackJs = _buildScenarioResolveScript(id, true, {
              'ok': false,
              'error': reason,
            });
            break;
          }
          final handler = onRequestExpand;
          if (handler == null) {
            callbackJs = _buildScenarioResolveScript(id, true, const {
              'ok': false,
              'error': '当前环境不支持展开互动大屏',
            });
            break;
          }
          final rawTab = params['tab'];
          String? normalizedTab;
          if (rawTab != null) {
            if (rawTab is! String) {
              callbackJs = _buildScenarioResolveScript(id, true, const {
                'ok': false,
                'error': 'tab 必须为字符串',
              });
              break;
            }
            final trimmed = rawTab.trim();
            if (trimmed.isEmpty || trimmed.length > 64) {
              callbackJs = _buildScenarioResolveScript(id, true, const {
                'ok': false,
                'error': 'tab 需为 1–64 字符的非空字符串',
              });
              break;
            }
            normalizedTab = trimmed;
          }
          final err = handler(normalizedTab);
          callbackJs = _buildScenarioResolveScript(
            id,
            true,
            err == null
                ? const <String, Object?>{'ok': true}
                : <String, Object?>{'ok': false, 'error': err},
          );
        default:
          throw FormatException('不支持的剧本接口：$method');
      }
    } catch (error) {
      final msg = method.startsWith('story.') && error is! FormatException
          ? '剧情操作失败，请稍后重试'
          : _formatBridgeError(error);
      if (method == 'commitAndSend' &&
          actionText != null &&
          actionText.isNotEmpty &&
          !_disposed &&
          epoch == _resetEpoch) {
        receipt = ActionReceipt(actionText, msg);
        _receipt.value = receipt;
      }
      callbackJs = _buildScenarioResolveScript(id, false, msg);
    } finally {
      _pendingScenarioIds.remove(id);
    }

    if (!_disposed && epoch == _resetEpoch) {
      final combined = receipt == null
          ? callbackJs
          : '${receipt.script}\n$callbackJs';
      onEvaluateJs?.call(combined);
      return combined;
    }
    if (!_disposed && sessionAtStart != null && sessionAtStart == _sessionId) {
      return _buildScenarioResolveScript(id, false, _branchSwitched);
    }
    return null;
  }

  /// 解析来自微前端 / 扩展包 WebView 的异步 JSON 消息：
  /// - `sendAction` / `fillDraft` 走原有同步白名单路径；
  /// - `scenarioCall` 仅在剧本模式（`allowDispatch == false`）放行；
  /// - `dispatch` 仅在扩展包模式（`allowDispatch == true`）放行。
  @override
  Future<String?> handleAsyncBridgeMessage(
    String rawJson, {
    bool allowDispatch = true,
    bool foreground = true,
  }) async {
    final epoch = _resetEpoch;
    final sessionAtStart = _sessionId;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final type = decoded['type'];
      if (type == 'scenarioCall') {
        if (allowDispatch) return null;
        return await _handleScenarioCall(
          decoded,
          foreground: foreground,
          epoch: epoch,
          sessionAtStart: sessionAtStart,
        );
      }
      if (type != 'dispatch') {
        final script = _handleAction(decoded, foreground: foreground)?.script;
        if (script != null) onEvaluateJs?.call(script);
        return script;
      }
      if (!allowDispatch) return null;
      final id = decoded['id'];
      final rawReq = decoded['request'];
      if (id is! String || id.isEmpty || rawReq is! Map) return null;
      final request = rawReq.map(
        (k, v) => MapEntry(k.toString(), v as Object?),
      );
      _pendingDispatchIds.add(id);
      String callbackJs;
      try {
        if (!foreground && !isReadOnlyExtensionQuery(request, sessionId)) {
          throw const FormatException(_hidden);
        }
        final result = await dispatchRequest(request);
        callbackJs = _buildDispatchResolveScript(id, true, result);
      } catch (error) {
        final msg = _formatBridgeError(error);
        callbackJs = _buildDispatchResolveScript(id, false, msg);
      } finally {
        _pendingDispatchIds.remove(id);
      }
      if (!_disposed && epoch == _resetEpoch) {
        onEvaluateJs?.call(callbackJs);
        return callbackJs;
      }
      if (!_disposed && sessionAtStart != null && sessionAtStart == _sessionId) {
        return _buildDispatchResolveScript(id, false, _branchSwitched);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 生成向 WebView 增量推送状态的 JS 语句（安全转义防注入）。
  String buildStatePushScript([Map<String, Object?>? state]) {
    final payload = state == null ? _encodedState : encodeSafeInlineJson(state);
    return statePushScript(payload);
  }

  /// 生成向 WebView 动态更新主题 CSS 变量的 JS 语句。
  String buildThemePushScript(VelaTheme theme) {
    final payload = encodeSafeInlineJson(<String, Object?>{
      'kind': theme.kind.name,
      'brightness': theme.isDark ? 'dark' : 'light',
      'vars': buildVelariaThemeCssVars(theme),
    });
    return 'window.__velariaUpdateTheme && window.__velariaUpdateTheme($payload);';
  }

  void dispose() {
    _disposed = true;
    story?.clear();
    _listeners.clear();
    _pendingScenarioIds.clear();
    _pendingDispatchIds.clear();
    _stateNotifier.dispose();
    _lastActionNotifier.dispose();
    _receipt.dispose();
    _hostScriptNotifier.dispose();
    _actionSeqNotifier.dispose();
    _lastDispatchNotifier.dispose();
  }
}

final RegExp _authorCspMetaPattern = RegExp(
  r'''<meta\b[^>]*http-equiv\s*=\s*(?:"content-security-policy"|'content-security-policy'|content-security-policy)[^>]*>''',
  caseSensitive: false,
);

final RegExp _authorRefreshMetaPattern = RegExp(
  r'''<meta\b[^>]*http-equiv\s*=\s*(?:"refresh"|'refresh'|refresh)[^>]*>''',
  caseSensitive: false,
);

final RegExp _authorBaseTagPattern = RegExp(
  r'<base\b[^>]*>',
  caseSensitive: false,
);

final RegExp _headOpenTagPattern = RegExp(
  r'<head\b[^>]*>',
  caseSensitive: false,
);

final RegExp _htmlOpenTagPattern = RegExp(
  r'<html\b[^>]*>',
  caseSensitive: false,
);

String _escapeHtmlAttr(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// 静态 HTML 沙箱注入器：
/// 1. 清除作者 HTML 内任何企图篡改策略的 `<meta http-equiv="Content-Security-Policy">` / `refresh` / `<base>`；
/// 2. 在 `<head>` 首位强注入权威 CSP 策略，彻底封死外网请求与本地文件逃逸；
/// 3. 注入当前 `VelaTheme` 的 CSS 变量表（`--vela-bg / --vela-paper / --vela-ink / --vela-accent / --vela-gold` 等）；
/// 4. 注入不可篡改的 `window.Velaria` JS SDK 垫片并拦截危险跳转；
/// 5. 当 [enableDispatchApi] 为 true（开放界面扩展包模式）时，追加 `window.Velaria.dispatch(request)` Promise 双向异步桥。
String buildSandboxedCardHtml({
  required String rawHtml,
  required VelaTheme theme,
  Map<String, Object?> initialState = const <String, Object?>{},
  VelariaStoryBridge? story,
  String assetBaseUrl = 'velaria-asset://asset/',
  String? remoteBaseUrl,
  bool enableDispatchApi = false,
  bool fixedHeight = false,
}) {
  final stripped = rawHtml
      .replaceAll(_authorCspMetaPattern, '')
      .replaceAll(_authorRefreshMetaPattern, '')
      .replaceAll(_authorBaseTagPattern, '');

  final csp = buildVelariaCardCspHeader(includeFrameAncestors: false);
  final cssVars = buildVelariaThemeCssVars(theme);
  final cssDeclarations = cssVars.entries
      .map((e) => '  ${e.key}: ${e.value};')
      .join('\n');

  final initialStory = enableDispatchApi ? null : story?.snapshot;
  final stateJson = encodeSafeInlineJson(jsonEncode(initialState));
  final themeJson = encodeSafeInlineJson(<String, Object?>{
    'kind': theme.kind.name,
    'brightness': theme.isDark ? 'dark' : 'light',
    'vars': cssVars,
  });
  final assetPrefixJson = encodeSafeInlineJson(assetBaseUrl);
  final normalizedRemoteBaseUrl =
      enableDispatchApi || remoteBaseUrl == null
      ? ''
      : remoteBaseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  final remoteBaseUrlJson = encodeSafeInlineJson(normalizedRemoteBaseUrl);
  final dispatchShimSetup = enableDispatchApi
      ? '''
  var _pendingDispatch = Object.create(null);
  var _dispatchSeq = 0;

  window.__velariaResolveDispatch = function(id, ok, payload) {
    var entry = _pendingDispatch[id];
    if (!entry) return;
    delete _pendingDispatch[id];
    if (ok) {
      entry.resolve(payload);
    } else {
      entry.reject(new Error(typeof payload === 'string' ? payload : String(payload)));
    }
  };

  window.__velariaRejectPendingDispatch = function(reason) {
    var msg = typeof reason === 'string' && reason ? reason : '会话分支已切换，操作已取消';
    var keys = Object.keys(_pendingDispatch);
    for (var i = 0; i < keys.length; i++) {
      var entry = _pendingDispatch[keys[i]];
      delete _pendingDispatch[keys[i]];
      try { entry.reject(new Error(msg)); } catch (_) {}
    }
  };
'''
      : '''
  var _remoteBaseUrl = $remoteBaseUrlJson;
  var _pendingScenario = Object.create(null);
  var _scenarioSeq = 0;

  window.__velariaResolveScenario = function(id, ok, payload) {
    var entry = _pendingScenario[id];
    if (!entry) return;
    delete _pendingScenario[id];
    if (ok) {
      entry.resolve(payload);
    } else {
      entry.reject(new Error(typeof payload === 'string' ? payload : String(payload)));
    }
  };

  window.__velariaRejectPendingScenario = function(reason) {
    var msg = typeof reason === 'string' && reason ? reason : '会话分支已切换，操作已取消';
    var keys = Object.keys(_pendingScenario);
    for (var i = 0; i < keys.length; i++) {
      var entry = _pendingScenario[keys[i]];
      delete _pendingScenario[keys[i]];
      try { entry.reject(new Error(msg)); } catch (_) {}
    }
  };

  function _assertJsonValue(value, path, seen) {
    if (value === undefined) {
      throw new Error(path + ' 不能为 undefined（如需删除请显式传入 null 或调用 state.delete）');
    }
    if (value === null || typeof value === 'boolean' || typeof value === 'string') {
      return;
    }
    if (typeof value === 'number') {
      if (!isFinite(value)) {
        throw new Error(path + ' 不能包含 NaN 或 Infinity');
      }
      return;
    }
    if (typeof value === 'function') {
      throw new Error(path + ' 不能包含函数');
    }
    if (typeof value === 'symbol') {
      throw new Error(path + ' 不能包含 Symbol');
    }
    if (typeof value === 'bigint') {
      throw new Error(path + ' 不能包含 BigInt');
    }
    if (typeof value !== 'object') {
      throw new Error(path + ' 包含不支持的值类型');
    }
    seen = seen || [];
    if (seen.indexOf(value) !== -1) {
      throw new Error(path + ' 不能包含循环引用');
    }
    seen.push(value);
    try {
      if (Array.isArray(value)) {
        for (var i = 0; i < value.length; i++) {
          if (!(i in value)) {
            throw new Error(path + '[' + i + '] 不能包含空洞或 undefined');
          }
          _assertJsonValue(value[i], path + '[' + i + ']', seen);
        }
        return;
      }
      var proto = Object.getPrototypeOf(value);
      if (proto !== Object.prototype && proto !== null) {
        throw new Error(path + ' 必须为普通 JSON 对象或数组');
      }
      if (typeof Object.getOwnPropertySymbols === 'function' && Object.getOwnPropertySymbols(value).length > 0) {
        throw new Error(path + ' 不能包含 Symbol 键');
      }
      var keys = Object.keys(value);
      for (var j = 0; j < keys.length; j++) {
        _assertJsonValue(value[keys[j]], path + '.' + keys[j], seen);
      }
    } finally {
      seen.pop();
    }
  }

  function _isPlainObject(v) {
    if (!v || typeof v !== 'object' || Array.isArray(v)) return false;
    var proto = Object.getPrototypeOf(v);
    return proto === Object.prototype || proto === null;
  }

  function _validateScenarioKvPatch(kvPatch) {
    if (kvPatch === undefined || kvPatch === null) return;
    if (Array.isArray(kvPatch)) {
      for (var i = 0; i < kvPatch.length; i++) {
        var item = kvPatch[i];
        if (!_isPlainObject(item)) {
          throw new Error('kvPatch[' + i + '] 必须为包含 key 与 value 的普通对象');
        }
        if (typeof Object.getOwnPropertySymbols === 'function' && Object.getOwnPropertySymbols(item).length > 0) {
          throw new Error('kvPatch[' + i + '] 不能包含 Symbol 键');
        }
        var itemKeys = Object.keys(item);
        for (var k = 0; k < itemKeys.length; k++) {
          if (itemKeys[k] !== 'key' && itemKeys[k] !== 'value') {
            throw new Error('kvPatch[' + i + '] 包含未知字段：' + itemKeys[k]);
          }
        }
        if (typeof item.key !== 'string' || !item.key.trim()) {
          throw new Error('kvPatch[' + i + '] 缺少有效的字符串 key');
        }
        if (!Object.prototype.hasOwnProperty.call(item, 'value')) {
          throw new Error('kvPatch[' + i + '] 缺少必填字段 value（如需删除请显式传入 null）');
        }
        _assertJsonValue(item.value, 'kvPatch[' + i + '].value');
      }
      return;
    }
    if (_isPlainObject(kvPatch)) {
      if (typeof Object.getOwnPropertySymbols === 'function' && Object.getOwnPropertySymbols(kvPatch).length > 0) {
        throw new Error('kvPatch 不能包含 Symbol 键');
      }
      var mapKeys = Object.keys(kvPatch);
      for (var m = 0; m < mapKeys.length; m++) {
        var key = mapKeys[m];
        if (!key.trim()) {
          throw new Error('kvPatch 键不能为空');
        }
        _assertJsonValue(kvPatch[key], 'kvPatch.' + key);
      }
      return;
    }
    throw new Error('kvPatch 必须为数组或普通键值对象');
  }

  function _validateScenarioOpts(opts, allowedKeys, label) {
    if (!_isPlainObject(opts)) {
      throw new Error(label + ' 参数必须为普通对象');
    }
    if (typeof Object.getOwnPropertySymbols === 'function' && Object.getOwnPropertySymbols(opts).length > 0) {
      throw new Error(label + ' 不能包含 Symbol 键');
    }
    var keys = Object.keys(opts);
    for (var i = 0; i < keys.length; i++) {
      if (allowedKeys.indexOf(keys[i]) === -1) {
        throw new Error(label + ' 包含未知字段：' + keys[i]);
      }
    }
    if (opts.patch !== undefined && opts.patch !== null) {
      if (!_isPlainObject(opts.patch)) {
        throw new Error('patch 必须为普通对象');
      }
      _assertJsonValue(opts.patch, 'patch');
    }
    if (Object.prototype.hasOwnProperty.call(opts, 'skipReply') && opts.skipReply !== undefined) {
      if (typeof opts.skipReply !== 'boolean') {
        throw new Error('skipReply 必须为布尔值');
      }
    }
    if (Object.prototype.hasOwnProperty.call(opts, 'outcomeBrief') && opts.outcomeBrief !== undefined && opts.outcomeBrief !== null) {
      if (typeof opts.outcomeBrief !== 'string') {
        throw new Error('outcomeBrief 必须为字符串');
      }
    }
    _validateScenarioKvPatch(opts.kvPatch);
  }

  function _scenarioCall(method, params) {
    return new Promise(function(resolve, reject) {
      var id = 'sc_' + (++_scenarioSeq);
      _pendingScenario[id] = { resolve: resolve, reject: reject };
      if (!_postToHost({ type: 'scenarioCall', id: id, method: method, params: params || {} })) {
        delete _pendingScenario[id];
        reject(new Error('Velaria 剧本桥不可用'));
      }
    });
  }
''';
  final dispatchApiEntry = enableDispatchApi
      ? '''
    get pluginId() { return _state.pluginId; },
    kv: Object.freeze({
      get: function(key, sessionId) {
        return window.Velaria.dispatch({type:'query', query:{
          type:'get_plugin_kv', pluginId:_state.pluginId, key:key, sessionId:sessionId
        }});
      },
      list: function(sessionId) {
        return window.Velaria.dispatch({type:'query', query:{
          type:'list_plugin_kv', pluginId:_state.pluginId, sessionId:sessionId
        }});
      },
      set: function(key, value, sessionId) {
        return window.Velaria.dispatch({type:'command', command:{
          type:'put_plugin_kv', pluginId:_state.pluginId, key:key, value:value, sessionId:sessionId
        }});
      },
      delete: function(key, sessionId) {
        return window.Velaria.dispatch({type:'command', command:{
          type:'delete_plugin_kv', pluginId:_state.pluginId, key:key, sessionId:sessionId
        }});
      }
    }),
    requestUrl: function(options) {
      if (!options || typeof options.url !== 'string') return Promise.reject(new Error('缺少 URL'));
      return window.Velaria.dispatch({type:'command', command:{
        type:'request_url', url:options.url, method:options.method,
        headers:options.headers || {}, body:options.body, timeoutMs:options.timeoutMs
      }});
    },
    dispatch: function(request) {
      return new Promise(function(resolve, reject) {
        if (!request || typeof request !== 'object' || Array.isArray(request)) {
          reject(new Error('dispatch request must be an object'));
          return;
        }
        var id = 'req_' + (++_dispatchSeq);
        _pendingDispatch[id] = { resolve: resolve, reject: reject };
        if (!_postToHost({ type: 'dispatch', id: id, request: request })) {
          delete _pendingDispatch[id];
          reject(new Error('Velaria host bridge unavailable'));
        }
      });
    },
'''
      : '''
    remoteAssetUrl: function(relPath) {
      if (!_remoteBaseUrl || typeof relPath !== 'string') return null;
      var trimmed = relPath.trim();
      if (!trimmed || Array.from(trimmed).length > 256) return null;
      if (trimmed.charAt(0) === '/' || trimmed.indexOf('\\\\') !== -1 ||
          trimmed.indexOf('?') !== -1 || trimmed.indexOf('#') !== -1) {
        return null;
      }
      if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(trimmed)) return null;
      for (var c = 0; c < trimmed.length; c++) {
        var code = trimmed.charCodeAt(c);
        if (code <= 0x1F || (code >= 0x7F && code <= 0x9F)) return null;
      }
      var parts = trimmed.split('/');
      var encoded = [];
      for (var i = 0; i < parts.length; i++) {
        var seg = parts[i];
        if (!seg || seg === '.' || seg === '..') return null;
        encoded.push(encodeURIComponent(seg));
      }
      if (!encoded.length) return null;
      var joined = encoded.join('/');
      if (joined.length > 2304) return null;
      return _remoteBaseUrl + '/' + joined;
    },
    data: Object.freeze({
      list: function() {
        var map = _state && _state.dataAssets && typeof _state.dataAssets === 'object' ? _state.dataAssets : {};
        return Object.keys(map);
      },
      get: function(name) {
        if (typeof name !== 'string' || !name) return Promise.resolve(null);
        var map = _state && _state.dataAssets && typeof _state.dataAssets === 'object' ? _state.dataAssets : null;
        if (!map || !Object.prototype.hasOwnProperty.call(map, name)) {
          return Promise.resolve(null);
        }
        var assetId = map[name];
        var url = api.assetUrl(assetId);
        if (!url) return Promise.resolve(null);
        if (typeof fetch === 'function' && url.indexOf('velaria-asset://') !== 0) {
          return fetch(url).then(function(res) {
            if (!res.ok) return null;
            return res.json();
          }).catch(function() {
            return _scenarioCall('data.get', { name: name });
          });
        }
        return _scenarioCall('data.get', { name: name });
      }
    }),
    state: Object.freeze({
      list: function() {
        return _scenarioCall('state.list', {});
      },
      get: function(key) {
        if (typeof key !== 'string' || !key) return Promise.resolve(null);
        return _scenarioCall('state.get', { key: key });
      },
      set: function(key, value) {
        if (typeof key !== 'string' || !key.trim()) {
          return Promise.reject(new Error('状态键不能为空'));
        }
        if (arguments.length < 2) {
          return Promise.reject(new Error('value 不能为 undefined（如需删除请显式传入 null 或调用 state.delete）'));
        }
        try {
          _assertJsonValue(value, 'value');
        } catch (err) {
          return Promise.reject(err);
        }
        return _scenarioCall('state.set', { key: key, value: value }).then(function() { return undefined; });
      },
      delete: function(key) {
        if (typeof key !== 'string' || !key.trim()) {
          return Promise.reject(new Error('状态键不能为空'));
        }
        return _scenarioCall('state.delete', { key: key }).then(function() { return undefined; });
      }
    }),
    commitState: function(opts) {
      if (opts != null && (typeof opts !== 'object' || Array.isArray(opts))) {
        return Promise.reject(new Error('commitState 参数必须为对象'));
      }
      var normalized = opts || {};
      try {
        _validateScenarioOpts(normalized, ['patch', 'kvPatch'], 'commitState');
      } catch (err) {
        return Promise.reject(err);
      }
      return _scenarioCall('commitState', normalized);
    },
    commitAndSend: function(opts) {
      if (!opts || typeof opts !== 'object' || Array.isArray(opts)) {
        return Promise.reject(new Error('commitAndSend 参数必须为对象'));
      }
      var text = typeof opts.text === 'string' ? opts.text.trim() : '';
      if (!text) {
        return Promise.reject(new Error('行动内容不能为空'));
      }
      try {
        _validateScenarioOpts(opts, ['text', 'patch', 'kvPatch', 'outcomeBrief', 'skipReply'], 'commitAndSend');
      } catch (err) {
        return Promise.reject(err);
      }
      return _scenarioCall('commitAndSend', opts);
    },
    requestExpand: function(tab) {
      var normalizedTab = null;
      if (tab !== undefined && tab !== null) {
        if (typeof tab !== 'string') {
          return Promise.resolve({ ok: false, error: 'tab 必须为字符串' });
        }
        var trimmed = tab.trim();
        if (!trimmed || trimmed.length > 64) {
          return Promise.resolve({ ok: false, error: 'tab 需为 1–64 字符的非空字符串' });
        }
        normalizedTab = trimmed;
      }
      return _scenarioCall('requestExpand', { tab: normalizedTab }).catch(function(err) {
        return { ok: false, error: err && err.message ? err.message : String(err) };
      });
    },
''';

  final injectedHead =
      '''
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="${_escapeHtmlAttr(csp)}">
<style id="velaria-theme-vars">
:root {
$cssDeclarations
}
html, body {
  background: ${initialStory?['viewMode'] == 'immersive' ? '#090d19' : 'var(--vela-bg)'};
  color: ${initialStory?['viewMode'] == 'immersive' ? '#f0e8d8' : 'var(--vela-ink)'};
  margin: 0;
  padding: 0;
  height: auto;
  min-height: 0;
}
</style>
<script id="velaria-bridge-shim">
(function() {
  'use strict';
  ['RTCPeerConnection','webkitRTCPeerConnection','mozRTCPeerConnection','localStorage','sessionStorage','indexedDB'].forEach(function(key) {
    try { Object.defineProperty(window,key,{value:undefined,configurable:false,writable:false}); } catch (_) {}
  });
  var _state = JSON.parse($stateJson);
  var _theme = $themeJson;
  var _assetPrefix = $assetPrefixJson;
  var _listeners = [];
  var _safeAssetRe = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\$/;
$dispatchShimSetup
  function _clone(obj) {
    try { return JSON.parse(JSON.stringify(obj)); } catch (_) { return {}; }
  }

  function _postToHost(payload) {
    var raw = JSON.stringify(payload);
    if (typeof window.__velariaHostPostMessage === 'function') {
      window.__velariaHostPostMessage(raw);
      return true;
    } else if (window.VelariaHost && typeof window.VelariaHost.postMessage === 'function') {
      window.VelariaHost.postMessage(raw);
      return true;
    } else if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.velaria) {
      window.webkit.messageHandlers.velaria.postMessage(raw);
      return true;
    } else if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function') {
      window.chrome.webview.postMessage(raw);
      return true;
    }
    return false;
  }

  window.__velariaDispatchState = function(nextState) {
    _state = nextState && typeof nextState === 'object' ? _clone(nextState) : {};
    for (var i = 0; i < _listeners.length; i++) {
      try { _listeners[i](_clone(_state)); } catch (_) {}
    }
    if (${!fixedHeight}) {
      _scheduleReportHeight(true);
    }
  };

  window.__velariaUpdateTheme = function(nextTheme) {
    if (!nextTheme || typeof nextTheme !== 'object') return;
    _theme = _clone(nextTheme);
    if (_theme.vars && document.documentElement) {
      var keys = Object.keys(_theme.vars);
      for (var i = 0; i < keys.length; i++) {
        document.documentElement.style.setProperty(keys[i], String(_theme.vars[keys[i]]));
      }
    }
  };

  function _measureContentHeight() {
    var body = document.body;
    if (!body) return 0;
    var bodyRect = body.getBoundingClientRect ? body.getBoundingClientRect() : null;
    var bodyTop = bodyRect ? bodyRect.top : 0;
    var children = body.children;
    var childMax = 0;
    for (var i = 0; i < children.length; i++) {
      var el = children[i];
      if (!el || !el.getBoundingClientRect) continue;
      var rect = el.getBoundingClientRect();
      if (rect.height > 0 || rect.width > 0) {
        var mb = 0;
        if (window.getComputedStyle) {
          var parsedMb = parseFloat(window.getComputedStyle(el).marginBottom);
          if (isFinite(parsedMb) && parsedMb > 0) mb = parsedMb;
        }
        var bottom = rect.bottom - bodyTop + mb;
        if (bottom > childMax) childMax = bottom;
      }
    }
    if (childMax > 0) {
      var pb = 0;
      if (window.getComputedStyle) {
        var parsedPb = parseFloat(window.getComputedStyle(body).paddingBottom);
        if (isFinite(parsedPb) && parsedPb > 0) pb = parsedPb;
      }
      return Math.ceil(childMax + pb);
    }
    return Math.ceil(body.offsetHeight || 0);
  }

  window.__velariaMeasureHeight = _measureContentHeight;

  var _lastReportedHeight = -1;
  var _resizeTimer = null;
  var _forceNextHeightReport = false;

  function _reportHeight() {
    var h = _measureContentHeight();
    if (!isFinite(h) || h <= 0) return;
    var force = _forceNextHeightReport;
    _forceNextHeightReport = false;
    if (!force && _lastReportedHeight >= 0 && Math.abs(h - _lastReportedHeight) < 2) {
      return;
    }
    if (_postToHost({ type: '__velariaResize', height: h })) {
      _lastReportedHeight = h;
    }
  }

  function _scheduleReportHeight(force) {
    if (force) _forceNextHeightReport = true;
    if (_resizeTimer !== null) {
      clearTimeout(_resizeTimer);
    }
    _resizeTimer = setTimeout(function() {
      _resizeTimer = null;
      _reportHeight();
    }, 60);
  }

  function _attachHeightObservers() {
    var body = document.body;
    if (!body) return;
    if (typeof ResizeObserver === 'function') {
      try {
        var ro = new ResizeObserver(function() {
          _scheduleReportHeight();
        });
        ro.observe(body);
      } catch (_) {}
    }
    if (typeof MutationObserver === 'function') {
      try {
        var mo = new MutationObserver(function() {
          _scheduleReportHeight();
        });
        mo.observe(body, {
          childList: true,
          subtree: true,
          attributes: true,
          characterData: true
        });
      } catch (_) {}
    }
    _reportHeight();
  }

  if (${!fixedHeight}) {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', _attachHeightObservers);
    } else {
      _attachHeightObservers();
    }
    window.addEventListener('load', _reportHeight);
  }

  // 封锁外部弹窗与危险外链跳转
  try {
    window.open = function() { return null; };
  } catch (_) {}
  document.addEventListener('click', function(evt) {
    var node = evt.target;
    while (node && node.tagName !== 'A') {
      node = node.parentElement;
    }
    if (!node) return;
    var href = node.getAttribute('href') || '';
    if (href && href.charAt(0) !== '#') {
      evt.preventDefault();
      evt.stopPropagation();
    }
  }, true);

  var api = {
    getState: function() {
      return _clone(_state);
    },
    onStateChange: function(cb) {
      if (typeof cb !== 'function') return function() {};
      _listeners.push(cb);
      return function() {
        var idx = _listeners.indexOf(cb);
        if (idx >= 0) _listeners.splice(idx, 1);
      };
    },
    fillDraft: function(text) {
      if (typeof text !== 'string' || !text.trim()) return;
      return _postToHost({ type: 'fillDraft', text: text.trim() });
    },
    sendAction: function(text) {
      if (typeof text !== 'string') return;
      var trimmed = text.trim();
      if (!trimmed) return;
      return _postToHost({ type: 'sendAction', text: trimmed });
    },
    assetUrl: function(assetId) {
      if (typeof assetId !== 'string') return '';
      var trimmed = assetId.trim();
      if (!trimmed || trimmed.indexOf('..') !== -1 || !_safeAssetRe.test(trimmed)) {
        return '';
      }
      return _assetPrefix + encodeURIComponent(trimmed);
    },
$dispatchApiEntry    get theme() {
      return _clone(_theme);
    }
  };

${initialStory == null ? '' : _storyShim(initialStory)}
  Object.defineProperty(window, 'Velaria', {
    value: Object.freeze(api),
    writable: false,
    configurable: false
  });
})();
</script>
''';

  final preTagCheck = RegExp(
    r'<(?:script|link|img|iframe|object|embed|style)\b',
    caseSensitive: false,
  );

  final headMatch = _headOpenTagPattern.firstMatch(stripped);
  if (headMatch != null &&
      !preTagCheck.hasMatch(stripped.substring(0, headMatch.start))) {
    return stripped.replaceRange(
      headMatch.end,
      headMatch.end,
      '\n$injectedHead',
    );
  }

  final htmlMatch = _htmlOpenTagPattern.firstMatch(stripped);
  if (htmlMatch != null &&
      !preTagCheck.hasMatch(stripped.substring(0, htmlMatch.start))) {
    return stripped.replaceRange(
      htmlMatch.end,
      htmlMatch.end,
      '\n<head>\n$injectedHead</head>',
    );
  }

  return '''<!DOCTYPE html>
<html>
<head>
$injectedHead</head>
<body>
$stripped
</body>
</html>''';
}

/// 传递给平台真实 WebView 渲染回调的完整沙箱配置包（Wave 4 / Wave 6B 零摩擦接入点）。
@immutable
class VelariaSandboxedWebViewConfig {
  const VelariaSandboxedWebViewConfig({
    this._sandboxedHtml,
    required this.cspHeader,
    required this.bridge,
    required this.theme,
    required this.onBridgeMessage,
    required this.isUrlAllowed,
    this.onAsyncBridgeMessage,
    this.enableDispatchApi = false,
    this.hasRemoteMediaOrigins = false,
    this.remoteMediaReader,
    this.safeMode = false,
    this.rawHtml = '',
    this.previewBuilder,
    this.fixedHeight = false,
    this.minHeight,
    this.maxHeight,
    this.initialHeight,
  });

  final String? _sandboxedHtml;
  String get sandboxedHtml =>
      _sandboxedHtml ?? htmlFor('velaria-asset://asset/');
  final String cspHeader;
  final VelariaCardBridgeContract bridge;
  final VelaTheme theme;
  final bool Function(String rawJson) onBridgeMessage;
  final Future<String?> Function(String rawJson)? onAsyncBridgeMessage;
  final bool Function(Uri uri) isUrlAllowed;
  final bool enableDispatchApi;
  final bool hasRemoteMediaOrigins;
  final RemoteMediaReader? remoteMediaReader;
  final bool safeMode;
  final String rawHtml;
  final WidgetBuilder? previewBuilder;
  final bool fixedHeight;
  final double? minHeight;
  final double? maxHeight;
  final double? initialHeight;

  /// 单一真相源：仅在非扩展、非安全模式、声明了外部图床且存在读取器时开放远程媒体。
  RemoteMediaReader? get effectiveRemoteMediaReader =>
      !enableDispatchApi && !safeMode && hasRemoteMediaOrigins
      ? (remoteMediaReader ?? bridge.remoteMediaReader)
      : null;

  bool get remoteMediaEnabled => effectiveRemoteMediaReader != null;
  VelariaStoryBridge? get story =>
      enableDispatchApi || safeMode || bridge.sessionId == null
      ? null
      : bridge.story;
  bool get immersive =>
      story != null &&
      bridge.stateListenable.value['presentation'] == 'immersive';
  Color get background => immersive ? kImmersiveCanvas : theme.canvas;

  String htmlFor(String assetBaseUrl, {String? remoteBaseUrl}) =>
      rawHtml.isEmpty && _sandboxedHtml != null
      ? _sandboxedHtml
      : buildSandboxedCardHtml(
          rawHtml: rawHtml,
          theme: theme,
          initialState: bridge.getState(),
          story: story,
          assetBaseUrl: assetBaseUrl,
          remoteBaseUrl: remoteMediaEnabled ? remoteBaseUrl : null,
          enableDispatchApi: enableDispatchApi,
          fixedHeight: fixedHeight,
        );
}

typedef VelariaWebViewBuilder = Widget Function(
  BuildContext context,
  VelariaSandboxedWebViewConfig config,
);

/// B 层沙箱微前端 & 开放界面扩展包宿主组件：
/// - 若提供 `platformWebViewBuilder`，直接挂载真实平台 WebView（附带CSP、剧本桥或插件 `dispatch` 异步桥）；
/// - 无平台 WebView 或桌面/测试降级环境下，呈现暖绒纸页/暗场剧幕风格的结构化安全预览、事件回放与扩展 `dispatch` 试跑面板。
class MicroFrontendCardHost extends StatefulWidget {
  const MicroFrontendCardHost({
    super.key,
    required this.htmlSource,
    required this.bridge,
    this.title,
    this.description,
    this.slotBadgeLabel,
    this.height,
    this.minHeight,
    this.maxHeight,
    this.initialHeight,
    this.platformWebViewBuilder,
    this.previewActions = const <String>[],
    this.enableDispatchApi = false,
    this.hasRemoteMediaOrigins,
    this.remoteMediaReader,
    this.safeMode = false,
    this.sampleDispatchRequest,
    this.sampleDispatchLabel,
  });

  final String htmlSource;
  final VelariaCardBridgeContract bridge;
  final String? title;
  final String? description;
  final String? slotBadgeLabel;
  final double? height;
  final double? minHeight;
  final double? maxHeight;
  final double? initialHeight;
  final VelariaWebViewBuilder? platformWebViewBuilder;
  final List<String> previewActions;
  final bool enableDispatchApi;
  final bool? hasRemoteMediaOrigins;
  final RemoteMediaReader? remoteMediaReader;
  final bool safeMode;
  final Map<String, Object?>? sampleDispatchRequest;
  final String? sampleDispatchLabel;

  @override
  State<MicroFrontendCardHost> createState() => _MicroFrontendCardHostState();
}

class _MicroFrontendCardHostState extends State<MicroFrontendCardHost> {
  void _triggerPreviewAction(String text) {
    widget.bridge.sendAction(text);
  }

  Future<void> _runSampleDispatch() async {
    final req =
        widget.sampleDispatchRequest ??
        const <String, Object?>{
          'type': 'query',
          'query': <String, Object?>{'type': 'list_sessions'},
        };
    try {
      await widget.bridge.dispatchRequest(req);
    } catch (_) {
      // 错误已记录在 lastDispatchListenable 中由界面温和展示
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    if (widget.platformWebViewBuilder != null) {
      final config = VelariaSandboxedWebViewConfig(
        cspHeader: buildVelariaCardCspHeader(includeFrameAncestors: true),
        bridge: widget.bridge,
        theme: theme,
        onBridgeMessage: widget.bridge.handleBridgeMessage,
        onAsyncBridgeMessage: (raw) => widget.bridge.handleAsyncBridgeMessage(
          raw,
          allowDispatch: widget.enableDispatchApi,
        ),
        fixedHeight: widget.height != null,
        minHeight: widget.minHeight,
        maxHeight: widget.maxHeight,
        initialHeight: widget.initialHeight,
        isUrlAllowed: isVelariaAllowedCardUrl,
        enableDispatchApi: widget.enableDispatchApi,
        hasRemoteMediaOrigins:
            widget.hasRemoteMediaOrigins ?? widget.bridge.hasRemoteMediaOrigins,
        remoteMediaReader: widget.remoteMediaReader,
        safeMode: widget.safeMode,
        rawHtml: widget.htmlSource,
        previewBuilder: _buildPreview,
      );
      if (config.immersive) {
        return SizedBox(
          key: const Key('vela_micro_frontend_webview_slot'),
          height: widget.height,
          width: double.infinity,
          child: widget.platformWebViewBuilder!(context, config),
        );
      }
      Widget webView = ClipRRect(
        key: const Key('vela_micro_frontend_webview_slot'),
        borderRadius: VelaRadius.lgAll,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: VelaRadius.lgAll,
            border: Border.all(color: theme.border),
          ),
          child: widget.platformWebViewBuilder!(context, config),
        ),
      );
      if (widget.height != null) {
        webView = SizedBox(height: widget.height, child: webView);
      }
      return webView;
    }

    return _buildPreview(context);
  }

  Widget _buildPreview(BuildContext context) {
    final theme = VelaTheme.of(context);
    final cssVars = widget.bridge.themeCssVars(theme);
    final swatches = <(String, Color)>[
      ('--vela-bg', theme.canvas),
      ('--vela-paper', theme.surface),
      ('--vela-ink', theme.ink),
      ('--vela-accent', theme.terracotta),
      ('--vela-gold', theme.teaGold),
    ];

    Widget preview = VelaPaperCard(
      key: const Key('vela_micro_frontend_preview'),
      padding: const EdgeInsets.all(15),
      borderRadius: VelaRadius.lg,
      child: ValueListenableBuilder<Map<String, Object?>>(
        valueListenable: widget.bridge.stateListenable,
        builder: (context, stateMap, _) {
          return ValueListenableBuilder<String?>(
            valueListenable: widget.bridge.lastActionListenable,
            builder: (context, lastAction, _) {
              return ValueListenableBuilder<ExtensionDispatchRecord?>(
                valueListenable: widget.bridge.lastDispatchListenable,
                builder: (context, lastDispatch, _) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            widget.enableDispatchApi
                                ? Icons.extension_outlined
                                : Icons.widgets_outlined,
                            size: 16,
                            color: theme.teaGold,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.title ?? VelaL10n.game.interactiveCard,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VelaTypography.editorialTitle(
                                fontSize: 15,
                                color: theme.ink,
                              ),
                            ),
                          ),
                          if (widget.slotBadgeLabel != null) ...<Widget>[
                            VelaStatusBadge(
                              label: widget.slotBadgeLabel!,
                              tone: VelaBadgeTone.entity,
                            ),
                            const SizedBox(width: 6),
                          ],
                          VelaStatusBadge(
                            key: const Key('vela_micro_frontend_csp_badge'),
                            label: VelaL10n.game.sandboxIsolated,
                            icon: Icons.verified_user_outlined,
                            tone: VelaBadgeTone.gold,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (widget.description != null &&
                          widget.description!.trim().isNotEmpty) ...<Widget>[
                        Text(
                          widget.description!.trim(),
                          style: VelaTypography.ui(
                            fontSize: 12,
                            color: theme.inkSoft,
                          ),
                        ),
                        if (widget.enableDispatchApi) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            '当前为沙箱预览模式（尚未挂载 WebView 运行时），可直接试跑 dispatch 查询验证协议。',
                            style: VelaTypography.ui(
                              fontSize: 11.5,
                              color: theme.inkFaint,
                            ),
                          ),
                        ],
                      ] else
                        Text(
                          widget.enableDispatchApi
                              ? '当前为沙箱预览模式（尚未挂载 WebView 运行时），可直接试跑 dispatch 查询验证协议。'
                              : '当前剧本包含自定义互动面板，已同步最新局内状态。',
                          style: VelaTypography.ui(
                            fontSize: 12,
                            color: theme.inkSoft,
                          ),
                        ),
                      if (widget.enableDispatchApi) ...<Widget>[
                        const SizedBox(height: 12),
                        // 开发者扩展槽保留主题 CSS 变量映射色票预览
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: swatches.map((entry) {
                            return DecoratedBox(
                              decoration: BoxDecoration(
                                color: theme.surfaceAlt.withValues(alpha: 0.65),
                                borderRadius: VelaRadius.pillAll,
                                border: Border.all(color: theme.border),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3.5,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Container(
                                      width: 9,
                                      height: 9,
                                      decoration: BoxDecoration(
                                        color: entry.$2,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: theme.borderStrong,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '${entry.$1}: ${cssVars[entry.$1] ?? ''}',
                                      style: VelaTypography.mono(
                                        fontSize: 10.5,
                                        color: theme.inkSoft,
                                        height: 1.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(growable: false),
                        ),
                      ],
                      const SizedBox(height: 12),
                      // 实时状态镜像
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.surfaceAlt.withValues(alpha: 0.55),
                          borderRadius: VelaRadius.mdAll,
                          border: Border.all(color: theme.border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(11),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                VelaL10n.game.liveState,
                                style: VelaTypography.ui(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: theme.inkSoft,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Builder(
                                builder: (context) {
                                  final scalarEntries = stateMap.entries
                                      .where(
                                        (e) =>
                                            e.value != null &&
                                            e.value is! List &&
                                            e.value is! Map,
                                      )
                                      .toList(growable: false);
                                  if (scalarEntries.isEmpty) {
                                    return Text(
                                      VelaL10n.common.empty,
                                      style: VelaTypography.ui(
                                        fontSize: 12,
                                        color: theme.inkFaint,
                                      ),
                                    );
                                  }
                                  return Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: scalarEntries
                                        .map(
                                          (e) => VelaStatusBadge(
                                            label: '${e.key}: ${e.value}',
                                            tone: VelaBadgeTone.entity,
                                          ),
                                        )
                                        .toList(growable: false),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (widget.enableDispatchApi) ...<Widget>[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            VelaPillButton(
                              key: const Key('vela_ext_run_dispatch_btn'),
                              label:
                                  widget.sampleDispatchLabel ??
                                  '试跑 dispatch 查询',
                              icon: Icons.play_arrow_rounded,
                              variant: VelaButtonVariant.gold,
                              size: VelaButtonSize.sm,
                              onPressed: lastDispatch?.isPending == true
                                  ? null
                                  : _runSampleDispatch,
                            ),
                            Text(
                              'HTML ${widget.htmlSource.length} 字符 · window.Velaria.dispatch 就绪',
                              style: VelaTypography.mono(
                                fontSize: 11,
                                color: theme.inkFaint,
                              ),
                            ),
                          ],
                        ),
                        if (lastDispatch != null) ...<Widget>[
                          const SizedBox(height: 10),
                          DecoratedBox(
                            key: const Key('vela_ext_dispatch_result'),
                            decoration: BoxDecoration(
                              color: theme.surfaceAlt.withValues(alpha: 0.7),
                              borderRadius: VelaRadius.mdAll,
                              border: Border.all(
                                color: lastDispatch.error != null
                                    ? theme.danger.withValues(alpha: 0.45)
                                    : theme.teaGoldBorder,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    lastDispatch.isPending
                                        ? 'dispatch 执行中…'
                                        : (lastDispatch.error != null
                                              ? 'dispatch 返回错误'
                                              : 'dispatch 返回结果'),
                                    style: VelaTypography.ui(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: lastDispatch.error != null
                                          ? theme.danger
                                          : theme.teaGold,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  SelectableText(
                                    lastDispatch.isPending
                                        ? '…'
                                        : lastDispatch.formattedResult,
                                    style: VelaTypography.mono(
                                      fontSize: 11,
                                      color: theme.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                      if (widget.previewActions.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: widget.previewActions.map((action) {
                            return VelaPillButton(
                              key: Key('vela_micro_action_$action'),
                              label: action,
                              icon: Icons.play_arrow_rounded,
                              variant: VelaButtonVariant.gold,
                              size: VelaButtonSize.sm,
                              onPressed: () => _triggerPreviewAction(action),
                            );
                          }).toList(growable: false),
                        ),
                      ],
                      if (lastAction != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          '${VelaL10n.game.lastAction}：$lastAction',
                          key: const Key('vela_micro_last_action'),
                          style: VelaTypography.ui(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: theme.teaGold,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );

    if (widget.height != null) {
      preview = SizedBox(
        height: widget.height,
        child: SingleChildScrollView(child: preview),
      );
    } else if (widget.maxHeight != null) {
      preview = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight!),
        child: SingleChildScrollView(child: preview),
      );
    }
    return preview;
  }
}
