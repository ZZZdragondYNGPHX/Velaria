import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../app/theme.dart';
import '../design/vela_controls.dart';
import '../widgets/engines/engines.dart';
import 'demo_art.dart';

export 'package:interactive_client/interactive_client.dart'
    show
        AssetInfo,
        CognitivePatch,
        StorageStats,
        StorageConsumer,
        RemoteMediaCacheStats,
        ResolvedRemoteMedia,
        AppSettings,
        Scenario,
        ScenarioUiAsset,
        ScenarioDataAsset,
        ScenarioScript,
        KvPatchItem,
        PluginKvEntry,
        WorldState,
        World,
        PlayerProfile,
        PlayerOverrideMode,
        ScenarioImportMode,
        ScenarioPackageMatch,
        ScenarioPackagePreview,
        PackageExportResult,
        ScenarioDraftResult,
        AssistTextMode,
        AssistTextResult,
        ScenarioHealthIssue,
        TrashItem,
        TrashKind,
        DiagnosticsSnapshot,
        ChangeLog,
        PluginGroup,
        PluginModelSlot,
        PluginPackagePreview,
        QuickActionKind,
        PluginUpdatePreview,
        LanSyncDirection,
        LanSyncHostStatus,
        LanSyncPeer,
        LanSyncSummary,
        ActiveTask,
        TaskKind,
        EventActiveTasksChanged,
        RequestUrlResponse,
        DirectorMode,
        StageBeat,
        ClockKind,
        ArcStage,
        StoryCue,
        ActiveArc,
        DirectedTrack,
        DirectorBackstage,
        DirectorChatTurn,
        DirectedProposal,
        DirectorConferResult,
        DirectorStateView,
        DirectorNote,
        AvoidanceAnchor,
        SettledTrackerKey,
        DirectorBrief,
        DirectorBriefPatch,
        DirectorPreviewResult;

export '../widgets/engines/story_passage_tile.dart' show FinishReasonKind;

// 与 SDK 同形的只读数据直接复用，避免重复映射字段与默认值。
typedef PassageCardVm = sdk.PassageCard;
typedef PluginSummaryVm = sdk.PluginGroup;
typedef PluginQuickActionVm = sdk.PluginQuickAction;
typedef QuickActionResultVm = sdk.QuickActionResult;
typedef QuickPhraseVm = sdk.QuickPhrase;

const maxQuickPhrases = 16;

/// 已收到受理回执，用户楼已经提交；若 [userReverted] 为 true，说明后端已安全撤销孤立用户楼。
class AcceptedMessageFailure implements Exception {
  const AcceptedMessageFailure(this.cause, {this.userReverted = false});
  final Object cause;
  final bool userReverted;
  @override
  String toString() => cause.toString();
}

/// 剥离包装异常，获取最底层原始错误。
Object unwrapVelariaError(Object error) {
  var current = error;
  while (current is AcceptedMessageFailure) {
    current = current.cause;
  }
  return current;
}

/// 从任意异常中提取结构化 [sdk.ApiError]（若存在）。
sdk.ApiError? extractApiError(Object error) {
  final unwrapped = unwrapVelariaError(error);
  if (unwrapped is sdk.ApiFailure) return unwrapped.error;
  if (unwrapped is sdk.ApiError) return unwrapped;
  return null;
}

String _formatRetryAfterSuffix(int? retryAfterMs) {
  if (retryAfterMs == null || retryAfterMs <= 0) return '';
  final secs = (retryAfterMs / 1000).ceil().clamp(1, 3600);
  return ' · 约 $secs 秒后重试';
}

bool _containsCjk(String text) => RegExp(r'[\u4e00-\u9fff]').hasMatch(text);

String _compactSingleLine(String text, {int maxChars = 72}) {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.length <= maxChars) return normalized;
  return '${normalized.substring(0, maxChars)}…';
}

String _mapEnglishFallback(String raw, {int? httpStatus, int? retryAfterMs}) {
  final lower = raw.toLowerCase();
  final statusPart = httpStatus != null ? ' ($httpStatus)' : '';
  final retryPart = _formatRetryAfterSuffix(retryAfterMs);
  if (lower.contains('rate limit') ||
      lower.contains('too many requests') ||
      httpStatus == 429) {
    return '请求受限${statusPart.isNotEmpty ? statusPart : ' (429)'}$retryPart';
  }
  if (lower.contains('quota') ||
      lower.contains('insufficient_quota') ||
      lower.contains('credit') ||
      lower.contains('balance') ||
      httpStatus == 402) {
    return '额度不足$statusPart$retryPart';
  }
  if (lower.contains('unauthorized') ||
      lower.contains('invalid api key') ||
      lower.contains('authentication') ||
      httpStatus == 401 ||
      httpStatus == 403) {
    return '鉴权失败$statusPart';
  }
  if (lower.contains('content_filter') ||
      lower.contains('content filter') ||
      lower.contains('safety')) {
    return '服务商拦截$statusPart';
  }
  if (lower.contains('timed out') ||
      lower.contains('timeout') ||
      httpStatus == 504) {
    return '响应超时$statusPart$retryPart';
  }
  if (lower.contains('service unavailable') ||
      lower.contains('bad gateway') ||
      lower.contains('overloaded') ||
      (httpStatus != null && httpStatus >= 500)) {
    return '服务暂不可用$statusPart$retryPart';
  }
  if (lower.contains('socket') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('network')) {
    return '网络连接异常$retryPart';
  }
  return '';
}

/// 将结构化 [sdk.ApiError] 统一格式化为简洁中文，保留状态码与重试等待提示。
String formatApiError(sdk.ApiError error) {
  final code = error.code.trim();
  final status = error.httpStatus;
  final statusPart = status != null ? ' ($status)' : '';
  final retryPart = _formatRetryAfterSuffix(error.retryAfterMs);
  final msg = error.message.trim();
  final lowerMsg = msg.toLowerCase();

  switch (code) {
    case 'provider.rate_limit':
      return '请求受限$statusPart$retryPart';
    case 'provider.quota':
      return '额度不足$statusPart$retryPart';
    case 'provider.auth':
      return '鉴权失败$statusPart';
    case 'provider.content_filter':
      return '服务商拦截$statusPart';
    case 'provider.uncertain':
      if (status == 504 ||
          msg.contains('超时') ||
          msg.contains('没有响应') ||
          lowerMsg.contains('timeout')) {
        return '响应超时$statusPart$retryPart';
      }
      if (status != null && status >= 500) {
        return '服务暂不可用 ($status)$retryPart';
      }
      if (msg.contains('连接中断') || lowerMsg.contains('connect')) {
        return '连接中断$statusPart$retryPart';
      }
      return '服务暂不可用$statusPart$retryPart';
    case 'provider.rejected':
      return '请求被拒绝$statusPart$retryPart';
    case 'provider.protocol':
      return '服务返回异常$statusPart';
    case 'model.missing':
      return msg.isNotEmpty ? _compactSingleLine(msg) : '尚未配置对话模型';
    case 'director.preview_stale':
      return '导演预审已过期';
    case 'job.cancelled':
      return '已停止生成';
  }

  if (msg.isNotEmpty) {
    if (_containsCjk(msg)) {
      final compact = _compactSingleLine(msg);
      final withStatus = (status != null && !compact.contains('$status'))
          ? '$compact ($status)'
          : compact;
      return '$withStatus$retryPart';
    }
    final mapped = _mapEnglishFallback(
      msg,
      httpStatus: status,
      retryAfterMs: error.retryAfterMs,
    );
    if (mapped.isNotEmpty) return mapped;
    return '${_compactSingleLine(msg, maxChars: 56)}$statusPart$retryPart';
  }
  if (status != null) {
    return '请求失败 ($status)$retryPart';
  }
  return '请求失败$retryPart';
}

/// 全局统一异常格式化：完整透传结构化 [sdk.ApiError] 信息并输出简洁中文。
String formatVelariaError(Object error) {
  final apiError = extractApiError(error);
  if (apiError != null) {
    return formatApiError(apiError);
  }
  final unwrapped = unwrapVelariaError(error);
  if (unwrapped is FormatException) {
    final msg = unwrapped.message.trim();
    return msg.isEmpty ? '数据格式异常' : _compactSingleLine(msg);
  }
  if (unwrapped is TimeoutException) {
    return '响应超时';
  }
  if (unwrapped is SocketException) {
    return '网络连接异常';
  }
  var raw = unwrapped.toString().trim();
  for (final prefix in const <String>[
    'Bad state: ',
    'Exception: ',
    'StateError: ',
    'ClientException: ',
    'FormatException: ',
  ]) {
    if (raw.startsWith(prefix)) {
      raw = raw.substring(prefix.length).trim();
    }
  }
  if (raw.isEmpty) return '请求未能完成';
  if (_containsCjk(raw)) {
    return _compactSingleLine(raw);
  }
  final mapped = _mapEnglishFallback(raw);
  if (mapped.isNotEmpty) return mapped;
  return _compactSingleLine(raw, maxChars: 60);
}

/// 当前应用版本号（与 `app/pubspec.yaml`、`Cargo.toml` 保持一致）。
const kVelariaAppVersion = '0.1.0';

/// 规范化版本号展示为 `vX.Y.Z`。
String formatAppVersionTag(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final stripped = (trimmed.startsWith('v') || trimmed.startsWith('V'))
      ? trimmed.substring(1)
      : trimmed;
  return 'v$stripped';
}

/// 仅放行不含凭据的 `https://` 链接，避免外部打开非安全协议。
bool isSafeHttpsUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

/// 从远端模型服务拉取到的单个模型选项。
@immutable
class ProviderModelOptionVm {
  const ProviderModelOptionVm({required this.id, this.label});

  final String id;
  final String? label;

  bool get hasDistinctLabel {
    final trimmed = label?.trim() ?? '';
    return trimmed.isNotEmpty && trimmed != id;
  }
}

/// GitHub Releases 应用更新检查状态。
enum AppUpdateStatusVm { upToDate, updateAvailable, noRelease }

/// GitHub Release 附件资产条目。
@immutable
class AppUpdateAssetVm {
  const AppUpdateAssetVm({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  final String name;
  final String downloadUrl;
  final int size;
}

/// GitHub Releases 应用更新信息（1:1 映射 SDK `AppUpdateInfo`）。
@immutable
class AppUpdateInfoVm {
  const AppUpdateInfoVm({
    required this.status,
    required this.hasUpdate,
    required this.currentVersion,
    this.latestVersion,
    this.releaseName,
    required this.notes,
    required this.releaseUrl,
    this.publishedAt,
    required this.assets,
  });

  final AppUpdateStatusVm status;
  final bool hasUpdate;
  final String currentVersion;
  final String? latestVersion;
  final String? releaseName;
  final String notes;
  final String releaseUrl;
  final String? publishedAt;
  final List<AppUpdateAssetVm> assets;

  static const Set<String> _genericArchiveExts = <String>{
    '.zip',
    '.tar.gz',
    '.tgz',
    '.tar.xz',
  };

  static bool _matchesArchivePlatform(String lowerName, TargetPlatform platform) {
    return switch (platform) {
      TargetPlatform.windows => RegExp(
        r'(?:^|[^a-z0-9])(win(?:dows|32|64)?)(?:[^a-z0-9]|$)',
      ).hasMatch(lowerName),
      TargetPlatform.linux => RegExp(
        r'(?:^|[^a-z0-9])linux(?:[^a-z0-9]|$)',
      ).hasMatch(lowerName),
      _ => false,
    };
  }

  /// 按当前平台优先匹配可安全下载的 `https://` 资产；无匹配返回 `null`。
  /// 专属后缀直接认领；通用压缩包后缀要求文件名包含对应平台关键字，避免跨平台误选。
  AppUpdateAssetVm? preferredAssetFor(TargetPlatform platform) {
    final extensions = switch (platform) {
      TargetPlatform.android => const <String>['.apk'],
      TargetPlatform.windows => const <String>['.zip', '.exe', '.msi'],
      TargetPlatform.linux => const <String>[
        '.appimage',
        '.tar.gz',
        '.tgz',
        '.tar.xz',
        '.deb',
        '.zip',
      ],
      _ => const <String>[],
    };
    if (extensions.isEmpty) return null;
    for (final ext in extensions) {
      final needsPlatformTag = _genericArchiveExts.contains(ext);
      for (final asset in assets) {
        if (!isSafeHttpsUrl(asset.downloadUrl)) continue;
        final lowerName = asset.name.trim().toLowerCase();
        if (!lowerName.endsWith(ext)) continue;
        if (needsPlatformTag && !_matchesArchivePlatform(lowerName, platform)) {
          continue;
        }
        return asset;
      }
    }
    return null;
  }
}

const Object _trackerUnset = Object();

/// 剧本玩法轨道定义（A 层声明式状态模板）。
@immutable
class TrackerDefVm {
  const TrackerDefVm({
    required this.id,
    required this.label,
    required this.kind,
    this.min = 0,
    this.max = 100,
    this.initialNumeric = 50,
    this.initialText = '',
    this.unit,
    this.tone = VelaBadgeTone.gold,
    this.sdkKind,
    this.hasMin = true,
    this.hasMax = true,
    this.rawInitialValue,
    this.showInHud = true,
  });

  final String id;
  final String label;
  final TrackerKind kind;
  final double min;
  final double max;
  final double initialNumeric;
  final String initialText;
  final String? unit;
  final VelaBadgeTone tone;

  /// 原生 SDK 轨道类型（`'bar' | 'counter' | 'text' | 'list'`），用于保存时无损往返。
  final String? sdkKind;
  final bool hasMin;
  final bool hasMax;

  /// 原生 SDK 原始初始值（如 `List`、超 100 的数值 `320` 等）。
  final Object? rawInitialValue;
  final bool showInHud;

  /// 无下限轨道返回 `null`，有界轨道返回 `min`。
  double? get nullableMin => hasMin ? min : null;

  /// 无上限轨道（如 `counter` / `text` / `list`）返回 `null`，有界轨道返回 `max`。
  double? get nullableMax => hasMax ? max : null;

  TrackerDefVm copyWith({
    String? id,
    String? label,
    TrackerKind? kind,
    double? min,
    double? max,
    double? initialNumeric,
    String? initialText,
    String? unit,
    VelaBadgeTone? tone,
    String? sdkKind,
    bool? hasMin,
    bool? hasMax,
    Object? rawInitialValue = _trackerUnset,
    bool? showInHud,
  }) {
    return TrackerDefVm(
      id: id ?? this.id,
      label: label ?? this.label,
      kind: kind ?? this.kind,
      min: min ?? this.min,
      max: max ?? this.max,
      initialNumeric: initialNumeric ?? this.initialNumeric,
      initialText: initialText ?? this.initialText,
      unit: unit ?? this.unit,
      tone: tone ?? this.tone,
      sdkKind: sdkKind ?? this.sdkKind,
      hasMin: hasMin ?? this.hasMin,
      hasMax: hasMax ?? this.hasMax,
      rawInitialValue: identical(rawInitialValue, _trackerUnset)
          ? this.rawInitialValue
          : rawInitialValue,
      showInHud: showInHud ?? this.showInHud,
    );
  }
}

/// 局内实时玩法轨道值。
@immutable
class TrackerValueVm {
  const TrackerValueVm({
    required this.defId,
    required this.label,
    required this.kind,
    this.numericValue = 0,
    this.min = 0,
    this.max = 100,
    this.textValue = '',
    this.unit,
    this.delta,
    this.deltaLabel,
    this.tone = VelaBadgeTone.gold,
  });

  final String defId;
  final String label;
  final TrackerKind kind;
  final double numericValue;
  final double min;
  final double max;
  final String textValue;
  final String? unit;
  final double? delta;
  final String? deltaLabel;
  final VelaBadgeTone tone;

  TrackerItemData toTrackerItemData() {
    if (kind == TrackerKind.text) {
      return TrackerItemData.text(
        id: defId,
        label: label,
        textValue: textValue,
        deltaLabel: deltaLabel,
        tone: tone,
      );
    }
    return TrackerItemData.numeric(
      id: defId,
      label: label,
      value: numericValue,
      min: min,
      max: max,
      unit: unit,
      delta: delta,
      tone: tone,
    );
  }

  TrackerValueVm copyWith({
    double? numericValue,
    String? textValue,
    double? delta,
    String? deltaLabel,
  }) {
    return TrackerValueVm(
      defId: defId,
      label: label,
      kind: kind,
      numericValue: numericValue ?? this.numericValue,
      min: min,
      max: max,
      textValue: textValue ?? this.textValue,
      unit: unit,
      delta: delta ?? this.delta,
      deltaLabel: deltaLabel ?? this.deltaLabel,
      tone: tone,
    );
  }
}

/// 角色模板视图模型（纯净 Schema v1：单一 Markdown 人设 + 多开场白 + 外貌三态 + 声线 + 可选 A/B 玩法卡）。
@immutable
class CharacterVm {
  const CharacterVm({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.group,
    required this.profileMarkdown,
    this.source,
    this.openings = const [],
    required this.appearance,
    required this.outfits,
    required this.voiceName,
    this.aliases = const <String>[],
    this.voiceEmotionHint = '',
    this.avatarAssetId,
    this.resolvedAvatar,
    this.referenceAssetIds = const <String>[],
    this.defaultWorldId,
    this.trackers = const <TrackerDefVm>[],
    this.uiBundleHtml,
    this.uiBundleTitle,
    this.updatedAtLabel = '刚刚',
  });

  final sdk.Character? source;
  final String id;
  final String name;
  final String subtitle;
  final String group;
  final List<String> aliases;
  final String profileMarkdown;
  final List<String> openings;
  final String appearance;

  /// 常服三态：`晨间 / 雨夜 / 正装` 等清晰键值
  final Map<String, String> outfits;
  final String voiceName;
  final String voiceEmotionHint;
  final String? avatarAssetId;
  final ImageProvider? resolvedAvatar;
  final List<String> referenceAssetIds;
  final String? defaultWorldId;
  final List<TrackerDefVm> trackers;
  final String? uiBundleHtml;
  final String? uiBundleTitle;
  final String updatedAtLabel;

  ImageProvider? get avatarImage =>
      resolvedAvatar ??
      (avatarAssetId == null
          ? null
          : DemoArtFactory.imageFor(avatarAssetId!, width: 120, height: 150));

  bool get hasMicroFrontend =>
      uiBundleHtml != null && uiBundleHtml!.trim().isNotEmpty;

  sdk.Character toActor() {
    final data = source;
    final outfitsText = outfits.values
        .where((v) => v.trim().isNotEmpty)
        .join('、');
    return sdk.Character(
      id: id,
      name: name,
      group: group.isEmpty ? null : group,
      aliases: aliases,
      profile: profileMarkdown,
      tags: data?.tags ?? const [],
      createdAt: data?.createdAt ?? 0,
      updatedAt: data?.updatedAt ?? 0,
      voice:
          data?.voice ??
          sdk.CharacterVoiceProfile(
            voiceId: voiceName,
            emotionOverrides: {
              if (voiceEmotionHint.isNotEmpty)
                'default': sdk.VoiceEmotionOverride(
                  instructions: voiceEmotionHint,
                ),
            },
          ),
      appearance: sdk.CharacterAppearance(
        description: appearance,
        avatarAssetId: avatarAssetId,
        referenceAssetId: referenceAssetIds.firstOrNull,
        defaultOutfit:
            data?.appearance.defaultOutfit ??
            (outfitsText.isEmpty
                ? const sdk.OutfitInherit()
                : sdk.OutfitCustom(value: outfitsText)),
      ),
    );
  }

  factory CharacterVm.fromActor(sdk.Character actor) => CharacterVm(
    source: actor,
    id: actor.id,
    name: actor.name,
    subtitle: actor.aliases.firstOrNull ?? actor.profile.split('\n').first,
    group: actor.group ?? '',
    aliases: actor.aliases,
    profileMarkdown: actor.profile,
    appearance: actor.appearance.description,
    outfits: const {},
    voiceName: actor.voice.voiceId ?? '',
    avatarAssetId: actor.appearance.avatarAssetId,
    referenceAssetIds: [?actor.appearance.referenceAssetId],
  );

  CharacterVm copyWith({
    sdk.Character? source,
    String? name,
    String? subtitle,
    String? group,
    List<String>? aliases,
    String? profileMarkdown,
    List<String>? openings,
    String? appearance,
    Map<String, String>? outfits,
    String? voiceName,
    String? voiceEmotionHint,
    String? avatarAssetId,
    bool clearAvatarAssetId = false,
    ImageProvider? resolvedAvatar,
    List<String>? referenceAssetIds,
    String? defaultWorldId,
    bool clearDefaultWorldId = false,
    List<TrackerDefVm>? trackers,
    String? uiBundleHtml,
    bool clearUiBundleHtml = false,
    String? uiBundleTitle,
    String? updatedAtLabel,
  }) {
    final nextAvatarId = clearAvatarAssetId
        ? null
        : (avatarAssetId ?? this.avatarAssetId);
    final nextResolvedAvatar = clearAvatarAssetId
        ? null
        : (resolvedAvatar ??
              (avatarAssetId != null && avatarAssetId != this.avatarAssetId
                  ? null
                  : this.resolvedAvatar));
    return CharacterVm(
      source: source ?? this.source,
      id: id,
      name: name ?? this.name,
      subtitle: subtitle ?? this.subtitle,
      group: group ?? this.group,
      aliases: aliases ?? this.aliases,
      profileMarkdown: profileMarkdown ?? this.profileMarkdown,
      openings: openings ?? this.openings,
      appearance: appearance ?? this.appearance,
      outfits: outfits ?? this.outfits,
      voiceName: voiceName ?? this.voiceName,
      voiceEmotionHint: voiceEmotionHint ?? this.voiceEmotionHint,
      avatarAssetId: nextAvatarId,
      resolvedAvatar: nextResolvedAvatar,
      referenceAssetIds: referenceAssetIds ?? this.referenceAssetIds,
      defaultWorldId: clearDefaultWorldId
          ? null
          : (defaultWorldId ?? this.defaultWorldId),
      trackers: trackers ?? this.trackers,
      uiBundleHtml: clearUiBundleHtml
          ? null
          : (uiBundleHtml ?? this.uiBundleHtml),
      uiBundleTitle: uiBundleTitle ?? this.uiBundleTitle,
      updatedAtLabel: updatedAtLabel ?? this.updatedAtLabel,
    );
  }
}

/// 个人世界直接持有完整契约对象，展示层不参与种子或历法的序列化。
@immutable
class WorldVm {
  const WorldVm(this.world, {this.updatedAtLabel = '刚刚'});
  final sdk.World world;
  final String updatedAtLabel;
  String get id => world.id;
  String get name => world.name;
  String get group => world.group ?? '';
  String get premise => world.premise;
  String get subtitle => premise.split('\n').first;
  List<sdk.WorldSeedEntity> get seedEntities => world.seedEntities;
  String get calendarLabel => formatCalendar(world.calendar);
  static String formatCalendar(sdk.CalendarConfig c) {
    final time =
        '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
    final date = c.mode == sdk.CalendarMode.relative
        ? '第 ${c.day} 日'
        : '${c.year}年${c.month.toString().padLeft(2, '0')}月${c.day.toString().padLeft(2, '0')}日';
    return '${c.eraName ?? ''} $date $time'.trim();
  }

  WorldVm copyWith({
    String? name,
    String? group,
    String? premise,
    List<sdk.WorldSeedEntity>? seedEntities,
    String? updatedAtLabel,
  }) => WorldVm(
    sdk.World.fromJson({
      ...world.toJson(),
      'name': ?name,
      'group': ?group,
      'premise': ?premise,
      if (seedEntities != null)
        'seedEntities': seedEntities.map((e) => e.toJson()).toList(),
    }),
    updatedAtLabel: updatedAtLabel ?? this.updatedAtLabel,
  );
}

/// 叙事风格内的独立规则开关块。
@immutable
class StyleBlockVm {
  const StyleBlockVm({
    required this.id,
    required this.title,
    required this.content,
    this.enabled = true,
  });

  final String id;
  final String title;
  final String content;
  final bool enabled;

  StyleBlockVm copyWith({
    String? id,
    String? title,
    String? content,
    bool? enabled,
  }) {
    return StyleBlockVm(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      enabled: enabled ?? this.enabled,
    );
  }
}

/// 叙事风格控制轴下的单个互斥选项。
@immutable
class StyleAxisOptionVm {
  const StyleAxisOptionVm({
    required this.id,
    required this.label,
    this.content = '',
    this.anchor = '',
  });

  final String id;
  final String label;
  final String content;
  final String anchor;

  factory StyleAxisOptionVm.fromSdk(sdk.StyleAxisOption o) => StyleAxisOptionVm(
    id: o.id,
    label: o.label,
    content: o.content,
    anchor: o.anchor,
  );

  sdk.StyleAxisOption toSdk() =>
      sdk.StyleAxisOption(id: id, label: label, content: content, anchor: anchor);

  StyleAxisOptionVm copyWith({
    String? id,
    String? label,
    String? content,
    String? anchor,
  }) {
    return StyleAxisOptionVm(
      id: id ?? this.id,
      label: label ?? this.label,
      content: content ?? this.content,
      anchor: anchor ?? this.anchor,
    );
  }
}

/// 叙事风格的开放控制轴（单选互斥，支持自由增删改选项与规则）。
@immutable
class StyleAxisVm {
  const StyleAxisVm({
    required this.id,
    required this.label,
    this.selected = '',
    this.options = const <StyleAxisOptionVm>[],
  });

  final String id;
  final String label;
  final String selected;
  final List<StyleAxisOptionVm> options;

  StyleAxisOptionVm? get activeOption {
    if (selected.isEmpty) return null;
    for (final option in options) {
      if (option.id == selected) return option;
    }
    return null;
  }

  factory StyleAxisVm.fromSdk(sdk.StyleAxis a) => StyleAxisVm(
    id: a.id,
    label: a.label,
    selected: a.selected,
    options: [for (final o in a.options) StyleAxisOptionVm.fromSdk(o)],
  );

  sdk.StyleAxis toSdk() => sdk.StyleAxis(
    id: id,
    label: label,
    selected: selected,
    options: [for (final o in options) o.toSdk()],
  );

  StyleAxisVm copyWith({
    String? id,
    String? label,
    String? selected,
    List<StyleAxisOptionVm>? options,
  }) {
    return StyleAxisVm(
      id: id ?? this.id,
      label: label ?? this.label,
      selected: selected ?? this.selected,
      options: options ?? this.options,
    );
  }
}

/// 无额外界面状态的数据直接复用 SDK 类型。
typedef StyleComponentVm = sdk.StyleComponent;
typedef StyleReviewVm = sdk.StyleReviewResult;

@immutable
class StyleCatalogVm {
  const StyleCatalogVm(this.axes, this.components, this.recipes);
  final List<StyleAxisVm> axes;
  final List<StyleComponentVm> components;
  final List<StyleVm> recipes;
}

@immutable
class StyleVm {
  static const int tailAnchorMaxChars = 160;

  const StyleVm({
    required this.id,
    required this.name,
    required this.group,
    required this.summary,
    required this.instructions,
    this.isDefault = false,
    this.axes = const <StyleAxisVm>[],
    this.blocks = const <StyleBlockVm>[],
  });

  final String id;
  final String name;
  final String group;
  final String summary;
  final String instructions;
  final List<StyleAxisVm> axes;
  final List<StyleBlockVm> blocks;
  final bool isDefault;

  factory StyleVm.fromSdk(sdk.NarrativeStyle s) => StyleVm(
    id: s.id,
    name: s.name,
    group: s.group ?? '',
    summary: s.summary,
    instructions: s.instructions,
    isDefault: s.isDefault,
    axes: [for (final a in s.axes) StyleAxisVm.fromSdk(a)],
    blocks: [
      for (final b in s.blocks)
        StyleBlockVm(
          id: b.id,
          title: b.title,
          content: b.content,
          enabled: b.enabled,
        ),
    ],
  );

  sdk.NarrativeStyle toSdk() => sdk.NarrativeStyle(
    id: id,
    name: name,
    group: group.trim().isEmpty ? null : group.trim(),
    summary: summary,
    instructions: instructions,
    isDefault: isDefault,
    axes: [for (final a in axes) a.toSdk()],
    blocks: [
      for (final b in blocks)
        sdk.StyleBlock(
          id: b.id,
          title: b.title,
          content: b.content,
          enabled: b.enabled,
        ),
    ],
  );

  /// 与后端 `NarrativeStyle::tail_anchor()` 完全一致的尾部短锚点预览。
  String renderTailAnchorPreview() {
    const prefix = '本轮约束：';
    const sep = ' · ';
    bool hasEnabled(String id) => blocks.any((b) => b.enabled && b.id == id);
    final parts = <String>[
      for (final axis in axes)
        if ((axis.activeOption?.anchor.trim() ?? '').isNotEmpty)
          axis.activeOption!.anchor.trim(),
      if (hasEnabled('anti-slop-prose')) '禁否定对照与紫文',
      if (hasEnabled('active-handoff')) '道具翻篇，停在具体事件或抉择点，禁景物静物收尾',
    ];
    if (parts.isEmpty) return '';

    const budget = tailAnchorMaxChars - 1;
    final prefixLen = prefix.runes.length;
    final sepLen = sep.runes.length;
    final firstRunes = parts.first.runes.take(budget - prefixLen).toList();
    final buf = StringBuffer(prefix)..write(String.fromCharCodes(firstRunes));
    var remaining = budget - prefixLen - firstRunes.length;
    for (final part in parts.skip(1)) {
      final cost = sepLen + part.runes.length;
      if (cost > remaining) break;
      buf
        ..write(sep)
        ..write(part);
      remaining -= cost;
    }
    buf.write('。');
    return buf.toString();
  }

  /// 与后端 `NarrativeStyle::render()` 完全一致的最终生效指令拼接预览。
  String renderPreview() {
    final parts = <String>[];
    final base = instructions.trim();
    if (base.isNotEmpty) {
      parts.add(base);
    }
    for (final axis in axes) {
      final body = axis.activeOption?.content.trim() ?? '';
      if (body.isNotEmpty) {
        parts.add(body);
      }
    }
    for (final block in blocks) {
      if (!block.enabled) continue;
      final body = block.content.trim();
      if (body.isNotEmpty) {
        parts.add(body);
      }
    }
    return parts.join('\n\n');
  }

  StyleVm copyWith({
    String? id,
    bool? isDefault,
    List<StyleAxisVm>? axes,
    String? name,
    String? group,
    String? summary,
    String? instructions,
    List<StyleBlockVm>? blocks,
  }) {
    return StyleVm(
      id: id ?? this.id,
      isDefault: isDefault ?? this.isDefault,
      axes: axes ?? this.axes,
      name: name ?? this.name,
      group: group ?? this.group,
      summary: summary ?? this.summary,
      instructions: instructions ?? this.instructions,
      blocks: blocks ?? this.blocks,
    );
  }
}

/// 极简 3 字段 Agent 技艺视图模型（名称 / 触发提示 / Markdown 正文）。
@immutable
class SkillVm {
  const SkillVm({
    this.enabled = true,
    required this.id,
    required this.name,
    required this.group,
    required this.triggerHint,
    required this.instructions,
  });

  final bool enabled;
  final String id;
  final String name;
  final String group;
  final String triggerHint;
  final String instructions;

  SkillVm copyWith({
    bool? enabled,
    String? name,
    String? group,
    String? triggerHint,
    String? instructions,
  }) {
    return SkillVm(
      enabled: enabled ?? this.enabled,
      id: id,
      name: name ?? this.name,
      group: group ?? this.group,
      triggerHint: triggerHint ?? this.triggerHint,
      instructions: instructions ?? this.instructions,
    );
  }
}

/// 舞台最近会话书签摘要。
@immutable
class SessionSummaryVm {
  const SessionSummaryVm({
    required this.id,
    required this.title,
    required this.characterId,
    required this.characterName,
    required this.characterSubtitle,
    required this.worldId,
    required this.worldName,
    required this.clockLabel,
    required this.lastExcerpt,
    required this.floorCount,
    required this.updatedAtLabel,
    required this.activeBranchName,
    this.avatarAssetId,
    this.resolvedAvatar,
    this.hasTrackers = false,
    this.snapshot,
    this.hasMicroFrontend = false,
  });

  final String id;
  final String title;
  final String characterId;
  final String characterName;
  final String characterSubtitle;
  final String? worldId;
  final String worldName;
  final String clockLabel;
  final String lastExcerpt;
  final int floorCount;
  final String updatedAtLabel;
  final String activeBranchName;
  final String? avatarAssetId;
  final ImageProvider? resolvedAvatar;
  final bool hasTrackers;
  final sdk.Session? snapshot;
  final bool hasMicroFrontend;

  ImageProvider? get avatarImage =>
      resolvedAvatar ??
      (avatarAssetId == null
          ? null
          : DemoArtFactory.imageFor(avatarAssetId!, width: 120, height: 150));

  SessionSummaryVm copyWith({
    sdk.Session? snapshot,
    String? title,
    String? worldId,
    bool clearWorldId = false,
    String? worldName,
    String? clockLabel,
    String? lastExcerpt,
    int? floorCount,
    String? updatedAtLabel,
    String? activeBranchName,
    String? avatarAssetId,
    ImageProvider? resolvedAvatar,
  }) {
    return SessionSummaryVm(
      snapshot: snapshot ?? this.snapshot,
      id: id,
      title: title ?? this.title,
      characterId: characterId,
      characterName: characterName,
      characterSubtitle: characterSubtitle,
      worldId: clearWorldId ? null : (worldId ?? this.worldId),
      worldName: worldName ?? this.worldName,
      clockLabel: clockLabel ?? this.clockLabel,
      lastExcerpt: lastExcerpt ?? this.lastExcerpt,
      floorCount: floorCount ?? this.floorCount,
      updatedAtLabel: updatedAtLabel ?? this.updatedAtLabel,
      activeBranchName: activeBranchName ?? this.activeBranchName,
      avatarAssetId: avatarAssetId ?? this.avatarAssetId,
      resolvedAvatar: resolvedAvatar ?? this.resolvedAvatar,
      hasTrackers: hasTrackers,
      hasMicroFrontend: hasMicroFrontend,
    );
  }
}

/// 判断实体类别是否为人物类（单一真相源，供 `EntityVm` 与全知星图透镜候选共用）。
bool isPersonLikeEntityKind(String rawKind, {String? characterId}) {
  if (characterId != null && characterId.trim().isNotEmpty) return true;
  return switch (rawKind.trim().toLowerCase()) {
    'person' ||
    'character' ||
    'player' ||
    '人物' ||
    '角色' ||
    '玩家' => true,
    _ => false,
  };
}

/// 局内实体视图模型。
@immutable
class EntityVm {
  const EntityVm({
    required this.id,
    required this.name,
    required this.kind,
    required this.summary,
    this.presentInScene = true,
    this.characterId,
  });

  final String id;
  final String name;
  final String kind; // 人物 / 地点 / 物品 / 势力
  final String summary;
  final bool presentInScene;
  final String? characterId;

  bool get isPersonLike =>
      isPersonLikeEntityKind(kind, characterId: characterId);
}

/// 局内活态事实与认知条目。
@immutable
class ClaimVm {
  const ClaimVm({
    required this.id,
    required this.subject,
    required this.predicate,
    required this.value,
    required this.floor,
    this.confirmed = true,
    this.visibleToActor = true,
    this.superseded = false,
  });

  final String id;
  final String subject;
  final String predicate;
  final String value;
  final int floor;
  final bool confirmed;
  final bool visibleToActor;
  final bool superseded;

  ClaimVm copyWith({
    String? value,
    bool? confirmed,
    bool? visibleToActor,
    bool? superseded,
  }) {
    return ClaimVm(
      id: id,
      subject: subject,
      predicate: predicate,
      value: value ?? this.value,
      floor: floor,
      confirmed: confirmed ?? this.confirmed,
      visibleToActor: visibleToActor ?? this.visibleToActor,
      superseded: superseded ?? this.superseded,
    );
  }
}

/// 未决线索 / 伏笔 / 离场局势条目。
@immutable
class ThreadVm {
  const ThreadVm({
    required this.id,
    required this.title,
    required this.kind,
    required this.status,
    required this.summary,
    this.dueClockLabel,
    this.evidenceClaimIds = const <String>[],
    this.clockKind = sdk.ClockKind.objectiveDeadline,
    this.pressure = 0,
    this.pressureMax = 4,
    this.triggerCondition = '',
  });

  final String id;
  final String title;
  final String kind; // 伏笔 / 任务 / 离场局势
  final String status; // 进行中 / 临近到期 / 已结算
  final String summary;
  final String? dueClockLabel;
  final List<String> evidenceClaimIds;
  final sdk.ClockKind clockKind;
  final int pressure;
  final int pressureMax;
  final String triggerCondition;

  bool get isEventPressureClock => clockKind == sdk.ClockKind.eventPressure;
  bool get isPressureReady =>
      isEventPressureClock && pressureMax > 0 && pressure >= pressureMax;

  ThreadVm copyWith({
    String? status,
    String? summary,
    sdk.ClockKind? clockKind,
    int? pressure,
    int? pressureMax,
    String? triggerCondition,
  }) {
    return ThreadVm(
      id: id,
      title: title,
      kind: kind,
      status: status ?? this.status,
      summary: summary ?? this.summary,
      dueClockLabel: dueClockLabel,
      evidenceClaimIds: evidenceClaimIds,
      clockKind: clockKind ?? this.clockKind,
      pressure: pressure ?? this.pressure,
      pressureMax: pressureMax ?? this.pressureMax,
      triggerCondition: triggerCondition ?? this.triggerCondition,
    );
  }
}

/// 导演耳麦私密共谋记录（仅驻留内存，绝不写入主剧情故事流）。
@immutable
class DirectorConferMessageVm {
  const DirectorConferMessageVm({
    required this.id,
    required this.role,
    required this.content,
    this.proposal,
    this.applied = false,
  });

  final String id;
  final String role; // 'user' | 'assistant'
  final String content;
  final sdk.DirectedProposal? proposal;
  final bool applied;

  sdk.DirectorChatTurn toSdkTurn() =>
      sdk.DirectorChatTurn(role: role, content: content);

  DirectorConferMessageVm copyWith({bool? applied}) => DirectorConferMessageVm(
    id: id,
    role: role,
    content: content,
    proposal: proposal,
    applied: applied ?? this.applied,
  );
}

/// 随身物品条目。
@immutable
class InventoryEntryVm {
  const InventoryEntryVm({
    required this.id,
    required this.name,
    this.quantity = 1,
    this.description,
    this.category,
    this.tone = VelaBadgeTone.gold,
    this.tags = const <String>[],
    this.usable = true,
  });

  final String id;
  final String name;
  final int quantity;
  final String? description;
  final String? category;
  final VelaBadgeTone tone;
  final List<String> tags;
  final bool usable;

  InventoryItemData toInventoryItemData() => InventoryItemData(
    id: id,
    name: name,
    quantity: quantity,
    description: description,
    category: category,
    tone: tone,
    tags: tags,
    usable: usable,
  );
}

/// 段落侧边静默演化摘要。
@immutable
class EvolutionSummaryVm {
  const EvolutionSummaryVm({
    this.worldChangesCount = 0,
    this.toolCallCount = 0,
    this.diceRolls = const <DiceRollRecord>[],
    this.changeHighlights = const <String>[],
    this.toolTraces = const <String>[],
    this.chronicleStatus,
    this.chronicleError,
  });

  final int worldChangesCount;
  final int toolCallCount;
  final List<DiceRollRecord> diceRolls;
  final List<String> changeHighlights;
  final List<String> toolTraces;

  /// 史官抽取状态：`pending | done | stale | failed`（null 表示无记录）。
  final String? chronicleStatus;

  /// 最近一次史官抽取失败原因（成功时清空；`done` + 非空表示本次重抽失败但原记录仍保留）。
  final String? chronicleError;

  bool get needsBackfill =>
      chronicleStatus == 'stale' || chronicleStatus == 'failed';
  bool get isBackfillFailed => chronicleStatus == 'failed';
  bool get hasChronicleError =>
      chronicleError != null && chronicleError!.trim().isNotEmpty;
  bool get hasChronicleFailure => isBackfillFailed || hasChronicleError;
  bool get isChronicleDone => chronicleStatus == 'done';

  EvolutionSummaryVm copyWith({
    int? worldChangesCount,
    int? toolCallCount,
    List<DiceRollRecord>? diceRolls,
    List<String>? changeHighlights,
    List<String>? toolTraces,
    String? chronicleStatus,
    bool clearChronicleStatus = false,
    String? chronicleError,
    bool clearChronicleError = false,
  }) => EvolutionSummaryVm(
    worldChangesCount: worldChangesCount ?? this.worldChangesCount,
    toolCallCount: toolCallCount ?? this.toolCallCount,
    diceRolls: diceRolls ?? this.diceRolls,
    changeHighlights: changeHighlights ?? this.changeHighlights,
    toolTraces: toolTraces ?? this.toolTraces,
    chronicleStatus: clearChronicleStatus
        ? null
        : (chronicleStatus ?? this.chronicleStatus),
    chronicleError: clearChronicleError
        ? null
        : (chronicleError ?? this.chronicleError),
  );

  EvolutionSummaryVm? visibleFor(
    NarrativePolicyVm policy, {
    bool autoExtractMemory = true,
    bool isEvolving = false,
  }) {
    final historianOn = policy.enableSilentHistorian;
    final changes = historianOn ? worldChangesCount : 0;
    final showChronicle =
        historianOn &&
        (isEvolving || chronicleStatus != null || hasChronicleError);
    if (changes == 0 &&
        toolCallCount == 0 &&
        diceRolls.isEmpty &&
        !showChronicle) {
      return null;
    }
    return EvolutionSummaryVm(
      worldChangesCount: changes,
      changeHighlights: historianOn ? changeHighlights : const [],
      toolCallCount: toolCallCount,
      toolTraces: toolTraces,
      diceRolls: diceRolls,
      chronicleStatus: showChronicle ? chronicleStatus : null,
      chronicleError: showChronicle ? chronicleError : null,
    );
  }

  PassageEvolutionSummary toPassageEvolutionSummary({bool isEvolving = false}) =>
      PassageEvolutionSummary(
        worldChangesCount: worldChangesCount,
        toolCallCount: toolCallCount,
        diceRolls: diceRolls,
        changeHighlights: changeHighlights,
        chronicleStatus: chronicleStatus,
        chronicleError: chronicleError,
        isEvolving: isEvolving,
      );
}

/// 单张插画候选视图模型。
@immutable
class IllustrationCandidateVm {
  const IllustrationCandidateVm({
    required this.id,
    required this.assetId,
    this.resolvedImage,
    this.quote,
    this.positivePrompt,
    this.negativePrompt,
    this.modelName,
    this.styleName,
    this.seed,
    this.width = 1280,
    this.height = 800,
    this.generationDuration,
    this.isStarred = false,
    this.isNsfw = false,
    this.lineageOperation,
    this.parentMediaId,
    this.parentLabel,
  });

  final String id;
  final String assetId;
  final ImageProvider? resolvedImage;
  final String? quote;
  final String? positivePrompt;
  final String? negativePrompt;
  final String? modelName;
  final String? styleName;
  final int? seed;
  final int width;
  final int height;
  final Duration? generationDuration;
  final bool isStarred;
  final bool isNsfw;
  final String? lineageOperation;
  final String? parentMediaId;
  final String? parentLabel;

  ImageProvider get image => resolvedImage ?? DemoArtFactory.imageFor(assetId);

  LightboxImageItem toLightboxItem() => LightboxImageItem(
    id: id,
    image: image,
    quote: quote,
    positivePrompt: positivePrompt,
    negativePrompt: negativePrompt,
    modelName: modelName,
    styleName: styleName,
    seed: seed,
    width: width,
    height: height,
    generationDuration: generationDuration,
    isStarred: isStarred,
    isNsfw: isNsfw,
    lineageOperation: lineageOperation,
    parentItemId: parentMediaId,
    parentLabel: parentLabel,
  );

  IllustrationCandidateVm copyWith({bool? isStarred, bool? isNsfw}) {
    return IllustrationCandidateVm(
      id: id,
      assetId: assetId,
      resolvedImage: resolvedImage,
      quote: quote,
      positivePrompt: positivePrompt,
      negativePrompt: negativePrompt,
      modelName: modelName,
      styleName: styleName,
      seed: seed,
      width: width,
      height: height,
      generationDuration: generationDuration,
      isStarred: isStarred ?? this.isStarred,
      isNsfw: isNsfw ?? this.isNsfw,
      lineageOperation: lineageOperation,
      parentMediaId: parentMediaId,
      parentLabel: parentLabel,
    );
  }
}

/// 段落下方内嵌插画卡视图模型。
@immutable
class IllustrationVm {
  const IllustrationVm({
    required this.id,
    required this.passageId,
    this.anchorId,
    this.quote,
    this.candidates = const <IllustrationCandidateVm>[],
    this.activeIndex = 0,
    this.aspectRatio = 16 / 10,
    this.isGenerating = false,
  });

  final String id;
  final String passageId;
  final String? anchorId;
  final String? quote;
  final List<IllustrationCandidateVm> candidates;
  final int activeIndex;
  final double aspectRatio;
  final bool isGenerating;

  InlineIllustrationData toInlineData() => InlineIllustrationData(
    id: id,
    anchorId: anchorId,
    quote: quote,
    candidates: candidates
        .map((c) => c.toLightboxItem())
        .toList(growable: false),
    activeIndex: activeIndex,
    aspectRatio: aspectRatio,
    isGenerating: isGenerating,
  );

  IllustrationVm copyWith({
    List<IllustrationCandidateVm>? candidates,
    int? activeIndex,
    bool? isGenerating,
  }) {
    return IllustrationVm(
      id: id,
      passageId: passageId,
      anchorId: anchorId,
      quote: quote,
      candidates: candidates ?? this.candidates,
      activeIndex: activeIndex ?? this.activeIndex,
      aspectRatio: aspectRatio,
      isGenerating: isGenerating ?? this.isGenerating,
    );
  }
}

/// 表现台词方言（Fish Audio / MiMo TTS）。
enum ExpressiveDialectVm { fishAudio, mimoTts }

/// 段落原位朗读音轨视图模型（清晰分离纯台词 `spokenText` 与表现标签 `expressiveText`）。
@immutable
class AudioLineVm {
  const AudioLineVm({
    required this.id,
    required this.passageId,
    required this.speakerName,
    required this.voiceName,
    required this.duration,
    this.isReady = true,
    this.startChar,
    this.endChar,
    this.synthesize,
    this.annotationId,
    this.assetId,
    this.mimeType = 'audio/mpeg',
    String? spokenText,
    String? text,
    this.expressiveText,
    this.expressiveDialect,
    this.emotion = '',
    this.direction = '',
  }) : spokenText = spokenText ?? text ?? '';

  final String id;
  final String passageId;
  final String speakerName;
  final String voiceName;
  final Duration duration;
  final bool isReady;
  // SDK offsets count Unicode scalar values, not UTF-16 units.
  final int? startChar, endChar;
  final Future<AudioLineVm> Function()? synthesize;
  final String? annotationId;
  final String? assetId;
  final String mimeType;

  /// 纯净朗读台词（原位阅读与字幕条始终渲染此字段，绝不混入标签）。
  final String spokenText;

  /// 带 Fish Audio / MiMo 表现控制标记的台词（仅发给引擎或在句尾小抽屉查看微调）。
  final String? expressiveText;
  final ExpressiveDialectVm? expressiveDialect;
  final String emotion;
  final String direction;

  String? get text => spokenText.isEmpty ? null : spokenText;

  bool get hasExpressiveText =>
      expressiveText != null && expressiveText!.trim().isNotEmpty;

  AudioLineVm copyWith({
    String? speakerName,
    String? voiceName,
    Duration? duration,
    String? annotationId,
    String? assetId,
    String? mimeType,
    String? spokenText,
    String? text,
    String? expressiveText,
    bool clearExpressiveText = false,
    ExpressiveDialectVm? expressiveDialect,
    String? emotion,
    String? direction,
    bool? isReady,
  }) {
    return AudioLineVm(
      startChar: startChar,
      endChar: endChar,
      synthesize: synthesize,
      id: id,
      passageId: passageId,
      speakerName: speakerName ?? this.speakerName,
      voiceName: voiceName ?? this.voiceName,
      duration: duration ?? this.duration,
      isReady: isReady ?? this.isReady,
      annotationId: annotationId ?? this.annotationId,
      assetId: assetId ?? this.assetId,
      mimeType: mimeType ?? this.mimeType,
      spokenText: spokenText ?? text ?? this.spokenText,
      expressiveText: clearExpressiveText
          ? null
          : (expressiveText ?? this.expressiveText),
      expressiveDialect: expressiveDialect ?? this.expressiveDialect,
      emotion: emotion ?? this.emotion,
      direction: direction ?? this.direction,
    );
  }
}

/// 舞台单段落不可变视图模型。
@immutable
class PassageVm {
  const PassageVm({
    required this.id,
    required this.floor,
    required this.kind,
    required this.content,
    this.thinking,
    this.speakerName,
    this.speakerSubtitle,
    this.speakerAvatarAssetId,
    this.resolvedSpeakerAvatar,
    this.savedAnchors = const <StoryAnnotationAnchor>[],
    this.cards = const [],
    this.illustrations = const <IllustrationVm>[],
    this.audioLine,
    this.audioSegments = const <AudioLineVm>[],
    this.evolution,
    this.directorBrief,
    this.chronicleStatus,
    this.actionSuggestions = const <ActionSuggestionItem>[],
    this.finishReason,
    this.modelName,
    this.isOpening = false,
  });

  final String id;
  final int floor;
  final StoryPassageKind kind;
  final String content;
  final String? thinking;
  final String? speakerName;
  final String? speakerSubtitle;
  final String? speakerAvatarAssetId;
  final ImageProvider? resolvedSpeakerAvatar;
  final List<StoryAnnotationAnchor> savedAnchors;
  final List<PassageCardVm> cards;
  final List<IllustrationVm> illustrations;
  final AudioLineVm? audioLine;
  final List<AudioLineVm> audioSegments;
  final EvolutionSummaryVm? evolution;
  final sdk.DirectorBrief? directorBrief;

  /// 段落对应的史官抽取状态（`pending | done | stale | failed`）。
  final String? chronicleStatus;
  final List<ActionSuggestionItem> actionSuggestions;
  final FinishReasonKind? finishReason;
  final String? modelName;
  final bool isOpening;

  bool get isUser => kind == StoryPassageKind.player;

  String? get effectiveChronicleStatus =>
      chronicleStatus ?? evolution?.chronicleStatus;

  ImageProvider? get speakerAvatar =>
      resolvedSpeakerAvatar ??
      (speakerAvatarAssetId == null
          ? null
          : DemoArtFactory.imageFor(
              speakerAvatarAssetId!,
              width: 96,
              height: 96,
            ));

  PassageVm copyWith({
    String? content,
    String? thinking,
    bool clearThinking = false,
    List<StoryAnnotationAnchor>? savedAnchors,
    List<PassageCardVm>? cards,
    List<IllustrationVm>? illustrations,
    AudioLineVm? audioLine,
    bool clearAudioLine = false,
    List<AudioLineVm>? audioSegments,
    EvolutionSummaryVm? evolution,
    bool clearEvolution = false,
    sdk.DirectorBrief? directorBrief,
    bool clearDirectorBrief = false,
    String? chronicleStatus,
    bool clearChronicleStatus = false,
    List<ActionSuggestionItem>? actionSuggestions,
    FinishReasonKind? finishReason,
    bool clearFinishReason = false,
    String? modelName,
    bool clearModelName = false,
    bool? isOpening,
  }) {
    return PassageVm(
      id: id,
      floor: floor,
      kind: kind,
      content: content ?? this.content,
      thinking: clearThinking ? null : (thinking ?? this.thinking),
      speakerName: speakerName,
      speakerSubtitle: speakerSubtitle,
      speakerAvatarAssetId: speakerAvatarAssetId,
      resolvedSpeakerAvatar: resolvedSpeakerAvatar,
      savedAnchors: savedAnchors ?? this.savedAnchors,
      cards: cards ?? this.cards,
      illustrations: illustrations ?? this.illustrations,
      audioLine: clearAudioLine ? null : (audioLine ?? this.audioLine),
      audioSegments: audioSegments ?? this.audioSegments,
      evolution: clearEvolution ? null : (evolution ?? this.evolution),
      directorBrief: clearDirectorBrief
          ? null
          : (directorBrief ?? this.directorBrief),
      chronicleStatus: clearChronicleStatus
          ? null
          : (chronicleStatus ?? this.chronicleStatus),
      actionSuggestions: actionSuggestions ?? this.actionSuggestions,
      finishReason: clearFinishReason
          ? null
          : (finishReason ?? this.finishReason),
      modelName: clearModelName ? null : (modelName ?? this.modelName),
      isOpening: isOpening ?? this.isOpening,
    );
  }
}

/// 末楼同父兄弟回复候选条目（视图模型）。
@immutable
class ReplyVariantVm {
  const ReplyVariantVm({
    required this.nodeId,
    required this.commitId,
    required this.createdAt,
    required this.preview,
    this.modelName,
    this.finishReason,
  });

  final String nodeId;
  final String commitId;
  final int createdAt;
  final String preview;
  final String? modelName;
  final FinishReasonKind? finishReason;

  factory ReplyVariantVm.fromSdk(sdk.ReplyVariant raw) => ReplyVariantVm(
    nodeId: raw.nodeId,
    commitId: raw.commitId,
    createdAt: raw.createdAt,
    preview: raw.preview,
    modelName: raw.modelName,
    finishReason: switch (raw.finishReason) {
      sdk.FinishReason.stop => FinishReasonKind.stop,
      sdk.FinishReason.length => FinishReasonKind.length,
      sdk.FinishReason.contentFilter => FinishReasonKind.contentFilter,
      sdk.FinishReason.toolCalls => FinishReasonKind.toolCalls,
      sdk.FinishReason.cancelled => FinishReasonKind.cancelled,
      sdk.FinishReason.other => FinishReasonKind.other,
      null => null,
    },
  );
}

/// 当前会话末楼同父兄弟回复候选列表（视图模型）。
@immutable
class ReplyVariantsVm {
  const ReplyVariantsVm({
    this.parentCommitId,
    this.activeNodeId,
    this.activeIndex = 0,
    this.variants = const <ReplyVariantVm>[],
  });

  static const empty = ReplyVariantsVm();

  final String? parentCommitId;
  final String? activeNodeId;
  final int activeIndex;
  final List<ReplyVariantVm> variants;

  int get count => variants.length;
  bool get hasMultiple => variants.length > 1;
  int get safeActiveIndex =>
      variants.isEmpty ? 0 : activeIndex.clamp(0, variants.length - 1);
  bool get canGoPrev => hasMultiple && safeActiveIndex > 0;
  bool get canGoNext => hasMultiple && safeActiveIndex < variants.length - 1;

  factory ReplyVariantsVm.fromSdk(sdk.ReplyVariants raw) => ReplyVariantsVm(
    parentCommitId: raw.parentCommitId,
    activeNodeId: raw.activeNodeId,
    activeIndex: raw.activeIndex,
    variants: raw.variants
        .map(ReplyVariantVm.fromSdk)
        .toList(growable: false),
  );
}

/// 将后端实体类别键本地化为简洁中文标签（单一真相源）。
String localizedEntityKind(String rawKind) {
  final trimmed = rawKind.trim();
  return switch (trimmed.toLowerCase()) {
    'character' => '角色',
    'player' => '玩家',
    'person' => '人物',
    'location' => '地点',
    'item' || 'object' => '物品',
    'faction' => '势力',
    'concept' => '概念',
    'other' => '实体',
    _ => trimmed.isEmpty ? '实体' : trimmed,
  };
}

/// 记忆星图投影快照。
@immutable
class StarMapProjectionVm {
  const StarMapProjectionVm({
    required this.nodes,
    required this.edges,
    required this.minFloor,
    required this.maxFloor,
    required this.clockLabel,
  });

  final List<StarMapNode> nodes;
  final List<StarMapEdge> edges;
  final int minFloor;
  final int maxFloor;
  final String clockLabel;

  int get entityCount =>
      nodes.where((n) => n.kind == StarMapNodeKind.entity).length;
  int get eventCount => nodes
      .where((n) => n.kind == StarMapNodeKind.event && n.semanticKind == 'event')
      .length;
  int get factCount => nodes
      .where((n) => n.kind == StarMapNodeKind.event && n.semanticKind != 'event')
      .length;
  int get threadCount =>
      nodes.where((n) => n.kind == StarMapNodeKind.loop).length;
  int get riftCount =>
      nodes.where((n) => n.kind == StarMapNodeKind.rift).length;
  int get secretCount => nodes.where((n) => n.isSecret).length;

  /// 当前星图投影中的人物类透镜候选（直接从当前投影派生，含全知秘密人物并随历史切片同步）。
  List<({String id, String name})> get viewerLensCandidates => nodes
      .where((n) => n.isViewerLensCandidate)
      .map((n) => (id: n.id, name: n.label))
      .toList(growable: false);
  int get activeEdgeCount => edges.where((e) => !e.isInvalid).length;
  int get invalidEdgeCount => edges.where((e) => e.isInvalid).length;
  int get activeZoneCount => nodes.where((n) => n.zone == 'active').length;
  int get bridgeZoneCount => nodes.where((n) => n.zone == 'bridge').length;
  int get farZoneCount => nodes.where((n) => n.zone == 'far').length;
  bool get hasZoneStats =>
      activeZoneCount + bridgeZoneCount + farZoneCount > 0;
}

/// 单条召回透视候选记录。
@immutable
class RecallCandidateVm {
  const RecallCandidateVm({
    required this.id,
    required this.label,
    required this.kind,
    required this.score,
    required this.included,
    required this.reason,
    required this.nodeId,
    required this.floor,
    required this.excerpt,
    this.knownToActor = true,
    this.itemKind = '',
    this.isBridge = false,
  });

  final String id;
  final String label;
  final StarMapNodeKind kind;
  final double score;
  final bool included;
  final String reason;
  final String nodeId;
  final int floor;
  final String excerpt;
  final bool knownToActor;

  /// 后端原始条目类别（`event | fact | state | thread | entity | bridge | clock | tracker` 等）。
  final String itemKind;

  /// 是否来自刚出窗的热桥接区。
  final bool isBridge;
}

/// 召回透视（Recall X-Ray）快照。
@immutable
class RecallXRayVm {
  const RecallXRayVm({
    required this.recallId,
    required this.tokenBudget,
    required this.tokenUsed,
    required this.seedNodeIds,
    required this.activeNodeIds,
    required this.activeEdgeIds,
    required this.candidates,
    this.mode = 'preview',
    this.memoryBudget,
    this.memoryUsed,
    this.bridgeNodeIds = const <String>{},
    this.selectedEdgeIds = const <String>{},
  });

  final String recallId;
  final int tokenBudget;
  final int tokenUsed;
  final Set<String> seedNodeIds;
  final Set<String> activeNodeIds;
  final Set<String> activeEdgeIds;
  final List<RecallCandidateVm> candidates;

  /// 后端透视模式：`last_generation`（上轮生成实测）或 `preview`（实时召回预览）。
  final String mode;
  final int? memoryBudget;
  final int? memoryUsed;
  final Set<String> bridgeNodeIds;
  final Set<String> selectedEdgeIds;

  bool get isLastGeneration => mode == 'last_generation';

  StarMapRecallWave toRecallWave({
    String? overrideRecallId,
    Set<String>? focusSeed,
  }) => StarMapRecallWave(
    recallId: overrideRecallId ?? recallId,
    seedNodeIds: focusSeed ?? seedNodeIds,
    activeNodeIds: activeNodeIds,
    activeEdgeIds: selectedEdgeIds.isEmpty
        ? activeEdgeIds
        : <String>{...activeEdgeIds, ...selectedEdgeIds},
  );
}

/// Commit DAG 世界线分支或命名书签。
@immutable
class BranchRefVm {
  const BranchRefVm({
    required this.id,
    required this.name,
    required this.isBookmark,
    required this.headFloor,
    required this.clockLabel,
    required this.updatedAtLabel,
    required this.excerpt,
    this.isActive = false,
    this.parentName,
  });

  final String id;
  final String name;
  final bool isBookmark;
  final int headFloor;
  final String clockLabel;
  final String updatedAtLabel;
  final String excerpt;
  final bool isActive;
  final String? parentName;

  BranchRefVm copyWith({bool? isActive, int? headFloor}) {
    return BranchRefVm(
      id: id,
      name: name,
      isBookmark: isBookmark,
      headFloor: headFloor ?? this.headFloor,
      clockLabel: clockLabel,
      updatedAtLabel: updatedAtLabel,
      excerpt: excerpt,
      isActive: isActive ?? this.isActive,
      parentName: parentName,
    );
  }
}

/// 舞台完整运行时状态视图模型。
@immutable
class StageStateVm {
  const StageStateVm({
    required this.session,
    required this.activeModelId,
    this.hasModelOverride = false,
    required this.epistemicStrict,
    required this.enableAgentTools,
    this.autoExtractMemory = false,
    this.enableDirector = false,
    this.directorMode = sdk.DirectorMode.director,
    this.directorPreview = false,
    this.directorNotes = const <sdk.DirectorNote>[],
    this.avoidanceAnchors = const <sdk.AvoidanceAnchor>[],
    required this.passages,
    required this.trackers,
    required this.inventory,
    required this.entities,
    required this.claims,
    required this.threads,
    required this.starMap,
    required this.recallXRay,
    required this.branches,
    this.microFrontendHtml,
    this.microFrontendTitle,
    this.microFrontendState = const <String, Object?>{},
    this.headCommitId,
    this.isGenerating = false,
  });

  final SessionSummaryVm session;
  final String activeModelId;
  final bool hasModelOverride;
  final bool epistemicStrict;
  final bool enableAgentTools;
  final bool autoExtractMemory;
  final bool enableDirector;
  final sdk.DirectorMode directorMode;
  final bool directorPreview;
  final List<sdk.DirectorNote> directorNotes;
  final List<sdk.AvoidanceAnchor> avoidanceAnchors;
  final List<PassageVm> passages;
  final List<TrackerValueVm> trackers;
  final List<InventoryEntryVm> inventory;
  final List<EntityVm> entities;
  final List<ClaimVm> claims;
  final List<ThreadVm> threads;
  final StarMapProjectionVm starMap;
  final RecallXRayVm recallXRay;
  final List<BranchRefVm> branches;
  final String? microFrontendHtml;
  final String? microFrontendTitle;
  final Map<String, Object?> microFrontendState;
  final String? headCommitId;
  final bool isGenerating;

  /// 当前活跃提交头（原生直取后端 `headCommitId`，演示模式按末层节点 ID 推导）。
  String get resolvedHeadCommitId =>
      (headCommitId != null && headCommitId!.isNotEmpty)
      ? headCommitId!
      : (passages.isEmpty ? '' : passages.last.id);

  StyleVm? get activeStyle {
    final snapshot = session.snapshot;
    final style = snapshot?.styleOverride ?? snapshot?.scenarioSnapshot.style;
    return style == null ? null : StyleVm.fromSdk(style);
  }

  bool get hasTrackers => trackers.isNotEmpty;
  bool get hasMicroFrontend =>
      microFrontendHtml != null && microFrontendHtml!.trim().isNotEmpty;
  List<String> get remoteMediaOrigins =>
      session.snapshot?.scenarioSnapshot.mediaOrigins ?? const <String>[];
  bool get hasRemoteMediaOrigins => remoteMediaOrigins.isNotEmpty;
  String get activeBranchId =>
      branches.where((b) => b.isActive).firstOrNull?.id ??
      session.snapshot?.activeBranchRefId ??
      session.activeBranchName;

  Set<String> get microAssetIds => {
    ...?session.snapshot?.scenarioSnapshot.imageAssetIds,
    ?session.snapshot?.playerAvatarAssetId,
    for (final item in allIllustrations) item.assetId,
  };

  List<IllustrationCandidateVm> get allIllustrations {
    final result = <IllustrationCandidateVm>[];
    for (final p in passages) {
      for (final card in p.illustrations) {
        result.addAll(card.candidates);
      }
    }
    return result;
  }

  StageStateVm copyWith({
    SessionSummaryVm? session,
    String? activeModelId,
    bool? hasModelOverride,
    bool? epistemicStrict,
    bool? enableAgentTools,
    bool? autoExtractMemory,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
    List<sdk.AvoidanceAnchor>? avoidanceAnchors,
    List<PassageVm>? passages,
    List<TrackerValueVm>? trackers,
    List<InventoryEntryVm>? inventory,
    List<EntityVm>? entities,
    List<ClaimVm>? claims,
    List<ThreadVm>? threads,
    StarMapProjectionVm? starMap,
    RecallXRayVm? recallXRay,
    List<BranchRefVm>? branches,
    Map<String, Object?>? microFrontendState,
    String? headCommitId,
    bool? isGenerating,
  }) {
    return StageStateVm(
      session: session ?? this.session,
      activeModelId: activeModelId ?? this.activeModelId,
      hasModelOverride: hasModelOverride ?? this.hasModelOverride,
      epistemicStrict: epistemicStrict ?? this.epistemicStrict,
      enableAgentTools: enableAgentTools ?? this.enableAgentTools,
      autoExtractMemory: autoExtractMemory ?? this.autoExtractMemory,
      enableDirector: enableDirector ?? this.enableDirector,
      directorMode: directorMode ?? this.directorMode,
      directorPreview: directorPreview ?? this.directorPreview,
      directorNotes: directorNotes ?? this.directorNotes,
      avoidanceAnchors: avoidanceAnchors ?? this.avoidanceAnchors,
      passages: passages ?? this.passages,
      trackers: trackers ?? this.trackers,
      inventory: inventory ?? this.inventory,
      entities: entities ?? this.entities,
      claims: claims ?? this.claims,
      threads: threads ?? this.threads,
      starMap: starMap ?? this.starMap,
      recallXRay: recallXRay ?? this.recallXRay,
      branches: branches ?? this.branches,
      microFrontendHtml: microFrontendHtml,
      microFrontendTitle: microFrontendTitle,
      microFrontendState: microFrontendState ?? this.microFrontendState,
      headCommitId: headCommitId ?? this.headCommitId,
      isGenerating: isGenerating ?? this.isGenerating,
    );
  }
}

/// 媒体项引用来源标签（如「角色头像 · 沈清梧」）。
@immutable
class MediaReferenceVm {
  const MediaReferenceVm({
    required this.targetKind,
    required this.targetId,
    required this.label,
  });

  final String targetKind;
  final String targetId;
  final String label;
}

/// 资源库「图片与音频」媒体条目。
enum MediaItemKind { image, audio }

@immutable
class MediaItemVm {
  const MediaItemVm({
    required this.id,
    required this.assetId,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.group,
    this.resolvedImage,
    this.mimeType = 'image/png',
    this.quote,
    this.modelName,
    this.styleName,
    this.positivePrompt,
    this.negativePrompt,
    this.seed,
    this.width = 1280,
    this.height = 800,
    this.durationSeconds = 0,
    this.fileSizeBytes = 0,
    this.isStarred = false,
    this.isNsfw = false,
    this.lineageOperation,
    this.parentMediaId,
    this.parentLabel,
    this.references = const <MediaReferenceVm>[],
    this.createdAtLabel = '刚刚',
  });

  final String id;
  final String assetId;
  final MediaItemKind kind;
  final String title;
  final String subtitle;
  final String group;
  final ImageProvider? resolvedImage;
  final String mimeType;
  final String? quote;
  final String? modelName;
  final String? styleName;
  final String? positivePrompt;
  final String? negativePrompt;
  final int? seed;
  final int width;
  final int height;
  final int durationSeconds;
  final int fileSizeBytes;
  final bool isStarred;
  final bool isNsfw;
  final String? lineageOperation;
  final String? parentMediaId;
  final String? parentLabel;
  final List<MediaReferenceVm> references;
  final String createdAtLabel;

  ImageProvider get image => resolvedImage ?? DemoArtFactory.imageFor(assetId);

  LightboxImageItem toLightboxItem() => LightboxImageItem(
    id: id,
    image: image,
    quote: quote ?? title,
    positivePrompt: positivePrompt,
    negativePrompt: negativePrompt,
    modelName: modelName,
    styleName: styleName,
    seed: seed,
    width: width,
    height: height,
    isStarred: isStarred,
    isNsfw: isNsfw,
    lineageOperation: lineageOperation,
    parentItemId: parentMediaId,
    parentLabel: parentLabel,
  );

  MediaItemVm copyWith({
    String? group,
    bool? isStarred,
    bool? isNsfw,
    List<MediaReferenceVm>? references,
  }) {
    return MediaItemVm(
      id: id,
      assetId: assetId,
      kind: kind,
      title: title,
      subtitle: subtitle,
      group: group ?? this.group,
      resolvedImage: resolvedImage,
      mimeType: mimeType,
      quote: quote,
      modelName: modelName,
      styleName: styleName,
      positivePrompt: positivePrompt,
      negativePrompt: negativePrompt,
      seed: seed,
      width: width,
      height: height,
      durationSeconds: durationSeconds,
      fileSizeBytes: fileSizeBytes,
      isStarred: isStarred ?? this.isStarred,
      isNsfw: isNsfw ?? this.isNsfw,
      lineageOperation: lineageOperation,
      parentMediaId: parentMediaId,
      parentLabel: parentLabel,
      references: references ?? this.references,
      createdAtLabel: createdAtLabel,
    );
  }
}

/// 服务提供方类别。
enum ProviderKind { llm, image, tts, stt, search, mcp }

/// 大语言模型官方后端大类（决定采样与思考预算可见参数集）。
enum LlmBackendKindVm {
  openAiCompat('open_ai_compat', 'OpenAI 兼容'),
  gemini('gemini', 'Gemini'),
  anthropic('anthropic', 'Anthropic'),
  ollama('ollama', 'Ollama');

  const LlmBackendKindVm(this.wireValue, this.label);
  final String wireValue;
  final String label;

  static LlmBackendKindVm fromPresetKey(String presetKey) =>
      switch (presetKey.trim().toLowerCase()) {
        'anthropic' => LlmBackendKindVm.anthropic,
        'gemini' => LlmBackendKindVm.gemini,
        'ollama' => LlmBackendKindVm.ollama,
        _ => LlmBackendKindVm.openAiCompat,
      };
}

/// OpenAI 与 Gemini 推理强度。null 表示自动。
enum LlmReasoningEffortVm {
  off('none', '关闭'),
  low('low', '低'),
  medium('medium', '中'),
  high('high', '高'),
  xhigh('xhigh', '极高');

  const LlmReasoningEffortVm(this.wireValue, this.label);
  final String wireValue;
  final String label;
}

enum LlmStreamModeVm { streaming, pseudoStream }

const defaultLlmContextWindow = 128000;

/// 官方内置模型槽位与第三方插件槽位键定义（与后端 `model_slot` 保持一致）。
abstract final class VelariaModelSlots {
  static const String historian = 'historian';
  static const String director = 'director';
  static const String embedding = 'embedding';
  static const String rerank = 'rerank';
  static const String promptWriter = 'prompt_writer';
  static const String voiceDirector = 'voice_director';
  static const String assistant = 'assistant';

  /// 严格绑定槽位：未指定时后端自动跳过，不回落默认正文模型。
  static const Set<String> strictSlots = <String>{
    historian,
    embedding,
    rerank,
  };

  static String pluginSlotKey(String pluginId, String slotId) =>
      'plugin:$pluginId:$slotId';

  static bool isStrictSlot(String slotKey) => strictSlots.contains(slotKey);
}

/// 统一模型、媒体、搜索与 MCP 服务配置条目。
@immutable
class ProviderVm {
  const ProviderVm({
    required this.id,
    required this.kind,
    required this.name,
    required this.presetKey,
    required this.endpoint,
    required this.modelId,
    this.hasApiKey = false,
    this.apiKeyMask = '',
    this.isDefault = false,
    this.enabled = true,
    this.transportNote = '',
    this.temperature,
    this.topP,
    this.contextWindow,
    this.streamMode = LlmStreamModeVm.streaming,
    this.maxOutputTokens,
    this.topK,
    this.frequencyPenalty,
    this.presencePenalty,
    this.thinkingBudget,
    this.reasoningEffort,
    this.extraHeaders = const <String, String>{},
    this.extraBodyJson = '',
  });

  final String id;
  final ProviderKind kind;
  final String name;
  final String presetKey;
  final String endpoint;
  final String modelId;
  final bool hasApiKey;
  final String apiKeyMask;

  /// 默认标记：对 LLM 表示「默认正文 AI」（单选互斥）。
  final bool isDefault;
  final bool enabled;
  final String transportNote;

  /// LLM 官方采样与思考预算参数（仅 `ProviderKind.llm` 使用）。
  final double? temperature;
  final double? topP;
  final int? contextWindow;
  final LlmStreamModeVm streamMode;
  final int? maxOutputTokens;
  final int? topK;
  final double? frequencyPenalty;
  final double? presencePenalty;
  final int? thinkingBudget;
  final LlmReasoningEffortVm? reasoningEffort;

  /// LLM 自定义 HTTP 请求头与附加请求体 JSON 对象（仅 `ProviderKind.llm` 使用）。
  final Map<String, String> extraHeaders;
  final String extraBodyJson;

  LlmBackendKindVm get llmBackend => LlmBackendKindVm.fromPresetKey(presetKey);

  ProviderVm copyWith({
    String? id,
    String? name,
    String? presetKey,
    String? endpoint,
    String? modelId,
    bool? hasApiKey,
    String? apiKeyMask,
    bool? isDefault,
    bool? enabled,
    String? transportNote,
    double? temperature,
    bool clearTemperature = false,
    double? topP,
    bool clearTopP = false,
    int? contextWindow,
    LlmStreamModeVm? streamMode,
    int? maxOutputTokens,
    bool clearMaxOutputTokens = false,
    int? topK,
    bool clearTopK = false,
    double? frequencyPenalty,
    bool clearFrequencyPenalty = false,
    double? presencePenalty,
    bool clearPresencePenalty = false,
    int? thinkingBudget,
    bool clearThinkingBudget = false,
    LlmReasoningEffortVm? reasoningEffort,
    bool clearReasoningEffort = false,
    Map<String, String>? extraHeaders,
    String? extraBodyJson,
  }) {
    return ProviderVm(
      id: id ?? this.id,
      kind: kind,
      name: name ?? this.name,
      presetKey: presetKey ?? this.presetKey,
      endpoint: endpoint ?? this.endpoint,
      modelId: modelId ?? this.modelId,
      hasApiKey: hasApiKey ?? this.hasApiKey,
      apiKeyMask: apiKeyMask ?? this.apiKeyMask,
      isDefault: isDefault ?? this.isDefault,
      enabled: enabled ?? this.enabled,
      transportNote: transportNote ?? this.transportNote,
      temperature: clearTemperature ? null : (temperature ?? this.temperature),
      topP: clearTopP ? null : (topP ?? this.topP),
      contextWindow: contextWindow ?? this.contextWindow,
      streamMode: streamMode ?? this.streamMode,
      maxOutputTokens: clearMaxOutputTokens
          ? null
          : (maxOutputTokens ?? this.maxOutputTokens),
      topK: clearTopK ? null : (topK ?? this.topK),
      frequencyPenalty: clearFrequencyPenalty
          ? null
          : (frequencyPenalty ?? this.frequencyPenalty),
      presencePenalty: clearPresencePenalty
          ? null
          : (presencePenalty ?? this.presencePenalty),
      thinkingBudget: clearThinkingBudget
          ? null
          : (thinkingBudget ?? this.thinkingBudget),
      reasoningEffort: clearReasoningEffort
          ? null
          : (reasoningEffort ?? this.reasoningEffort),
      extraHeaders: extraHeaders ?? this.extraHeaders,
      extraBodyJson: extraBodyJson ?? this.extraBodyJson,
    );
  }
}

/// 生图后端大类。
enum ImageBackendKind {
  nai('NovelAI (V4.5/V5)', 'NAI'),
  comfyUi('ComfyUI 工作流', 'ComfyUI'),
  openAi('OpenAI 兼容', 'OpenAI');

  const ImageBackendKind(this.label, this.shortTag);
  final String label;
  final String shortTag;
}

/// 提示词与角色展开格式。
enum ImagePromptModeVm {
  tags('标签型'),
  hybrid('混合型'),
  natural('自然语言');

  const ImagePromptModeVm(this.label);
  final String label;
}

/// 默认画幅档位。
enum ImageSizePresetVm {
  portrait('竖图', '832×1216', 832, 1216),
  landscape('横图', '1216×832', 1216, 832),
  square('方图', '1024×1024', 1024, 1024),
  custom('自定义', '手填宽高', 832, 1216);

  const ImageSizePresetVm(
    this.label,
    this.dimensionHint,
    this.defaultWidth,
    this.defaultHeight,
  );
  final String label;
  final String dimensionHint;
  final int defaultWidth;
  final int defaultHeight;
}

/// NovelAI 5 款官方模型。
enum NaiModelVm {
  naiDiffusion5Full('nai-diffusion-5-full', 'NAI V5 Full'),
  naiDiffusion5FullMedium('nai-diffusion-5-full-medium', 'NAI V5 Full Medium'),
  naiDiffusion5Curated('nai-diffusion-5-curated', 'NAI V5 Curated'),
  naiDiffusion45Full('nai-diffusion-4-5-full', 'NAI V4.5 Full'),
  naiDiffusion45Curated('nai-diffusion-4-5-curated', 'NAI V4.5 Curated');

  const NaiModelVm(this.wireValue, this.label);
  final String wireValue;
  final String label;
}

/// NovelAI 7 种采样器。
enum NaiSamplerVm {
  kEulerAncestral(
    'k_euler_ancestral',
    'Euler Ancestral (k_euler_ancestral)',
    'Euler A',
  ),
  kEuler('k_euler', 'Euler (k_euler)', 'Euler'),
  kDpmpp2sAncestral(
    'k_dpmpp_2s_ancestral',
    'DPM++ 2S Ancestral (k_dpmpp_2s_ancestral)',
    'DPM++ 2SA',
  ),
  kDpmpp2m('k_dpmpp_2m', 'DPM++ 2M (k_dpmpp_2m)', 'DPM++ 2M'),
  kDpmpp2mSde(
    'k_dpmpp_2m_sde',
    'DPM++ 2M SDE (k_dpmpp_2m_sde)',
    'DPM++ 2M SDE',
  ),
  kDpmppSde('k_dpmpp_sde', 'DPM++ SDE (k_dpmpp_sde)', 'DPM++ SDE'),
  ddim('ddim', 'DDIM (ddim)', 'DDIM');

  const NaiSamplerVm(this.wireValue, this.label, this.shortLabel);
  final String wireValue;
  final String label;
  final String shortLabel;
}

/// NovelAI 4 种噪声调度。
enum NaiNoiseScheduleVm {
  karras('karras', 'Karras (推荐)', 'Karras'),
  native('native', 'Native', 'Native'),
  exponential('exponential', 'Exponential', 'Exp'),
  polyexponential('polyexponential', 'Polyexponential', 'PolyExp');

  const NaiNoiseScheduleVm(this.wireValue, this.label, this.shortLabel);
  final String wireValue;
  final String label;
  final String shortLabel;
}

String _formatCompactNum(double value) {
  if (value == value.roundToDouble()) {
    return value.round().toString();
  }
  return value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// NovelAI 完整采样参数。
@immutable
class NaiSamplingParamsVm {
  const NaiSamplingParamsVm({
    this.model = NaiModelVm.naiDiffusion5Full,
    this.steps = 23,
    this.scale = 5.0,
    this.cfgRescale = 0.0,
    this.sampler = NaiSamplerVm.kEulerAncestral,
    this.noiseSchedule = NaiNoiseScheduleVm.karras,
    this.useCharCaptions = true,
    this.legacyUc = false,
    this.varietyBoost = false,
    this.decrisper = false,
    this.seed,
    this.editStrength = 0.55,
    this.editNoise = 0.05,
  });

  final NaiModelVm model;
  final int steps;
  final double scale;
  final double cfgRescale;
  final NaiSamplerVm sampler;
  final NaiNoiseScheduleVm noiseSchedule;
  final bool useCharCaptions;
  final bool legacyUc;
  final bool varietyBoost;
  final bool decrisper;
  final int? seed;
  final double editStrength;
  final double editNoise;

  String get cardSummary =>
      '${model.label} · $steps 步 · CFG ${_formatCompactNum(scale)}';

  String get advancedCapsuleSummary {
    final parts = <String>[
      '$steps 步',
      'CFG ${_formatCompactNum(scale)}',
      sampler.shortLabel,
      noiseSchedule.shortLabel,
      if (useCharCaptions) '多角色',
    ];
    return '后端高级参数 · ${parts.join(' · ')}';
  }

  NaiSamplingParamsVm copyWith({
    NaiModelVm? model,
    int? steps,
    double? scale,
    double? cfgRescale,
    NaiSamplerVm? sampler,
    NaiNoiseScheduleVm? noiseSchedule,
    bool? useCharCaptions,
    bool? legacyUc,
    bool? varietyBoost,
    bool? decrisper,
    int? seed,
    bool clearSeed = false,
    double? editStrength,
    double? editNoise,
  }) {
    return NaiSamplingParamsVm(
      model: model ?? this.model,
      steps: steps ?? this.steps,
      scale: scale ?? this.scale,
      cfgRescale: cfgRescale ?? this.cfgRescale,
      sampler: sampler ?? this.sampler,
      noiseSchedule: noiseSchedule ?? this.noiseSchedule,
      useCharCaptions: useCharCaptions ?? this.useCharCaptions,
      legacyUc: legacyUc ?? this.legacyUc,
      varietyBoost: varietyBoost ?? this.varietyBoost,
      decrisper: decrisper ?? this.decrisper,
      seed: clearSeed ? null : (seed ?? this.seed),
      editStrength: editStrength ?? this.editStrength,
      editNoise: editNoise ?? this.editNoise,
    );
  }
}

/// ComfyUI 工作流参数。
@immutable
class ComfyProfileParamsVm {
  const ComfyProfileParamsVm({this.workflowJson = ''});

  final String workflowJson;

  ComfyProfileParamsVm copyWith({String? workflowJson}) =>
      ComfyProfileParamsVm(workflowJson: workflowJson ?? this.workflowJson);
}

enum OpenAiImageApiModeVm {
  images('Images 接口'),
  chat('Chat 接口');

  const OpenAiImageApiModeVm(this.label);
  final String label;
}

enum OpenAiImageSizeParamVm {
  size('size (标准宽高)'),
  aspectRatio('aspect_ratio (画幅比)'),
  none('不传尺寸参数');

  const OpenAiImageSizeParamVm(this.label);
  final String label;
}

enum OpenAiImageResponseFormatVm {
  auto('自动'),
  b64Json('b64_json'),
  url('url');

  const OpenAiImageResponseFormatVm(this.label);
  final String label;
}

/// OpenAI 兼容生图参数。
@immutable
class OpenAiImageParamsVm {
  const OpenAiImageParamsVm({
    this.model = 'gpt-image-1',
    this.apiMode = OpenAiImageApiModeVm.images,
    this.sizeParam = OpenAiImageSizeParamVm.size,
    this.responseFormat = OpenAiImageResponseFormatVm.auto,
    this.quality = '',
    this.extraBodyJson = '',
  });

  final String model;
  final OpenAiImageApiModeVm apiMode;
  final OpenAiImageSizeParamVm sizeParam;
  final OpenAiImageResponseFormatVm responseFormat;
  final String quality;
  final String extraBodyJson;

  OpenAiImageParamsVm copyWith({
    String? model,
    OpenAiImageApiModeVm? apiMode,
    OpenAiImageSizeParamVm? sizeParam,
    OpenAiImageResponseFormatVm? responseFormat,
    String? quality,
    String? extraBodyJson,
  }) {
    return OpenAiImageParamsVm(
      model: model ?? this.model,
      apiMode: apiMode ?? this.apiMode,
      sizeParam: sizeParam ?? this.sizeParam,
      responseFormat: responseFormat ?? this.responseFormat,
      quality: quality ?? this.quality,
      extraBodyJson: extraBodyJson ?? this.extraBodyJson,
    );
  }
}

/// 独立可复用的生图连接（拼车 / NovelAI 官方 / ComfyUI / OpenAI）。
/// 归一化服务接口地址的 origin（scheme + lowercase host + port），
/// 用于识别主机/协议/端口变更，防止将旧服务商凭据误发给新主机。
String normalizedEndpointOrigin(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return trimmed.toLowerCase();
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final port = uri.hasPort
      ? uri.port
      : (scheme == 'https' ? 443 : (scheme == 'http' ? 80 : 0));
  return '$scheme://$host:$port';
}

/// 判断两个接口地址的 origin（scheme / host / port）是否发生变化。
bool hasEndpointOriginChanged(String before, String after) {
  final a = normalizedEndpointOrigin(before);
  final b = normalizedEndpointOrigin(after);
  if (a.isEmpty && b.isEmpty) return false;
  return a != b;
}

@immutable
class ImageConnectionVm {
  const ImageConnectionVm({
    required this.id,
    required this.name,
    required this.backendType,
    required this.endpoint,
    this.autoAppendPath = true,
    this.authHeaderName,
    this.hasSecret = false,
    this.secretMask = '',
    this.timeoutMs = 120000,
  });

  final String id;
  final String name;
  final ImageBackendKind backendType;
  final String endpoint;
  final bool autoAppendPath;
  final String? authHeaderName;
  final bool hasSecret;
  final String secretMask;
  final int timeoutMs;

  ImageConnectionVm copyWith({
    String? name,
    ImageBackendKind? backendType,
    String? endpoint,
    bool? autoAppendPath,
    String? authHeaderName,
    bool clearAuthHeaderName = false,
    bool? hasSecret,
    String? secretMask,
    int? timeoutMs,
  }) {
    return ImageConnectionVm(
      id: id,
      name: name ?? this.name,
      backendType: backendType ?? this.backendType,
      endpoint: endpoint ?? this.endpoint,
      autoAppendPath: autoAppendPath ?? this.autoAppendPath,
      authHeaderName: clearAuthHeaderName
          ? null
          : (authHeaderName ?? this.authHeaderName),
      hasSecret: hasSecret ?? this.hasSecret,
      secretMask: secretMask ?? this.secretMask,
      timeoutMs: timeoutMs ?? this.timeoutMs,
    );
  }
}

/// 配套生图写词 LLM 预设（8 套内置 + 自定义）。
@immutable
class ImagePromptPresetVm {
  const ImagePromptPresetVm({
    required this.id,
    required this.name,
    required this.backendType,
    this.note = '',
    this.builtin = false,
    this.multiPanel = false,
    this.systemRules = '',
    this.extraRules = '',
    this.contextTemplate = '',
  });

  final String id;
  final String name;
  final ImageBackendKind backendType;
  final String note;
  final bool builtin;
  final bool multiPanel;
  final String systemRules;
  final String extraRules;
  final String contextTemplate;

  ImagePromptPresetVm copyWith({
    String? name,
    ImageBackendKind? backendType,
    String? note,
    bool? builtin,
    bool? multiPanel,
    String? systemRules,
    String? extraRules,
    String? contextTemplate,
  }) {
    return ImagePromptPresetVm(
      id: id,
      name: name ?? this.name,
      backendType: backendType ?? this.backendType,
      note: note ?? this.note,
      builtin: builtin ?? this.builtin,
      multiPanel: multiPanel ?? this.multiPanel,
      systemRules: systemRules ?? this.systemRules,
      extraRules: extraRules ?? this.extraRules,
      contextTemplate: contextTemplate ?? this.contextTemplate,
    );
  }
}

/// 画风 / 正负面词缀预设（完整对接 Wave 4.5A `ImageStylePreset`）。
@immutable
class ImageStylePresetVm {
  const ImageStylePresetVm({
    required this.id,
    required this.name,
    this.backendType = ImageBackendKind.nai,
    this.builtin = false,
    this.positivePrefix = '',
    this.positiveSuffix = '',
    this.negativePrompt = '',
    this.isDefault = false,
  });

  final String id;
  final String name;
  final ImageBackendKind backendType;
  final bool builtin;
  final String positivePrefix;
  final String positiveSuffix;
  final String negativePrompt;
  final bool isDefault;

  ImageStylePresetVm copyWith({
    String? name,
    ImageBackendKind? backendType,
    bool? builtin,
    String? positivePrefix,
    String? positiveSuffix,
    String? negativePrompt,
    bool? isDefault,
  }) {
    return ImageStylePresetVm(
      id: id,
      name: name ?? this.name,
      backendType: backendType ?? this.backendType,
      builtin: builtin ?? this.builtin,
      positivePrefix: positivePrefix ?? this.positivePrefix,
      positiveSuffix: positiveSuffix ?? this.positiveSuffix,
      negativePrompt: negativePrompt ?? this.negativePrompt,
      isDefault: isDefault ?? this.isDefault,
    );
  }
}

/// 完整生图模型方案（一选联动连接、写词预设、画风、画幅与专属参数）。
@immutable
class ImageProfileVm {
  const ImageProfileVm({
    required this.id,
    required this.name,
    this.backendType = ImageBackendKind.nai,
    this.connectionId,
    this.baseUrl = '',
    this.promptMode = ImagePromptModeVm.tags,
    this.llmPresetId,
    this.defaultStylePresetId,
    this.defaultSize = ImageSizePresetVm.portrait,
    this.width = 832,
    this.height = 1216,
    this.coverAssetId,
    this.resolvedCover,
    this.naiParams = const NaiSamplingParamsVm(),
    this.comfyParams = const ComfyProfileParamsVm(),
    this.openaiParams = const OpenAiImageParamsVm(),
    this.isDefault = false,
  });

  final String id;
  final String name;
  final ImageBackendKind backendType;
  final String? connectionId;
  final String baseUrl;
  final ImagePromptModeVm promptMode;
  final String? llmPresetId;
  final String? defaultStylePresetId;
  final ImageSizePresetVm defaultSize;
  final int width;
  final int height;
  final String? coverAssetId;
  final ImageProvider? resolvedCover;
  final NaiSamplingParamsVm naiParams;
  final ComfyProfileParamsVm comfyParams;
  final OpenAiImageParamsVm openaiParams;
  final bool isDefault;

  int get effectiveWidth => defaultSize == ImageSizePresetVm.custom
      ? width
      : defaultSize.defaultWidth;

  int get effectiveHeight => defaultSize == ImageSizePresetVm.custom
      ? height
      : defaultSize.defaultHeight;

  bool get supportsMultiPanel =>
      backendType == ImageBackendKind.nai ||
      backendType == ImageBackendKind.openAi;

  bool get hasCover => coverAssetId != null && coverAssetId!.trim().isNotEmpty;

  ImageProvider? get coverImage =>
      resolvedCover ??
      (!hasCover
          ? null
          : DemoArtFactory.imageFor(coverAssetId!, width: 160, height: 220));

  String get summarySubtitle => switch (backendType) {
    ImageBackendKind.nai => naiParams.cardSummary,
    ImageBackendKind.comfyUi =>
      'ComfyUI 工作流 · $effectiveWidth×$effectiveHeight',
    ImageBackendKind.openAi =>
      '${openaiParams.model.trim().isEmpty ? 'OpenAI Image' : openaiParams.model.trim()} · ${openaiParams.apiMode == OpenAiImageApiModeVm.chat ? 'Chat' : 'Images'}',
  };

  ImageProfileVm copyWith({
    String? name,
    ImageBackendKind? backendType,
    String? connectionId,
    bool clearConnectionId = false,
    String? baseUrl,
    ImagePromptModeVm? promptMode,
    String? llmPresetId,
    bool clearLlmPresetId = false,
    String? defaultStylePresetId,
    bool clearDefaultStylePresetId = false,
    ImageSizePresetVm? defaultSize,
    int? width,
    int? height,
    String? coverAssetId,
    bool clearCoverAssetId = false,
    ImageProvider? resolvedCover,
    NaiSamplingParamsVm? naiParams,
    ComfyProfileParamsVm? comfyParams,
    OpenAiImageParamsVm? openaiParams,
    bool? isDefault,
  }) {
    final nextCoverId = clearCoverAssetId
        ? null
        : (coverAssetId ?? this.coverAssetId);
    final nextResolved = clearCoverAssetId
        ? null
        : (resolvedCover ??
              (coverAssetId != null && coverAssetId != this.coverAssetId
                  ? null
                  : this.resolvedCover));
    return ImageProfileVm(
      id: id,
      name: name ?? this.name,
      backendType: backendType ?? this.backendType,
      connectionId: clearConnectionId
          ? null
          : (connectionId ?? this.connectionId),
      baseUrl: baseUrl ?? this.baseUrl,
      promptMode: promptMode ?? this.promptMode,
      llmPresetId: clearLlmPresetId ? null : (llmPresetId ?? this.llmPresetId),
      defaultStylePresetId: clearDefaultStylePresetId
          ? null
          : (defaultStylePresetId ?? this.defaultStylePresetId),
      defaultSize: defaultSize ?? this.defaultSize,
      width: width ?? this.width,
      height: height ?? this.height,
      coverAssetId: nextCoverId,
      resolvedCover: nextResolved,
      naiParams: naiParams ?? this.naiParams,
      comfyParams: comfyParams ?? this.comfyParams,
      openaiParams: openaiParams ?? this.openaiParams,
      isDefault: isDefault ?? this.isDefault,
    );
  }
}

/// 5 家官方支持的 TTS 引擎。
enum TtsProviderKindVm {
  openAi('OpenAI TTS', 'https://api.openai.com/v1'),
  fishAudio('Fish Audio', 'https://api.fish.audio/v1'),
  miMo('MiMo TTS', 'https://api.xiaomimimo.com/v1'),
  miniMax('MiniMax', 'https://api.minimax.chat/v1'),
  gptSovits('GPT-SoVITS', 'http://127.0.0.1:9880');

  const TtsProviderKindVm(this.label, this.defaultBaseUrl);
  final String label;
  final String defaultBaseUrl;
}

enum AudioFormatVm {
  mp3('MP3'),
  ogg('OGG / Opus'),
  wav('WAV');

  const AudioFormatVm(this.label);
  final String label;
}

enum FishAudioModelVm {
  s3ProFree('s3-pro-free', 'S3 Pro Free (s3-pro-free)'),
  s3Pro('s3-pro', 'S3 Pro (s3-pro)'),
  drama3('drama-3', 'Drama 3 戏剧版 (drama-3)');

  const FishAudioModelVm(this.wireValue, this.label);
  final String wireValue;
  final String label;
}

enum FishAudioLatencyVm {
  normal('normal', '标准画质 (normal)'),
  balanced('balanced', '低延迟均衡 (balanced)');

  const FishAudioLatencyVm(this.wireValue, this.label);
  final String wireValue;
  final String label;
}

@immutable
class FishAudioParamsVm {
  const FishAudioParamsVm({
    this.model = FishAudioModelVm.s3ProFree,
    this.latency = FishAudioLatencyVm.normal,
    this.normalize = true,
    this.emotionTags = true,
  });

  final FishAudioModelVm model;
  final FishAudioLatencyVm latency;
  final bool normalize;
  final bool emotionTags;

  FishAudioParamsVm copyWith({
    FishAudioModelVm? model,
    FishAudioLatencyVm? latency,
    bool? normalize,
    bool? emotionTags,
  }) {
    return FishAudioParamsVm(
      model: model ?? this.model,
      latency: latency ?? this.latency,
      normalize: normalize ?? this.normalize,
      emotionTags: emotionTags ?? this.emotionTags,
    );
  }
}

enum MimoModelVm {
  mimoV25Tts('mimo-v2.5-tts', 'MiMo V2.5 TTS (预设音色)'),
  mimoV25TtsVoicedesign(
    'mimo-v2.5-tts-voicedesign',
    'MiMo V2.5 VoiceDesign (自然语言捏声)',
  );

  const MimoModelVm(this.wireValue, this.label);
  final String wireValue;
  final String label;
}

/// MiMo-V2.5-TTS 9 款官方预设音色。
const List<(String id, String label)> kMimoPresetVoices = <(String, String)>[
  ('mimo_default', '默认音色'),
  ('冰糖', '冰糖'),
  ('茉莉', '茉莉'),
  ('苏打', '苏打'),
  ('白桦', '白桦'),
  ('Mia', 'Mia'),
  ('Chloe', 'Chloe'),
  ('Milo', 'Milo'),
  ('Dean', 'Dean'),
];

@immutable
class MimoParamsVm {
  const MimoParamsVm({
    this.model = MimoModelVm.mimoV25Tts,
    this.styleInstruction = '',
    this.emotionTags = true,
  });

  final MimoModelVm model;
  final String styleInstruction;
  final bool emotionTags;

  MimoParamsVm copyWith({
    MimoModelVm? model,
    String? styleInstruction,
    bool? emotionTags,
  }) {
    return MimoParamsVm(
      model: model ?? this.model,
      styleInstruction: styleInstruction ?? this.styleInstruction,
      emotionTags: emotionTags ?? this.emotionTags,
    );
  }
}

@immutable
class OpenAiTtsParamsVm {
  const OpenAiTtsParamsVm({
    this.model = 'gpt-4o-mini-tts',
    this.instructions = '',
    this.extraBodyJson = '',
  });

  final String model;
  final String instructions;
  final String extraBodyJson;

  OpenAiTtsParamsVm copyWith({
    String? model,
    String? instructions,
    String? extraBodyJson,
  }) {
    return OpenAiTtsParamsVm(
      model: model ?? this.model,
      instructions: instructions ?? this.instructions,
      extraBodyJson: extraBodyJson ?? this.extraBodyJson,
    );
  }
}

@immutable
class MiniMaxParamsVm {
  const MiniMaxParamsVm({
    this.groupId = '',
    this.model = 'speech-2.8-hd',
    this.sampleRate = 32000,
    this.bitrate = 128000,
    this.languageBoost = '',
  });

  final String groupId;
  final String model;
  final int sampleRate;
  final int bitrate;
  final String languageBoost;

  MiniMaxParamsVm copyWith({
    String? groupId,
    String? model,
    int? sampleRate,
    int? bitrate,
    String? languageBoost,
  }) {
    return MiniMaxParamsVm(
      groupId: groupId ?? this.groupId,
      model: model ?? this.model,
      sampleRate: sampleRate ?? this.sampleRate,
      bitrate: bitrate ?? this.bitrate,
      languageBoost: languageBoost ?? this.languageBoost,
    );
  }
}

@immutable
class GptSovitsParamsVm {
  const GptSovitsParamsVm({
    this.textLang = 'zh',
    this.promptLang = 'zh',
    this.refAudioPath = '',
    this.promptText = '',
    this.topK = 5,
    this.topP = 1.0,
    this.temperature = 1.0,
    this.textSplitMethod = 'cut5',
  });

  final String textLang;
  final String promptLang;
  final String refAudioPath;
  final String promptText;
  final int topK;
  final double topP;
  final double temperature;
  final String textSplitMethod;

  GptSovitsParamsVm copyWith({
    String? textLang,
    String? promptLang,
    String? refAudioPath,
    String? promptText,
    int? topK,
    double? topP,
    double? temperature,
    String? textSplitMethod,
  }) {
    return GptSovitsParamsVm(
      textLang: textLang ?? this.textLang,
      promptLang: promptLang ?? this.promptLang,
      refAudioPath: refAudioPath ?? this.refAudioPath,
      promptText: promptText ?? this.promptText,
      topK: topK ?? this.topK,
      topP: topP ?? this.topP,
      temperature: temperature ?? this.temperature,
      textSplitMethod: textSplitMethod ?? this.textSplitMethod,
    );
  }
}

/// 完整 5 家 TTS 方案视图模型。
@immutable
class TtsProfileVm {
  const TtsProfileVm({
    required this.id,
    required this.name,
    this.providerKind = TtsProviderKindVm.openAi,
    this.baseUrl = '',
    this.model = '',
    this.voiceId = '',
    this.narratorVoiceId,
    this.format = AudioFormatVm.mp3,
    this.speed = 1.0,
    this.volume = 1.0,
    this.instructions = '',
    this.hasSecret = false,
    this.secretMask = '',
    this.isDefault = false,
    this.openaiParams = const OpenAiTtsParamsVm(),
    this.fishAudioParams = const FishAudioParamsVm(),
    this.mimoParams = const MimoParamsVm(),
    this.minimaxParams = const MiniMaxParamsVm(),
    this.gptsovitsParams = const GptSovitsParamsVm(),
  });

  final String id;
  final String name;
  final TtsProviderKindVm providerKind;
  final String baseUrl;
  final String model;
  final String voiceId;
  final String? narratorVoiceId;
  final AudioFormatVm format;
  final double speed;
  final double volume;
  final String instructions;
  final bool hasSecret;
  final String secretMask;
  final bool isDefault;
  final OpenAiTtsParamsVm openaiParams;
  final FishAudioParamsVm fishAudioParams;
  final MimoParamsVm mimoParams;
  final MiniMaxParamsVm minimaxParams;
  final GptSovitsParamsVm gptsovitsParams;

  String get summaryLine {
    final modelTag = switch (providerKind) {
      TtsProviderKindVm.openAi =>
        openaiParams.model.isNotEmpty ? openaiParams.model : 'gpt-4o-mini-tts',
      TtsProviderKindVm.fishAudio => fishAudioParams.model.wireValue,
      TtsProviderKindVm.miMo => mimoParams.model.wireValue,
      TtsProviderKindVm.miniMax =>
        minimaxParams.model.isNotEmpty ? minimaxParams.model : 'speech-2.8-hd',
      TtsProviderKindVm.gptSovits => 'GPT-SoVITS (${gptsovitsParams.textLang})',
    };
    final parts = <String>[
      providerKind.label,
      modelTag,
      if (voiceId.trim().isNotEmpty) '音色 ${voiceId.trim()}',
      if (narratorVoiceId != null && narratorVoiceId!.trim().isNotEmpty)
        '旁白 ${narratorVoiceId!.trim()}',
    ];
    return parts.join(' · ');
  }

  TtsProfileVm copyWith({
    String? name,
    TtsProviderKindVm? providerKind,
    String? baseUrl,
    String? model,
    String? voiceId,
    String? narratorVoiceId,
    bool clearNarratorVoiceId = false,
    AudioFormatVm? format,
    double? speed,
    double? volume,
    String? instructions,
    bool? hasSecret,
    String? secretMask,
    bool? isDefault,
    OpenAiTtsParamsVm? openaiParams,
    FishAudioParamsVm? fishAudioParams,
    MimoParamsVm? mimoParams,
    MiniMaxParamsVm? minimaxParams,
    GptSovitsParamsVm? gptsovitsParams,
  }) {
    return TtsProfileVm(
      id: id,
      name: name ?? this.name,
      providerKind: providerKind ?? this.providerKind,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      voiceId: voiceId ?? this.voiceId,
      narratorVoiceId: clearNarratorVoiceId
          ? null
          : (narratorVoiceId ?? this.narratorVoiceId),
      format: format ?? this.format,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      instructions: instructions ?? this.instructions,
      hasSecret: hasSecret ?? this.hasSecret,
      secretMask: secretMask ?? this.secretMask,
      isDefault: isDefault ?? this.isDefault,
      openaiParams: openaiParams ?? this.openaiParams,
      fishAudioParams: fishAudioParams ?? this.fishAudioParams,
      mimoParams: mimoParams ?? this.mimoParams,
      minimaxParams: minimaxParams ?? this.minimaxParams,
      gptsovitsParams: gptsovitsParams ?? this.gptsovitsParams,
    );
  }
}

/// 语音切句与导演模式。
enum TtsScriptModeVm {
  rule('规则切句（零额外调用）'),
  director('AI 语音导演（自动标注情绪与表现标签）');

  const TtsScriptModeVm(this.label);
  final String label;
}

/// 生图与语音全局行为设置（对齐 Wave 4.5A `MediaSettings`）。
@immutable
class MediaSettingsVm {
  const MediaSettingsVm({
    this.contextPreviousMessages = 3,
    this.autoSelectMaxSentences = 2,
    this.autoGenerateAfterPrompt = false,
    this.imageRequestIntervalSec = 0.0,
    this.ttsScriptMode = TtsScriptModeVm.rule,
    this.ttsAutoContinueNextFloor = false,
    this.ttsPlaybackRate = 1.0,
    this.ttsDirectorExtraRules = '',
  });

  final int contextPreviousMessages;
  final int autoSelectMaxSentences;
  final bool autoGenerateAfterPrompt;
  final double imageRequestIntervalSec;
  final TtsScriptModeVm ttsScriptMode;
  final bool ttsAutoContinueNextFloor;
  final double ttsPlaybackRate;
  final String ttsDirectorExtraRules;

  MediaSettingsVm copyWith({
    int? contextPreviousMessages,
    int? autoSelectMaxSentences,
    bool? autoGenerateAfterPrompt,
    double? imageRequestIntervalSec,
    TtsScriptModeVm? ttsScriptMode,
    bool? ttsAutoContinueNextFloor,
    double? ttsPlaybackRate,
    String? ttsDirectorExtraRules,
  }) {
    return MediaSettingsVm(
      contextPreviousMessages:
          contextPreviousMessages ?? this.contextPreviousMessages,
      autoSelectMaxSentences:
          autoSelectMaxSentences ?? this.autoSelectMaxSentences,
      autoGenerateAfterPrompt:
          autoGenerateAfterPrompt ?? this.autoGenerateAfterPrompt,
      imageRequestIntervalSec:
          imageRequestIntervalSec ?? this.imageRequestIntervalSec,
      ttsScriptMode: ttsScriptMode ?? this.ttsScriptMode,
      ttsAutoContinueNextFloor:
          ttsAutoContinueNextFloor ?? this.ttsAutoContinueNextFloor,
      ttsPlaybackRate: ttsPlaybackRate ?? this.ttsPlaybackRate,
      ttsDirectorExtraRules:
          ttsDirectorExtraRules ?? this.ttsDirectorExtraRules,
    );
  }
}

/// WebDAV 云端快照条目。
@immutable
class WebDavSnapshotVm {
  const WebDavSnapshotVm({
    required this.id,
    required this.filename,
    required this.sizeBytes,
    required this.createdAtLabel,
    this.encrypted = true,
  });

  final String id;
  final String filename;
  final int sizeBytes;
  final String createdAtLabel;
  final bool encrypted;
}

/// WebDAV 云端备份配置视图模型。
@immutable
class WebDavConfigVm {
  const WebDavConfigVm({
    required this.enabled,
    required this.serverUrl,
    required this.username,
    required this.remotePath,
    this.hasPassword = false,
    this.lastBackupLabel = '尚未同步',
    this.snapshots = const <WebDavSnapshotVm>[],
  });

  final bool enabled;
  final String serverUrl;
  final String username;
  final String remotePath;
  final bool hasPassword;
  final String lastBackupLabel;
  final List<WebDavSnapshotVm> snapshots;

  WebDavConfigVm copyWith({
    bool? enabled,
    String? serverUrl,
    String? username,
    String? remotePath,
    bool? hasPassword,
    String? lastBackupLabel,
    List<WebDavSnapshotVm>? snapshots,
  }) {
    return WebDavConfigVm(
      enabled: enabled ?? this.enabled,
      serverUrl: serverUrl ?? this.serverUrl,
      username: username ?? this.username,
      remotePath: remotePath ?? this.remotePath,
      hasPassword: hasPassword ?? this.hasPassword,
      lastBackupLabel: lastBackupLabel ?? this.lastBackupLabel,
      snapshots: snapshots ?? this.snapshots,
    );
  }
}

/// 本地空间占用统计视图模型。
@immutable
class StorageStatsVm {
  const StorageStatsVm({
    required this.storyKnowledgeBytes,
    this.topConsumers = const [],
    required this.imageBytes,
    required this.audioBytes,
    required this.reclaimableCacheBytes,
    required this.mediaCount,
    required this.unreferencedAssetCount,
  });

  final int storyKnowledgeBytes;
  final List<sdk.StorageConsumer> topConsumers;
  final int imageBytes;
  final int audioBytes;
  final int reclaimableCacheBytes;
  final int mediaCount;
  final int unreferencedAssetCount;

  int get totalBytes =>
      storyKnowledgeBytes + imageBytes + audioBytes + reclaimableCacheBytes;

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// 阅读与主题外观偏好。
@immutable
class ReadingAppearanceVm {
  const ReadingAppearanceVm({
    this.isDark = false,
    this.useSerif = true,
    this.fontScale = 1.0,
    this.lineHeight = 1.85,
    this.lineWidth = 700,
    this.reduceMotion = false,
    this.hideStatusBar = false,
  });

  final bool isDark;
  final bool useSerif;
  final double fontScale, lineHeight, lineWidth;
  final bool reduceMotion;
  final bool hideStatusBar;

  VelaTheme get stageTheme =>
      isDark ? VelaTheme.stageDark : VelaTheme.stageLight;

  ReadingAppearanceVm copyWith({
    bool? isDark,
    bool? useSerif,
    double? fontScale,
    double? lineHeight,
    double? lineWidth,
    bool? reduceMotion,
    bool? hideStatusBar,
  }) {
    return ReadingAppearanceVm(
      isDark: isDark ?? this.isDark,
      useSerif: useSerif ?? this.useSerif,
      fontScale: fontScale ?? this.fontScale,
      lineHeight: lineHeight ?? this.lineHeight,
      lineWidth: lineWidth ?? this.lineWidth,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      hideStatusBar: hideStatusBar ?? this.hideStatusBar,
    );
  }
}

/// 导演试戏预审对应的待执行动作类型。
enum DirectorPreviewActionKind { sendMessage, nextTurn, regenerateLast }

/// 导演试戏预审的触发来源，用于区分输入舱草稿、待发队列出队与其他快捷入口。
enum DirectorPreviewSource { composer, queue, externalAction }

/// 舞台生成失败的触发来源，确保失败轻条按原来源精准重试，绝不串发草稿或将剧本行动退化为普通聊天。
enum StageTurnFailureOrigin {
  composerSend,
  externalSend,
  retryPendingUser,
  nextTurn,
  regenerateLast,
  scenarioAction,
}

/// 舞台输入舱最近一次生成失败上下文（供持久失败轻条展示原因与原地重试）。
@immutable
class StageTurnFailure {
  const StageTurnFailure({
    required this.sessionId,
    required this.branchId,
    required this.summary,
    required this.action,
    required this.origin,
    this.apiError,
    this.content,
    this.outcomeBrief,
    this.guidance,
    this.retryPendingUser = false,
    this.userReverted = false,
  });

  final String sessionId;
  final String branchId;
  final String summary;
  final DirectorPreviewActionKind action;
  final StageTurnFailureOrigin origin;
  final sdk.ApiError? apiError;
  final String? content;
  final String? outcomeBrief;
  final String? guidance;
  final bool retryPendingUser;
  final bool userReverted;

  bool get canRetry => origin != StageTurnFailureOrigin.scenarioAction;
}

/// 当前舞台暂挂的导演试戏预审上下文。
@immutable
class PendingDirectorPreview {
  const PendingDirectorPreview({
    required this.sessionId,
    required this.branchId,
    required this.action,
    this.source = DirectorPreviewSource.externalAction,
    this.content,
    this.outcomeBrief,
    this.guidance,
    this.prePatch,
    this.retryPendingUser = false,
    this.isLoading = false,
    this.result,
    this.errorMessage,
    this.lastAvoidSummary,
    this.previewInvalidated = false,
  });

  final String sessionId;
  final String branchId;
  final DirectorPreviewActionKind action;
  final DirectorPreviewSource source;
  final String? content;
  final String? outcomeBrief;
  final String? guidance;
  final sdk.CognitivePatch? prePatch;
  final bool retryPendingUser;
  final bool isLoading;
  final sdk.DirectorPreviewResult? result;
  final String? errorMessage;
  final String? lastAvoidSummary;

  /// 上一版 `result` 虽保留在前端，但因后续「换一版」失败服务端已释放对应预审槽位。
  final bool previewInvalidated;

  bool get hasError => errorMessage != null && errorMessage!.trim().isNotEmpty;

  PendingDirectorPreview copyWith({
    bool? isLoading,
    sdk.DirectorPreviewResult? result,
    bool clearResult = false,
    String? errorMessage,
    bool clearError = false,
    String? lastAvoidSummary,
    bool clearLastAvoidSummary = false,
    bool? previewInvalidated,
  }) => PendingDirectorPreview(
    sessionId: sessionId,
    branchId: branchId,
    action: action,
    source: source,
    content: content,
    outcomeBrief: outcomeBrief,
    guidance: guidance,
    prePatch: prePatch,
    retryPendingUser: retryPendingUser,
    isLoading: isLoading ?? this.isLoading,
    result: clearResult ? null : (result ?? this.result),
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    lastAvoidSummary: clearLastAvoidSummary
        ? null
        : (lastAvoidSummary ?? this.lastAvoidSummary),
    previewInvalidated: previewInvalidated ?? this.previewInvalidated,
  );
}

/// 记忆、叙事与 Agent 策略配置。
@immutable
class NarrativePolicyVm {
  const NarrativePolicyVm({
    this.defaultEpistemicStrict = true,
    this.enableSilentHistorian = false,
    this.enableDirector = false,
    this.directorNotes = const <sdk.DirectorNote>[],
    this.enableEmbeddingRecall = false,
    this.enableRerank = false,
    this.enableAgentTools = false,
    this.enableIllustrations = false,
    this.enableVoice = false,
    this.modelBindings = const <String, String>{},
  });

  final bool defaultEpistemicStrict;
  final bool enableSilentHistorian;
  final bool enableDirector;
  final List<sdk.DirectorNote> directorNotes;
  final bool enableEmbeddingRecall;
  final bool enableRerank;
  final bool enableAgentTools;
  final bool enableIllustrations;
  final bool enableVoice;
  final Map<String, String> modelBindings;

  String? bindingFor(String slotKey) {
    final value = modelBindings[slotKey]?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  bool get showRecallXRay =>
      enableSilentHistorian || enableEmbeddingRecall || enableRerank;

  int get enabledModuleCount => [
    enableSilentHistorian,
    enableDirector,
    enableEmbeddingRecall || enableRerank,
    enableAgentTools,
    enableIllustrations,
    enableVoice,
  ].where((enabled) => enabled).length;

  NarrativePolicyVm copyWith({
    bool? defaultEpistemicStrict,
    bool? enableSilentHistorian,
    bool? enableDirector,
    List<sdk.DirectorNote>? directorNotes,
    bool? enableEmbeddingRecall,
    bool? enableRerank,
    bool? enableIllustrations,
    bool? enableVoice,
    bool? enableAgentTools,
    Map<String, String>? modelBindings,
  }) {
    return NarrativePolicyVm(
      defaultEpistemicStrict:
          defaultEpistemicStrict ?? this.defaultEpistemicStrict,
      enableSilentHistorian:
          enableSilentHistorian ?? this.enableSilentHistorian,
      enableDirector: enableDirector ?? this.enableDirector,
      directorNotes: directorNotes ?? this.directorNotes,
      enableEmbeddingRecall:
          enableEmbeddingRecall ?? this.enableEmbeddingRecall,
      enableRerank: enableRerank ?? this.enableRerank,
      enableIllustrations: enableIllustrations ?? this.enableIllustrations,
      enableVoice: enableVoice ?? this.enableVoice,
      enableAgentTools: enableAgentTools ?? this.enableAgentTools,
      modelBindings: modelBindings ?? this.modelBindings,
    );
  }
}

/// 5 秒撤销条载荷。
@immutable
class UndoEntryVm {
  const UndoEntryVm({
    required this.id,
    required this.message,
    required this.onUndo,
  });

  final String id;
  final String message;
  final VoidCallback onUndo;
}

/// 开发者诊断日志分类。
enum DevLogCategoryVm { llm, agentTool, cognition, media, backup, system }

/// 开发者诊断日志级别。
enum DevLogLevelVm { info, warn, error }

/// 开发者诊断单条脱敏日志视图模型。
@immutable
class DevLogEntryVm {
  const DevLogEntryVm({
    required this.id,
    required this.timestampMs,
    required this.category,
    required this.level,
    required this.traceId,
    required this.summary,
    this.details,
    this.durationMs,
  });

  final int id;
  final int timestampMs;
  final DevLogCategoryVm category;
  final DevLogLevelVm level;
  final String traceId;
  final String summary;
  final String? details;
  final int? durationMs;

  String get categoryLabel => switch (category) {
    DevLogCategoryVm.llm => 'LLM',
    DevLogCategoryVm.agentTool => '工具',
    DevLogCategoryVm.cognition => '认知',
    DevLogCategoryVm.media => '媒体',
    DevLogCategoryVm.backup => '备份',
    DevLogCategoryVm.system => '系统',
  };

  String get levelLabel => switch (level) {
    DevLogLevelVm.info => 'INFO',
    DevLogLevelVm.warn => 'WARN',
    DevLogLevelVm.error => 'ERROR',
  };

  String get formattedTime {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    String two(int v) => v.toString().padLeft(2, '0');
    String three(int v) => v.toString().padLeft(3, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}.${three(dt.millisecond)}';
  }
}

/// 后台静默事件（如静默史官完成节点演化 / 恢复备份通知）。
@immutable
class GatewayBackgroundEvent {
  const GatewayBackgroundEvent({
    this.syncSummary,
    this.tasks = const [],
    required this.kind,
    this.sessionId,
    this.nodeId,
    this.evolution,
    this.errorMessage,
    this.error,
  });

  final sdk.LanSyncSummary? syncSummary;
  final List<sdk.ActiveTask> tasks;
  final String kind; // node_evolving | node_evolved | evolution_failed | director_backstage_updated | restored | session_deleted
  final String? sessionId;
  final String? nodeId;
  final EvolutionSummaryVm? evolution;
  final String? errorMessage;
  final sdk.ApiError? error;
}

/// 生成流式增量回调签名。
typedef StageStreamCallback = void Function({
  String? pseudoStreamNodeId,
  String? delta,
  bool resetDraft,
  String? thinkingDelta,
  String? toolStatus,
  FinishReasonKind? finishReason,
  bool userReverted,
  bool accepted,
});

// ---- Wave 6B：开放界面扩展槽与本地生命周期 Hook ----

final RegExp _httpHeaderNamePattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

bool isValidPluginId(String value) =>
    RegExp(r'^[a-zA-Z0-9._-]{1,128}$').hasMatch(value) &&
    !value.startsWith('.') &&
    !value.endsWith('.');

bool isAuthHeader(String name) => const {
  'authorization',
  'x-api-key',
  'x-goog-api-key',
}.contains(name.trim().toLowerCase());

const savedAuthHeader = '[redacted]';

/// 校验自定义 HTTP 请求头名（与后端 RFC 7230 token 规则一致）。
bool isValidCustomHeaderName(String name) =>
    name.isNotEmpty &&
    !name.contains('\r') &&
    !name.contains('\n') &&
    _httpHeaderNamePattern.hasMatch(name);

/// 校验自定义 HTTP 请求头值（拒绝控制字符与换行注入）。
bool isValidCustomHeaderValue(String value) {
  for (final code in value.codeUnits) {
    if ((code < 0x20 && code != 0x09) || code == 0x7F) {
      return false;
    }
  }
  return true;
}

/// 校验附加请求体 JSON 字符串：留空放行，非空必须解析为合法 JSON 对象。
/// 返回错误信息；合法时返回 `null`。
String? validateExtraBodyJsonObject(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) {
      return '额外请求参数需要有效的 JSON 对象。';
    }
    return null;
  } catch (_) {
    return '额外请求参数需要有效的 JSON 对象。';
  }
}

/// 界面扩展槽挂载位置。
enum ExtensionSlotVm {
  sidebarPage('sidebar_page', '独立扩展页'),
  stagePanel('stage_panel', '舞台侧面板');

  const ExtensionSlotVm(this.wireValue, this.label);
  final String wireValue;
  final String label;

  static ExtensionSlotVm fromWireValue(String raw) => switch (raw.trim()) {
    'stage_panel' || 'stagePanel' => ExtensionSlotVm.stagePanel,
    _ => ExtensionSlotVm.sidebarPage,
  };
}

/// 开放界面扩展包视图模型（HTML / JS 沙箱扩展，支持 `window.Velaria.dispatch`）。
@immutable
class ExtensionPackVm {
  const ExtensionPackVm({
    required this.id,
    required this.name,
    this.pluginId = '',
    this.assetIds = const [],
    this.modelSlots = const [],
    this.updatedAt = 0,
    this.version = '1.0.0',
    this.author = '',
    this.description = '',
    this.slot = ExtensionSlotVm.sidebarPage,
    this.enabled = true,
    required this.entryHtml,
  });

  final String id;
  final String name;
  final String pluginId;
  final List<String> assetIds;
  final List<sdk.PluginModelSlot> modelSlots;
  String get namespace => pluginId.isEmpty ? id : pluginId;
  final int updatedAt;
  final String version;
  final String author;
  final String description;
  final ExtensionSlotVm slot;
  final bool enabled;
  final String entryHtml;

  ExtensionPackVm copyWith({
    List<String>? assetIds,
    List<sdk.PluginModelSlot>? modelSlots,
    String? id,
    String? name,
    String? pluginId,
    int? updatedAt,
    String? version,
    String? author,
    String? description,
    ExtensionSlotVm? slot,
    bool? enabled,
    String? entryHtml,
  }) {
    return ExtensionPackVm(
      assetIds: assetIds ?? this.assetIds,
      modelSlots: modelSlots ?? this.modelSlots,
      id: id ?? this.id,
      name: name ?? this.name,
      pluginId: pluginId ?? this.pluginId,
      updatedAt: updatedAt ?? this.updatedAt,
      version: version ?? this.version,
      author: author ?? this.author,
      description: description ?? this.description,
      slot: slot ?? this.slot,
      enabled: enabled ?? this.enabled,
      entryHtml: entryHtml ?? this.entryHtml,
    );
  }

  String toExportJson() => const JsonEncoder.withIndent('  ')
      .convert(<String, Object?>{
        'name': name,
        'version': version,
        'author': author,
        'description': description,
        'slot': slot.wireValue,
        'enabled': enabled,
        'entryHtml': entryHtml,
        if (modelSlots.isNotEmpty)
          'modelSlots': [for (final s in modelSlots) s.toJson()],
      });

  /// 解析便携扩展包 JSON（同时兼容直接字段 JSON 与 `velaria-v1` 导出包装）。
  static ExtensionPackVm fromImportJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('扩展包 JSON 必须是对象格式。');
    }
    Map<Object?, Object?> payload = decoded;
    if (decoded['resource'] is Map) {
      payload = decoded['resource'] as Map<Object?, Object?>;
    }
    final name = (payload['name'] as String? ?? '').trim();
    final entryHtml = (payload['entryHtml'] as String? ?? '').trim();
    if (name.isEmpty) {
      throw const FormatException('扩展 JSON 缺少有效的 name 字段。');
    }
    if (entryHtml.isEmpty) {
      throw const FormatException('扩展 JSON 缺少有效的 entryHtml 字段。');
    }
    final slotRaw = (payload['slot'] as String? ?? 'sidebar_page').trim();
    if (slotRaw != 'sidebar_page' &&
        slotRaw != 'stage_panel' &&
        slotRaw != 'sidebarPage' &&
        slotRaw != 'stagePanel') {
      throw FormatException('不支持的扩展槽位：$slotRaw');
    }
    final rawSlots = payload['modelSlots'];
    final modelSlots = rawSlots is List
        ? <sdk.PluginModelSlot>[
            for (final item in rawSlots)
              if (item is Map)
                sdk.PluginModelSlot.fromJson(item.cast<String, dynamic>()),
          ]
        : const <sdk.PluginModelSlot>[];
    return ExtensionPackVm(
      id: '',
      name: name,
      modelSlots: modelSlots,
      version: (payload['version'] as String? ?? '1.0.0').trim(),
      author: (payload['author'] as String? ?? '').trim(),
      description: (payload['description'] as String? ?? '').trim(),
      slot: ExtensionSlotVm.fromWireValue(slotRaw),
      enabled: payload['enabled'] is bool ? payload['enabled'] as bool : true,
      entryHtml: payload['entryHtml'] as String,
    );
  }
}

/// 内置一键载入的示例扩展：剧情统计工坊（开箱即用，演示 `window.Velaria.dispatch` 与主题联动）。
const ExtensionPackVm kSampleStoryStatsExtension = ExtensionPackVm(
  id: '',
  name: '剧情统计工坊',
  version: '1.0.0',
  author: 'Velaria 示例',
  description: '查询当前所有剧目并统计场次与最近演绎摘要，演示 window.Velaria.dispatch 与主题色联动。',
  slot: ExtensionSlotVm.sidebarPage,
  enabled: true,
  entryHtml: '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <title>剧情统计工坊</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; padding: 18px; background: var(--vela-bg); color: var(--vela-ink); }
    .card { background: var(--vela-paper); border: 1px solid var(--vela-border); border-radius: 12px; padding: 16px; }
    .title { font-size: 16px; font-weight: 600; margin: 0 0 8px; }
    .muted { color: var(--vela-ink-soft); font-size: 13px; margin: 0 0 12px; }
    button { background: var(--vela-gold); color: #fff; border: none; border-radius: 999px; padding: 7px 14px; cursor: pointer; }
    pre { margin-top: 12px; background: var(--vela-paper-alt); padding: 10px; border-radius: 8px; font-size: 12px; overflow: auto; }
  </style>
</head>
<body>
  <div class="card">
    <h3 class="title">剧情统计工坊</h3>
    <p class="muted">通过 window.Velaria.dispatch 实时读取本地剧目列表。</p>
    <button id="refresh">刷新剧目统计</button>
    <pre id="out">点击按钮载入剧目统计…</pre>
  </div>
  <script>
    async function refreshStats() {
      const out = document.getElementById('out');
      out.textContent = '查询中…';
      try {
        const sessions = await window.Velaria.dispatch({
          type: 'query',
          query: { type: 'list_sessions' }
        });
        const list = Array.isArray(sessions) ? sessions : [];
        out.textContent = '共 ' + list.length + ' 部剧目\\n' + JSON.stringify(list, null, 2);
      } catch (err) {
        out.textContent = '查询失败：' + String(err);
      }
    }
    document.getElementById('refresh').addEventListener('click', refreshStats);
    refreshStats();
  </script>
</body>
</html>''',
);

/// 本地生命周期 Hook 触发时机。
enum HookEventVm {
  beforeLlmRequest('before_llm_request', '发包前'),
  afterLlmReply('after_llm_reply', '回复后'),
  beforeDirector('before_director', '导演决策前'),
  afterDirector('after_director', '导演台本后'),
  beforePromptAssemble('before_prompt_assemble', '组装提示词前'),
  onError('on_error', '出错时'),
  onRewind('on_rewind', '回退时'),
  onStreamDelta('on_stream_delta', '流式增量'),
  onToolCall('on_tool_call', '自定义工具调用'),
  onRecoverableError('on_recoverable_error', '可恢复错误重试'),
  onQuickAction('on_quick_action', '快捷动作触发'),
  beforeHttpBody('before_http_body', '发送请求体前');

  const HookEventVm(this.wireValue, this.label);
  final String wireValue;
  final String label;

  bool get scriptOnly =>
      this == onStreamDelta || this == onToolCall || this == onQuickAction;
}

/// 本地生命周期 Hook 传输方式。
enum HookTransportVm {
  command('command', '本地命令', '本地命令'),
  http('http', 'HTTP 接口', 'HTTP'),
  script('script', '内置脚本（全平台 JS）', 'JS');

  const HookTransportVm(this.wireValue, this.label, this.shortTag);
  final String wireValue;
  final String label;
  final String shortTag;
}

/// 本地生命周期 Hook 视图模型。
@immutable
class LifecycleHookVm {
  const LifecycleHookVm({
    required this.id,
    required this.name,
    this.pluginId,
    this.order = 0,
    this.event = HookEventVm.beforeLlmRequest,
    this.transport = HookTransportVm.command,
    this.script = '',
    this.command = '',
    this.args = const <String>[],
    this.url = '',
    this.enabled = true,
    this.timeoutMs = 5000,
  });

  final String id;
  final String name;
  final String? pluginId;
  final int order;
  final HookEventVm event;
  final HookTransportVm transport;
  final String script;
  final String command;
  final List<String> args;
  final String url;
  final bool enabled;
  final int timeoutMs;

  String get targetSummary => switch (transport) {
    HookTransportVm.command =>
      args.isEmpty ? command : '$command ${args.join(' ')}',
    HookTransportVm.http => url,
    HookTransportVm.script => '内置脚本',
  };

  LifecycleHookVm copyWith({
    String? id,
    String? name,
    Object? pluginId = _trackerUnset,
    int? order,
    HookEventVm? event,
    HookTransportVm? transport,
    String? script,
    String? command,
    List<String>? args,
    String? url,
    bool? enabled,
    int? timeoutMs,
  }) {
    return LifecycleHookVm(
      id: id ?? this.id,
      name: name ?? this.name,
      pluginId: identical(pluginId, _trackerUnset)
          ? this.pluginId
          : pluginId as String?,
      order: order ?? this.order,
      event: event ?? this.event,
      transport: transport ?? this.transport,
      script: script ?? this.script,
      command: command ?? this.command,
      args: args ?? this.args,
      url: url ?? this.url,
      enabled: enabled ?? this.enabled,
      timeoutMs: timeoutMs ?? this.timeoutMs,
    );
  }
}

extension ScenarioAssets on sdk.Scenario {
  Map<String, String> get namedUiAssets => {
    for (final asset in uiAssets) asset.name: asset.imageAssetId,
  };

  Map<String, String> get namedDataAssets => {
    for (final asset in dataAssets)
      if (asset.dataAssetId.isNotEmpty) asset.name: asset.dataAssetId,
  };

  Set<String> get dataAssetIds => {
    for (final asset in dataAssets)
      if (asset.dataAssetId.isNotEmpty) asset.dataAssetId,
  };

  Set<String> get scriptAssetIds => {
    for (final script in scripts)
      if (script.scriptAssetId.isNotEmpty) script.scriptAssetId,
  };

  Set<String> get assetIds => {
    ...imageAssetIds,
    ...scriptAssetIds,
    ?uiBundleAssetId,
  };

  Set<String> get imageAssetIds => {
    ?coverAssetId,
    for (final asset in uiAssets) asset.imageAssetId,
    for (final asset in dataAssets)
      if (asset.dataAssetId.isNotEmpty) asset.dataAssetId,
    ?defaultPlayerPreset?.avatarAssetId,
    ?defaultPlayerPreset?.referenceAssetId,
    for (final actor in cast) ...{
      ?actor.appearance.avatarAssetId,
      ?actor.appearance.referenceAssetId,
    },
  };
}
