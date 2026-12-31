// GENERATED from crates/api. Run sdk/tools/generate_dart.py after exporting the schema.
// ignore_for_file: unnecessary_cast

final class ActiveArc {
  final String closeToken;
  final StoryCue cue;
  final int maxTurns;
  final ArcStage stage;
  final int turnsElapsed;
  const ActiveArc({
    this.closeToken = "",
    this.cue = const StoryCue(
      closing: "",
      core: "",
      development: "",
      estimatedTurns: 0,
      id: "",
      isCrisis: false,
      opening: "",
      premiseHash: "",
      seedId: null,
      title: "",
    ),
    this.maxTurns = 0,
    this.stage = ArcStage.opening,
    this.turnsElapsed = 0,
  });
  factory ActiveArc.fromJson(Map<String, Object?> json) => ActiveArc(
    closeToken: json['closeToken'] == null ? "" : json['closeToken'] as String,
    cue: json['cue'] == null
        ? const StoryCue(
            closing: "",
            core: "",
            development: "",
            estimatedTurns: 0,
            id: "",
            isCrisis: false,
            opening: "",
            premiseHash: "",
            seedId: null,
            title: "",
          )
        : StoryCue.fromJson(_jsonObject(json['cue'])),
    maxTurns: json['maxTurns'] == null ? 0 : json['maxTurns'] as int,
    stage: json['stage'] == null
        ? ArcStage.opening
        : ArcStage.fromJson(json['stage'] as String),
    turnsElapsed: json['turnsElapsed'] == null
        ? 0
        : json['turnsElapsed'] as int,
  );
  Map<String, Object?> toJson() => {
    'closeToken': _encode(closeToken),
    'cue': _encode(cue),
    'maxTurns': _encode(maxTurns),
    'stage': _encode(stage),
    'turnsElapsed': _encode(turnsElapsed),
  };
}

final class ActiveTask {
  final TaskKind kind;
  final String label;
  final String? sessionId;
  final String? subjectId;
  final String taskId;
  const ActiveTask({
    required this.kind,
    required this.label,
    this.sessionId,
    this.subjectId,
    required this.taskId,
  });
  factory ActiveTask.fromJson(Map<String, Object?> json) => ActiveTask(
    kind: TaskKind.fromJson(json['kind'] as String),
    label: json['label'] as String,
    sessionId: json['sessionId'] as String?,
    subjectId: json['subjectId'] as String?,
    taskId: json['taskId'] as String,
  );
  Map<String, Object?> toJson() => {
    'kind': _encode(kind),
    'label': _encode(label),
    'sessionId': _encode(sessionId),
    'subjectId': _encode(subjectId),
    'taskId': _encode(taskId),
  };
}

final class Annotation {
  final IllustrationDraft? draft;
  final int endChar;
  final String id;
  final String kind;
  final AudioLine? line;
  final String nodeId;
  final String quote;
  final String sessionId;
  final int startChar;
  final String status;
  const Annotation({
    this.draft,
    this.endChar = 0,
    this.id = "",
    this.kind = "",
    this.line,
    this.nodeId = "",
    this.quote = "",
    this.sessionId = "",
    this.startChar = 0,
    this.status = "",
  });
  factory Annotation.fromJson(Map<String, Object?> json) => Annotation(
    draft: json['draft'] == null
        ? null
        : IllustrationDraft.fromJson(_jsonObject(json['draft'])),
    endChar: json['endChar'] == null ? 0 : json['endChar'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    line: json['line'] == null
        ? null
        : AudioLine.fromJson(_jsonObject(json['line'])),
    nodeId: json['nodeId'] == null ? "" : json['nodeId'] as String,
    quote: json['quote'] == null ? "" : json['quote'] as String,
    sessionId: json['sessionId'] == null ? "" : json['sessionId'] as String,
    startChar: json['startChar'] == null ? 0 : json['startChar'] as int,
    status: json['status'] == null ? "" : json['status'] as String,
  );
  Map<String, Object?> toJson() => {
    'draft': _encode(draft),
    'endChar': _encode(endChar),
    'id': _encode(id),
    'kind': _encode(kind),
    'line': _encode(line),
    'nodeId': _encode(nodeId),
    'quote': _encode(quote),
    'sessionId': _encode(sessionId),
    'startChar': _encode(startChar),
    'status': _encode(status),
  };
}

final class AppSettings {
  final List<DirectorNote> directorNotes;
  final bool enableAgentTools;
  final bool enableDirector;
  final bool enableHistorian;
  final bool enableIllustrations;
  final bool enableVoice;
  final num? fontSize;
  final String language;
  final Map<String, String> modelBindings;
  final List<QuickPhrase> quickPhrases;
  final bool reduceMotion;
  final bool safeMode;
  final String theme;
  const AppSettings({
    this.directorNotes = const [],
    this.enableAgentTools = false,
    this.enableDirector = false,
    this.enableHistorian = false,
    this.enableIllustrations = false,
    this.enableVoice = false,
    this.fontSize,
    this.language = "",
    this.modelBindings = const {},
    this.quickPhrases = const [],
    this.reduceMotion = false,
    this.safeMode = true,
    this.theme = "",
  });
  factory AppSettings.fromJson(Map<String, Object?> json) => AppSettings(
    directorNotes: json['directorNotes'] == null
        ? const []
        : (json['directorNotes'] as List)
              .map((item) => DirectorNote.fromJson(_jsonObject(item)))
              .toList(growable: false),
    enableAgentTools: json['enableAgentTools'] == null
        ? false
        : json['enableAgentTools'] as bool,
    enableDirector: json['enableDirector'] == null
        ? false
        : json['enableDirector'] as bool,
    enableHistorian: json['enableHistorian'] == null
        ? false
        : json['enableHistorian'] as bool,
    enableIllustrations: json['enableIllustrations'] == null
        ? false
        : json['enableIllustrations'] as bool,
    enableVoice: json['enableVoice'] == null
        ? false
        : json['enableVoice'] as bool,
    fontSize: json['fontSize'] as num?,
    language: json['language'] == null ? "" : json['language'] as String,
    modelBindings: json['modelBindings'] == null
        ? const {}
        : (json['modelBindings'] as Map).map(
            (key, item) => MapEntry(key as String, item as String),
          ),
    quickPhrases: json['quickPhrases'] == null
        ? const []
        : (json['quickPhrases'] as List)
              .map((item) => QuickPhrase.fromJson(_jsonObject(item)))
              .toList(growable: false),
    reduceMotion: json['reduceMotion'] == null
        ? false
        : json['reduceMotion'] as bool,
    safeMode: json['safeMode'] == null ? true : json['safeMode'] as bool,
    theme: json['theme'] == null ? "" : json['theme'] as String,
  );
  Map<String, Object?> toJson() => {
    'directorNotes': _encode(directorNotes),
    'enableAgentTools': _encode(enableAgentTools),
    'enableDirector': _encode(enableDirector),
    'enableHistorian': _encode(enableHistorian),
    'enableIllustrations': _encode(enableIllustrations),
    'enableVoice': _encode(enableVoice),
    'fontSize': _encode(fontSize),
    'language': _encode(language),
    'modelBindings': _encode(modelBindings),
    'quickPhrases': _encode(quickPhrases),
    'reduceMotion': _encode(reduceMotion),
    'safeMode': _encode(safeMode),
    'theme': _encode(theme),
  };
}

final class AppUpdateAsset {
  final String downloadUrl;
  final String name;
  final int size;
  const AppUpdateAsset({
    required this.downloadUrl,
    required this.name,
    required this.size,
  });
  factory AppUpdateAsset.fromJson(Map<String, Object?> json) => AppUpdateAsset(
    downloadUrl: json['downloadUrl'] as String,
    name: json['name'] as String,
    size: json['size'] as int,
  );
  Map<String, Object?> toJson() => {
    'downloadUrl': _encode(downloadUrl),
    'name': _encode(name),
    'size': _encode(size),
  };
}

final class AppUpdateInfo {
  final List<AppUpdateAsset> assets;
  final String currentVersion;
  final bool hasUpdate;
  final String? latestVersion;
  final String notes;
  final String? publishedAt;
  final String? releaseName;
  final String releaseUrl;
  final AppUpdateStatus status;
  const AppUpdateInfo({
    required this.assets,
    required this.currentVersion,
    required this.hasUpdate,
    this.latestVersion,
    required this.notes,
    this.publishedAt,
    this.releaseName,
    required this.releaseUrl,
    required this.status,
  });
  factory AppUpdateInfo.fromJson(Map<String, Object?> json) => AppUpdateInfo(
    assets: (json['assets'] as List)
        .map((item) => AppUpdateAsset.fromJson(_jsonObject(item)))
        .toList(growable: false),
    currentVersion: json['currentVersion'] as String,
    hasUpdate: json['hasUpdate'] as bool,
    latestVersion: json['latestVersion'] as String?,
    notes: json['notes'] as String,
    publishedAt: json['publishedAt'] as String?,
    releaseName: json['releaseName'] as String?,
    releaseUrl: json['releaseUrl'] as String,
    status: AppUpdateStatus.fromJson(json['status'] as String),
  );
  Map<String, Object?> toJson() => {
    'assets': _encode(assets),
    'currentVersion': _encode(currentVersion),
    'hasUpdate': _encode(hasUpdate),
    'latestVersion': _encode(latestVersion),
    'notes': _encode(notes),
    'publishedAt': _encode(publishedAt),
    'releaseName': _encode(releaseName),
    'releaseUrl': _encode(releaseUrl),
    'status': _encode(status),
  };
}

enum AppUpdateStatus {
  upToDate('upToDate'),
  updateAvailable('updateAvailable'),
  noRelease('noRelease');

  const AppUpdateStatus(this.value);
  final String value;
  String toJson() => value;
  static AppUpdateStatus fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown AppUpdateStatus: $value'),
  );
}

enum ArcStage {
  opening('opening'),
  core('core'),
  development('development'),
  closing('closing');

  const ArcStage(this.value);
  final String value;
  String toJson() => value;
  static ArcStage fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ArcStage: $value'),
  );
}

final class AssetInfo {
  final int byteLength;
  final String id;
  final String mimeType;
  const AssetInfo({
    required this.byteLength,
    required this.id,
    required this.mimeType,
  });
  factory AssetInfo.fromJson(Map<String, Object?> json) => AssetInfo(
    byteLength: json['byteLength'] as int,
    id: json['id'] as String,
    mimeType: json['mimeType'] as String,
  );
  Map<String, Object?> toJson() => {
    'byteLength': _encode(byteLength),
    'id': _encode(id),
    'mimeType': _encode(mimeType),
  };
}

enum AssetSlot {
  avatar('avatar'),
  reference('reference');

  const AssetSlot(this.value);
  final String value;
  String toJson() => value;
  static AssetSlot fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown AssetSlot: $value'),
  );
}

final class AssetUsage {
  final String id;
  final String kind;
  final String name;
  const AssetUsage({this.id = "", this.kind = "", this.name = ""});
  factory AssetUsage.fromJson(Map<String, Object?> json) => AssetUsage(
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
  );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'name': _encode(name),
  };
}

enum AssistTextMode {
  rewriteSelection('rewrite_selection'),
  diagnose('diagnose');

  const AssistTextMode(this.value);
  final String value;
  String toJson() => value;
  static AssistTextMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown AssistTextMode: $value'),
  );
}

final class AssistTextResult {
  final String text;
  const AssistTextResult({this.text = ""});
  factory AssistTextResult.fromJson(Map<String, Object?> json) =>
      AssistTextResult(
        text: json['text'] == null ? "" : json['text'] as String,
      );
  Map<String, Object?> toJson() => {'text': _encode(text)};
}

enum Attitude {
  unknown('unknown'),
  accepts('accepts'),
  doubts('doubts'),
  rejects('rejects');

  const Attitude(this.value);
  final String value;
  String toJson() => value;
  static Attitude fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Attitude: $value'),
  );
}

enum AudioFormat {
  mp3('mp3'),
  ogg('ogg'),
  wav('wav');

  const AudioFormat(this.value);
  final String value;
  String toJson() => value;
  static AudioFormat fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown AudioFormat: $value'),
  );
}

final class AudioLine {
  final String direction;
  final String emotion;
  final ExpressiveDialect? expressiveDialect;
  final String? expressiveText;
  final String speaker;
  final String spokenText;
  const AudioLine({
    this.direction = "",
    this.emotion = "",
    this.expressiveDialect,
    this.expressiveText,
    this.speaker = "",
    this.spokenText = "",
  });
  factory AudioLine.fromJson(Map<String, Object?> json) => AudioLine(
    direction: json['direction'] == null ? "" : json['direction'] as String,
    emotion: json['emotion'] == null ? "" : json['emotion'] as String,
    expressiveDialect: json['expressiveDialect'] == null
        ? null
        : ExpressiveDialect.fromJson(json['expressiveDialect'] as String),
    expressiveText: json['expressiveText'] as String?,
    speaker: json['speaker'] == null ? "" : json['speaker'] as String,
    spokenText: json['spokenText'] == null ? "" : json['spokenText'] as String,
  );
  Map<String, Object?> toJson() => {
    'direction': _encode(direction),
    'emotion': _encode(emotion),
    'expressiveDialect': _encode(expressiveDialect),
    'expressiveText': _encode(expressiveText),
    'speaker': _encode(speaker),
    'spokenText': _encode(spokenText),
  };
}

final class AudioReference {
  final String language;
  final String path;
  final String prompt;
  const AudioReference({this.language = "", this.path = "", this.prompt = ""});
  factory AudioReference.fromJson(Map<String, Object?> json) => AudioReference(
    language: json['language'] == null ? "" : json['language'] as String,
    path: json['path'] == null ? "" : json['path'] as String,
    prompt: json['prompt'] == null ? "" : json['prompt'] as String,
  );
  Map<String, Object?> toJson() => {
    'language': _encode(language),
    'path': _encode(path),
    'prompt': _encode(prompt),
  };
}

final class AvoidanceAnchor {
  final int depth;
  final String id;
  final String reason;
  final String summary;
  final int ttlTurns;
  final int turnsElapsed;
  const AvoidanceAnchor({
    this.depth = 0,
    this.id = "",
    this.reason = "",
    this.summary = "",
    this.ttlTurns = 0,
    this.turnsElapsed = 0,
  });
  factory AvoidanceAnchor.fromJson(Map<String, Object?> json) =>
      AvoidanceAnchor(
        depth: json['depth'] == null ? 0 : json['depth'] as int,
        id: json['id'] == null ? "" : json['id'] as String,
        reason: json['reason'] == null ? "" : json['reason'] as String,
        summary: json['summary'] == null ? "" : json['summary'] as String,
        ttlTurns: json['ttlTurns'] == null ? 0 : json['ttlTurns'] as int,
        turnsElapsed: json['turnsElapsed'] == null
            ? 0
            : json['turnsElapsed'] as int,
      );
  Map<String, Object?> toJson() => {
    'depth': _encode(depth),
    'id': _encode(id),
    'reason': _encode(reason),
    'summary': _encode(summary),
    'ttlTurns': _encode(ttlTurns),
    'turnsElapsed': _encode(turnsElapsed),
  };
}

enum BeliefAction {
  revise('revise'),
  forget('forget');

  const BeliefAction(this.value);
  final String value;
  String toJson() => value;
  static BeliefAction fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown BeliefAction: $value'),
  );
}

final class CalendarConfig {
  final int day;
  final String? eraName;
  final int hour;
  final int minute;
  final CalendarMode mode;
  final int month;
  final List<int> monthLengths;
  final int year;
  const CalendarConfig({
    this.day = 1,
    this.eraName,
    this.hour = 0,
    this.minute = 0,
    this.mode = CalendarMode.relative,
    this.month = 1,
    this.monthLengths = const [],
    this.year = 1,
  });
  factory CalendarConfig.fromJson(Map<String, Object?> json) => CalendarConfig(
    day: json['day'] == null ? 1 : json['day'] as int,
    eraName: json['eraName'] as String?,
    hour: json['hour'] == null ? 0 : json['hour'] as int,
    minute: json['minute'] == null ? 0 : json['minute'] as int,
    mode: json['mode'] == null
        ? CalendarMode.relative
        : CalendarMode.fromJson(json['mode'] as String),
    month: json['month'] == null ? 1 : json['month'] as int,
    monthLengths: json['monthLengths'] == null
        ? const []
        : (json['monthLengths'] as List)
              .map((item) => item as int)
              .toList(growable: false),
    year: json['year'] == null ? 1 : json['year'] as int,
  );
  Map<String, Object?> toJson() => {
    'day': _encode(day),
    'eraName': _encode(eraName),
    'hour': _encode(hour),
    'minute': _encode(minute),
    'mode': _encode(mode),
    'month': _encode(month),
    'monthLengths': _encode(monthLengths),
    'year': _encode(year),
  };
}

enum CalendarMode {
  relative('relative'),
  gregorian('gregorian'),
  custom('custom');

  const CalendarMode(this.value);
  final String value;
  String toJson() => value;
  static CalendarMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown CalendarMode: $value'),
  );
}

final class ChangeLog {
  final int createdAt;
  final String id;
  final ResourceKind kind;
  final String resourceId;
  final String source;
  final String summary;
  const ChangeLog({
    required this.createdAt,
    required this.id,
    required this.kind,
    required this.resourceId,
    required this.source,
    required this.summary,
  });
  factory ChangeLog.fromJson(Map<String, Object?> json) => ChangeLog(
    createdAt: json['createdAt'] as int,
    id: json['id'] as String,
    kind: ResourceKind.fromJson(json['kind'] as String),
    resourceId: json['resourceId'] as String,
    source: json['source'] as String,
    summary: json['summary'] as String,
  );
  Map<String, Object?> toJson() => {
    'createdAt': _encode(createdAt),
    'id': _encode(id),
    'kind': _encode(kind),
    'resourceId': _encode(resourceId),
    'source': _encode(source),
    'summary': _encode(summary),
  };
}

final class Character {
  final List<String> aliases;
  final CharacterAppearance appearance;
  final int createdAt;
  final int? deletedAt;
  final String? group;
  final String id;
  final String name;
  final String profile;
  final List<String> tags;
  final int updatedAt;
  final CharacterVoiceProfile voice;
  const Character({
    this.aliases = const [],
    this.appearance = const CharacterAppearance(
      avatarAssetId: null,
      defaultOutfit: const OutfitInherit(),
      description: "",
      referenceAssetId: null,
    ),
    this.createdAt = 0,
    this.deletedAt,
    this.group,
    this.id = "",
    this.name = "",
    this.profile = "",
    this.tags = const [],
    this.updatedAt = 0,
    this.voice = const CharacterVoiceProfile(
      emotionOverrides: const {},
      pitch: 0.0,
      speed: 1.0,
      ttsProfileId: null,
      voiceId: null,
    ),
  });
  factory Character.fromJson(Map<String, Object?> json) => Character(
    aliases: json['aliases'] == null
        ? const []
        : (json['aliases'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    appearance: json['appearance'] == null
        ? const CharacterAppearance(
            avatarAssetId: null,
            defaultOutfit: const OutfitInherit(),
            description: "",
            referenceAssetId: null,
          )
        : CharacterAppearance.fromJson(_jsonObject(json['appearance'])),
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    deletedAt: json['deletedAt'] as int?,
    group: json['group'] as String?,
    id: json['id'] == null ? "" : json['id'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    profile: json['profile'] == null ? "" : json['profile'] as String,
    tags: json['tags'] == null
        ? const []
        : (json['tags'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    voice: json['voice'] == null
        ? const CharacterVoiceProfile(
            emotionOverrides: const {},
            pitch: 0.0,
            speed: 1.0,
            ttsProfileId: null,
            voiceId: null,
          )
        : CharacterVoiceProfile.fromJson(_jsonObject(json['voice'])),
  );
  Map<String, Object?> toJson() => {
    'aliases': _encode(aliases),
    'appearance': _encode(appearance),
    'createdAt': _encode(createdAt),
    'deletedAt': _encode(deletedAt),
    'group': _encode(group),
    'id': _encode(id),
    'name': _encode(name),
    'profile': _encode(profile),
    'tags': _encode(tags),
    'updatedAt': _encode(updatedAt),
    'voice': _encode(voice),
  };
}

final class CharacterAppearance {
  final String? avatarAssetId;
  final Outfit defaultOutfit;
  final String description;
  final String? referenceAssetId;
  const CharacterAppearance({
    this.avatarAssetId,
    this.defaultOutfit = const OutfitInherit(),
    this.description = "",
    this.referenceAssetId,
  });
  factory CharacterAppearance.fromJson(Map<String, Object?> json) =>
      CharacterAppearance(
        avatarAssetId: json['avatarAssetId'] as String?,
        defaultOutfit: json['defaultOutfit'] == null
            ? const OutfitInherit()
            : Outfit.fromJson(_jsonObject(json['defaultOutfit'])),
        description: json['description'] == null
            ? ""
            : json['description'] as String,
        referenceAssetId: json['referenceAssetId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'avatarAssetId': _encode(avatarAssetId),
    'defaultOutfit': _encode(defaultOutfit),
    'description': _encode(description),
    'referenceAssetId': _encode(referenceAssetId),
  };
}

final class CharacterCaption {
  final String name;
  final String negative;
  final Outfit outfit;
  final String positive;
  final bool suppressStatic;
  final num? x;
  final num? y;
  const CharacterCaption({
    this.name = "",
    this.negative = "",
    this.outfit = const OutfitInherit(),
    this.positive = "",
    this.suppressStatic = false,
    this.x,
    this.y,
  });
  factory CharacterCaption.fromJson(Map<String, Object?> json) =>
      CharacterCaption(
        name: json['name'] == null ? "" : json['name'] as String,
        negative: json['negative'] == null ? "" : json['negative'] as String,
        outfit: json['outfit'] == null
            ? const OutfitInherit()
            : Outfit.fromJson(_jsonObject(json['outfit'])),
        positive: json['positive'] == null ? "" : json['positive'] as String,
        suppressStatic: json['suppressStatic'] == null
            ? false
            : json['suppressStatic'] as bool,
        x: json['x'] as num?,
        y: json['y'] as num?,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'negative': _encode(negative),
    'outfit': _encode(outfit),
    'positive': _encode(positive),
    'suppressStatic': _encode(suppressStatic),
    'x': _encode(x),
    'y': _encode(y),
  };
}

final class CharacterVoiceProfile {
  final Map<String, VoiceEmotionOverride> emotionOverrides;
  final num pitch;
  final num speed;
  final String? ttsProfileId;
  final String? voiceId;
  const CharacterVoiceProfile({
    this.emotionOverrides = const {},
    this.pitch = 0.0,
    this.speed = 1.0,
    this.ttsProfileId,
    this.voiceId,
  });
  factory CharacterVoiceProfile.fromJson(Map<String, Object?> json) =>
      CharacterVoiceProfile(
        emotionOverrides: json['emotionOverrides'] == null
            ? const {}
            : (json['emotionOverrides'] as Map).map(
                (key, item) => MapEntry(
                  key as String,
                  VoiceEmotionOverride.fromJson(_jsonObject(item)),
                ),
              ),
        pitch: json['pitch'] == null ? 0.0 : json['pitch'] as num,
        speed: json['speed'] == null ? 1.0 : json['speed'] as num,
        ttsProfileId: json['ttsProfileId'] as String?,
        voiceId: json['voiceId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'emotionOverrides': _encode(emotionOverrides),
    'pitch': _encode(pitch),
    'speed': _encode(speed),
    'ttsProfileId': _encode(ttsProfileId),
    'voiceId': _encode(voiceId),
  };
}

final class Claim {
  final bool confirmed;
  final int depth;
  final int elapsedMinutes;
  final int? eventTimeOffset;
  final Evidence? evidence;
  final bool evidenceStale;
  final List<Evidence> evidences;
  final String id;
  final ClaimKind kind;
  final Modality modality;
  final String? objectEntityId;
  final List<ClaimParticipant> participants;
  final String predicate;
  final String quote;
  final String relativeTime;
  final num salience;
  final String? sceneTag;
  final int sequence;
  final List<String> spanIds;
  final String subjectEntityId;
  final String value;
  final Visibility visibility;
  const Claim({
    this.confirmed = false,
    this.depth = 0,
    this.elapsedMinutes = 0,
    this.eventTimeOffset,
    this.evidence,
    this.evidenceStale = false,
    this.evidences = const [],
    this.id = "",
    this.kind = ClaimKind.fact,
    this.modality = Modality.fact,
    this.objectEntityId,
    this.participants = const [],
    this.predicate = "",
    this.quote = "",
    this.relativeTime = "",
    this.salience = 0.5,
    this.sceneTag,
    this.sequence = 0,
    this.spanIds = const [],
    this.subjectEntityId = "",
    this.value = "",
    this.visibility = Visibility.public,
  });
  factory Claim.fromJson(Map<String, Object?> json) => Claim(
    confirmed: json['confirmed'] == null ? false : json['confirmed'] as bool,
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    elapsedMinutes: json['elapsedMinutes'] == null
        ? 0
        : json['elapsedMinutes'] as int,
    eventTimeOffset: json['eventTimeOffset'] as int?,
    evidence: json['evidence'] == null
        ? null
        : Evidence.fromJson(_jsonObject(json['evidence'])),
    evidenceStale: json['evidenceStale'] == null
        ? false
        : json['evidenceStale'] as bool,
    evidences: json['evidences'] == null
        ? const []
        : (json['evidences'] as List)
              .map((item) => Evidence.fromJson(_jsonObject(item)))
              .toList(growable: false),
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null
        ? ClaimKind.fact
        : ClaimKind.fromJson(json['kind'] as String),
    modality: json['modality'] == null
        ? Modality.fact
        : Modality.fromJson(json['modality'] as String),
    objectEntityId: json['objectEntityId'] as String?,
    participants: json['participants'] == null
        ? const []
        : (json['participants'] as List)
              .map((item) => ClaimParticipant.fromJson(_jsonObject(item)))
              .toList(growable: false),
    predicate: json['predicate'] == null ? "" : json['predicate'] as String,
    quote: json['quote'] == null ? "" : json['quote'] as String,
    relativeTime: json['relativeTime'] == null
        ? ""
        : json['relativeTime'] as String,
    salience: json['salience'] == null ? 0.5 : json['salience'] as num,
    sceneTag: json['sceneTag'] as String?,
    sequence: json['sequence'] == null ? 0 : json['sequence'] as int,
    spanIds: json['spanIds'] == null
        ? const []
        : (json['spanIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    subjectEntityId: json['subjectEntityId'] == null
        ? ""
        : json['subjectEntityId'] as String,
    value: json['value'] == null ? "" : json['value'] as String,
    visibility: json['visibility'] == null
        ? Visibility.public
        : Visibility.fromJson(json['visibility'] as String),
  );
  Map<String, Object?> toJson() => {
    'confirmed': _encode(confirmed),
    'depth': _encode(depth),
    'elapsedMinutes': _encode(elapsedMinutes),
    'eventTimeOffset': _encode(eventTimeOffset),
    'evidence': _encode(evidence),
    'evidenceStale': _encode(evidenceStale),
    'evidences': _encode(evidences),
    'id': _encode(id),
    'kind': _encode(kind),
    'modality': _encode(modality),
    'objectEntityId': _encode(objectEntityId),
    'participants': _encode(participants),
    'predicate': _encode(predicate),
    'quote': _encode(quote),
    'relativeTime': _encode(relativeTime),
    'salience': _encode(salience),
    'sceneTag': _encode(sceneTag),
    'sequence': _encode(sequence),
    'spanIds': _encode(spanIds),
    'subjectEntityId': _encode(subjectEntityId),
    'value': _encode(value),
    'visibility': _encode(visibility),
  };
}

enum ClaimAction {
  confirm('confirm'),
  retract('retract'),
  forget('forget');

  const ClaimAction(this.value);
  final String value;
  String toJson() => value;
  static ClaimAction fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ClaimAction: $value'),
  );
}

final class ClaimEdge {
  final int depth;
  final String fromClaimId;
  final String id;
  final EdgeKind kind;
  final String toClaimId;
  final num weight;
  const ClaimEdge({
    this.depth = 0,
    this.fromClaimId = "",
    this.id = "",
    this.kind = EdgeKind.causes,
    this.toClaimId = "",
    this.weight = 1.0,
  });
  factory ClaimEdge.fromJson(Map<String, Object?> json) => ClaimEdge(
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    fromClaimId: json['fromClaimId'] == null
        ? ""
        : json['fromClaimId'] as String,
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null
        ? EdgeKind.causes
        : EdgeKind.fromJson(json['kind'] as String),
    toClaimId: json['toClaimId'] == null ? "" : json['toClaimId'] as String,
    weight: json['weight'] == null ? 1.0 : json['weight'] as num,
  );
  Map<String, Object?> toJson() => {
    'depth': _encode(depth),
    'fromClaimId': _encode(fromClaimId),
    'id': _encode(id),
    'kind': _encode(kind),
    'toClaimId': _encode(toClaimId),
    'weight': _encode(weight),
  };
}

enum ClaimKind {
  fact('fact'),
  state('state'),
  event('event');

  const ClaimKind(this.value);
  final String value;
  String toJson() => value;
  static ClaimKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ClaimKind: $value'),
  );
}

final class ClaimParticipant {
  final String entityId;
  final ParticipantRole role;
  const ClaimParticipant({
    this.entityId = "",
    this.role = ParticipantRole.actor,
  });
  factory ClaimParticipant.fromJson(Map<String, Object?> json) =>
      ClaimParticipant(
        entityId: json['entityId'] == null ? "" : json['entityId'] as String,
        role: json['role'] == null
            ? ParticipantRole.actor
            : ParticipantRole.fromJson(json['role'] as String),
      );
  Map<String, Object?> toJson() => {
    'entityId': _encode(entityId),
    'role': _encode(role),
  };
}

enum ClockKind {
  objectiveDeadline('objective_deadline'),
  eventPressure('event_pressure');

  const ClockKind(this.value);
  final String value;
  String toJson() => value;
  static ClockKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ClockKind: $value'),
  );
}

final class CognitivePatch {
  final int advanceMinutes;
  final List<Claim> claims;
  final List<ClaimEdge> edges;
  final List<Entity> entities;
  final List<String> invalidateEdgeIds;
  final List<KnowledgePatch> knowledge;
  final List<ThreadPatch> threads;
  const CognitivePatch({
    this.advanceMinutes = 0,
    this.claims = const [],
    this.edges = const [],
    this.entities = const [],
    this.invalidateEdgeIds = const [],
    this.knowledge = const [],
    this.threads = const [],
  });
  factory CognitivePatch.fromJson(Map<String, Object?> json) => CognitivePatch(
    advanceMinutes: json['advanceMinutes'] == null
        ? 0
        : json['advanceMinutes'] as int,
    claims: json['claims'] == null
        ? const []
        : (json['claims'] as List)
              .map((item) => Claim.fromJson(_jsonObject(item)))
              .toList(growable: false),
    edges: json['edges'] == null
        ? const []
        : (json['edges'] as List)
              .map((item) => ClaimEdge.fromJson(_jsonObject(item)))
              .toList(growable: false),
    entities: json['entities'] == null
        ? const []
        : (json['entities'] as List)
              .map((item) => Entity.fromJson(_jsonObject(item)))
              .toList(growable: false),
    invalidateEdgeIds: json['invalidateEdgeIds'] == null
        ? const []
        : (json['invalidateEdgeIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    knowledge: json['knowledge'] == null
        ? const []
        : (json['knowledge'] as List)
              .map((item) => KnowledgePatch.fromJson(_jsonObject(item)))
              .toList(growable: false),
    threads: json['threads'] == null
        ? const []
        : (json['threads'] as List)
              .map((item) => ThreadPatch.fromJson(_jsonObject(item)))
              .toList(growable: false),
  );
  Map<String, Object?> toJson() => {
    'advanceMinutes': _encode(advanceMinutes),
    'claims': _encode(claims),
    'edges': _encode(edges),
    'entities': _encode(entities),
    'invalidateEdgeIds': _encode(invalidateEdgeIds),
    'knowledge': _encode(knowledge),
    'threads': _encode(threads),
  };
}

final class ComfyProfileParams {
  final String workflowJson;
  const ComfyProfileParams({this.workflowJson = ""});
  factory ComfyProfileParams.fromJson(Map<String, Object?> json) =>
      ComfyProfileParams(
        workflowJson: json['workflowJson'] == null
            ? ""
            : json['workflowJson'] as String,
      );
  Map<String, Object?> toJson() => {'workflowJson': _encode(workflowJson)};
}

sealed class Command {
  const Command();
  Map<String, Object?> toJson();
  factory Command.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'start_lan_sync_host' => CommandStartLanSyncHost.fromJson(json),
    'stop_lan_sync_host' => CommandStopLanSyncHost.fromJson(json),
    'run_lan_sync' => CommandRunLanSync.fromJson(json),
    'put_plugin_kv' => CommandPutPluginKv.fromJson(json),
    'delete_plugin_kv' => CommandDeletePluginKv.fromJson(json),
    'undo_change_log' => CommandUndoChangeLog.fromJson(json),
    'clear_dev_logs' => CommandClearDevLogs.fromJson(json),
    'cancel_task' => CommandCancelTask.fromJson(json),
    'request_url' => CommandRequestUrl.fromJson(json),
    'bulk_update_group' => CommandBulkUpdateGroup.fromJson(json),
    'bulk_delete_resources' => CommandBulkDeleteResources.fromJson(json),
    'garbage_collect_assets' => CommandGarbageCollectAssets.fromJson(json),
    'delete_media' => CommandDeleteMedia.fromJson(json),
    'select_media_candidate' => CommandSelectMediaCandidate.fromJson(json),
    'toggle_media_favorite' => CommandToggleMediaFavorite.fromJson(json),
    'set_media_nsfw' => CommandSetMediaNsfw.fromJson(json),
    'bind_asset_to_character' => CommandBindAssetToCharacter.fromJson(json),
    'create_illustration_draft' => CommandCreateIllustrationDraft.fromJson(
      json,
    ),
    'render_illustration' => CommandRenderIllustration.fromJson(json),
    'prepare_audio_script' => CommandPrepareAudioScript.fromJson(json),
    'update_audio_line' => CommandUpdateAudioLine.fromJson(json),
    'synthesize_audio_line' => CommandSynthesizeAudioLine.fromJson(json),
    'stop_media' => CommandStopMedia.fromJson(json),
    'extract_character_visuals' => CommandExtractCharacterVisuals.fromJson(
      json,
    ),
    'put_scenario' => CommandPutScenario.fromJson(json),
    'put_player_profile' => CommandPutPlayerProfile.fromJson(json),
    'restore_trash' => CommandRestoreTrash.fromJson(json),
    'purge_trash' => CommandPurgeTrash.fromJson(json),
    'review_style_drift' => CommandReviewStyleDrift.fromJson(json),
    'extract_style_from_sample' => CommandExtractStyleFromSample.fromJson(json),
    'assist_text' => CommandAssistText.fromJson(json),
    'cocreate_draft' => CommandCocreateDraft.fromJson(json),
    'export_scenario_package' => CommandExportScenarioPackage.fromJson(json),
    'import_scenario_package' => CommandImportScenarioPackage.fromJson(json),
    'put_web_dav' => CommandPutWebDav.fromJson(json),
    'test_web_dav' => CommandTestWebDav.fromJson(json),
    'upload_web_dav_backup' => CommandUploadWebDavBackup.fromJson(json),
    'restore_web_dav_backup' => CommandRestoreWebDavBackup.fromJson(json),
    'delete_web_dav_backup' => CommandDeleteWebDavBackup.fromJson(json),
    'put_skill' => CommandPutSkill.fromJson(json),
    'put_search_profile' => CommandPutSearchProfile.fromJson(json),
    'run_plugin_quick_action' => CommandRunPluginQuickAction.fromJson(json),
    'export_plugin_package' => CommandExportPluginPackage.fromJson(json),
    'import_plugin_package' => CommandImportPluginPackage.fromJson(json),
    'apply_plugin_update' => CommandApplyPluginUpdate.fromJson(json),
    'cancel_plugin_update' => CommandCancelPluginUpdate.fromJson(json),
    'toggle_plugin' => CommandTogglePlugin.fromJson(json),
    'uninstall_plugin' => CommandUninstallPlugin.fromJson(json),
    'check_app_update' => CommandCheckAppUpdate.fromJson(json),
    'check_plugin_update' => CommandCheckPluginUpdate.fromJson(json),
    'reload_plugin_from_dir' => CommandReloadPluginFromDir.fromJson(json),
    'put_extension' => CommandPutExtension.fromJson(json),
    'put_lifecycle_hook' => CommandPutLifecycleHook.fromJson(json),
    'put_mcp_server' => CommandPutMcpServer.fromJson(json),
    'commit_cognition' => CommandCommitCognition.fromJson(json),
    'forget_claim_for_entity' => CommandForgetClaimForEntity.fromJson(json),
    'revise_entity_belief' => CommandReviseEntityBelief.fromJson(json),
    'edit_claim' => CommandEditClaim.fromJson(json),
    'change_claim' => CommandChangeClaim.fromJson(json),
    'advance_thread' => CommandAdvanceThread.fromJson(json),
    'backfill_chronicle' => CommandBackfillChronicle.fromJson(json),
    'put_character' => CommandPutCharacter.fromJson(json),
    'put_world' => CommandPutWorld.fromJson(json),
    'put_narrative_style' => CommandPutNarrativeStyle.fromJson(json),
    'put_llm_profile' => CommandPutLlmProfile.fromJson(json),
    'duplicate_llm_profile' => CommandDuplicateLlmProfile.fromJson(json),
    'list_provider_models' => CommandListProviderModels.fromJson(json),
    'put_image_connection' => CommandPutImageConnection.fromJson(json),
    'put_image_prompt_preset' => CommandPutImagePromptPreset.fromJson(json),
    'import_style_preset_json' => CommandImportStylePresetJson.fromJson(json),
    'bind_asset_to_profile_cover' => CommandBindAssetToProfileCover.fromJson(
      json,
    ),
    'put_media_settings' => CommandPutMediaSettings.fromJson(json),
    'put_image_profile' => CommandPutImageProfile.fromJson(json),
    'put_image_style_preset' => CommandPutImageStylePreset.fromJson(json),
    'put_tts_profile' => CommandPutTtsProfile.fromJson(json),
    'put_stt_profile' => CommandPutSttProfile.fromJson(json),
    'delete_resource' => CommandDeleteResource.fromJson(json),
    'put_recall_settings' => CommandPutRecallSettings.fromJson(json),
    'put_app_settings' => CommandPutAppSettings.fromJson(json),
    'set_secret' => CommandSetSecret.fromJson(json),
    'create_session' => CommandCreateSession.fromJson(json),
    'update_session' => CommandUpdateSession.fromJson(json),
    'delete_session' => CommandDeleteSession.fromJson(json),
    'refresh_director_cues' => CommandRefreshDirectorCues.fromJson(json),
    'confer_director' => CommandConferDirector.fromJson(json),
    'apply_directed_track' => CommandApplyDirectedTrack.fromJson(json),
    'roll_instant_cue' => CommandRollInstantCue.fromJson(json),
    'update_director_arc' => CommandUpdateDirectorArc.fromJson(json),
    'preview_director' => CommandPreviewDirector.fromJson(json),
    'discard_director_preview' => CommandDiscardDirectorPreview.fromJson(json),
    'commit_scenario_state' => CommandCommitScenarioState.fromJson(json),
    'send_message' => CommandSendMessage.fromJson(json),
    'next_turn' => CommandNextTurn.fromJson(json),
    'stop_generation' => CommandStopGeneration.fromJson(json),
    'regenerate_last' => CommandRegenerateLast.fromJson(json),
    'select_reply_variant' => CommandSelectReplyVariant.fromJson(json),
    'delete_from_node' => CommandDeleteFromNode.fromJson(json),
    'edit_node' => CommandEditNode.fromJson(json),
    'append_message' => CommandAppendMessage.fromJson(json),
    'fork_branch' => CommandForkBranch.fromJson(json),
    'switch_branch' => CommandSwitchBranch.fromJson(json),
    'create_bookmark' => CommandCreateBookmark.fromJson(json),
    'restore_bookmark' => CommandRestoreBookmark.fromJson(json),
    'delete_bookmark' => CommandDeleteBookmark.fromJson(json),
    'upload_asset' => CommandUploadAsset.fromJson(json),
    'clear_cache' => CommandClearCache.fromJson(json),
    'resolve_scenario_remote_media' =>
      CommandResolveScenarioRemoteMedia.fromJson(json),
    'clear_remote_media_cache' => CommandClearRemoteMediaCache.fromJson(json),
    'backup' => CommandBackup.fromJson(json),
    'restore' => CommandRestore.fromJson(json),
    'import_resource' => CommandImportResource.fromJson(json),
    _ => throw FormatException('Unknown Command type'),
  };
}

final class CommandStartLanSyncHost extends Command {
  final String? deviceName;
  final int? port;
  const CommandStartLanSyncHost({this.deviceName, this.port});
  factory CommandStartLanSyncHost.fromJson(Map<String, Object?> json) =>
      CommandStartLanSyncHost(
        deviceName: json['deviceName'] as String?,
        port: json['port'] as int?,
      );
  Map<String, Object?> toJson() => {
    'deviceName': _encode(deviceName),
    'port': _encode(port),
    'type': "start_lan_sync_host",
  };
}

final class CommandStopLanSyncHost extends Command {
  const CommandStopLanSyncHost();
  factory CommandStopLanSyncHost.fromJson(Map<String, Object?> json) =>
      CommandStopLanSyncHost();
  Map<String, Object?> toJson() => {'type': "stop_lan_sync_host"};
}

final class CommandRunLanSync extends Command {
  final String address;
  final LanSyncDirection direction;
  final String pairingCode;
  const CommandRunLanSync({
    required this.address,
    this.direction = LanSyncDirection.bidirectional,
    required this.pairingCode,
  });
  factory CommandRunLanSync.fromJson(Map<String, Object?> json) =>
      CommandRunLanSync(
        address: json['address'] as String,
        direction: json['direction'] == null
            ? LanSyncDirection.bidirectional
            : LanSyncDirection.fromJson(json['direction'] as String),
        pairingCode: json['pairingCode'] as String,
      );
  Map<String, Object?> toJson() => {
    'address': _encode(address),
    'direction': _encode(direction),
    'pairingCode': _encode(pairingCode),
    'type': "run_lan_sync",
  };
}

final class CommandPutPluginKv extends Command {
  final String key;
  final String pluginId;
  final String? sessionId;
  final Object? value;
  const CommandPutPluginKv({
    required this.key,
    required this.pluginId,
    this.sessionId,
    required this.value,
  });
  factory CommandPutPluginKv.fromJson(Map<String, Object?> json) =>
      CommandPutPluginKv(
        key: json['key'] as String,
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
        value: json['value'],
      );
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "put_plugin_kv",
    'value': _encode(value),
  };
}

final class CommandDeletePluginKv extends Command {
  final String key;
  final String pluginId;
  final String? sessionId;
  const CommandDeletePluginKv({
    required this.key,
    required this.pluginId,
    this.sessionId,
  });
  factory CommandDeletePluginKv.fromJson(Map<String, Object?> json) =>
      CommandDeletePluginKv(
        key: json['key'] as String,
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "delete_plugin_kv",
  };
}

final class CommandUndoChangeLog extends Command {
  final bool force;
  final String id;
  const CommandUndoChangeLog({this.force = false, required this.id});
  factory CommandUndoChangeLog.fromJson(Map<String, Object?> json) =>
      CommandUndoChangeLog(
        force: json['force'] == null ? false : json['force'] as bool,
        id: json['id'] as String,
      );
  Map<String, Object?> toJson() => {
    'force': _encode(force),
    'id': _encode(id),
    'type': "undo_change_log",
  };
}

final class CommandClearDevLogs extends Command {
  const CommandClearDevLogs();
  factory CommandClearDevLogs.fromJson(Map<String, Object?> json) =>
      CommandClearDevLogs();
  Map<String, Object?> toJson() => {'type': "clear_dev_logs"};
}

final class CommandCancelTask extends Command {
  final String taskId;
  const CommandCancelTask({required this.taskId});
  factory CommandCancelTask.fromJson(Map<String, Object?> json) =>
      CommandCancelTask(taskId: json['taskId'] as String);
  Map<String, Object?> toJson() => {
    'taskId': _encode(taskId),
    'type': "cancel_task",
  };
}

final class CommandRequestUrl extends Command {
  final String? body;
  final Map<String, String> headers;
  final String? method;
  final int? timeoutMs;
  final String url;
  const CommandRequestUrl({
    this.body,
    this.headers = const {},
    this.method,
    this.timeoutMs,
    required this.url,
  });
  factory CommandRequestUrl.fromJson(Map<String, Object?> json) =>
      CommandRequestUrl(
        body: json['body'] as String?,
        headers: json['headers'] == null
            ? const {}
            : (json['headers'] as Map).map(
                (key, item) => MapEntry(key as String, item as String),
              ),
        method: json['method'] as String?,
        timeoutMs: json['timeoutMs'] as int?,
        url: json['url'] as String,
      );
  Map<String, Object?> toJson() => {
    'body': _encode(body),
    'headers': _encode(headers),
    'method': _encode(method),
    'timeoutMs': _encode(timeoutMs),
    'type': "request_url",
    'url': _encode(url),
  };
}

final class CommandBulkUpdateGroup extends Command {
  final String? group;
  final List<String> ids;
  final ResourceKind kind;
  const CommandBulkUpdateGroup({
    this.group,
    required this.ids,
    required this.kind,
  });
  factory CommandBulkUpdateGroup.fromJson(Map<String, Object?> json) =>
      CommandBulkUpdateGroup(
        group: json['group'] as String?,
        ids: (json['ids'] as List)
            .map((item) => item as String)
            .toList(growable: false),
        kind: ResourceKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'group': _encode(group),
    'ids': _encode(ids),
    'kind': _encode(kind),
    'type': "bulk_update_group",
  };
}

final class CommandBulkDeleteResources extends Command {
  final List<String> ids;
  final ResourceKind kind;
  const CommandBulkDeleteResources({required this.ids, required this.kind});
  factory CommandBulkDeleteResources.fromJson(Map<String, Object?> json) =>
      CommandBulkDeleteResources(
        ids: (json['ids'] as List)
            .map((item) => item as String)
            .toList(growable: false),
        kind: ResourceKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'ids': _encode(ids),
    'kind': _encode(kind),
    'type': "bulk_delete_resources",
  };
}

final class CommandGarbageCollectAssets extends Command {
  const CommandGarbageCollectAssets();
  factory CommandGarbageCollectAssets.fromJson(Map<String, Object?> json) =>
      CommandGarbageCollectAssets();
  Map<String, Object?> toJson() => {'type': "garbage_collect_assets"};
}

final class CommandDeleteMedia extends Command {
  final String mediaId;
  const CommandDeleteMedia({required this.mediaId});
  factory CommandDeleteMedia.fromJson(Map<String, Object?> json) =>
      CommandDeleteMedia(mediaId: json['mediaId'] as String);
  Map<String, Object?> toJson() => {
    'mediaId': _encode(mediaId),
    'type': "delete_media",
  };
}

final class CommandSelectMediaCandidate extends Command {
  final String mediaId;
  const CommandSelectMediaCandidate({required this.mediaId});
  factory CommandSelectMediaCandidate.fromJson(Map<String, Object?> json) =>
      CommandSelectMediaCandidate(mediaId: json['mediaId'] as String);
  Map<String, Object?> toJson() => {
    'mediaId': _encode(mediaId),
    'type': "select_media_candidate",
  };
}

final class CommandToggleMediaFavorite extends Command {
  final String mediaId;
  const CommandToggleMediaFavorite({required this.mediaId});
  factory CommandToggleMediaFavorite.fromJson(Map<String, Object?> json) =>
      CommandToggleMediaFavorite(mediaId: json['mediaId'] as String);
  Map<String, Object?> toJson() => {
    'mediaId': _encode(mediaId),
    'type': "toggle_media_favorite",
  };
}

final class CommandSetMediaNsfw extends Command {
  final String mediaId;
  final bool nsfw;
  const CommandSetMediaNsfw({required this.mediaId, required this.nsfw});
  factory CommandSetMediaNsfw.fromJson(Map<String, Object?> json) =>
      CommandSetMediaNsfw(
        mediaId: json['mediaId'] as String,
        nsfw: json['nsfw'] as bool,
      );
  Map<String, Object?> toJson() => {
    'mediaId': _encode(mediaId),
    'nsfw': _encode(nsfw),
    'type': "set_media_nsfw",
  };
}

final class CommandBindAssetToCharacter extends Command {
  final String assetId;
  final String characterId;
  final AssetSlot slot;
  const CommandBindAssetToCharacter({
    required this.assetId,
    required this.characterId,
    required this.slot,
  });
  factory CommandBindAssetToCharacter.fromJson(Map<String, Object?> json) =>
      CommandBindAssetToCharacter(
        assetId: json['assetId'] as String,
        characterId: json['characterId'] as String,
        slot: AssetSlot.fromJson(json['slot'] as String),
      );
  Map<String, Object?> toJson() => {
    'assetId': _encode(assetId),
    'characterId': _encode(characterId),
    'slot': _encode(slot),
    'type': "bind_asset_to_character",
  };
}

final class CommandCreateIllustrationDraft extends Command {
  final bool? autoRender;
  final int? endChar;
  final String? imageProfileId;
  final RenderMode mode;
  final String nodeId;
  final String? profileId;
  final String sessionId;
  final int? startChar;
  final String? styleId;
  const CommandCreateIllustrationDraft({
    this.autoRender,
    this.endChar,
    this.imageProfileId,
    this.mode = RenderMode.single,
    required this.nodeId,
    this.profileId,
    required this.sessionId,
    this.startChar,
    this.styleId,
  });
  factory CommandCreateIllustrationDraft.fromJson(Map<String, Object?> json) =>
      CommandCreateIllustrationDraft(
        autoRender: json['autoRender'] as bool?,
        endChar: json['endChar'] as int?,
        imageProfileId: json['imageProfileId'] as String?,
        mode: json['mode'] == null
            ? RenderMode.single
            : RenderMode.fromJson(json['mode'] as String),
        nodeId: json['nodeId'] as String,
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
        startChar: json['startChar'] as int?,
        styleId: json['styleId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'autoRender': _encode(autoRender),
    'endChar': _encode(endChar),
    'imageProfileId': _encode(imageProfileId),
    'mode': _encode(mode),
    'nodeId': _encode(nodeId),
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'startChar': _encode(startChar),
    'styleId': _encode(styleId),
    'type': "create_illustration_draft",
  };
}

final class CommandRenderIllustration extends Command {
  final String annotationId;
  final IllustrationDraft? draft;
  final String? imageProfileId;
  final String? maskAssetId;
  final String? parentMediaId;
  final int? seed;
  const CommandRenderIllustration({
    required this.annotationId,
    this.draft,
    this.imageProfileId,
    this.maskAssetId,
    this.parentMediaId,
    this.seed,
  });
  factory CommandRenderIllustration.fromJson(Map<String, Object?> json) =>
      CommandRenderIllustration(
        annotationId: json['annotationId'] as String,
        draft: json['draft'] == null
            ? null
            : IllustrationDraft.fromJson(_jsonObject(json['draft'])),
        imageProfileId: json['imageProfileId'] as String?,
        maskAssetId: json['maskAssetId'] as String?,
        parentMediaId: json['parentMediaId'] as String?,
        seed: json['seed'] as int?,
      );
  Map<String, Object?> toJson() => {
    'annotationId': _encode(annotationId),
    'draft': _encode(draft),
    'imageProfileId': _encode(imageProfileId),
    'maskAssetId': _encode(maskAssetId),
    'parentMediaId': _encode(parentMediaId),
    'seed': _encode(seed),
    'type': "render_illustration",
  };
}

final class CommandPrepareAudioScript extends Command {
  final String nodeId;
  final String? profileId;
  final bool? runDirector;
  final String sessionId;
  final String? ttsProfileId;
  const CommandPrepareAudioScript({
    required this.nodeId,
    this.profileId,
    this.runDirector,
    required this.sessionId,
    this.ttsProfileId,
  });
  factory CommandPrepareAudioScript.fromJson(Map<String, Object?> json) =>
      CommandPrepareAudioScript(
        nodeId: json['nodeId'] as String,
        profileId: json['profileId'] as String?,
        runDirector: json['runDirector'] as bool?,
        sessionId: json['sessionId'] as String,
        ttsProfileId: json['ttsProfileId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'nodeId': _encode(nodeId),
    'profileId': _encode(profileId),
    'runDirector': _encode(runDirector),
    'sessionId': _encode(sessionId),
    'ttsProfileId': _encode(ttsProfileId),
    'type': "prepare_audio_script",
  };
}

final class CommandUpdateAudioLine extends Command {
  final String annotationId;
  final String? direction;
  final String? emotion;
  final String? expressiveText;
  final String? speaker;
  final String? spokenText;
  const CommandUpdateAudioLine({
    required this.annotationId,
    this.direction,
    this.emotion,
    this.expressiveText,
    this.speaker,
    this.spokenText,
  });
  factory CommandUpdateAudioLine.fromJson(Map<String, Object?> json) =>
      CommandUpdateAudioLine(
        annotationId: json['annotationId'] as String,
        direction: json['direction'] as String?,
        emotion: json['emotion'] as String?,
        expressiveText: json['expressiveText'] as String?,
        speaker: json['speaker'] as String?,
        spokenText: json['spokenText'] as String?,
      );
  Map<String, Object?> toJson() => {
    'annotationId': _encode(annotationId),
    'direction': _encode(direction),
    'emotion': _encode(emotion),
    'expressiveText': _encode(expressiveText),
    'speaker': _encode(speaker),
    'spokenText': _encode(spokenText),
    'type': "update_audio_line",
  };
}

final class CommandSynthesizeAudioLine extends Command {
  final String annotationId;
  final bool force;
  final String? ttsProfileId;
  final String? voice;
  const CommandSynthesizeAudioLine({
    required this.annotationId,
    this.force = false,
    this.ttsProfileId,
    this.voice,
  });
  factory CommandSynthesizeAudioLine.fromJson(Map<String, Object?> json) =>
      CommandSynthesizeAudioLine(
        annotationId: json['annotationId'] as String,
        force: json['force'] == null ? false : json['force'] as bool,
        ttsProfileId: json['ttsProfileId'] as String?,
        voice: json['voice'] as String?,
      );
  Map<String, Object?> toJson() => {
    'annotationId': _encode(annotationId),
    'force': _encode(force),
    'ttsProfileId': _encode(ttsProfileId),
    'type': "synthesize_audio_line",
    'voice': _encode(voice),
  };
}

final class CommandStopMedia extends Command {
  final String taskId;
  const CommandStopMedia({required this.taskId});
  factory CommandStopMedia.fromJson(Map<String, Object?> json) =>
      CommandStopMedia(taskId: json['taskId'] as String);
  Map<String, Object?> toJson() => {
    'taskId': _encode(taskId),
    'type': "stop_media",
  };
}

final class CommandExtractCharacterVisuals extends Command {
  final String profile;
  final String? profileId;
  const CommandExtractCharacterVisuals({required this.profile, this.profileId});
  factory CommandExtractCharacterVisuals.fromJson(Map<String, Object?> json) =>
      CommandExtractCharacterVisuals(
        profile: json['profile'] as String,
        profileId: json['profileId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'profile': _encode(profile),
    'profileId': _encode(profileId),
    'type': "extract_character_visuals",
  };
}

final class CommandPutScenario extends Command {
  final Scenario value;
  const CommandPutScenario({required this.value});
  factory CommandPutScenario.fromJson(Map<String, Object?> json) =>
      CommandPutScenario(value: Scenario.fromJson(_jsonObject(json['value'])));
  Map<String, Object?> toJson() => {
    'type': "put_scenario",
    'value': _encode(value),
  };
}

final class CommandPutPlayerProfile extends Command {
  final PlayerProfile value;
  const CommandPutPlayerProfile({required this.value});
  factory CommandPutPlayerProfile.fromJson(Map<String, Object?> json) =>
      CommandPutPlayerProfile(
        value: PlayerProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_player_profile",
    'value': _encode(value),
  };
}

final class CommandRestoreTrash extends Command {
  final String id;
  final TrashKind kind;
  const CommandRestoreTrash({required this.id, required this.kind});
  factory CommandRestoreTrash.fromJson(Map<String, Object?> json) =>
      CommandRestoreTrash(
        id: json['id'] as String,
        kind: TrashKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'type': "restore_trash",
  };
}

final class CommandPurgeTrash extends Command {
  final String? id;
  final TrashKind? kind;
  const CommandPurgeTrash({this.id, this.kind});
  factory CommandPurgeTrash.fromJson(Map<String, Object?> json) =>
      CommandPurgeTrash(
        id: json['id'] as String?,
        kind: json['kind'] == null
            ? null
            : TrashKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'type': "purge_trash",
  };
}

final class CommandReviewStyleDrift extends Command {
  final String? profileId;
  final String sessionId;
  final int? turns;
  const CommandReviewStyleDrift({
    this.profileId,
    required this.sessionId,
    this.turns,
  });
  factory CommandReviewStyleDrift.fromJson(Map<String, Object?> json) =>
      CommandReviewStyleDrift(
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
        turns: json['turns'] as int?,
      );
  Map<String, Object?> toJson() => {
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'turns': _encode(turns),
    'type': "review_style_drift",
  };
}

final class CommandExtractStyleFromSample extends Command {
  final String? name;
  final String? profileId;
  final String sampleText;
  const CommandExtractStyleFromSample({
    this.name,
    this.profileId,
    required this.sampleText,
  });
  factory CommandExtractStyleFromSample.fromJson(Map<String, Object?> json) =>
      CommandExtractStyleFromSample(
        name: json['name'] as String?,
        profileId: json['profileId'] as String?,
        sampleText: json['sampleText'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'profileId': _encode(profileId),
    'sampleText': _encode(sampleText),
    'type': "extract_style_from_sample",
  };
}

final class CommandAssistText extends Command {
  final String? context;
  final AssistTextMode mode;
  final String? profileId;
  final String prompt;
  const CommandAssistText({
    this.context,
    required this.mode,
    this.profileId,
    required this.prompt,
  });
  factory CommandAssistText.fromJson(Map<String, Object?> json) =>
      CommandAssistText(
        context: json['context'] as String?,
        mode: AssistTextMode.fromJson(json['mode'] as String),
        profileId: json['profileId'] as String?,
        prompt: json['prompt'] as String,
      );
  Map<String, Object?> toJson() => {
    'context': _encode(context),
    'mode': _encode(mode),
    'profileId': _encode(profileId),
    'prompt': _encode(prompt),
    'type': "assist_text",
  };
}

final class CommandCocreateDraft extends Command {
  final Scenario? currentScenario;
  final String idea;
  final List<String> lockedFields;
  final String? profileId;
  final String? stage;
  const CommandCocreateDraft({
    this.currentScenario,
    required this.idea,
    this.lockedFields = const [],
    this.profileId,
    this.stage,
  });
  factory CommandCocreateDraft.fromJson(Map<String, Object?> json) =>
      CommandCocreateDraft(
        currentScenario: json['currentScenario'] == null
            ? null
            : Scenario.fromJson(_jsonObject(json['currentScenario'])),
        idea: json['idea'] as String,
        lockedFields: json['lockedFields'] == null
            ? const []
            : (json['lockedFields'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        profileId: json['profileId'] as String?,
        stage: json['stage'] as String?,
      );
  Map<String, Object?> toJson() => {
    'currentScenario': _encode(currentScenario),
    'idea': _encode(idea),
    'lockedFields': _encode(lockedFields),
    'profileId': _encode(profileId),
    'stage': _encode(stage),
    'type': "cocreate_draft",
  };
}

final class CommandExportScenarioPackage extends Command {
  final String outputPath;
  final Scenario? scenario;
  final String? scenarioId;
  const CommandExportScenarioPackage({
    required this.outputPath,
    this.scenario,
    this.scenarioId,
  });
  factory CommandExportScenarioPackage.fromJson(Map<String, Object?> json) =>
      CommandExportScenarioPackage(
        outputPath: json['outputPath'] as String,
        scenario: json['scenario'] == null
            ? null
            : Scenario.fromJson(_jsonObject(json['scenario'])),
        scenarioId: json['scenarioId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'outputPath': _encode(outputPath),
    'scenario': _encode(scenario),
    'scenarioId': _encode(scenarioId),
    'type': "export_scenario_package",
  };
}

final class CommandImportScenarioPackage extends Command {
  final ScenarioImportMode mode;
  final String path;
  final String? targetScenarioId;
  const CommandImportScenarioPackage({
    required this.mode,
    required this.path,
    this.targetScenarioId,
  });
  factory CommandImportScenarioPackage.fromJson(Map<String, Object?> json) =>
      CommandImportScenarioPackage(
        mode: ScenarioImportMode.fromJson(json['mode'] as String),
        path: json['path'] as String,
        targetScenarioId: json['targetScenarioId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'mode': _encode(mode),
    'path': _encode(path),
    'targetScenarioId': _encode(targetScenarioId),
    'type': "import_scenario_package",
  };
}

final class CommandPutWebDav extends Command {
  final WebDavProfile value;
  const CommandPutWebDav({required this.value});
  factory CommandPutWebDav.fromJson(Map<String, Object?> json) =>
      CommandPutWebDav(
        value: WebDavProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_web_dav",
    'value': _encode(value),
  };
}

final class CommandTestWebDav extends Command {
  final String profileId;
  const CommandTestWebDav({required this.profileId});
  factory CommandTestWebDav.fromJson(Map<String, Object?> json) =>
      CommandTestWebDav(profileId: json['profileId'] as String);
  Map<String, Object?> toJson() => {
    'profileId': _encode(profileId),
    'type': "test_web_dav",
  };
}

final class CommandUploadWebDavBackup extends Command {
  final bool includeSecrets;
  final String? name;
  final String? passphrase;
  final String profileId;
  const CommandUploadWebDavBackup({
    this.includeSecrets = false,
    this.name,
    this.passphrase,
    required this.profileId,
  });
  factory CommandUploadWebDavBackup.fromJson(Map<String, Object?> json) =>
      CommandUploadWebDavBackup(
        includeSecrets: json['includeSecrets'] == null
            ? false
            : json['includeSecrets'] as bool,
        name: json['name'] as String?,
        passphrase: json['passphrase'] as String?,
        profileId: json['profileId'] as String,
      );
  Map<String, Object?> toJson() => {
    'includeSecrets': _encode(includeSecrets),
    'name': _encode(name),
    'passphrase': _encode(passphrase),
    'profileId': _encode(profileId),
    'type': "upload_web_dav_backup",
  };
}

final class CommandRestoreWebDavBackup extends Command {
  final String name;
  final String? passphrase;
  final String profileId;
  const CommandRestoreWebDavBackup({
    required this.name,
    this.passphrase,
    required this.profileId,
  });
  factory CommandRestoreWebDavBackup.fromJson(Map<String, Object?> json) =>
      CommandRestoreWebDavBackup(
        name: json['name'] as String,
        passphrase: json['passphrase'] as String?,
        profileId: json['profileId'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'passphrase': _encode(passphrase),
    'profileId': _encode(profileId),
    'type': "restore_web_dav_backup",
  };
}

final class CommandDeleteWebDavBackup extends Command {
  final String name;
  final String profileId;
  const CommandDeleteWebDavBackup({
    required this.name,
    required this.profileId,
  });
  factory CommandDeleteWebDavBackup.fromJson(Map<String, Object?> json) =>
      CommandDeleteWebDavBackup(
        name: json['name'] as String,
        profileId: json['profileId'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'profileId': _encode(profileId),
    'type': "delete_web_dav_backup",
  };
}

final class CommandPutSkill extends Command {
  final Skill value;
  const CommandPutSkill({required this.value});
  factory CommandPutSkill.fromJson(Map<String, Object?> json) =>
      CommandPutSkill(value: Skill.fromJson(_jsonObject(json['value'])));
  Map<String, Object?> toJson() => {
    'type': "put_skill",
    'value': _encode(value),
  };
}

final class CommandPutSearchProfile extends Command {
  final SearchProfile value;
  const CommandPutSearchProfile({required this.value});
  factory CommandPutSearchProfile.fromJson(Map<String, Object?> json) =>
      CommandPutSearchProfile(
        value: SearchProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_search_profile",
    'value': _encode(value),
  };
}

final class CommandRunPluginQuickAction extends Command {
  final String actionId;
  final String pluginId;
  final String? sessionId;
  const CommandRunPluginQuickAction({
    required this.actionId,
    required this.pluginId,
    this.sessionId,
  });
  factory CommandRunPluginQuickAction.fromJson(Map<String, Object?> json) =>
      CommandRunPluginQuickAction(
        actionId: json['actionId'] as String,
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'actionId': _encode(actionId),
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "run_plugin_quick_action",
  };
}

final class CommandExportPluginPackage extends Command {
  final String outputPath;
  final String pluginId;
  const CommandExportPluginPackage({
    required this.outputPath,
    required this.pluginId,
  });
  factory CommandExportPluginPackage.fromJson(Map<String, Object?> json) =>
      CommandExportPluginPackage(
        outputPath: json['outputPath'] as String,
        pluginId: json['pluginId'] as String,
      );
  Map<String, Object?> toJson() => {
    'outputPath': _encode(outputPath),
    'pluginId': _encode(pluginId),
    'type': "export_plugin_package",
  };
}

final class CommandImportPluginPackage extends Command {
  final String path;
  const CommandImportPluginPackage({required this.path});
  factory CommandImportPluginPackage.fromJson(Map<String, Object?> json) =>
      CommandImportPluginPackage(path: json['path'] as String);
  Map<String, Object?> toJson() => {
    'path': _encode(path),
    'type': "import_plugin_package",
  };
}

final class CommandApplyPluginUpdate extends Command {
  final String pluginId;
  final String stagedToken;
  const CommandApplyPluginUpdate({
    required this.pluginId,
    required this.stagedToken,
  });
  factory CommandApplyPluginUpdate.fromJson(Map<String, Object?> json) =>
      CommandApplyPluginUpdate(
        pluginId: json['pluginId'] as String,
        stagedToken: json['stagedToken'] as String,
      );
  Map<String, Object?> toJson() => {
    'pluginId': _encode(pluginId),
    'stagedToken': _encode(stagedToken),
    'type': "apply_plugin_update",
  };
}

final class CommandCancelPluginUpdate extends Command {
  final String pluginId;
  final String stagedToken;
  const CommandCancelPluginUpdate({
    required this.pluginId,
    required this.stagedToken,
  });
  factory CommandCancelPluginUpdate.fromJson(Map<String, Object?> json) =>
      CommandCancelPluginUpdate(
        pluginId: json['pluginId'] as String,
        stagedToken: json['stagedToken'] as String,
      );
  Map<String, Object?> toJson() => {
    'pluginId': _encode(pluginId),
    'stagedToken': _encode(stagedToken),
    'type': "cancel_plugin_update",
  };
}

final class CommandTogglePlugin extends Command {
  final bool enabled;
  final String pluginId;
  const CommandTogglePlugin({required this.enabled, required this.pluginId});
  factory CommandTogglePlugin.fromJson(Map<String, Object?> json) =>
      CommandTogglePlugin(
        enabled: json['enabled'] as bool,
        pluginId: json['pluginId'] as String,
      );
  Map<String, Object?> toJson() => {
    'enabled': _encode(enabled),
    'pluginId': _encode(pluginId),
    'type': "toggle_plugin",
  };
}

final class CommandUninstallPlugin extends Command {
  final bool clearKv;
  final String pluginId;
  const CommandUninstallPlugin({this.clearKv = false, required this.pluginId});
  factory CommandUninstallPlugin.fromJson(Map<String, Object?> json) =>
      CommandUninstallPlugin(
        clearKv: json['clearKv'] == null ? false : json['clearKv'] as bool,
        pluginId: json['pluginId'] as String,
      );
  Map<String, Object?> toJson() => {
    'clearKv': _encode(clearKv),
    'pluginId': _encode(pluginId),
    'type': "uninstall_plugin",
  };
}

final class CommandCheckAppUpdate extends Command {
  const CommandCheckAppUpdate();
  factory CommandCheckAppUpdate.fromJson(Map<String, Object?> json) =>
      CommandCheckAppUpdate();
  Map<String, Object?> toJson() => {'type': "check_app_update"};
}

final class CommandCheckPluginUpdate extends Command {
  final String pluginId;
  const CommandCheckPluginUpdate({required this.pluginId});
  factory CommandCheckPluginUpdate.fromJson(Map<String, Object?> json) =>
      CommandCheckPluginUpdate(pluginId: json['pluginId'] as String);
  Map<String, Object?> toJson() => {
    'pluginId': _encode(pluginId),
    'type': "check_plugin_update",
  };
}

final class CommandReloadPluginFromDir extends Command {
  final String dir;
  final String? pluginId;
  final bool replaceExisting;
  const CommandReloadPluginFromDir({
    required this.dir,
    this.pluginId,
    this.replaceExisting = false,
  });
  factory CommandReloadPluginFromDir.fromJson(Map<String, Object?> json) =>
      CommandReloadPluginFromDir(
        dir: json['dir'] as String,
        pluginId: json['pluginId'] as String?,
        replaceExisting: json['replaceExisting'] == null
            ? false
            : json['replaceExisting'] as bool,
      );
  Map<String, Object?> toJson() => {
    'dir': _encode(dir),
    'pluginId': _encode(pluginId),
    'replaceExisting': _encode(replaceExisting),
    'type': "reload_plugin_from_dir",
  };
}

final class CommandPutExtension extends Command {
  final ExtensionPack value;
  const CommandPutExtension({required this.value});
  factory CommandPutExtension.fromJson(Map<String, Object?> json) =>
      CommandPutExtension(
        value: ExtensionPack.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_extension",
    'value': _encode(value),
  };
}

final class CommandPutLifecycleHook extends Command {
  final LifecycleHook value;
  const CommandPutLifecycleHook({required this.value});
  factory CommandPutLifecycleHook.fromJson(Map<String, Object?> json) =>
      CommandPutLifecycleHook(
        value: LifecycleHook.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_lifecycle_hook",
    'value': _encode(value),
  };
}

final class CommandPutMcpServer extends Command {
  final McpServer value;
  const CommandPutMcpServer({required this.value});
  factory CommandPutMcpServer.fromJson(Map<String, Object?> json) =>
      CommandPutMcpServer(
        value: McpServer.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_mcp_server",
    'value': _encode(value),
  };
}

final class CommandCommitCognition extends Command {
  final CognitivePatch patch;
  final String sessionId;
  const CommandCommitCognition({required this.patch, required this.sessionId});
  factory CommandCommitCognition.fromJson(Map<String, Object?> json) =>
      CommandCommitCognition(
        patch: CognitivePatch.fromJson(_jsonObject(json['patch'])),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'patch': _encode(patch),
    'sessionId': _encode(sessionId),
    'type': "commit_cognition",
  };
}

final class CommandForgetClaimForEntity extends Command {
  final String claimId;
  final String entityId;
  final String sessionId;
  const CommandForgetClaimForEntity({
    required this.claimId,
    required this.entityId,
    required this.sessionId,
  });
  factory CommandForgetClaimForEntity.fromJson(Map<String, Object?> json) =>
      CommandForgetClaimForEntity(
        claimId: json['claimId'] as String,
        entityId: json['entityId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'claimId': _encode(claimId),
    'entityId': _encode(entityId),
    'sessionId': _encode(sessionId),
    'type': "forget_claim_for_entity",
  };
}

final class CommandReviseEntityBelief extends Command {
  final String? aboutEntityId;
  final Attitude attitude;
  final String? believedValue;
  final String claimId;
  final String entityId;
  final String sessionId;
  const CommandReviseEntityBelief({
    this.aboutEntityId,
    required this.attitude,
    this.believedValue,
    required this.claimId,
    required this.entityId,
    required this.sessionId,
  });
  factory CommandReviseEntityBelief.fromJson(Map<String, Object?> json) =>
      CommandReviseEntityBelief(
        aboutEntityId: json['aboutEntityId'] as String?,
        attitude: Attitude.fromJson(json['attitude'] as String),
        believedValue: json['believedValue'] as String?,
        claimId: json['claimId'] as String,
        entityId: json['entityId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'aboutEntityId': _encode(aboutEntityId),
    'attitude': _encode(attitude),
    'believedValue': _encode(believedValue),
    'claimId': _encode(claimId),
    'entityId': _encode(entityId),
    'sessionId': _encode(sessionId),
    'type': "revise_entity_belief",
  };
}

final class CommandEditClaim extends Command {
  final String claimId;
  final String sessionId;
  final String value;
  const CommandEditClaim({
    required this.claimId,
    required this.sessionId,
    required this.value,
  });
  factory CommandEditClaim.fromJson(Map<String, Object?> json) =>
      CommandEditClaim(
        claimId: json['claimId'] as String,
        sessionId: json['sessionId'] as String,
        value: json['value'] as String,
      );
  Map<String, Object?> toJson() => {
    'claimId': _encode(claimId),
    'sessionId': _encode(sessionId),
    'type': "edit_claim",
    'value': _encode(value),
  };
}

final class CommandChangeClaim extends Command {
  final ClaimAction action;
  final String claimId;
  final String sessionId;
  const CommandChangeClaim({
    required this.action,
    required this.claimId,
    required this.sessionId,
  });
  factory CommandChangeClaim.fromJson(Map<String, Object?> json) =>
      CommandChangeClaim(
        action: ClaimAction.fromJson(json['action'] as String),
        claimId: json['claimId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'action': _encode(action),
    'claimId': _encode(claimId),
    'sessionId': _encode(sessionId),
    'type': "change_claim",
  };
}

final class CommandAdvanceThread extends Command {
  final String sessionId;
  final String threadId;
  const CommandAdvanceThread({required this.sessionId, required this.threadId});
  factory CommandAdvanceThread.fromJson(Map<String, Object?> json) =>
      CommandAdvanceThread(
        sessionId: json['sessionId'] as String,
        threadId: json['threadId'] as String,
      );
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'threadId': _encode(threadId),
    'type': "advance_thread",
  };
}

final class CommandBackfillChronicle extends Command {
  final bool force;
  final String nodeId;
  final String sessionId;
  const CommandBackfillChronicle({
    this.force = false,
    required this.nodeId,
    required this.sessionId,
  });
  factory CommandBackfillChronicle.fromJson(Map<String, Object?> json) =>
      CommandBackfillChronicle(
        force: json['force'] == null ? false : json['force'] as bool,
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'force': _encode(force),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "backfill_chronicle",
  };
}

final class CommandPutCharacter extends Command {
  final Character value;
  const CommandPutCharacter({required this.value});
  factory CommandPutCharacter.fromJson(Map<String, Object?> json) =>
      CommandPutCharacter(
        value: Character.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_character",
    'value': _encode(value),
  };
}

final class CommandPutWorld extends Command {
  final World value;
  const CommandPutWorld({required this.value});
  factory CommandPutWorld.fromJson(Map<String, Object?> json) =>
      CommandPutWorld(value: World.fromJson(_jsonObject(json['value'])));
  Map<String, Object?> toJson() => {
    'type': "put_world",
    'value': _encode(value),
  };
}

final class CommandPutNarrativeStyle extends Command {
  final NarrativeStyle value;
  const CommandPutNarrativeStyle({required this.value});
  factory CommandPutNarrativeStyle.fromJson(Map<String, Object?> json) =>
      CommandPutNarrativeStyle(
        value: NarrativeStyle.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_narrative_style",
    'value': _encode(value),
  };
}

final class CommandPutLlmProfile extends Command {
  final String? apiKey;
  final LlmProfile value;
  const CommandPutLlmProfile({this.apiKey, required this.value});
  factory CommandPutLlmProfile.fromJson(Map<String, Object?> json) =>
      CommandPutLlmProfile(
        apiKey: json['apiKey'] as String?,
        value: LlmProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'apiKey': _encode(apiKey),
    'type': "put_llm_profile",
    'value': _encode(value),
  };
}

final class CommandDuplicateLlmProfile extends Command {
  final String? name;
  final String profileId;
  const CommandDuplicateLlmProfile({this.name, required this.profileId});
  factory CommandDuplicateLlmProfile.fromJson(Map<String, Object?> json) =>
      CommandDuplicateLlmProfile(
        name: json['name'] as String?,
        profileId: json['profileId'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'profileId': _encode(profileId),
    'type': "duplicate_llm_profile",
  };
}

final class CommandListProviderModels extends Command {
  final String? apiKey;
  final String baseUrl;
  final Map<String, String> extraHeaders;
  final String? profileId;
  final ProviderKind providerKind;
  const CommandListProviderModels({
    this.apiKey,
    required this.baseUrl,
    this.extraHeaders = const {},
    this.profileId,
    required this.providerKind,
  });
  factory CommandListProviderModels.fromJson(Map<String, Object?> json) =>
      CommandListProviderModels(
        apiKey: json['apiKey'] as String?,
        baseUrl: json['baseUrl'] as String,
        extraHeaders: json['extraHeaders'] == null
            ? const {}
            : (json['extraHeaders'] as Map).map(
                (key, item) => MapEntry(key as String, item as String),
              ),
        profileId: json['profileId'] as String?,
        providerKind: ProviderKind.fromJson(json['providerKind'] as String),
      );
  Map<String, Object?> toJson() => {
    'apiKey': _encode(apiKey),
    'baseUrl': _encode(baseUrl),
    'extraHeaders': _encode(extraHeaders),
    'profileId': _encode(profileId),
    'providerKind': _encode(providerKind),
    'type': "list_provider_models",
  };
}

final class CommandPutImageConnection extends Command {
  final ImageConnection value;
  const CommandPutImageConnection({required this.value});
  factory CommandPutImageConnection.fromJson(Map<String, Object?> json) =>
      CommandPutImageConnection(
        value: ImageConnection.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_image_connection",
    'value': _encode(value),
  };
}

final class CommandPutImagePromptPreset extends Command {
  final ImagePromptPreset value;
  const CommandPutImagePromptPreset({required this.value});
  factory CommandPutImagePromptPreset.fromJson(Map<String, Object?> json) =>
      CommandPutImagePromptPreset(
        value: ImagePromptPreset.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_image_prompt_preset",
    'value': _encode(value),
  };
}

final class CommandImportStylePresetJson extends Command {
  final String json;
  const CommandImportStylePresetJson({required this.json});
  factory CommandImportStylePresetJson.fromJson(Map<String, Object?> json) =>
      CommandImportStylePresetJson(json: json['json'] as String);
  Map<String, Object?> toJson() => {
    'json': _encode(json),
    'type': "import_style_preset_json",
  };
}

final class CommandBindAssetToProfileCover extends Command {
  final String assetId;
  final String profileId;
  const CommandBindAssetToProfileCover({
    required this.assetId,
    required this.profileId,
  });
  factory CommandBindAssetToProfileCover.fromJson(Map<String, Object?> json) =>
      CommandBindAssetToProfileCover(
        assetId: json['assetId'] as String,
        profileId: json['profileId'] as String,
      );
  Map<String, Object?> toJson() => {
    'assetId': _encode(assetId),
    'profileId': _encode(profileId),
    'type': "bind_asset_to_profile_cover",
  };
}

final class CommandPutMediaSettings extends Command {
  final MediaSettings value;
  const CommandPutMediaSettings({required this.value});
  factory CommandPutMediaSettings.fromJson(Map<String, Object?> json) =>
      CommandPutMediaSettings(
        value: MediaSettings.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_media_settings",
    'value': _encode(value),
  };
}

final class CommandPutImageProfile extends Command {
  final ImageProfile value;
  const CommandPutImageProfile({required this.value});
  factory CommandPutImageProfile.fromJson(Map<String, Object?> json) =>
      CommandPutImageProfile(
        value: ImageProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_image_profile",
    'value': _encode(value),
  };
}

final class CommandPutImageStylePreset extends Command {
  final ImageStylePreset value;
  const CommandPutImageStylePreset({required this.value});
  factory CommandPutImageStylePreset.fromJson(Map<String, Object?> json) =>
      CommandPutImageStylePreset(
        value: ImageStylePreset.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_image_style_preset",
    'value': _encode(value),
  };
}

final class CommandPutTtsProfile extends Command {
  final TtsProfile value;
  const CommandPutTtsProfile({required this.value});
  factory CommandPutTtsProfile.fromJson(Map<String, Object?> json) =>
      CommandPutTtsProfile(
        value: TtsProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_tts_profile",
    'value': _encode(value),
  };
}

final class CommandPutSttProfile extends Command {
  final SttProfile value;
  const CommandPutSttProfile({required this.value});
  factory CommandPutSttProfile.fromJson(Map<String, Object?> json) =>
      CommandPutSttProfile(
        value: SttProfile.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_stt_profile",
    'value': _encode(value),
  };
}

final class CommandDeleteResource extends Command {
  final String id;
  final ResourceKind kind;
  const CommandDeleteResource({required this.id, required this.kind});
  factory CommandDeleteResource.fromJson(Map<String, Object?> json) =>
      CommandDeleteResource(
        id: json['id'] as String,
        kind: ResourceKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'type': "delete_resource",
  };
}

final class CommandPutRecallSettings extends Command {
  final RecallSettings value;
  const CommandPutRecallSettings({required this.value});
  factory CommandPutRecallSettings.fromJson(Map<String, Object?> json) =>
      CommandPutRecallSettings(
        value: RecallSettings.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_recall_settings",
    'value': _encode(value),
  };
}

final class CommandPutAppSettings extends Command {
  final AppSettings value;
  const CommandPutAppSettings({required this.value});
  factory CommandPutAppSettings.fromJson(Map<String, Object?> json) =>
      CommandPutAppSettings(
        value: AppSettings.fromJson(_jsonObject(json['value'])),
      );
  Map<String, Object?> toJson() => {
    'type': "put_app_settings",
    'value': _encode(value),
  };
}

final class CommandSetSecret extends Command {
  final String reference;
  final String secret;
  const CommandSetSecret({required this.reference, required this.secret});
  factory CommandSetSecret.fromJson(Map<String, Object?> json) =>
      CommandSetSecret(
        reference: json['reference'] as String,
        secret: json['secret'] as String,
      );
  Map<String, Object?> toJson() => {
    'reference': _encode(reference),
    'secret': _encode(secret),
    'type': "set_secret",
  };
}

final class CommandCreateSession extends Command {
  final bool? autoExtractMemory;
  final DirectorMode? directorMode;
  final List<DirectorNote>? directorNotes;
  final bool? directorPreview;
  final bool? enableAgentTools;
  final bool? enableDirector;
  final EpistemicMode? epistemicMode;
  final Scenario? inlineScenario;
  final int? openingIndex;
  final String? playerCustomAppearance;
  final String? playerCustomName;
  final String? playerCustomNote;
  final PlayerOverrideMode playerOverrideMode;
  final String? playerProfileId;
  final String? protagonistCharacterId;
  final bool sandbox;
  final String? scenarioId;
  final String? styleId;
  final String? title;
  const CommandCreateSession({
    this.autoExtractMemory,
    this.directorMode,
    this.directorNotes,
    this.directorPreview,
    this.enableAgentTools,
    this.enableDirector,
    this.epistemicMode,
    this.inlineScenario,
    this.openingIndex,
    this.playerCustomAppearance,
    this.playerCustomName,
    this.playerCustomNote,
    this.playerOverrideMode = PlayerOverrideMode.scenarioPreset,
    this.playerProfileId,
    this.protagonistCharacterId,
    this.sandbox = false,
    this.scenarioId,
    this.styleId,
    this.title,
  });
  factory CommandCreateSession.fromJson(Map<String, Object?> json) =>
      CommandCreateSession(
        autoExtractMemory: json['autoExtractMemory'] as bool?,
        directorMode: json['directorMode'] == null
            ? null
            : DirectorMode.fromJson(json['directorMode'] as String),
        directorNotes: json['directorNotes'] == null
            ? null
            : (json['directorNotes'] as List)
                  .map((item) => DirectorNote.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        directorPreview: json['directorPreview'] as bool?,
        enableAgentTools: json['enableAgentTools'] as bool?,
        enableDirector: json['enableDirector'] as bool?,
        epistemicMode: json['epistemicMode'] == null
            ? null
            : EpistemicMode.fromJson(json['epistemicMode'] as String),
        inlineScenario: json['inlineScenario'] == null
            ? null
            : Scenario.fromJson(_jsonObject(json['inlineScenario'])),
        openingIndex: json['openingIndex'] as int?,
        playerCustomAppearance: json['playerCustomAppearance'] as String?,
        playerCustomName: json['playerCustomName'] as String?,
        playerCustomNote: json['playerCustomNote'] as String?,
        playerOverrideMode: json['playerOverrideMode'] == null
            ? PlayerOverrideMode.scenarioPreset
            : PlayerOverrideMode.fromJson(json['playerOverrideMode'] as String),
        playerProfileId: json['playerProfileId'] as String?,
        protagonistCharacterId: json['protagonistCharacterId'] as String?,
        sandbox: json['sandbox'] == null ? false : json['sandbox'] as bool,
        scenarioId: json['scenarioId'] as String?,
        styleId: json['styleId'] as String?,
        title: json['title'] as String?,
      );
  Map<String, Object?> toJson() => {
    'autoExtractMemory': _encode(autoExtractMemory),
    'directorMode': _encode(directorMode),
    'directorNotes': _encode(directorNotes),
    'directorPreview': _encode(directorPreview),
    'enableAgentTools': _encode(enableAgentTools),
    'enableDirector': _encode(enableDirector),
    'epistemicMode': _encode(epistemicMode),
    'inlineScenario': _encode(inlineScenario),
    'openingIndex': _encode(openingIndex),
    'playerCustomAppearance': _encode(playerCustomAppearance),
    'playerCustomName': _encode(playerCustomName),
    'playerCustomNote': _encode(playerCustomNote),
    'playerOverrideMode': _encode(playerOverrideMode),
    'playerProfileId': _encode(playerProfileId),
    'protagonistCharacterId': _encode(protagonistCharacterId),
    'sandbox': _encode(sandbox),
    'scenarioId': _encode(scenarioId),
    'styleId': _encode(styleId),
    'title': _encode(title),
    'type': "create_session",
  };
}

final class CommandUpdateSession extends Command {
  final bool? autoExtractMemory;
  final bool? autoIllustrate;
  final DirectorMode? directorMode;
  final List<DirectorNote>? directorNotes;
  final bool? directorPreview;
  final bool? enableAgentTools;
  final bool? enableDirector;
  final EpistemicMode? epistemicMode;
  final String? playerCustomAppearance;
  final String? playerCustomName;
  final String? playerCustomNote;
  final PlayerOverrideMode? playerOverrideMode;
  final String? playerProfileId;
  final String sessionId;
  final String? styleId;
  final NarrativeStyle? styleOverride;
  final String? title;
  const CommandUpdateSession({
    this.autoExtractMemory,
    this.autoIllustrate,
    this.directorMode,
    this.directorNotes,
    this.directorPreview,
    this.enableAgentTools,
    this.enableDirector,
    this.epistemicMode,
    this.playerCustomAppearance,
    this.playerCustomName,
    this.playerCustomNote,
    this.playerOverrideMode,
    this.playerProfileId,
    required this.sessionId,
    this.styleId,
    this.styleOverride,
    this.title,
  });
  factory CommandUpdateSession.fromJson(Map<String, Object?> json) =>
      CommandUpdateSession(
        autoExtractMemory: json['autoExtractMemory'] as bool?,
        autoIllustrate: json['autoIllustrate'] as bool?,
        directorMode: json['directorMode'] == null
            ? null
            : DirectorMode.fromJson(json['directorMode'] as String),
        directorNotes: json['directorNotes'] == null
            ? null
            : (json['directorNotes'] as List)
                  .map((item) => DirectorNote.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        directorPreview: json['directorPreview'] as bool?,
        enableAgentTools: json['enableAgentTools'] as bool?,
        enableDirector: json['enableDirector'] as bool?,
        epistemicMode: json['epistemicMode'] == null
            ? null
            : EpistemicMode.fromJson(json['epistemicMode'] as String),
        playerCustomAppearance: json['playerCustomAppearance'] as String?,
        playerCustomName: json['playerCustomName'] as String?,
        playerCustomNote: json['playerCustomNote'] as String?,
        playerOverrideMode: json['playerOverrideMode'] == null
            ? null
            : PlayerOverrideMode.fromJson(json['playerOverrideMode'] as String),
        playerProfileId: json['playerProfileId'] as String?,
        sessionId: json['sessionId'] as String,
        styleId: json['styleId'] as String?,
        styleOverride: json['styleOverride'] == null
            ? null
            : NarrativeStyle.fromJson(_jsonObject(json['styleOverride'])),
        title: json['title'] as String?,
      );
  Map<String, Object?> toJson() => {
    'autoExtractMemory': _encode(autoExtractMemory),
    'autoIllustrate': _encode(autoIllustrate),
    'directorMode': _encode(directorMode),
    'directorNotes': _encode(directorNotes),
    'directorPreview': _encode(directorPreview),
    'enableAgentTools': _encode(enableAgentTools),
    'enableDirector': _encode(enableDirector),
    'epistemicMode': _encode(epistemicMode),
    'playerCustomAppearance': _encode(playerCustomAppearance),
    'playerCustomName': _encode(playerCustomName),
    'playerCustomNote': _encode(playerCustomNote),
    'playerOverrideMode': _encode(playerOverrideMode),
    'playerProfileId': _encode(playerProfileId),
    'sessionId': _encode(sessionId),
    'styleId': _encode(styleId),
    'styleOverride': _encode(styleOverride),
    'title': _encode(title),
    'type': "update_session",
  };
}

final class CommandDeleteSession extends Command {
  final List<String> preserveAssetIds;
  final String sessionId;
  const CommandDeleteSession({
    this.preserveAssetIds = const [],
    required this.sessionId,
  });
  factory CommandDeleteSession.fromJson(Map<String, Object?> json) =>
      CommandDeleteSession(
        preserveAssetIds: json['preserveAssetIds'] == null
            ? const []
            : (json['preserveAssetIds'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'preserveAssetIds': _encode(preserveAssetIds),
    'sessionId': _encode(sessionId),
    'type': "delete_session",
  };
}

final class CommandRefreshDirectorCues extends Command {
  final String? profileId;
  final String sessionId;
  const CommandRefreshDirectorCues({this.profileId, required this.sessionId});
  factory CommandRefreshDirectorCues.fromJson(Map<String, Object?> json) =>
      CommandRefreshDirectorCues(
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'type': "refresh_director_cues",
  };
}

final class CommandConferDirector extends Command {
  final List<DirectorChatTurn> history;
  final String message;
  final String? profileId;
  final String sessionId;
  const CommandConferDirector({
    this.history = const [],
    required this.message,
    this.profileId,
    required this.sessionId,
  });
  factory CommandConferDirector.fromJson(Map<String, Object?> json) =>
      CommandConferDirector(
        history: json['history'] == null
            ? const []
            : (json['history'] as List)
                  .map((item) => DirectorChatTurn.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        message: json['message'] as String,
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'history': _encode(history),
    'message': _encode(message),
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'type': "confer_director",
  };
}

final class CommandApplyDirectedTrack extends Command {
  final String sessionId;
  final DirectedTrack? track;
  const CommandApplyDirectedTrack({required this.sessionId, this.track});
  factory CommandApplyDirectedTrack.fromJson(Map<String, Object?> json) =>
      CommandApplyDirectedTrack(
        sessionId: json['sessionId'] as String,
        track: json['track'] == null
            ? null
            : DirectedTrack.fromJson(_jsonObject(json['track'])),
      );
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'track': _encode(track),
    'type': "apply_directed_track",
  };
}

final class CommandRollInstantCue extends Command {
  final String? focusHint;
  final String? profileId;
  final String sessionId;
  const CommandRollInstantCue({
    this.focusHint,
    this.profileId,
    required this.sessionId,
  });
  factory CommandRollInstantCue.fromJson(Map<String, Object?> json) =>
      CommandRollInstantCue(
        focusHint: json['focusHint'] as String?,
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'focusHint': _encode(focusHint),
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'type': "roll_instant_cue",
  };
}

final class CommandUpdateDirectorArc extends Command {
  final bool abandonActiveArc;
  final String? activateCueId;
  final StoryCue? customCue;
  final String sessionId;
  const CommandUpdateDirectorArc({
    this.abandonActiveArc = false,
    this.activateCueId,
    this.customCue,
    required this.sessionId,
  });
  factory CommandUpdateDirectorArc.fromJson(Map<String, Object?> json) =>
      CommandUpdateDirectorArc(
        abandonActiveArc: json['abandonActiveArc'] == null
            ? false
            : json['abandonActiveArc'] as bool,
        activateCueId: json['activateCueId'] as String?,
        customCue: json['customCue'] == null
            ? null
            : StoryCue.fromJson(_jsonObject(json['customCue'])),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'abandonActiveArc': _encode(abandonActiveArc),
    'activateCueId': _encode(activateCueId),
    'customCue': _encode(customCue),
    'sessionId': _encode(sessionId),
    'type': "update_director_arc",
  };
}

final class CommandPreviewDirector extends Command {
  final String? avoidSummary;
  final String? content;
  final String? guidance;
  final String? profileId;
  final bool regenerate;
  final bool retryPendingUser;
  final String sessionId;
  const CommandPreviewDirector({
    this.avoidSummary,
    this.content,
    this.guidance,
    this.profileId,
    this.regenerate = false,
    this.retryPendingUser = false,
    required this.sessionId,
  });
  factory CommandPreviewDirector.fromJson(Map<String, Object?> json) =>
      CommandPreviewDirector(
        avoidSummary: json['avoidSummary'] as String?,
        content: json['content'] as String?,
        guidance: json['guidance'] as String?,
        profileId: json['profileId'] as String?,
        regenerate: json['regenerate'] == null
            ? false
            : json['regenerate'] as bool,
        retryPendingUser: json['retryPendingUser'] == null
            ? false
            : json['retryPendingUser'] as bool,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'avoidSummary': _encode(avoidSummary),
    'content': _encode(content),
    'guidance': _encode(guidance),
    'profileId': _encode(profileId),
    'regenerate': _encode(regenerate),
    'retryPendingUser': _encode(retryPendingUser),
    'sessionId': _encode(sessionId),
    'type': "preview_director",
  };
}

final class CommandDiscardDirectorPreview extends Command {
  final String? previewId;
  final String sessionId;
  const CommandDiscardDirectorPreview({
    this.previewId,
    required this.sessionId,
  });
  factory CommandDiscardDirectorPreview.fromJson(Map<String, Object?> json) =>
      CommandDiscardDirectorPreview(
        previewId: json['previewId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'previewId': _encode(previewId),
    'sessionId': _encode(sessionId),
    'type': "discard_director_preview",
  };
}

final class CommandCommitScenarioState extends Command {
  final List<KvPatchItem> kvPatch;
  final CognitivePatch? patch;
  final String sessionId;
  const CommandCommitScenarioState({
    this.kvPatch = const [],
    this.patch,
    required this.sessionId,
  });
  factory CommandCommitScenarioState.fromJson(Map<String, Object?> json) =>
      CommandCommitScenarioState(
        kvPatch: json['kvPatch'] == null
            ? const []
            : (json['kvPatch'] as List)
                  .map((item) => KvPatchItem.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        patch: json['patch'] == null
            ? null
            : CognitivePatch.fromJson(_jsonObject(json['patch'])),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'kvPatch': _encode(kvPatch),
    'patch': _encode(patch),
    'sessionId': _encode(sessionId),
    'type': "commit_scenario_state",
  };
}

final class CommandSendMessage extends Command {
  final String content;
  final DirectorBriefPatch? directorBriefOverride;
  final String? directorPreviewId;
  final String? outcomeBrief;
  final CognitivePatch? prePatch;
  final String? profileId;
  final List<KvPatchItem> scenarioKvPatch;
  final String sessionId;
  final bool skipReply;
  const CommandSendMessage({
    required this.content,
    this.directorBriefOverride,
    this.directorPreviewId,
    this.outcomeBrief,
    this.prePatch,
    this.profileId,
    this.scenarioKvPatch = const [],
    required this.sessionId,
    this.skipReply = false,
  });
  factory CommandSendMessage.fromJson(Map<String, Object?> json) =>
      CommandSendMessage(
        content: json['content'] as String,
        directorBriefOverride: json['directorBriefOverride'] == null
            ? null
            : DirectorBriefPatch.fromJson(
                _jsonObject(json['directorBriefOverride']),
              ),
        directorPreviewId: json['directorPreviewId'] as String?,
        outcomeBrief: json['outcomeBrief'] as String?,
        prePatch: json['prePatch'] == null
            ? null
            : CognitivePatch.fromJson(_jsonObject(json['prePatch'])),
        profileId: json['profileId'] as String?,
        scenarioKvPatch: json['scenarioKvPatch'] == null
            ? const []
            : (json['scenarioKvPatch'] as List)
                  .map((item) => KvPatchItem.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        sessionId: json['sessionId'] as String,
        skipReply: json['skipReply'] == null
            ? false
            : json['skipReply'] as bool,
      );
  Map<String, Object?> toJson() => {
    'content': _encode(content),
    'directorBriefOverride': _encode(directorBriefOverride),
    'directorPreviewId': _encode(directorPreviewId),
    'outcomeBrief': _encode(outcomeBrief),
    'prePatch': _encode(prePatch),
    'profileId': _encode(profileId),
    'scenarioKvPatch': _encode(scenarioKvPatch),
    'sessionId': _encode(sessionId),
    'skipReply': _encode(skipReply),
    'type': "send_message",
  };
}

final class CommandNextTurn extends Command {
  final DirectorBriefPatch? directorBriefOverride;
  final String? directorPreviewId;
  final String? profileId;
  final bool retryPendingUser;
  final String sessionId;
  const CommandNextTurn({
    this.directorBriefOverride,
    this.directorPreviewId,
    this.profileId,
    this.retryPendingUser = false,
    required this.sessionId,
  });
  factory CommandNextTurn.fromJson(Map<String, Object?> json) =>
      CommandNextTurn(
        directorBriefOverride: json['directorBriefOverride'] == null
            ? null
            : DirectorBriefPatch.fromJson(
                _jsonObject(json['directorBriefOverride']),
              ),
        directorPreviewId: json['directorPreviewId'] as String?,
        profileId: json['profileId'] as String?,
        retryPendingUser: json['retryPendingUser'] == null
            ? false
            : json['retryPendingUser'] as bool,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'directorBriefOverride': _encode(directorBriefOverride),
    'directorPreviewId': _encode(directorPreviewId),
    'profileId': _encode(profileId),
    'retryPendingUser': _encode(retryPendingUser),
    'sessionId': _encode(sessionId),
    'type': "next_turn",
  };
}

final class CommandStopGeneration extends Command {
  final String? generationId;
  final String sessionId;
  const CommandStopGeneration({this.generationId, required this.sessionId});
  factory CommandStopGeneration.fromJson(Map<String, Object?> json) =>
      CommandStopGeneration(
        generationId: json['generationId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
    'type': "stop_generation",
  };
}

final class CommandRegenerateLast extends Command {
  final DirectorBriefPatch? directorBriefOverride;
  final String? directorPreviewId;
  final String? guidance;
  final String? profileId;
  final String sessionId;
  const CommandRegenerateLast({
    this.directorBriefOverride,
    this.directorPreviewId,
    this.guidance,
    this.profileId,
    required this.sessionId,
  });
  factory CommandRegenerateLast.fromJson(Map<String, Object?> json) =>
      CommandRegenerateLast(
        directorBriefOverride: json['directorBriefOverride'] == null
            ? null
            : DirectorBriefPatch.fromJson(
                _jsonObject(json['directorBriefOverride']),
              ),
        directorPreviewId: json['directorPreviewId'] as String?,
        guidance: json['guidance'] as String?,
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'directorBriefOverride': _encode(directorBriefOverride),
    'directorPreviewId': _encode(directorPreviewId),
    'guidance': _encode(guidance),
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'type': "regenerate_last",
  };
}

final class CommandSelectReplyVariant extends Command {
  final String nodeId;
  final String sessionId;
  const CommandSelectReplyVariant({
    required this.nodeId,
    required this.sessionId,
  });
  factory CommandSelectReplyVariant.fromJson(Map<String, Object?> json) =>
      CommandSelectReplyVariant(
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "select_reply_variant",
  };
}

final class CommandDeleteFromNode extends Command {
  final String nodeId;
  final String sessionId;
  const CommandDeleteFromNode({required this.nodeId, required this.sessionId});
  factory CommandDeleteFromNode.fromJson(Map<String, Object?> json) =>
      CommandDeleteFromNode(
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "delete_from_node",
  };
}

final class CommandEditNode extends Command {
  final String content;
  final String nodeId;
  final String sessionId;
  const CommandEditNode({
    required this.content,
    required this.nodeId,
    required this.sessionId,
  });
  factory CommandEditNode.fromJson(Map<String, Object?> json) =>
      CommandEditNode(
        content: json['content'] as String,
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'content': _encode(content),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "edit_node",
  };
}

final class CommandAppendMessage extends Command {
  final String content;
  final StoryRole role;
  final String sessionId;
  const CommandAppendMessage({
    required this.content,
    required this.role,
    required this.sessionId,
  });
  factory CommandAppendMessage.fromJson(Map<String, Object?> json) =>
      CommandAppendMessage(
        content: json['content'] as String,
        role: StoryRole.fromJson(json['role'] as String),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'content': _encode(content),
    'role': _encode(role),
    'sessionId': _encode(sessionId),
    'type': "append_message",
  };
}

final class CommandForkBranch extends Command {
  final String name;
  final String nodeId;
  final String sessionId;
  const CommandForkBranch({
    required this.name,
    required this.nodeId,
    required this.sessionId,
  });
  factory CommandForkBranch.fromJson(Map<String, Object?> json) =>
      CommandForkBranch(
        name: json['name'] as String,
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "fork_branch",
  };
}

final class CommandSwitchBranch extends Command {
  final String refId;
  final String sessionId;
  const CommandSwitchBranch({required this.refId, required this.sessionId});
  factory CommandSwitchBranch.fromJson(Map<String, Object?> json) =>
      CommandSwitchBranch(
        refId: json['refId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'refId': _encode(refId),
    'sessionId': _encode(sessionId),
    'type': "switch_branch",
  };
}

final class CommandCreateBookmark extends Command {
  final String name;
  final String note;
  final String sessionId;
  const CommandCreateBookmark({
    required this.name,
    this.note = "",
    required this.sessionId,
  });
  factory CommandCreateBookmark.fromJson(Map<String, Object?> json) =>
      CommandCreateBookmark(
        name: json['name'] as String,
        note: json['note'] == null ? "" : json['note'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'note': _encode(note),
    'sessionId': _encode(sessionId),
    'type': "create_bookmark",
  };
}

final class CommandRestoreBookmark extends Command {
  final String refId;
  const CommandRestoreBookmark({required this.refId});
  factory CommandRestoreBookmark.fromJson(Map<String, Object?> json) =>
      CommandRestoreBookmark(refId: json['refId'] as String);
  Map<String, Object?> toJson() => {
    'refId': _encode(refId),
    'type': "restore_bookmark",
  };
}

final class CommandDeleteBookmark extends Command {
  final String refId;
  const CommandDeleteBookmark({required this.refId});
  factory CommandDeleteBookmark.fromJson(Map<String, Object?> json) =>
      CommandDeleteBookmark(refId: json['refId'] as String);
  Map<String, Object?> toJson() => {
    'refId': _encode(refId),
    'type': "delete_bookmark",
  };
}

final class CommandUploadAsset extends Command {
  final String base64;
  final bool cache;
  final String mimeType;
  const CommandUploadAsset({
    required this.base64,
    this.cache = false,
    required this.mimeType,
  });
  factory CommandUploadAsset.fromJson(Map<String, Object?> json) =>
      CommandUploadAsset(
        base64: json['base64'] as String,
        cache: json['cache'] == null ? false : json['cache'] as bool,
        mimeType: json['mimeType'] as String,
      );
  Map<String, Object?> toJson() => {
    'base64': _encode(base64),
    'cache': _encode(cache),
    'mimeType': _encode(mimeType),
    'type': "upload_asset",
  };
}

final class CommandClearCache extends Command {
  const CommandClearCache();
  factory CommandClearCache.fromJson(Map<String, Object?> json) =>
      CommandClearCache();
  Map<String, Object?> toJson() => {'type': "clear_cache"};
}

final class CommandResolveScenarioRemoteMedia extends Command {
  final String relPath;
  final String sessionId;
  const CommandResolveScenarioRemoteMedia({
    required this.relPath,
    required this.sessionId,
  });
  factory CommandResolveScenarioRemoteMedia.fromJson(
    Map<String, Object?> json,
  ) => CommandResolveScenarioRemoteMedia(
    relPath: json['relPath'] as String,
    sessionId: json['sessionId'] as String,
  );
  Map<String, Object?> toJson() => {
    'relPath': _encode(relPath),
    'sessionId': _encode(sessionId),
    'type': "resolve_scenario_remote_media",
  };
}

final class CommandClearRemoteMediaCache extends Command {
  const CommandClearRemoteMediaCache();
  factory CommandClearRemoteMediaCache.fromJson(Map<String, Object?> json) =>
      CommandClearRemoteMediaCache();
  Map<String, Object?> toJson() => {'type': "clear_remote_media_cache"};
}

final class CommandBackup extends Command {
  final bool includeSecrets;
  final String? passphrase;
  final String path;
  const CommandBackup({
    this.includeSecrets = false,
    this.passphrase,
    required this.path,
  });
  factory CommandBackup.fromJson(Map<String, Object?> json) => CommandBackup(
    includeSecrets: json['includeSecrets'] == null
        ? false
        : json['includeSecrets'] as bool,
    passphrase: json['passphrase'] as String?,
    path: json['path'] as String,
  );
  Map<String, Object?> toJson() => {
    'includeSecrets': _encode(includeSecrets),
    'passphrase': _encode(passphrase),
    'path': _encode(path),
    'type': "backup",
  };
}

final class CommandRestore extends Command {
  final String? passphrase;
  final String path;
  const CommandRestore({this.passphrase, required this.path});
  factory CommandRestore.fromJson(Map<String, Object?> json) => CommandRestore(
    passphrase: json['passphrase'] as String?,
    path: json['path'] as String,
  );
  Map<String, Object?> toJson() => {
    'passphrase': _encode(passphrase),
    'path': _encode(path),
    'type': "restore",
  };
}

final class CommandImportResource extends Command {
  final String json;
  const CommandImportResource({required this.json});
  factory CommandImportResource.fromJson(Map<String, Object?> json) =>
      CommandImportResource(json: json['json'] as String);
  Map<String, Object?> toJson() => {
    'json': _encode(json),
    'type': "import_resource",
  };
}

final class ConnectionInfo {
  final int eventCursor;
  final int schemaVersion;
  const ConnectionInfo({
    required this.eventCursor,
    required this.schemaVersion,
  });
  factory ConnectionInfo.fromJson(Map<String, Object?> json) => ConnectionInfo(
    eventCursor: json['eventCursor'] as int,
    schemaVersion: json['schemaVersion'] as int,
  );
  Map<String, Object?> toJson() => {
    'eventCursor': _encode(eventCursor),
    'schemaVersion': _encode(schemaVersion),
  };
}

enum DevLogCategory {
  llm('llm'),
  agentTool('agent_tool'),
  cognition('cognition'),
  media('media'),
  backup('backup'),
  system('system');

  const DevLogCategory(this.value);
  final String value;
  String toJson() => value;
  static DevLogCategory fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown DevLogCategory: $value'),
  );
}

final class DevLogEntry {
  final DevLogCategory category;
  final String? details;
  final int? durationMs;
  final int id;
  final DevLogLevel level;
  final String summary;
  final int timestampMs;
  final String traceId;
  const DevLogEntry({
    this.category = DevLogCategory.llm,
    this.details,
    this.durationMs,
    this.id = 0,
    this.level = DevLogLevel.info,
    this.summary = "",
    this.timestampMs = 0,
    this.traceId = "",
  });
  factory DevLogEntry.fromJson(Map<String, Object?> json) => DevLogEntry(
    category: json['category'] == null
        ? DevLogCategory.llm
        : DevLogCategory.fromJson(json['category'] as String),
    details: json['details'] as String?,
    durationMs: json['durationMs'] as int?,
    id: json['id'] == null ? 0 : json['id'] as int,
    level: json['level'] == null
        ? DevLogLevel.info
        : DevLogLevel.fromJson(json['level'] as String),
    summary: json['summary'] == null ? "" : json['summary'] as String,
    timestampMs: json['timestampMs'] == null ? 0 : json['timestampMs'] as int,
    traceId: json['traceId'] == null ? "" : json['traceId'] as String,
  );
  Map<String, Object?> toJson() => {
    'category': _encode(category),
    'details': _encode(details),
    'durationMs': _encode(durationMs),
    'id': _encode(id),
    'level': _encode(level),
    'summary': _encode(summary),
    'timestampMs': _encode(timestampMs),
    'traceId': _encode(traceId),
  };
}

enum DevLogLevel {
  info('info'),
  warn('warn'),
  error('error');

  const DevLogLevel(this.value);
  final String value;
  String toJson() => value;
  static DevLogLevel fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown DevLogLevel: $value'),
  );
}

final class DiagnosticsSnapshot {
  final List<ActiveTask> activeTasks;
  final String? lastCrashLog;
  final List<ProviderSummary> providerSummary;
  final List<DevLogEntry> recentLogs;
  final bool safeMode;
  final int schemaVersion;
  const DiagnosticsSnapshot({
    required this.activeTasks,
    this.lastCrashLog,
    required this.providerSummary,
    required this.recentLogs,
    required this.safeMode,
    required this.schemaVersion,
  });
  factory DiagnosticsSnapshot.fromJson(Map<String, Object?> json) =>
      DiagnosticsSnapshot(
        activeTasks: (json['activeTasks'] as List)
            .map((item) => ActiveTask.fromJson(_jsonObject(item)))
            .toList(growable: false),
        lastCrashLog: json['lastCrashLog'] as String?,
        providerSummary: (json['providerSummary'] as List)
            .map((item) => ProviderSummary.fromJson(_jsonObject(item)))
            .toList(growable: false),
        recentLogs: (json['recentLogs'] as List)
            .map((item) => DevLogEntry.fromJson(_jsonObject(item)))
            .toList(growable: false),
        safeMode: json['safeMode'] as bool,
        schemaVersion: json['schemaVersion'] as int,
      );
  Map<String, Object?> toJson() => {
    'activeTasks': _encode(activeTasks),
    'lastCrashLog': _encode(lastCrashLog),
    'providerSummary': _encode(providerSummary),
    'recentLogs': _encode(recentLogs),
    'safeMode': _encode(safeMode),
    'schemaVersion': _encode(schemaVersion),
  };
}

final class DiceRoll {
  final List<int> alternative;
  final int? dc;
  final String expression;
  final String mode;
  final String? outcome;
  final List<int> rolls;
  final int total;
  const DiceRoll({
    this.alternative = const [],
    this.dc,
    this.expression = "",
    this.mode = "",
    this.outcome,
    this.rolls = const [],
    this.total = 0,
  });
  factory DiceRoll.fromJson(Map<String, Object?> json) => DiceRoll(
    alternative: json['alternative'] == null
        ? const []
        : (json['alternative'] as List)
              .map((item) => item as int)
              .toList(growable: false),
    dc: json['dc'] as int?,
    expression: json['expression'] == null ? "" : json['expression'] as String,
    mode: json['mode'] == null ? "" : json['mode'] as String,
    outcome: json['outcome'] as String?,
    rolls: json['rolls'] == null
        ? const []
        : (json['rolls'] as List)
              .map((item) => item as int)
              .toList(growable: false),
    total: json['total'] == null ? 0 : json['total'] as int,
  );
  Map<String, Object?> toJson() => {
    'alternative': _encode(alternative),
    'dc': _encode(dc),
    'expression': _encode(expression),
    'mode': _encode(mode),
    'outcome': _encode(outcome),
    'rolls': _encode(rolls),
    'total': _encode(total),
  };
}

final class DirectedProposal {
  final List<String> steps;
  final String title;
  const DirectedProposal({this.steps = const [], this.title = ""});
  factory DirectedProposal.fromJson(Map<String, Object?> json) =>
      DirectedProposal(
        steps: json['steps'] == null
            ? const []
            : (json['steps'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        title: json['title'] == null ? "" : json['title'] as String,
      );
  Map<String, Object?> toJson() => {
    'steps': _encode(steps),
    'title': _encode(title),
  };
}

final class DirectedTrack {
  final int currentStep;
  final int detourTurns;
  final bool fromOmniscient;
  final List<String> steps;
  final String title;
  const DirectedTrack({
    this.currentStep = 0,
    this.detourTurns = 0,
    this.fromOmniscient = false,
    this.steps = const [],
    this.title = "",
  });
  factory DirectedTrack.fromJson(Map<String, Object?> json) => DirectedTrack(
    currentStep: json['currentStep'] == null ? 0 : json['currentStep'] as int,
    detourTurns: json['detourTurns'] == null ? 0 : json['detourTurns'] as int,
    fromOmniscient: json['fromOmniscient'] == null
        ? false
        : json['fromOmniscient'] as bool,
    steps: json['steps'] == null
        ? const []
        : (json['steps'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    title: json['title'] == null ? "" : json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'currentStep': _encode(currentStep),
    'detourTurns': _encode(detourTurns),
    'fromOmniscient': _encode(fromOmniscient),
    'steps': _encode(steps),
    'title': _encode(title),
  };
}

final class DirectorBackstage {
  final ActiveArc? activeArc;
  final List<StoryCue> cueBox;
  final DirectedTrack? directed;
  final int highTensionStreak;
  final List<String> omniscientArcTitles;
  final List<String> recentArcTitles;
  final List<String> recentSeedIds;
  final String sourceCommitId;
  final int turnsSincePlan;
  const DirectorBackstage({
    this.activeArc,
    this.cueBox = const [],
    this.directed,
    this.highTensionStreak = 0,
    this.omniscientArcTitles = const [],
    this.recentArcTitles = const [],
    this.recentSeedIds = const [],
    this.sourceCommitId = "",
    this.turnsSincePlan = 0,
  });
  factory DirectorBackstage.fromJson(Map<String, Object?> json) =>
      DirectorBackstage(
        activeArc: json['activeArc'] == null
            ? null
            : ActiveArc.fromJson(_jsonObject(json['activeArc'])),
        cueBox: json['cueBox'] == null
            ? const []
            : (json['cueBox'] as List)
                  .map((item) => StoryCue.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        directed: json['directed'] == null
            ? null
            : DirectedTrack.fromJson(_jsonObject(json['directed'])),
        highTensionStreak: json['highTensionStreak'] == null
            ? 0
            : json['highTensionStreak'] as int,
        omniscientArcTitles: json['omniscientArcTitles'] == null
            ? const []
            : (json['omniscientArcTitles'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        recentArcTitles: json['recentArcTitles'] == null
            ? const []
            : (json['recentArcTitles'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        recentSeedIds: json['recentSeedIds'] == null
            ? const []
            : (json['recentSeedIds'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        sourceCommitId: json['sourceCommitId'] == null
            ? ""
            : json['sourceCommitId'] as String,
        turnsSincePlan: json['turnsSincePlan'] == null
            ? 0
            : json['turnsSincePlan'] as int,
      );
  Map<String, Object?> toJson() => {
    'activeArc': _encode(activeArc),
    'cueBox': _encode(cueBox),
    'directed': _encode(directed),
    'highTensionStreak': _encode(highTensionStreak),
    'omniscientArcTitles': _encode(omniscientArcTitles),
    'recentArcTitles': _encode(recentArcTitles),
    'recentSeedIds': _encode(recentSeedIds),
    'sourceCommitId': _encode(sourceCommitId),
    'turnsSincePlan': _encode(turnsSincePlan),
  };
}

final class DirectorBrief {
  final String adjudication;
  final StageBeat beat;
  final bool degraded;
  final String dramaticFocus;
  final int elapsedMs;
  final bool fromOmniscient;
  final List<String> preloadedSkills;
  final List<String> riskGuards;
  final String sceneAnchor;
  final List<String> trackerSummary;
  final String? usedModel;
  const DirectorBrief({
    this.adjudication = "",
    this.beat = StageBeat.liveScene,
    this.degraded = false,
    this.dramaticFocus = "",
    this.elapsedMs = 0,
    this.fromOmniscient = false,
    this.preloadedSkills = const [],
    this.riskGuards = const [],
    this.sceneAnchor = "",
    this.trackerSummary = const [],
    this.usedModel,
  });
  factory DirectorBrief.fromJson(Map<String, Object?> json) => DirectorBrief(
    adjudication: json['adjudication'] == null
        ? ""
        : json['adjudication'] as String,
    beat: json['beat'] == null
        ? StageBeat.liveScene
        : StageBeat.fromJson(json['beat'] as String),
    degraded: json['degraded'] == null ? false : json['degraded'] as bool,
    dramaticFocus: json['dramaticFocus'] == null
        ? ""
        : json['dramaticFocus'] as String,
    elapsedMs: json['elapsedMs'] == null ? 0 : json['elapsedMs'] as int,
    fromOmniscient: json['fromOmniscient'] == null
        ? false
        : json['fromOmniscient'] as bool,
    preloadedSkills: json['preloadedSkills'] == null
        ? const []
        : (json['preloadedSkills'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    riskGuards: json['riskGuards'] == null
        ? const []
        : (json['riskGuards'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    sceneAnchor: json['sceneAnchor'] == null
        ? ""
        : json['sceneAnchor'] as String,
    trackerSummary: json['trackerSummary'] == null
        ? const []
        : (json['trackerSummary'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    usedModel: json['usedModel'] as String?,
  );
  Map<String, Object?> toJson() => {
    'adjudication': _encode(adjudication),
    'beat': _encode(beat),
    'degraded': _encode(degraded),
    'dramaticFocus': _encode(dramaticFocus),
    'elapsedMs': _encode(elapsedMs),
    'fromOmniscient': _encode(fromOmniscient),
    'preloadedSkills': _encode(preloadedSkills),
    'riskGuards': _encode(riskGuards),
    'sceneAnchor': _encode(sceneAnchor),
    'trackerSummary': _encode(trackerSummary),
    'usedModel': _encode(usedModel),
  };
}

final class DirectorBriefPatch {
  final String? adjudication;
  final StageBeat? beat;
  final String? dramaticFocus;
  final List<String>? riskGuards;
  const DirectorBriefPatch({
    this.adjudication,
    this.beat,
    this.dramaticFocus,
    this.riskGuards,
  });
  factory DirectorBriefPatch.fromJson(Map<String, Object?> json) =>
      DirectorBriefPatch(
        adjudication: json['adjudication'] as String?,
        beat: json['beat'] == null
            ? null
            : StageBeat.fromJson(json['beat'] as String),
        dramaticFocus: json['dramaticFocus'] as String?,
        riskGuards: json['riskGuards'] == null
            ? null
            : (json['riskGuards'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'adjudication': _encode(adjudication),
    'beat': _encode(beat),
    'dramaticFocus': _encode(dramaticFocus),
    'riskGuards': _encode(riskGuards),
  };
}

final class DirectorChatTurn {
  final String content;
  final String role;
  const DirectorChatTurn({this.content = "", this.role = ""});
  factory DirectorChatTurn.fromJson(Map<String, Object?> json) =>
      DirectorChatTurn(
        content: json['content'] == null ? "" : json['content'] as String,
        role: json['role'] == null ? "" : json['role'] as String,
      );
  Map<String, Object?> toJson() => {
    'content': _encode(content),
    'role': _encode(role),
  };
}

final class DirectorConferResult {
  final DirectedProposal? proposal;
  final String reply;
  const DirectorConferResult({this.proposal, this.reply = ""});
  factory DirectorConferResult.fromJson(Map<String, Object?> json) =>
      DirectorConferResult(
        proposal: json['proposal'] == null
            ? null
            : DirectedProposal.fromJson(_jsonObject(json['proposal'])),
        reply: json['reply'] == null ? "" : json['reply'] as String,
      );
  Map<String, Object?> toJson() => {
    'proposal': _encode(proposal),
    'reply': _encode(reply),
  };
}

enum DirectorMode {
  director('director'),
  stagehand('stagehand'),
  gentle('gentle'),
  arc('arc');

  const DirectorMode(this.value);
  final String value;
  String toJson() => value;
  static DirectorMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown DirectorMode: $value'),
  );
}

final class DirectorNote {
  final bool enabled;
  final String id;
  final String text;
  const DirectorNote({this.enabled = false, this.id = "", this.text = ""});
  factory DirectorNote.fromJson(Map<String, Object?> json) => DirectorNote(
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    id: json['id'] == null ? "" : json['id'] as String,
    text: json['text'] == null ? "" : json['text'] as String,
  );
  Map<String, Object?> toJson() => {
    'enabled': _encode(enabled),
    'id': _encode(id),
    'text': _encode(text),
  };
}

final class DirectorPreviewResult {
  final DirectorBrief brief;
  final List<DiceRoll> dice;
  final List<String> matchedSkills;
  final List<String> pendingTrackers;
  final String previewId;
  final List<ToolTrace> tools;
  const DirectorPreviewResult({
    this.brief = const DirectorBrief(
      adjudication: "",
      beat: StageBeat.liveScene,
      degraded: false,
      dramaticFocus: "",
      elapsedMs: 0,
      fromOmniscient: false,
      preloadedSkills: const [],
      riskGuards: const [],
      sceneAnchor: "",
      trackerSummary: const [],
      usedModel: null,
    ),
    this.dice = const [],
    this.matchedSkills = const [],
    this.pendingTrackers = const [],
    this.previewId = "",
    this.tools = const [],
  });
  factory DirectorPreviewResult.fromJson(Map<String, Object?> json) =>
      DirectorPreviewResult(
        brief: json['brief'] == null
            ? const DirectorBrief(
                adjudication: "",
                beat: StageBeat.liveScene,
                degraded: false,
                dramaticFocus: "",
                elapsedMs: 0,
                fromOmniscient: false,
                preloadedSkills: const [],
                riskGuards: const [],
                sceneAnchor: "",
                trackerSummary: const [],
                usedModel: null,
              )
            : DirectorBrief.fromJson(_jsonObject(json['brief'])),
        dice: json['dice'] == null
            ? const []
            : (json['dice'] as List)
                  .map((item) => DiceRoll.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        matchedSkills: json['matchedSkills'] == null
            ? const []
            : (json['matchedSkills'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        pendingTrackers: json['pendingTrackers'] == null
            ? const []
            : (json['pendingTrackers'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        previewId: json['previewId'] == null ? "" : json['previewId'] as String,
        tools: json['tools'] == null
            ? const []
            : (json['tools'] as List)
                  .map((item) => ToolTrace.fromJson(_jsonObject(item)))
                  .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'brief': _encode(brief),
    'dice': _encode(dice),
    'matchedSkills': _encode(matchedSkills),
    'pendingTrackers': _encode(pendingTrackers),
    'previewId': _encode(previewId),
    'tools': _encode(tools),
  };
}

final class DirectorStateView {
  final DirectorBackstage backstage;
  final String? backstageError;
  final bool backstageRunning;
  final List<Thread> clockThreads;
  const DirectorStateView({
    this.backstage = const DirectorBackstage(
      activeArc: null,
      cueBox: const [],
      directed: null,
      highTensionStreak: 0,
      omniscientArcTitles: const [],
      recentArcTitles: const [],
      recentSeedIds: const [],
      sourceCommitId: "",
      turnsSincePlan: 0,
    ),
    this.backstageError,
    this.backstageRunning = false,
    this.clockThreads = const [],
  });
  factory DirectorStateView.fromJson(Map<String, Object?> json) =>
      DirectorStateView(
        backstage: json['backstage'] == null
            ? const DirectorBackstage(
                activeArc: null,
                cueBox: const [],
                directed: null,
                highTensionStreak: 0,
                omniscientArcTitles: const [],
                recentArcTitles: const [],
                recentSeedIds: const [],
                sourceCommitId: "",
                turnsSincePlan: 0,
              )
            : DirectorBackstage.fromJson(_jsonObject(json['backstage'])),
        backstageError: json['backstageError'] as String?,
        backstageRunning: json['backstageRunning'] == null
            ? false
            : json['backstageRunning'] as bool,
        clockThreads: json['clockThreads'] == null
            ? const []
            : (json['clockThreads'] as List)
                  .map((item) => Thread.fromJson(_jsonObject(item)))
                  .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'backstage': _encode(backstage),
    'backstageError': _encode(backstageError),
    'backstageRunning': _encode(backstageRunning),
    'clockThreads': _encode(clockThreads),
  };
}

enum EdgeKind {
  causes('causes'),
  enables('enables'),
  fulfills('fulfills'),
  contradicts('contradicts'),
  follows('follows');

  const EdgeKind(this.value);
  final String value;
  String toJson() => value;
  static EdgeKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown EdgeKind: $value'),
  );
}

final class Entity {
  final List<String> aliases;
  final String? characterId;
  final int depth;
  final String description;
  final String id;
  final String kind;
  final String name;
  final Visibility visibility;
  const Entity({
    this.aliases = const [],
    this.characterId,
    this.depth = 0,
    this.description = "",
    this.id = "",
    this.kind = "",
    this.name = "",
    this.visibility = Visibility.public,
  });
  factory Entity.fromJson(Map<String, Object?> json) => Entity(
    aliases: json['aliases'] == null
        ? const []
        : (json['aliases'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    characterId: json['characterId'] as String?,
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    description: json['description'] == null
        ? ""
        : json['description'] as String,
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    visibility: json['visibility'] == null
        ? Visibility.public
        : Visibility.fromJson(json['visibility'] as String),
  );
  Map<String, Object?> toJson() => {
    'aliases': _encode(aliases),
    'characterId': _encode(characterId),
    'depth': _encode(depth),
    'description': _encode(description),
    'id': _encode(id),
    'kind': _encode(kind),
    'name': _encode(name),
    'visibility': _encode(visibility),
  };
}

enum EpistemicMode {
  strict('strict'),
  omniscient('omniscient');

  const EpistemicMode(this.value);
  final String value;
  String toJson() => value;
  static EpistemicMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown EpistemicMode: $value'),
  );
}

final class EpistemicRift {
  final String? believedValue;
  final String claimId;
  final String entityId;
  final String kind;
  final String summary;
  final String worldValue;
  const EpistemicRift({
    this.believedValue,
    this.claimId = "",
    this.entityId = "",
    this.kind = "",
    this.summary = "",
    this.worldValue = "",
  });
  factory EpistemicRift.fromJson(Map<String, Object?> json) => EpistemicRift(
    believedValue: json['believedValue'] as String?,
    claimId: json['claimId'] == null ? "" : json['claimId'] as String,
    entityId: json['entityId'] == null ? "" : json['entityId'] as String,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    summary: json['summary'] == null ? "" : json['summary'] as String,
    worldValue: json['worldValue'] == null ? "" : json['worldValue'] as String,
  );
  Map<String, Object?> toJson() => {
    'believedValue': _encode(believedValue),
    'claimId': _encode(claimId),
    'entityId': _encode(entityId),
    'kind': _encode(kind),
    'summary': _encode(summary),
    'worldValue': _encode(worldValue),
  };
}

final class ApiError {
  final String code;
  final String? details;
  final int? httpStatus;
  final String message;
  final int? retryAfterMs;
  const ApiError({
    required this.code,
    this.details,
    this.httpStatus,
    required this.message,
    this.retryAfterMs,
  });
  factory ApiError.fromJson(Map<String, Object?> json) => ApiError(
    code: json['code'] as String,
    details: json['details'] as String?,
    httpStatus: json['httpStatus'] as int?,
    message: json['message'] as String,
    retryAfterMs: json['retryAfterMs'] as int?,
  );
  Map<String, Object?> toJson() => {
    'code': _encode(code),
    'details': _encode(details),
    'httpStatus': _encode(httpStatus),
    'message': _encode(message),
    'retryAfterMs': _encode(retryAfterMs),
  };
}

sealed class Event {
  const Event();
  Map<String, Object?> toJson();
  factory Event.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'plugin_kv_changed' => EventPluginKvChanged.fromJson(json),
    'director_backstage_updated' => EventDirectorBackstageUpdated.fromJson(
      json,
    ),
    'synced' => EventSynced.fromJson(json),
    'lan_sync_finished' => EventLanSyncFinished.fromJson(json),
    'active_tasks_changed' => EventActiveTasksChanged.fromJson(json),
    'tool_status' => EventToolStatus.fromJson(json),
    'node_evolving' => EventNodeEvolving.fromJson(json),
    'node_evolved' => EventNodeEvolved.fromJson(json),
    'evolution_failed' => EventEvolutionFailed.fromJson(json),
    'session_deleted' => EventSessionDeleted.fromJson(json),
    'started' => EventStarted.fromJson(json),
    'reset_draft' => EventResetDraft.fromJson(json),
    'delta' => EventDelta.fromJson(json),
    'thinking_delta' => EventThinkingDelta.fromJson(json),
    'finished' => EventFinished.fromJson(json),
    'failed' => EventFailed.fromJson(json),
    'restored' => EventRestored.fromJson(json),
    _ => throw FormatException('Unknown Event type'),
  };
}

final class EventPluginKvChanged extends Event {
  final String pluginId;
  final String? sessionId;
  const EventPluginKvChanged({required this.pluginId, this.sessionId});
  factory EventPluginKvChanged.fromJson(Map<String, Object?> json) =>
      EventPluginKvChanged(
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "plugin_kv_changed",
  };
}

final class EventDirectorBackstageUpdated extends Event {
  final String sessionId;
  const EventDirectorBackstageUpdated({required this.sessionId});
  factory EventDirectorBackstageUpdated.fromJson(Map<String, Object?> json) =>
      EventDirectorBackstageUpdated(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "director_backstage_updated",
  };
}

final class EventSynced extends Event {
  const EventSynced();
  factory EventSynced.fromJson(Map<String, Object?> json) => EventSynced();
  Map<String, Object?> toJson() => {'type': "synced"};
}

final class EventLanSyncFinished extends Event {
  final ApiError? error;
  final LanSyncSummary? summary;
  const EventLanSyncFinished({this.error, this.summary});
  factory EventLanSyncFinished.fromJson(Map<String, Object?> json) =>
      EventLanSyncFinished(
        error: json['error'] == null
            ? null
            : ApiError.fromJson(_jsonObject(json['error'])),
        summary: json['summary'] == null
            ? null
            : LanSyncSummary.fromJson(_jsonObject(json['summary'])),
      );
  Map<String, Object?> toJson() => {
    'error': _encode(error),
    'summary': _encode(summary),
    'type': "lan_sync_finished",
  };
}

final class EventActiveTasksChanged extends Event {
  final List<ActiveTask> tasks;
  const EventActiveTasksChanged({required this.tasks});
  factory EventActiveTasksChanged.fromJson(Map<String, Object?> json) =>
      EventActiveTasksChanged(
        tasks: (json['tasks'] as List)
            .map((item) => ActiveTask.fromJson(_jsonObject(item)))
            .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'tasks': _encode(tasks),
    'type': "active_tasks_changed",
  };
}

final class EventToolStatus extends Event {
  final String generationId;
  final String sessionId;
  final String summary;
  const EventToolStatus({
    required this.generationId,
    required this.sessionId,
    required this.summary,
  });
  factory EventToolStatus.fromJson(Map<String, Object?> json) =>
      EventToolStatus(
        generationId: json['generationId'] as String,
        sessionId: json['sessionId'] as String,
        summary: json['summary'] as String,
      );
  Map<String, Object?> toJson() => {
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
    'summary': _encode(summary),
    'type': "tool_status",
  };
}

final class EventNodeEvolving extends Event {
  final String nodeId;
  final String sessionId;
  const EventNodeEvolving({required this.nodeId, required this.sessionId});
  factory EventNodeEvolving.fromJson(Map<String, Object?> json) =>
      EventNodeEvolving(
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "node_evolving",
  };
}

final class EventNodeEvolved extends Event {
  final NodeMeta meta;
  final String nodeId;
  final String sessionId;
  const EventNodeEvolved({
    required this.meta,
    required this.nodeId,
    required this.sessionId,
  });
  factory EventNodeEvolved.fromJson(Map<String, Object?> json) =>
      EventNodeEvolved(
        meta: NodeMeta.fromJson(_jsonObject(json['meta'])),
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'meta': _encode(meta),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "node_evolved",
  };
}

final class EventEvolutionFailed extends Event {
  final ApiError error;
  final String nodeId;
  final String sessionId;
  const EventEvolutionFailed({
    required this.error,
    required this.nodeId,
    required this.sessionId,
  });
  factory EventEvolutionFailed.fromJson(Map<String, Object?> json) =>
      EventEvolutionFailed(
        error: ApiError.fromJson(_jsonObject(json['error'])),
        nodeId: json['nodeId'] as String,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'error': _encode(error),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "evolution_failed",
  };
}

final class EventSessionDeleted extends Event {
  final String sessionId;
  const EventSessionDeleted({required this.sessionId});
  factory EventSessionDeleted.fromJson(Map<String, Object?> json) =>
      EventSessionDeleted(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "session_deleted",
  };
}

final class EventStarted extends Event {
  final String? characterId;
  final String generationId;
  final bool pseudoStream;
  final String sessionId;
  const EventStarted({
    this.characterId,
    required this.generationId,
    this.pseudoStream = false,
    required this.sessionId,
  });
  factory EventStarted.fromJson(Map<String, Object?> json) => EventStarted(
    characterId: json['characterId'] as String?,
    generationId: json['generationId'] as String,
    pseudoStream: json['pseudoStream'] == null
        ? false
        : json['pseudoStream'] as bool,
    sessionId: json['sessionId'] as String,
  );
  Map<String, Object?> toJson() => {
    'characterId': _encode(characterId),
    'generationId': _encode(generationId),
    'pseudoStream': _encode(pseudoStream),
    'sessionId': _encode(sessionId),
    'type': "started",
  };
}

final class EventResetDraft extends Event {
  final String generationId;
  final bool pseudoStream;
  final String sessionId;
  const EventResetDraft({
    required this.generationId,
    this.pseudoStream = false,
    required this.sessionId,
  });
  factory EventResetDraft.fromJson(Map<String, Object?> json) =>
      EventResetDraft(
        generationId: json['generationId'] as String,
        pseudoStream: json['pseudoStream'] == null
            ? false
            : json['pseudoStream'] as bool,
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'generationId': _encode(generationId),
    'pseudoStream': _encode(pseudoStream),
    'sessionId': _encode(sessionId),
    'type': "reset_draft",
  };
}

final class EventDelta extends Event {
  final String generationId;
  final String sessionId;
  final String text;
  const EventDelta({
    required this.generationId,
    required this.sessionId,
    required this.text,
  });
  factory EventDelta.fromJson(Map<String, Object?> json) => EventDelta(
    generationId: json['generationId'] as String,
    sessionId: json['sessionId'] as String,
    text: json['text'] as String,
  );
  Map<String, Object?> toJson() => {
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
    'text': _encode(text),
    'type': "delta",
  };
}

final class EventThinkingDelta extends Event {
  final String generationId;
  final String sessionId;
  final String text;
  const EventThinkingDelta({
    required this.generationId,
    required this.sessionId,
    required this.text,
  });
  factory EventThinkingDelta.fromJson(Map<String, Object?> json) =>
      EventThinkingDelta(
        generationId: json['generationId'] as String,
        sessionId: json['sessionId'] as String,
        text: json['text'] as String,
      );
  Map<String, Object?> toJson() => {
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
    'text': _encode(text),
    'type': "thinking_delta",
  };
}

final class EventFinished extends Event {
  final bool cancelled;
  final FinishReason? finishReason;
  final String generationId;
  final String? nodeId;
  final String sessionId;
  final bool userReverted;
  const EventFinished({
    required this.cancelled,
    this.finishReason,
    required this.generationId,
    this.nodeId,
    required this.sessionId,
    this.userReverted = false,
  });
  factory EventFinished.fromJson(Map<String, Object?> json) => EventFinished(
    cancelled: json['cancelled'] as bool,
    finishReason: json['finishReason'] == null
        ? null
        : FinishReason.fromJson(json['finishReason'] as String),
    generationId: json['generationId'] as String,
    nodeId: json['nodeId'] as String?,
    sessionId: json['sessionId'] as String,
    userReverted: json['userReverted'] == null
        ? false
        : json['userReverted'] as bool,
  );
  Map<String, Object?> toJson() => {
    'cancelled': _encode(cancelled),
    'finishReason': _encode(finishReason),
    'generationId': _encode(generationId),
    'nodeId': _encode(nodeId),
    'sessionId': _encode(sessionId),
    'type': "finished",
    'userReverted': _encode(userReverted),
  };
}

final class EventFailed extends Event {
  final ApiError error;
  final String generationId;
  final String sessionId;
  final bool userReverted;
  const EventFailed({
    required this.error,
    required this.generationId,
    required this.sessionId,
    this.userReverted = false,
  });
  factory EventFailed.fromJson(Map<String, Object?> json) => EventFailed(
    error: ApiError.fromJson(_jsonObject(json['error'])),
    generationId: json['generationId'] as String,
    sessionId: json['sessionId'] as String,
    userReverted: json['userReverted'] == null
        ? false
        : json['userReverted'] as bool,
  );
  Map<String, Object?> toJson() => {
    'error': _encode(error),
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
    'type': "failed",
    'userReverted': _encode(userReverted),
  };
}

final class EventRestored extends Event {
  const EventRestored();
  factory EventRestored.fromJson(Map<String, Object?> json) => EventRestored();
  Map<String, Object?> toJson() => {'type': "restored"};
}

final class EventRecord {
  final int createdAt;
  final int cursor;
  final Event event;
  const EventRecord({
    required this.createdAt,
    required this.cursor,
    required this.event,
  });
  factory EventRecord.fromJson(Map<String, Object?> json) => EventRecord(
    createdAt: json['createdAt'] as int,
    cursor: json['cursor'] as int,
    event: Event.fromJson(_jsonObject(json['event'])),
  );
  Map<String, Object?> toJson() => {
    'createdAt': _encode(createdAt),
    'cursor': _encode(cursor),
    'event': _encode(event),
  };
}

final class Evidence {
  final int endChar;
  final String nodeId;
  final String quote;
  final int startChar;
  const Evidence({
    this.endChar = 0,
    this.nodeId = "",
    this.quote = "",
    this.startChar = 0,
  });
  factory Evidence.fromJson(Map<String, Object?> json) => Evidence(
    endChar: json['endChar'] == null ? 0 : json['endChar'] as int,
    nodeId: json['nodeId'] == null ? "" : json['nodeId'] as String,
    quote: json['quote'] == null ? "" : json['quote'] as String,
    startChar: json['startChar'] == null ? 0 : json['startChar'] as int,
  );
  Map<String, Object?> toJson() => {
    'endChar': _encode(endChar),
    'nodeId': _encode(nodeId),
    'quote': _encode(quote),
    'startChar': _encode(startChar),
  };
}

enum ExpressiveDialect {
  fishAudio('fish_audio'),
  mimoTts('mimo_tts');

  const ExpressiveDialect(this.value);
  final String value;
  String toJson() => value;
  static ExpressiveDialect fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ExpressiveDialect: $value'),
  );
}

final class ExtensionPack {
  final List<String> assetIds;
  final String author;
  final int createdAt;
  final String description;
  final String? devDir;
  final bool enabled;
  final String entryHtml;
  final String id;
  final List<PluginModelSlot> modelSlots;
  final String name;
  final String pluginId;
  final List<PluginQuickAction> quickActions;
  final ExtensionSlot slot;
  final String? updateUrl;
  final int updatedAt;
  final String version;
  const ExtensionPack({
    this.assetIds = const [],
    this.author = "",
    this.createdAt = 0,
    this.description = "",
    this.devDir,
    this.enabled = false,
    this.entryHtml = "",
    this.id = "",
    this.modelSlots = const [],
    this.name = "",
    this.pluginId = "",
    this.quickActions = const [],
    this.slot = ExtensionSlot.sidebarPage,
    this.updateUrl,
    this.updatedAt = 0,
    this.version = "1.0.0",
  });
  factory ExtensionPack.fromJson(Map<String, Object?> json) => ExtensionPack(
    assetIds: json['assetIds'] == null
        ? const []
        : (json['assetIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    author: json['author'] == null ? "" : json['author'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    description: json['description'] == null
        ? ""
        : json['description'] as String,
    devDir: json['devDir'] as String?,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    entryHtml: json['entryHtml'] == null ? "" : json['entryHtml'] as String,
    id: json['id'] == null ? "" : json['id'] as String,
    modelSlots: json['modelSlots'] == null
        ? const []
        : (json['modelSlots'] as List)
              .map((item) => PluginModelSlot.fromJson(_jsonObject(item)))
              .toList(growable: false),
    name: json['name'] == null ? "" : json['name'] as String,
    pluginId: json['pluginId'] == null ? "" : json['pluginId'] as String,
    quickActions: json['quickActions'] == null
        ? const []
        : (json['quickActions'] as List)
              .map((item) => PluginQuickAction.fromJson(_jsonObject(item)))
              .toList(growable: false),
    slot: json['slot'] == null
        ? ExtensionSlot.sidebarPage
        : ExtensionSlot.fromJson(json['slot'] as String),
    updateUrl: json['updateUrl'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    version: json['version'] == null ? "1.0.0" : json['version'] as String,
  );
  Map<String, Object?> toJson() => {
    'assetIds': _encode(assetIds),
    'author': _encode(author),
    'createdAt': _encode(createdAt),
    'description': _encode(description),
    'devDir': _encode(devDir),
    'enabled': _encode(enabled),
    'entryHtml': _encode(entryHtml),
    'id': _encode(id),
    'modelSlots': _encode(modelSlots),
    'name': _encode(name),
    'pluginId': _encode(pluginId),
    'quickActions': _encode(quickActions),
    'slot': _encode(slot),
    'updateUrl': _encode(updateUrl),
    'updatedAt': _encode(updatedAt),
    'version': _encode(version),
  };
}

enum ExtensionSlot {
  sidebarPage('sidebar_page'),
  stagePanel('stage_panel');

  const ExtensionSlot(this.value);
  final String value;
  String toJson() => value;
  static ExtensionSlot fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ExtensionSlot: $value'),
  );
}

enum FinishReason {
  stop('stop'),
  length('length'),
  contentFilter('content_filter'),
  toolCalls('tool_calls'),
  cancelled('cancelled'),
  other('other');

  const FinishReason(this.value);
  final String value;
  String toJson() => value;
  static FinishReason fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown FinishReason: $value'),
  );
}

enum FishAudioLatency {
  normal('normal'),
  balanced('balanced');

  const FishAudioLatency(this.value);
  final String value;
  String toJson() => value;
  static FishAudioLatency fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown FishAudioLatency: $value'),
  );
}

enum FishAudioModel {
  s3ProFree('s3-pro-free'),
  s3Pro('s3-pro'),
  drama3('drama-3');

  const FishAudioModel(this.value);
  final String value;
  String toJson() => value;
  static FishAudioModel fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown FishAudioModel: $value'),
  );
}

final class FishAudioParams {
  final bool emotionTags;
  final FishAudioLatency latency;
  final FishAudioModel model;
  final bool normalize;
  const FishAudioParams({
    this.emotionTags = true,
    this.latency = FishAudioLatency.normal,
    this.model = FishAudioModel.s3ProFree,
    this.normalize = true,
  });
  factory FishAudioParams.fromJson(Map<String, Object?> json) =>
      FishAudioParams(
        emotionTags: json['emotionTags'] == null
            ? true
            : json['emotionTags'] as bool,
        latency: json['latency'] == null
            ? FishAudioLatency.normal
            : FishAudioLatency.fromJson(json['latency'] as String),
        model: json['model'] == null
            ? FishAudioModel.s3ProFree
            : FishAudioModel.fromJson(json['model'] as String),
        normalize: json['normalize'] == null ? true : json['normalize'] as bool,
      );
  Map<String, Object?> toJson() => {
    'emotionTags': _encode(emotionTags),
    'latency': _encode(latency),
    'model': _encode(model),
    'normalize': _encode(normalize),
  };
}

final class Generation {
  final int cursor;
  final String generationId;
  final String sessionId;
  const Generation({
    required this.cursor,
    required this.generationId,
    required this.sessionId,
  });
  factory Generation.fromJson(Map<String, Object?> json) => Generation(
    cursor: json['cursor'] as int,
    generationId: json['generationId'] as String,
    sessionId: json['sessionId'] as String,
  );
  Map<String, Object?> toJson() => {
    'cursor': _encode(cursor),
    'generationId': _encode(generationId),
    'sessionId': _encode(sessionId),
  };
}

final class GptSovitsParams {
  final String promptLang;
  final String promptText;
  final String refAudioPath;
  final num temperature;
  final String textLang;
  final String textSplitMethod;
  final int topK;
  final num topP;
  const GptSovitsParams({
    this.promptLang = "zh",
    this.promptText = "",
    this.refAudioPath = "",
    this.temperature = 1.0,
    this.textLang = "zh",
    this.textSplitMethod = "cut5",
    this.topK = 5,
    this.topP = 1.0,
  });
  factory GptSovitsParams.fromJson(
    Map<String, Object?> json,
  ) => GptSovitsParams(
    promptLang: json['promptLang'] == null
        ? "zh"
        : json['promptLang'] as String,
    promptText: json['promptText'] == null ? "" : json['promptText'] as String,
    refAudioPath: json['refAudioPath'] == null
        ? ""
        : json['refAudioPath'] as String,
    temperature: json['temperature'] == null ? 1.0 : json['temperature'] as num,
    textLang: json['textLang'] == null ? "zh" : json['textLang'] as String,
    textSplitMethod: json['textSplitMethod'] == null
        ? "cut5"
        : json['textSplitMethod'] as String,
    topK: json['topK'] == null ? 5 : json['topK'] as int,
    topP: json['topP'] == null ? 1.0 : json['topP'] as num,
  );
  Map<String, Object?> toJson() => {
    'promptLang': _encode(promptLang),
    'promptText': _encode(promptText),
    'refAudioPath': _encode(refAudioPath),
    'temperature': _encode(temperature),
    'textLang': _encode(textLang),
    'textSplitMethod': _encode(textSplitMethod),
    'topK': _encode(topK),
    'topP': _encode(topP),
  };
}

enum HookEvent {
  beforeLlmRequest('before_llm_request'),
  afterLlmReply('after_llm_reply'),
  beforeDirector('before_director'),
  afterDirector('after_director'),
  beforePromptAssemble('before_prompt_assemble'),
  onError('on_error'),
  onRecoverableError('on_recoverable_error'),
  onQuickAction('on_quick_action'),
  onRewind('on_rewind'),
  onStreamDelta('on_stream_delta'),
  onToolCall('on_tool_call'),
  beforeHttpBody('before_http_body');

  const HookEvent(this.value);
  final String value;
  String toJson() => value;
  static HookEvent fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown HookEvent: $value'),
  );
}

enum HookTransport {
  command('command'),
  http('http'),
  script('script');

  const HookTransport(this.value);
  final String value;
  String toJson() => value;
  static HookTransport fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown HookTransport: $value'),
  );
}

final class IllustrationDraft {
  final List<CharacterCaption> characters;
  final String? imageProfileId;
  final RenderMode mode;
  final String negative;
  final String nlPrompt;
  final String positive;
  final List<ImageReference> references;
  const IllustrationDraft({
    this.characters = const [],
    this.imageProfileId,
    this.mode = RenderMode.single,
    this.negative = "",
    this.nlPrompt = "",
    this.positive = "",
    this.references = const [],
  });
  factory IllustrationDraft.fromJson(Map<String, Object?> json) =>
      IllustrationDraft(
        characters: json['characters'] == null
            ? const []
            : (json['characters'] as List)
                  .map((item) => CharacterCaption.fromJson(_jsonObject(item)))
                  .toList(growable: false),
        imageProfileId: json['imageProfileId'] as String?,
        mode: json['mode'] == null
            ? RenderMode.single
            : RenderMode.fromJson(json['mode'] as String),
        negative: json['negative'] == null ? "" : json['negative'] as String,
        nlPrompt: json['nlPrompt'] == null ? "" : json['nlPrompt'] as String,
        positive: json['positive'] == null ? "" : json['positive'] as String,
        references: json['references'] == null
            ? const []
            : (json['references'] as List)
                  .map((item) => ImageReference.fromJson(_jsonObject(item)))
                  .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'characters': _encode(characters),
    'imageProfileId': _encode(imageProfileId),
    'mode': _encode(mode),
    'negative': _encode(negative),
    'nlPrompt': _encode(nlPrompt),
    'positive': _encode(positive),
    'references': _encode(references),
  };
}

enum ImageBackendType {
  nai('nai'),
  comfyUi('comfy_ui'),
  openAi('open_ai');

  const ImageBackendType(this.value);
  final String value;
  String toJson() => value;
  static ImageBackendType fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ImageBackendType: $value'),
  );
}

final class ImageConnection {
  final String? authHeaderName;
  final bool autoAppendPath;
  final ImageBackendType backendType;
  final int createdAt;
  final String endpoint;
  final String id;
  final String name;
  final String? secretRef;
  final int timeoutMs;
  final int updatedAt;
  const ImageConnection({
    this.authHeaderName,
    this.autoAppendPath = true,
    this.backendType = ImageBackendType.nai,
    this.createdAt = 0,
    this.endpoint = "",
    this.id = "",
    this.name = "",
    this.secretRef,
    this.timeoutMs = 120000,
    this.updatedAt = 0,
  });
  factory ImageConnection.fromJson(Map<String, Object?> json) =>
      ImageConnection(
        authHeaderName: json['authHeaderName'] as String?,
        autoAppendPath: json['autoAppendPath'] == null
            ? true
            : json['autoAppendPath'] as bool,
        backendType: json['backendType'] == null
            ? ImageBackendType.nai
            : ImageBackendType.fromJson(json['backendType'] as String),
        createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
        endpoint: json['endpoint'] == null ? "" : json['endpoint'] as String,
        id: json['id'] == null ? "" : json['id'] as String,
        name: json['name'] == null ? "" : json['name'] as String,
        secretRef: json['secretRef'] as String?,
        timeoutMs: json['timeoutMs'] == null
            ? 120000
            : json['timeoutMs'] as int,
        updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
      );
  Map<String, Object?> toJson() => {
    'authHeaderName': _encode(authHeaderName),
    'autoAppendPath': _encode(autoAppendPath),
    'backendType': _encode(backendType),
    'createdAt': _encode(createdAt),
    'endpoint': _encode(endpoint),
    'id': _encode(id),
    'name': _encode(name),
    'secretRef': _encode(secretRef),
    'timeoutMs': _encode(timeoutMs),
    'updatedAt': _encode(updatedAt),
  };
}

final class ImageProfile {
  final ImageBackendType backendType;
  final String baseUrl;
  final ComfyProfileParams? comfyParams;
  final String? connectionId;
  final String? coverAssetId;
  final int createdAt;
  final SizePreset defaultSize;
  final String? defaultStylePresetId;
  final int height;
  final String id;
  final bool isDefault;
  final String? llmPresetId;
  final NaiSamplingParams? naiParams;
  final String name;
  final OpenAiImageParams? openaiParams;
  final PromptMode promptMode;
  final String? secretRef;
  final int updatedAt;
  final int width;
  const ImageProfile({
    this.backendType = ImageBackendType.nai,
    this.baseUrl = "",
    this.comfyParams,
    this.connectionId,
    this.coverAssetId,
    this.createdAt = 0,
    this.defaultSize = SizePreset.portrait,
    this.defaultStylePresetId,
    this.height = 1216,
    this.id = "",
    this.isDefault = false,
    this.llmPresetId,
    this.naiParams,
    this.name = "",
    this.openaiParams,
    this.promptMode = PromptMode.tags,
    this.secretRef,
    this.updatedAt = 0,
    this.width = 832,
  });
  factory ImageProfile.fromJson(Map<String, Object?> json) => ImageProfile(
    backendType: json['backendType'] == null
        ? ImageBackendType.nai
        : ImageBackendType.fromJson(json['backendType'] as String),
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    comfyParams: json['comfyParams'] == null
        ? null
        : ComfyProfileParams.fromJson(_jsonObject(json['comfyParams'])),
    connectionId: json['connectionId'] as String?,
    coverAssetId: json['coverAssetId'] as String?,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    defaultSize: json['defaultSize'] == null
        ? SizePreset.portrait
        : SizePreset.fromJson(json['defaultSize'] as String),
    defaultStylePresetId: json['defaultStylePresetId'] as String?,
    height: json['height'] == null ? 1216 : json['height'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    llmPresetId: json['llmPresetId'] as String?,
    naiParams: json['naiParams'] == null
        ? null
        : NaiSamplingParams.fromJson(_jsonObject(json['naiParams'])),
    name: json['name'] == null ? "" : json['name'] as String,
    openaiParams: json['openaiParams'] == null
        ? null
        : OpenAiImageParams.fromJson(_jsonObject(json['openaiParams'])),
    promptMode: json['promptMode'] == null
        ? PromptMode.tags
        : PromptMode.fromJson(json['promptMode'] as String),
    secretRef: json['secretRef'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    width: json['width'] == null ? 832 : json['width'] as int,
  );
  Map<String, Object?> toJson() => {
    'backendType': _encode(backendType),
    'baseUrl': _encode(baseUrl),
    'comfyParams': _encode(comfyParams),
    'connectionId': _encode(connectionId),
    'coverAssetId': _encode(coverAssetId),
    'createdAt': _encode(createdAt),
    'defaultSize': _encode(defaultSize),
    'defaultStylePresetId': _encode(defaultStylePresetId),
    'height': _encode(height),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'llmPresetId': _encode(llmPresetId),
    'naiParams': _encode(naiParams),
    'name': _encode(name),
    'openaiParams': _encode(openaiParams),
    'promptMode': _encode(promptMode),
    'secretRef': _encode(secretRef),
    'updatedAt': _encode(updatedAt),
    'width': _encode(width),
  };
}

final class ImagePromptPreset {
  final ImageBackendType backendType;
  final bool builtin;
  final String contextTemplate;
  final int createdAt;
  final String extraRules;
  final String id;
  final bool multiPanel;
  final String name;
  final String note;
  final String systemRules;
  final int updatedAt;
  const ImagePromptPreset({
    this.backendType = ImageBackendType.nai,
    this.builtin = false,
    this.contextTemplate = "",
    this.createdAt = 0,
    this.extraRules = "",
    this.id = "",
    this.multiPanel = false,
    this.name = "",
    this.note = "",
    this.systemRules = "",
    this.updatedAt = 0,
  });
  factory ImagePromptPreset.fromJson(
    Map<String, Object?> json,
  ) => ImagePromptPreset(
    backendType: json['backendType'] == null
        ? ImageBackendType.nai
        : ImageBackendType.fromJson(json['backendType'] as String),
    builtin: json['builtin'] == null ? false : json['builtin'] as bool,
    contextTemplate: json['contextTemplate'] == null
        ? ""
        : json['contextTemplate'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    extraRules: json['extraRules'] == null ? "" : json['extraRules'] as String,
    id: json['id'] == null ? "" : json['id'] as String,
    multiPanel: json['multiPanel'] == null ? false : json['multiPanel'] as bool,
    name: json['name'] == null ? "" : json['name'] as String,
    note: json['note'] == null ? "" : json['note'] as String,
    systemRules: json['systemRules'] == null
        ? ""
        : json['systemRules'] as String,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'backendType': _encode(backendType),
    'builtin': _encode(builtin),
    'contextTemplate': _encode(contextTemplate),
    'createdAt': _encode(createdAt),
    'extraRules': _encode(extraRules),
    'id': _encode(id),
    'multiPanel': _encode(multiPanel),
    'name': _encode(name),
    'note': _encode(note),
    'systemRules': _encode(systemRules),
    'updatedAt': _encode(updatedAt),
  };
}

final class ImageReference {
  final String assetId;
  final num fidelity;
  final String? label;
  final ImageReferenceRole role;
  final num strength;
  const ImageReference({
    this.assetId = "",
    this.fidelity = 0.6,
    this.label,
    this.role = ImageReferenceRole.identity,
    this.strength = 0.8,
  });
  factory ImageReference.fromJson(Map<String, Object?> json) => ImageReference(
    assetId: json['assetId'] == null ? "" : json['assetId'] as String,
    fidelity: json['fidelity'] == null ? 0.6 : json['fidelity'] as num,
    label: json['label'] as String?,
    role: json['role'] == null
        ? ImageReferenceRole.identity
        : ImageReferenceRole.fromJson(json['role'] as String),
    strength: json['strength'] == null ? 0.8 : json['strength'] as num,
  );
  Map<String, Object?> toJson() => {
    'assetId': _encode(assetId),
    'fidelity': _encode(fidelity),
    'label': _encode(label),
    'role': _encode(role),
    'strength': _encode(strength),
  };
}

enum ImageReferenceRole {
  identity('identity'),
  outfit('outfit'),
  style('style');

  const ImageReferenceRole(this.value);
  final String value;
  String toJson() => value;
  static ImageReferenceRole fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ImageReferenceRole: $value'),
  );
}

final class ImageStylePreset {
  final ImageBackendType backendType;
  final bool builtin;
  final int createdAt;
  final String id;
  final bool isDefault;
  final String name;
  final String negativePrompt;
  final String positivePrefix;
  final String positiveSuffix;
  final int updatedAt;
  const ImageStylePreset({
    this.backendType = ImageBackendType.nai,
    this.builtin = false,
    this.createdAt = 0,
    this.id = "",
    this.isDefault = false,
    this.name = "",
    this.negativePrompt = "",
    this.positivePrefix = "",
    this.positiveSuffix = "",
    this.updatedAt = 0,
  });
  factory ImageStylePreset.fromJson(Map<String, Object?> json) =>
      ImageStylePreset(
        backendType: json['backendType'] == null
            ? ImageBackendType.nai
            : ImageBackendType.fromJson(json['backendType'] as String),
        builtin: json['builtin'] == null ? false : json['builtin'] as bool,
        createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
        id: json['id'] == null ? "" : json['id'] as String,
        isDefault: json['isDefault'] == null
            ? false
            : json['isDefault'] as bool,
        name: json['name'] == null ? "" : json['name'] as String,
        negativePrompt: json['negativePrompt'] == null
            ? ""
            : json['negativePrompt'] as String,
        positivePrefix: json['positivePrefix'] == null
            ? ""
            : json['positivePrefix'] as String,
        positiveSuffix: json['positiveSuffix'] == null
            ? ""
            : json['positiveSuffix'] as String,
        updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
      );
  Map<String, Object?> toJson() => {
    'backendType': _encode(backendType),
    'builtin': _encode(builtin),
    'createdAt': _encode(createdAt),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'name': _encode(name),
    'negativePrompt': _encode(negativePrompt),
    'positivePrefix': _encode(positivePrefix),
    'positiveSuffix': _encode(positiveSuffix),
    'updatedAt': _encode(updatedAt),
  };
}

final class Knowledge {
  final String? aboutEntityId;
  final Attitude attitude;
  final String? belief;
  final String claimId;
  final String entityId;
  final Evidence? evidence;
  final bool relayBroken;
  final int sequence;
  final String? sourceEntityId;
  final KnowledgeStatus status;
  final Via via;
  const Knowledge({
    this.aboutEntityId,
    this.attitude = Attitude.unknown,
    this.belief,
    this.claimId = "",
    this.entityId = "",
    this.evidence,
    this.relayBroken = false,
    this.sequence = 0,
    this.sourceEntityId,
    this.status = KnowledgeStatus.unknown,
    this.via = Via.witnessed,
  });
  factory Knowledge.fromJson(Map<String, Object?> json) => Knowledge(
    aboutEntityId: json['aboutEntityId'] as String?,
    attitude: json['attitude'] == null
        ? Attitude.unknown
        : Attitude.fromJson(json['attitude'] as String),
    belief: json['belief'] as String?,
    claimId: json['claimId'] == null ? "" : json['claimId'] as String,
    entityId: json['entityId'] == null ? "" : json['entityId'] as String,
    evidence: json['evidence'] == null
        ? null
        : Evidence.fromJson(_jsonObject(json['evidence'])),
    relayBroken: json['relayBroken'] == null
        ? false
        : json['relayBroken'] as bool,
    sequence: json['sequence'] == null ? 0 : json['sequence'] as int,
    sourceEntityId: json['sourceEntityId'] as String?,
    status: json['status'] == null
        ? KnowledgeStatus.unknown
        : KnowledgeStatus.fromJson(json['status'] as String),
    via: json['via'] == null
        ? Via.witnessed
        : Via.fromJson(json['via'] as String),
  );
  Map<String, Object?> toJson() => {
    'aboutEntityId': _encode(aboutEntityId),
    'attitude': _encode(attitude),
    'belief': _encode(belief),
    'claimId': _encode(claimId),
    'entityId': _encode(entityId),
    'evidence': _encode(evidence),
    'relayBroken': _encode(relayBroken),
    'sequence': _encode(sequence),
    'sourceEntityId': _encode(sourceEntityId),
    'status': _encode(status),
    'via': _encode(via),
  };
}

final class KnowledgePatch {
  final String? aboutEntityId;
  final BeliefAction? action;
  final Attitude attitude;
  final String? belief;
  final String? believedValue;
  final String claimId;
  final String? deceptiveClaim;
  final String entityId;
  final int sequence;
  final String? sourceEntityId;
  final List<String> spanIds;
  final Via? via;
  const KnowledgePatch({
    this.aboutEntityId,
    this.action,
    this.attitude = Attitude.unknown,
    this.belief,
    this.believedValue,
    this.claimId = "",
    this.deceptiveClaim,
    this.entityId = "",
    this.sequence = 0,
    this.sourceEntityId,
    this.spanIds = const [],
    this.via,
  });
  factory KnowledgePatch.fromJson(Map<String, Object?> json) => KnowledgePatch(
    aboutEntityId: json['aboutEntityId'] as String?,
    action: json['action'] == null
        ? null
        : BeliefAction.fromJson(json['action'] as String),
    attitude: json['attitude'] == null
        ? Attitude.unknown
        : Attitude.fromJson(json['attitude'] as String),
    belief: json['belief'] as String?,
    believedValue: json['believedValue'] as String?,
    claimId: json['claimId'] == null ? "" : json['claimId'] as String,
    deceptiveClaim: json['deceptiveClaim'] as String?,
    entityId: json['entityId'] == null ? "" : json['entityId'] as String,
    sequence: json['sequence'] == null ? 0 : json['sequence'] as int,
    sourceEntityId: json['sourceEntityId'] as String?,
    spanIds: json['spanIds'] == null
        ? const []
        : (json['spanIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    via: json['via'] == null ? null : Via.fromJson(json['via'] as String),
  );
  Map<String, Object?> toJson() => {
    'aboutEntityId': _encode(aboutEntityId),
    'action': _encode(action),
    'attitude': _encode(attitude),
    'belief': _encode(belief),
    'believedValue': _encode(believedValue),
    'claimId': _encode(claimId),
    'deceptiveClaim': _encode(deceptiveClaim),
    'entityId': _encode(entityId),
    'sequence': _encode(sequence),
    'sourceEntityId': _encode(sourceEntityId),
    'spanIds': _encode(spanIds),
    'via': _encode(via),
  };
}

enum KnowledgeStatus {
  unknown('unknown'),
  known('known'),
  believed('believed'),
  misbelieved('misbelieved'),
  unaware('unaware'),
  conflicted('conflicted');

  const KnowledgeStatus(this.value);
  final String value;
  String toJson() => value;
  static KnowledgeStatus fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown KnowledgeStatus: $value'),
  );
}

final class KvPatchItem {
  final String key;
  final Object? value;
  const KvPatchItem({required this.key, this.value});
  factory KvPatchItem.fromJson(Map<String, Object?> json) =>
      KvPatchItem(key: json['key'] as String, value: json['value']);
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'value': _encode(value),
  };
}

enum LanSyncDirection {
  bidirectional('bidirectional'),
  pull('pull'),
  push('push');

  const LanSyncDirection(this.value);
  final String value;
  String toJson() => value;
  static LanSyncDirection fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown LanSyncDirection: $value'),
  );
}

final class LanSyncHostStatus {
  final bool active;
  final List<String> addresses;
  final int attemptsRemaining;
  final String deviceName;
  final int? expiresAt;
  final String? pairingCode;
  final int port;
  const LanSyncHostStatus({
    required this.active,
    required this.addresses,
    required this.attemptsRemaining,
    required this.deviceName,
    this.expiresAt,
    this.pairingCode,
    required this.port,
  });
  factory LanSyncHostStatus.fromJson(Map<String, Object?> json) =>
      LanSyncHostStatus(
        active: json['active'] as bool,
        addresses: (json['addresses'] as List)
            .map((item) => item as String)
            .toList(growable: false),
        attemptsRemaining: json['attemptsRemaining'] as int,
        deviceName: json['deviceName'] as String,
        expiresAt: json['expiresAt'] as int?,
        pairingCode: json['pairingCode'] as String?,
        port: json['port'] as int,
      );
  Map<String, Object?> toJson() => {
    'active': _encode(active),
    'addresses': _encode(addresses),
    'attemptsRemaining': _encode(attemptsRemaining),
    'deviceName': _encode(deviceName),
    'expiresAt': _encode(expiresAt),
    'pairingCode': _encode(pairingCode),
    'port': _encode(port),
  };
}

final class LanSyncPeer {
  final String address;
  final String deviceName;
  final int port;
  const LanSyncPeer({
    required this.address,
    required this.deviceName,
    required this.port,
  });
  factory LanSyncPeer.fromJson(Map<String, Object?> json) => LanSyncPeer(
    address: json['address'] as String,
    deviceName: json['deviceName'] as String,
    port: json['port'] as int,
  );
  Map<String, Object?> toJson() => {
    'address': _encode(address),
    'deviceName': _encode(deviceName),
    'port': _encode(port),
  };
}

final class LanSyncSummary {
  final List<String> conflictBranches;
  final LanSyncDirection direction;
  final String peerName;
  final int pulledSessions;
  final int pushedSessions;
  final int transferredAssets;
  final int transferredBytes;
  final int updatedResources;
  const LanSyncSummary({
    required this.conflictBranches,
    required this.direction,
    required this.peerName,
    required this.pulledSessions,
    required this.pushedSessions,
    required this.transferredAssets,
    required this.transferredBytes,
    required this.updatedResources,
  });
  factory LanSyncSummary.fromJson(Map<String, Object?> json) => LanSyncSummary(
    conflictBranches: (json['conflictBranches'] as List)
        .map((item) => item as String)
        .toList(growable: false),
    direction: LanSyncDirection.fromJson(json['direction'] as String),
    peerName: json['peerName'] as String,
    pulledSessions: json['pulledSessions'] as int,
    pushedSessions: json['pushedSessions'] as int,
    transferredAssets: json['transferredAssets'] as int,
    transferredBytes: json['transferredBytes'] as int,
    updatedResources: json['updatedResources'] as int,
  );
  Map<String, Object?> toJson() => {
    'conflictBranches': _encode(conflictBranches),
    'direction': _encode(direction),
    'peerName': _encode(peerName),
    'pulledSessions': _encode(pulledSessions),
    'pushedSessions': _encode(pushedSessions),
    'transferredAssets': _encode(transferredAssets),
    'transferredBytes': _encode(transferredBytes),
    'updatedResources': _encode(updatedResources),
  };
}

final class LifecycleHook {
  final List<String> args;
  final String command;
  final int createdAt;
  final bool enabled;
  final HookEvent event;
  final String id;
  final String name;
  final int order;
  final String? pluginId;
  final String script;
  final int timeoutMs;
  final HookTransport transport;
  final int updatedAt;
  final String url;
  const LifecycleHook({
    this.args = const [],
    this.command = "",
    this.createdAt = 0,
    this.enabled = false,
    this.event = HookEvent.beforeLlmRequest,
    this.id = "",
    this.name = "",
    this.order = 0,
    this.pluginId,
    this.script = "",
    this.timeoutMs = 0,
    this.transport = HookTransport.command,
    this.updatedAt = 0,
    this.url = "",
  });
  factory LifecycleHook.fromJson(Map<String, Object?> json) => LifecycleHook(
    args: json['args'] == null
        ? const []
        : (json['args'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    command: json['command'] == null ? "" : json['command'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    event: json['event'] == null
        ? HookEvent.beforeLlmRequest
        : HookEvent.fromJson(json['event'] as String),
    id: json['id'] == null ? "" : json['id'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    order: json['order'] == null ? 0 : json['order'] as int,
    pluginId: json['pluginId'] as String?,
    script: json['script'] == null ? "" : json['script'] as String,
    timeoutMs: json['timeoutMs'] == null ? 0 : json['timeoutMs'] as int,
    transport: json['transport'] == null
        ? HookTransport.command
        : HookTransport.fromJson(json['transport'] as String),
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    url: json['url'] == null ? "" : json['url'] as String,
  );
  Map<String, Object?> toJson() => {
    'args': _encode(args),
    'command': _encode(command),
    'createdAt': _encode(createdAt),
    'enabled': _encode(enabled),
    'event': _encode(event),
    'id': _encode(id),
    'name': _encode(name),
    'order': _encode(order),
    'pluginId': _encode(pluginId),
    'script': _encode(script),
    'timeoutMs': _encode(timeoutMs),
    'transport': _encode(transport),
    'updatedAt': _encode(updatedAt),
    'url': _encode(url),
  };
}

final class LlmProfile {
  final String baseUrl;
  final int contextWindow;
  final int createdAt;
  final String extraBodyJson;
  final Map<String, String> extraHeaders;
  final num? frequencyPenalty;
  final String id;
  final bool isDefault;
  final int? maxOutputTokens;
  final String model;
  final String name;
  final num? presencePenalty;
  final ProviderKind providerKind;
  final ReasoningEffort? reasoningEffort;
  final String? secretRef;
  final StreamMode streamMode;
  final num? temperature;
  final int? thinkingBudget;
  final int? topK;
  final num? topP;
  final int updatedAt;
  const LlmProfile({
    this.baseUrl = "",
    this.contextWindow = 128000,
    this.createdAt = 0,
    this.extraBodyJson = "",
    this.extraHeaders = const {},
    this.frequencyPenalty,
    this.id = "",
    this.isDefault = false,
    this.maxOutputTokens,
    this.model = "",
    this.name = "",
    this.presencePenalty,
    this.providerKind = ProviderKind.openAiCompat,
    this.reasoningEffort,
    this.secretRef,
    this.streamMode = StreamMode.streaming,
    this.temperature,
    this.thinkingBudget,
    this.topK,
    this.topP,
    this.updatedAt = 0,
  });
  factory LlmProfile.fromJson(Map<String, Object?> json) => LlmProfile(
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    contextWindow: json['contextWindow'] == null
        ? 128000
        : json['contextWindow'] as int,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    extraBodyJson: json['extraBodyJson'] == null
        ? ""
        : json['extraBodyJson'] as String,
    extraHeaders: json['extraHeaders'] == null
        ? const {}
        : (json['extraHeaders'] as Map).map(
            (key, item) => MapEntry(key as String, item as String),
          ),
    frequencyPenalty: json['frequencyPenalty'] as num?,
    id: json['id'] == null ? "" : json['id'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    maxOutputTokens: json['maxOutputTokens'] as int?,
    model: json['model'] == null ? "" : json['model'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    presencePenalty: json['presencePenalty'] as num?,
    providerKind: json['providerKind'] == null
        ? ProviderKind.openAiCompat
        : ProviderKind.fromJson(json['providerKind'] as String),
    reasoningEffort: json['reasoningEffort'] == null
        ? null
        : ReasoningEffort.fromJson(json['reasoningEffort'] as String),
    secretRef: json['secretRef'] as String?,
    streamMode: json['streamMode'] == null
        ? StreamMode.streaming
        : StreamMode.fromJson(json['streamMode'] as String),
    temperature: json['temperature'] as num?,
    thinkingBudget: json['thinkingBudget'] as int?,
    topK: json['topK'] as int?,
    topP: json['topP'] as num?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'baseUrl': _encode(baseUrl),
    'contextWindow': _encode(contextWindow),
    'createdAt': _encode(createdAt),
    'extraBodyJson': _encode(extraBodyJson),
    'extraHeaders': _encode(extraHeaders),
    'frequencyPenalty': _encode(frequencyPenalty),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'maxOutputTokens': _encode(maxOutputTokens),
    'model': _encode(model),
    'name': _encode(name),
    'presencePenalty': _encode(presencePenalty),
    'providerKind': _encode(providerKind),
    'reasoningEffort': _encode(reasoningEffort),
    'secretRef': _encode(secretRef),
    'streamMode': _encode(streamMode),
    'temperature': _encode(temperature),
    'thinkingBudget': _encode(thinkingBudget),
    'topK': _encode(topK),
    'topP': _encode(topP),
    'updatedAt': _encode(updatedAt),
  };
}

final class McpServer {
  final List<String> args;
  final String command;
  final int createdAt;
  final bool enabled;
  final String id;
  final String name;
  final String? secretRef;
  final Transport transport;
  final int updatedAt;
  final String url;
  const McpServer({
    this.args = const [],
    this.command = "",
    this.createdAt = 0,
    this.enabled = false,
    this.id = "",
    this.name = "",
    this.secretRef,
    this.transport = Transport.stdio,
    this.updatedAt = 0,
    this.url = "",
  });
  factory McpServer.fromJson(Map<String, Object?> json) => McpServer(
    args: json['args'] == null
        ? const []
        : (json['args'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    command: json['command'] == null ? "" : json['command'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    id: json['id'] == null ? "" : json['id'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    secretRef: json['secretRef'] as String?,
    transport: json['transport'] == null
        ? Transport.stdio
        : Transport.fromJson(json['transport'] as String),
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    url: json['url'] == null ? "" : json['url'] as String,
  );
  Map<String, Object?> toJson() => {
    'args': _encode(args),
    'command': _encode(command),
    'createdAt': _encode(createdAt),
    'enabled': _encode(enabled),
    'id': _encode(id),
    'name': _encode(name),
    'secretRef': _encode(secretRef),
    'transport': _encode(transport),
    'updatedAt': _encode(updatedAt),
    'url': _encode(url),
  };
}

final class Media {
  final String annotationId;
  final String assetId;
  final int byteLength;
  final int createdAt;
  final String id;
  final bool isFavorite;
  final bool isSelected;
  final MediaKind kind;
  final String mimeType;
  final String nodeId;
  final bool nsfwHint;
  final String? parentMediaId;
  final Object? prompt;
  final String providerName;
  final String quote;
  final int? seed;
  final String sessionId;
  final List<AssetUsage> usedBy;
  const Media({
    this.annotationId = "",
    this.assetId = "",
    this.byteLength = 0,
    this.createdAt = 0,
    this.id = "",
    this.isFavorite = false,
    this.isSelected = false,
    this.kind = MediaKind.image,
    this.mimeType = "",
    this.nodeId = "",
    this.nsfwHint = false,
    this.parentMediaId,
    this.prompt,
    this.providerName = "",
    this.quote = "",
    this.seed,
    this.sessionId = "",
    this.usedBy = const [],
  });
  factory Media.fromJson(Map<String, Object?> json) => Media(
    annotationId: json['annotationId'] == null
        ? ""
        : json['annotationId'] as String,
    assetId: json['assetId'] == null ? "" : json['assetId'] as String,
    byteLength: json['byteLength'] == null ? 0 : json['byteLength'] as int,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    isFavorite: json['isFavorite'] == null ? false : json['isFavorite'] as bool,
    isSelected: json['isSelected'] == null ? false : json['isSelected'] as bool,
    kind: json['kind'] == null
        ? MediaKind.image
        : MediaKind.fromJson(json['kind'] as String),
    mimeType: json['mimeType'] == null ? "" : json['mimeType'] as String,
    nodeId: json['nodeId'] == null ? "" : json['nodeId'] as String,
    nsfwHint: json['nsfwHint'] == null ? false : json['nsfwHint'] as bool,
    parentMediaId: json['parentMediaId'] as String?,
    prompt: json['prompt'],
    providerName: json['providerName'] == null
        ? ""
        : json['providerName'] as String,
    quote: json['quote'] == null ? "" : json['quote'] as String,
    seed: json['seed'] as int?,
    sessionId: json['sessionId'] == null ? "" : json['sessionId'] as String,
    usedBy: json['usedBy'] == null
        ? const []
        : (json['usedBy'] as List)
              .map((item) => AssetUsage.fromJson(_jsonObject(item)))
              .toList(growable: false),
  );
  Map<String, Object?> toJson() => {
    'annotationId': _encode(annotationId),
    'assetId': _encode(assetId),
    'byteLength': _encode(byteLength),
    'createdAt': _encode(createdAt),
    'id': _encode(id),
    'isFavorite': _encode(isFavorite),
    'isSelected': _encode(isSelected),
    'kind': _encode(kind),
    'mimeType': _encode(mimeType),
    'nodeId': _encode(nodeId),
    'nsfwHint': _encode(nsfwHint),
    'parentMediaId': _encode(parentMediaId),
    'prompt': _encode(prompt),
    'providerName': _encode(providerName),
    'quote': _encode(quote),
    'seed': _encode(seed),
    'sessionId': _encode(sessionId),
    'usedBy': _encode(usedBy),
  };
}

enum MediaKind {
  image('image'),
  audio('audio');

  const MediaKind(this.value);
  final String value;
  String toJson() => value;
  static MediaKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown MediaKind: $value'),
  );
}

final class MediaSettings {
  final bool autoGenerateAfterPrompt;
  final int autoSelectMaxSentences;
  final int contextPreviousMessages;
  final num imageRequestIntervalSec;
  final bool ttsAutoContinueNextFloor;
  final String ttsDirectorExtraRules;
  final num ttsPlaybackRate;
  final TtsScriptMode ttsScriptMode;
  const MediaSettings({
    this.autoGenerateAfterPrompt = false,
    this.autoSelectMaxSentences = 2,
    this.contextPreviousMessages = 3,
    this.imageRequestIntervalSec = 0.0,
    this.ttsAutoContinueNextFloor = false,
    this.ttsDirectorExtraRules = "",
    this.ttsPlaybackRate = 1.0,
    this.ttsScriptMode = TtsScriptMode.rule,
  });
  factory MediaSettings.fromJson(Map<String, Object?> json) => MediaSettings(
    autoGenerateAfterPrompt: json['autoGenerateAfterPrompt'] == null
        ? false
        : json['autoGenerateAfterPrompt'] as bool,
    autoSelectMaxSentences: json['autoSelectMaxSentences'] == null
        ? 2
        : json['autoSelectMaxSentences'] as int,
    contextPreviousMessages: json['contextPreviousMessages'] == null
        ? 3
        : json['contextPreviousMessages'] as int,
    imageRequestIntervalSec: json['imageRequestIntervalSec'] == null
        ? 0.0
        : json['imageRequestIntervalSec'] as num,
    ttsAutoContinueNextFloor: json['ttsAutoContinueNextFloor'] == null
        ? false
        : json['ttsAutoContinueNextFloor'] as bool,
    ttsDirectorExtraRules: json['ttsDirectorExtraRules'] == null
        ? ""
        : json['ttsDirectorExtraRules'] as String,
    ttsPlaybackRate: json['ttsPlaybackRate'] == null
        ? 1.0
        : json['ttsPlaybackRate'] as num,
    ttsScriptMode: json['ttsScriptMode'] == null
        ? TtsScriptMode.rule
        : TtsScriptMode.fromJson(json['ttsScriptMode'] as String),
  );
  Map<String, Object?> toJson() => {
    'autoGenerateAfterPrompt': _encode(autoGenerateAfterPrompt),
    'autoSelectMaxSentences': _encode(autoSelectMaxSentences),
    'contextPreviousMessages': _encode(contextPreviousMessages),
    'imageRequestIntervalSec': _encode(imageRequestIntervalSec),
    'ttsAutoContinueNextFloor': _encode(ttsAutoContinueNextFloor),
    'ttsDirectorExtraRules': _encode(ttsDirectorExtraRules),
    'ttsPlaybackRate': _encode(ttsPlaybackRate),
    'ttsScriptMode': _encode(ttsScriptMode),
  };
}

final class MessageImage {
  final String? assetId;
  final String? base64;
  final String mimeType;
  const MessageImage({this.assetId, this.base64, required this.mimeType});
  factory MessageImage.fromJson(Map<String, Object?> json) => MessageImage(
    assetId: json['assetId'] as String?,
    base64: json['base64'] as String?,
    mimeType: json['mimeType'] as String,
  );
  Map<String, Object?> toJson() => {
    'assetId': _encode(assetId),
    'base64': _encode(base64),
    'mimeType': _encode(mimeType),
  };
}

enum MimoModel {
  mimoV25Tts('mimo-v2.5-tts'),
  mimoV25TtsVoicedesign('mimo-v2.5-tts-voicedesign');

  const MimoModel(this.value);
  final String value;
  String toJson() => value;
  static MimoModel fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown MimoModel: $value'),
  );
}

final class MimoParams {
  final bool emotionTags;
  final MimoModel model;
  final String styleInstruction;
  const MimoParams({
    this.emotionTags = true,
    this.model = MimoModel.mimoV25Tts,
    this.styleInstruction = "",
  });
  factory MimoParams.fromJson(Map<String, Object?> json) => MimoParams(
    emotionTags: json['emotionTags'] == null
        ? true
        : json['emotionTags'] as bool,
    model: json['model'] == null
        ? MimoModel.mimoV25Tts
        : MimoModel.fromJson(json['model'] as String),
    styleInstruction: json['styleInstruction'] == null
        ? ""
        : json['styleInstruction'] as String,
  );
  Map<String, Object?> toJson() => {
    'emotionTags': _encode(emotionTags),
    'model': _encode(model),
    'styleInstruction': _encode(styleInstruction),
  };
}

final class MiniMaxParams {
  final int bitrate;
  final String groupId;
  final String languageBoost;
  final String model;
  final int sampleRate;
  const MiniMaxParams({
    this.bitrate = 128000,
    this.groupId = "",
    this.languageBoost = "",
    this.model = "speech-2.8-hd",
    this.sampleRate = 32000,
  });
  factory MiniMaxParams.fromJson(Map<String, Object?> json) => MiniMaxParams(
    bitrate: json['bitrate'] == null ? 128000 : json['bitrate'] as int,
    groupId: json['groupId'] == null ? "" : json['groupId'] as String,
    languageBoost: json['languageBoost'] == null
        ? ""
        : json['languageBoost'] as String,
    model: json['model'] == null ? "speech-2.8-hd" : json['model'] as String,
    sampleRate: json['sampleRate'] == null ? 32000 : json['sampleRate'] as int,
  );
  Map<String, Object?> toJson() => {
    'bitrate': _encode(bitrate),
    'groupId': _encode(groupId),
    'languageBoost': _encode(languageBoost),
    'model': _encode(model),
    'sampleRate': _encode(sampleRate),
  };
}

enum Modality {
  fact('fact'),
  claim('claim'),
  belief('belief'),
  plan('plan');

  const Modality(this.value);
  final String value;
  String toJson() => value;
  static Modality fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Modality: $value'),
  );
}

enum NaiModel {
  naiDiffusion5Full('nai-diffusion-5-full'),
  naiDiffusion5FullMedium('nai-diffusion-5-full-medium'),
  naiDiffusion5Curated('nai-diffusion-5-curated'),
  naiDiffusion45Full('nai-diffusion-4-5-full'),
  naiDiffusion45Curated('nai-diffusion-4-5-curated');

  const NaiModel(this.value);
  final String value;
  String toJson() => value;
  static NaiModel fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown NaiModel: $value'),
  );
}

enum NaiNoiseSchedule {
  karras('karras'),
  native('native'),
  exponential('exponential'),
  polyexponential('polyexponential');

  const NaiNoiseSchedule(this.value);
  final String value;
  String toJson() => value;
  static NaiNoiseSchedule fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown NaiNoiseSchedule: $value'),
  );
}

enum NaiSampler {
  kEulerAncestral('k_euler_ancestral'),
  kEuler('k_euler'),
  kDpmpp2sAncestral('k_dpmpp_2s_ancestral'),
  kDpmpp2m('k_dpmpp_2m'),
  kDpmpp2mSde('k_dpmpp_2m_sde'),
  kDpmppSde('k_dpmpp_sde'),
  ddim('ddim');

  const NaiSampler(this.value);
  final String value;
  String toJson() => value;
  static NaiSampler fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown NaiSampler: $value'),
  );
}

final class NaiSamplingParams {
  final num cfgRescale;
  final bool decrisper;
  final num editNoise;
  final num editStrength;
  final bool legacyUc;
  final NaiModel model;
  final NaiNoiseSchedule noiseSchedule;
  final NaiSampler sampler;
  final num scale;
  final int? seed;
  final int steps;
  final bool useCharCaptions;
  final bool varietyBoost;
  const NaiSamplingParams({
    this.cfgRescale = 0.0,
    this.decrisper = false,
    this.editNoise = 0.05,
    this.editStrength = 0.55,
    this.legacyUc = false,
    this.model = NaiModel.naiDiffusion5Full,
    this.noiseSchedule = NaiNoiseSchedule.karras,
    this.sampler = NaiSampler.kEulerAncestral,
    this.scale = 5.0,
    this.seed,
    this.steps = 23,
    this.useCharCaptions = true,
    this.varietyBoost = false,
  });
  factory NaiSamplingParams.fromJson(
    Map<String, Object?> json,
  ) => NaiSamplingParams(
    cfgRescale: json['cfgRescale'] == null ? 0.0 : json['cfgRescale'] as num,
    decrisper: json['decrisper'] == null ? false : json['decrisper'] as bool,
    editNoise: json['editNoise'] == null ? 0.05 : json['editNoise'] as num,
    editStrength: json['editStrength'] == null
        ? 0.55
        : json['editStrength'] as num,
    legacyUc: json['legacyUc'] == null ? false : json['legacyUc'] as bool,
    model: json['model'] == null
        ? NaiModel.naiDiffusion5Full
        : NaiModel.fromJson(json['model'] as String),
    noiseSchedule: json['noiseSchedule'] == null
        ? NaiNoiseSchedule.karras
        : NaiNoiseSchedule.fromJson(json['noiseSchedule'] as String),
    sampler: json['sampler'] == null
        ? NaiSampler.kEulerAncestral
        : NaiSampler.fromJson(json['sampler'] as String),
    scale: json['scale'] == null ? 5.0 : json['scale'] as num,
    seed: json['seed'] as int?,
    steps: json['steps'] == null ? 23 : json['steps'] as int,
    useCharCaptions: json['useCharCaptions'] == null
        ? true
        : json['useCharCaptions'] as bool,
    varietyBoost: json['varietyBoost'] == null
        ? false
        : json['varietyBoost'] as bool,
  );
  Map<String, Object?> toJson() => {
    'cfgRescale': _encode(cfgRescale),
    'decrisper': _encode(decrisper),
    'editNoise': _encode(editNoise),
    'editStrength': _encode(editStrength),
    'legacyUc': _encode(legacyUc),
    'model': _encode(model),
    'noiseSchedule': _encode(noiseSchedule),
    'sampler': _encode(sampler),
    'scale': _encode(scale),
    'seed': _encode(seed),
    'steps': _encode(steps),
    'useCharCaptions': _encode(useCharCaptions),
    'varietyBoost': _encode(varietyBoost),
  };
}

final class NarrativeStyle {
  final List<StyleAxis> axes;
  final List<StyleBlock> blocks;
  final int? deletedAt;
  final String? group;
  final String id;
  final String instructions;
  final bool isDefault;
  final String name;
  final String summary;
  const NarrativeStyle({
    this.axes = const [],
    this.blocks = const [],
    this.deletedAt,
    this.group,
    this.id = "",
    this.instructions = "",
    this.isDefault = false,
    this.name = "",
    this.summary = "",
  });
  factory NarrativeStyle.fromJson(Map<String, Object?> json) => NarrativeStyle(
    axes: json['axes'] == null
        ? const []
        : (json['axes'] as List)
              .map((item) => StyleAxis.fromJson(_jsonObject(item)))
              .toList(growable: false),
    blocks: json['blocks'] == null
        ? const []
        : (json['blocks'] as List)
              .map((item) => StyleBlock.fromJson(_jsonObject(item)))
              .toList(growable: false),
    deletedAt: json['deletedAt'] as int?,
    group: json['group'] as String?,
    id: json['id'] == null ? "" : json['id'] as String,
    instructions: json['instructions'] == null
        ? ""
        : json['instructions'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    name: json['name'] == null ? "" : json['name'] as String,
    summary: json['summary'] == null ? "" : json['summary'] as String,
  );
  Map<String, Object?> toJson() => {
    'axes': _encode(axes),
    'blocks': _encode(blocks),
    'deletedAt': _encode(deletedAt),
    'group': _encode(group),
    'id': _encode(id),
    'instructions': _encode(instructions),
    'isDefault': _encode(isDefault),
    'name': _encode(name),
    'summary': _encode(summary),
  };
}

final class NodeMeta {
  final List<PassageCard> cards;
  final String? chronicleError;
  final String? chronicleStatus;
  final List<DiceRoll> dice;
  final DirectorBrief? director;
  final int facts;
  final FinishReason? finishReason;
  final List<SettledTrackerKey> settledTrackers;
  final List<String> suggestions;
  final int threads;
  final List<ToolTrace> tools;
  final int trackers;
  const NodeMeta({
    this.cards = const [],
    this.chronicleError,
    this.chronicleStatus,
    this.dice = const [],
    this.director,
    this.facts = 0,
    this.finishReason,
    this.settledTrackers = const [],
    this.suggestions = const [],
    this.threads = 0,
    this.tools = const [],
    this.trackers = 0,
  });
  factory NodeMeta.fromJson(Map<String, Object?> json) => NodeMeta(
    cards: json['cards'] == null
        ? const []
        : (json['cards'] as List)
              .map((item) => PassageCard.fromJson(_jsonObject(item)))
              .toList(growable: false),
    chronicleError: json['chronicleError'] as String?,
    chronicleStatus: json['chronicleStatus'] as String?,
    dice: json['dice'] == null
        ? const []
        : (json['dice'] as List)
              .map((item) => DiceRoll.fromJson(_jsonObject(item)))
              .toList(growable: false),
    director: json['director'] == null
        ? null
        : DirectorBrief.fromJson(_jsonObject(json['director'])),
    facts: json['facts'] == null ? 0 : json['facts'] as int,
    finishReason: json['finishReason'] == null
        ? null
        : FinishReason.fromJson(json['finishReason'] as String),
    settledTrackers: json['settledTrackers'] == null
        ? const []
        : (json['settledTrackers'] as List)
              .map((item) => SettledTrackerKey.fromJson(_jsonObject(item)))
              .toList(growable: false),
    suggestions: json['suggestions'] == null
        ? const []
        : (json['suggestions'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    threads: json['threads'] == null ? 0 : json['threads'] as int,
    tools: json['tools'] == null
        ? const []
        : (json['tools'] as List)
              .map((item) => ToolTrace.fromJson(_jsonObject(item)))
              .toList(growable: false),
    trackers: json['trackers'] == null ? 0 : json['trackers'] as int,
  );
  Map<String, Object?> toJson() => {
    'cards': _encode(cards),
    'chronicleError': _encode(chronicleError),
    'chronicleStatus': _encode(chronicleStatus),
    'dice': _encode(dice),
    'director': _encode(director),
    'facts': _encode(facts),
    'finishReason': _encode(finishReason),
    'settledTrackers': _encode(settledTrackers),
    'suggestions': _encode(suggestions),
    'threads': _encode(threads),
    'tools': _encode(tools),
    'trackers': _encode(trackers),
  };
}

enum OpenAiImageApiMode {
  images('images'),
  chat('chat');

  const OpenAiImageApiMode(this.value);
  final String value;
  String toJson() => value;
  static OpenAiImageApiMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown OpenAiImageApiMode: $value'),
  );
}

final class OpenAiImageParams {
  final OpenAiImageApiMode apiMode;
  final String extraBodyJson;
  final String model;
  final String quality;
  final OpenAiImageResponseFormat responseFormat;
  final OpenAiImageSizeParam sizeParam;
  const OpenAiImageParams({
    this.apiMode = OpenAiImageApiMode.images,
    this.extraBodyJson = "",
    this.model = "",
    this.quality = "",
    this.responseFormat = OpenAiImageResponseFormat.auto,
    this.sizeParam = OpenAiImageSizeParam.size,
  });
  factory OpenAiImageParams.fromJson(Map<String, Object?> json) =>
      OpenAiImageParams(
        apiMode: json['apiMode'] == null
            ? OpenAiImageApiMode.images
            : OpenAiImageApiMode.fromJson(json['apiMode'] as String),
        extraBodyJson: json['extraBodyJson'] == null
            ? ""
            : json['extraBodyJson'] as String,
        model: json['model'] == null ? "" : json['model'] as String,
        quality: json['quality'] == null ? "" : json['quality'] as String,
        responseFormat: json['responseFormat'] == null
            ? OpenAiImageResponseFormat.auto
            : OpenAiImageResponseFormat.fromJson(
                json['responseFormat'] as String,
              ),
        sizeParam: json['sizeParam'] == null
            ? OpenAiImageSizeParam.size
            : OpenAiImageSizeParam.fromJson(json['sizeParam'] as String),
      );
  Map<String, Object?> toJson() => {
    'apiMode': _encode(apiMode),
    'extraBodyJson': _encode(extraBodyJson),
    'model': _encode(model),
    'quality': _encode(quality),
    'responseFormat': _encode(responseFormat),
    'sizeParam': _encode(sizeParam),
  };
}

enum OpenAiImageResponseFormat {
  auto('auto'),
  b64Json('b64_json'),
  url('url');

  const OpenAiImageResponseFormat(this.value);
  final String value;
  String toJson() => value;
  static OpenAiImageResponseFormat fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () =>
        throw FormatException('Unknown OpenAiImageResponseFormat: $value'),
  );
}

enum OpenAiImageSizeParam {
  size('size'),
  aspectRatio('aspect_ratio'),
  none('none');

  const OpenAiImageSizeParam(this.value);
  final String value;
  String toJson() => value;
  static OpenAiImageSizeParam fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown OpenAiImageSizeParam: $value'),
  );
}

final class OpenAiTtsParams {
  final String extraBodyJson;
  final String instructions;
  final String model;
  const OpenAiTtsParams({
    this.extraBodyJson = "",
    this.instructions = "",
    this.model = "gpt-4o-mini-tts",
  });
  factory OpenAiTtsParams.fromJson(Map<String, Object?> json) =>
      OpenAiTtsParams(
        extraBodyJson: json['extraBodyJson'] == null
            ? ""
            : json['extraBodyJson'] as String,
        instructions: json['instructions'] == null
            ? ""
            : json['instructions'] as String,
        model: json['model'] == null
            ? "gpt-4o-mini-tts"
            : json['model'] as String,
      );
  Map<String, Object?> toJson() => {
    'extraBodyJson': _encode(extraBodyJson),
    'instructions': _encode(instructions),
    'model': _encode(model),
  };
}

sealed class Outfit {
  const Outfit();
  Map<String, Object?> toJson();
  factory Outfit.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'inherit' => OutfitInherit.fromJson(json),
    'clear' => OutfitClear.fromJson(json),
    'custom' => OutfitCustom.fromJson(json),
    _ => throw FormatException('Unknown Outfit type'),
  };
}

final class OutfitInherit extends Outfit {
  const OutfitInherit();
  factory OutfitInherit.fromJson(Map<String, Object?> json) => OutfitInherit();
  Map<String, Object?> toJson() => {'type': "inherit"};
}

final class OutfitClear extends Outfit {
  const OutfitClear();
  factory OutfitClear.fromJson(Map<String, Object?> json) => OutfitClear();
  Map<String, Object?> toJson() => {'type': "clear"};
}

final class OutfitCustom extends Outfit {
  final String value;
  const OutfitCustom({required this.value});
  factory OutfitCustom.fromJson(Map<String, Object?> json) =>
      OutfitCustom(value: json['value'] as String);
  Map<String, Object?> toJson() => {'type': "custom", 'value': _encode(value)};
}

final class PackageExportResult {
  final int assetCount;
  final int byteSize;
  final String path;
  const PackageExportResult({
    this.assetCount = 0,
    this.byteSize = 0,
    this.path = "",
  });
  factory PackageExportResult.fromJson(Map<String, Object?> json) =>
      PackageExportResult(
        assetCount: json['assetCount'] == null ? 0 : json['assetCount'] as int,
        byteSize: json['byteSize'] == null ? 0 : json['byteSize'] as int,
        path: json['path'] == null ? "" : json['path'] as String,
      );
  Map<String, Object?> toJson() => {
    'assetCount': _encode(assetCount),
    'byteSize': _encode(byteSize),
    'path': _encode(path),
  };
}

final class Page {
  final int limit;
  final int offset;
  const Page({this.limit = 0, this.offset = 0});
  factory Page.fromJson(Map<String, Object?> json) => Page(
    limit: json['limit'] == null ? 0 : json['limit'] as int,
    offset: json['offset'] == null ? 0 : json['offset'] as int,
  );
  Map<String, Object?> toJson() => {
    'limit': _encode(limit),
    'offset': _encode(offset),
  };
}

enum ParticipantRole {
  actor('actor'),
  target('target'),
  witness('witness'),
  mentioned('mentioned');

  const ParticipantRole(this.value);
  final String value;
  String toJson() => value;
  static ParticipantRole fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ParticipantRole: $value'),
  );
}

final class PassageCard {
  final String badge;
  final String body;
  final bool collapsed;
  final String id;
  final String? pluginId;
  final String title;
  const PassageCard({
    this.badge = "",
    this.body = "",
    this.collapsed = false,
    this.id = "",
    this.pluginId,
    this.title = "",
  });
  factory PassageCard.fromJson(Map<String, Object?> json) => PassageCard(
    badge: json['badge'] == null ? "" : json['badge'] as String,
    body: json['body'] == null ? "" : json['body'] as String,
    collapsed: json['collapsed'] == null ? false : json['collapsed'] as bool,
    id: json['id'] == null ? "" : json['id'] as String,
    pluginId: json['pluginId'] as String?,
    title: json['title'] == null ? "" : json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'badge': _encode(badge),
    'body': _encode(body),
    'collapsed': _encode(collapsed),
    'id': _encode(id),
    'pluginId': _encode(pluginId),
    'title': _encode(title),
  };
}

enum Perspective {
  player('player'),
  public('public'),
  actor('actor'),
  director('director');

  const Perspective(this.value);
  final String value;
  String toJson() => value;
  static Perspective fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Perspective: $value'),
  );
}

enum PlayerOverrideMode {
  scenarioPreset('scenario_preset'),
  mergeIdentity('merge_identity'),
  customProfile('custom_profile');

  const PlayerOverrideMode(this.value);
  final String value;
  String toJson() => value;
  static PlayerOverrideMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown PlayerOverrideMode: $value'),
  );
}

final class PlayerProfile {
  final String appearance;
  final String? avatarAssetId;
  final int createdAt;
  final int? deletedAt;
  final String id;
  final bool isDefault;
  final String name;
  final String note;
  final String? referenceAssetId;
  final int updatedAt;
  const PlayerProfile({
    this.appearance = "",
    this.avatarAssetId,
    this.createdAt = 0,
    this.deletedAt,
    this.id = "",
    this.isDefault = false,
    this.name = "",
    this.note = "",
    this.referenceAssetId,
    this.updatedAt = 0,
  });
  factory PlayerProfile.fromJson(Map<String, Object?> json) => PlayerProfile(
    appearance: json['appearance'] == null ? "" : json['appearance'] as String,
    avatarAssetId: json['avatarAssetId'] as String?,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    deletedAt: json['deletedAt'] as int?,
    id: json['id'] == null ? "" : json['id'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    name: json['name'] == null ? "" : json['name'] as String,
    note: json['note'] == null ? "" : json['note'] as String,
    referenceAssetId: json['referenceAssetId'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'appearance': _encode(appearance),
    'avatarAssetId': _encode(avatarAssetId),
    'createdAt': _encode(createdAt),
    'deletedAt': _encode(deletedAt),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'name': _encode(name),
    'note': _encode(note),
    'referenceAssetId': _encode(referenceAssetId),
    'updatedAt': _encode(updatedAt),
  };
}

final class PluginGroup {
  final int assetCount;
  final String author;
  final String description;
  final String? devDir;
  final bool enabled;
  final String? extensionId;
  final bool hasUi;
  final int hookCount;
  final List<HookEvent> hookEvents;
  final List<String> hookIds;
  final List<PluginModelSlot> modelSlots;
  final String name;
  final String pluginId;
  final List<PluginQuickAction> quickActions;
  final ExtensionSlot? slot;
  final String? updateUrl;
  final String version;
  const PluginGroup({
    this.assetCount = 0,
    this.author = "",
    this.description = "",
    this.devDir,
    this.enabled = false,
    this.extensionId,
    this.hasUi = false,
    this.hookCount = 0,
    this.hookEvents = const [],
    this.hookIds = const [],
    this.modelSlots = const [],
    this.name = "",
    this.pluginId = "",
    this.quickActions = const [],
    this.slot,
    this.updateUrl,
    this.version = "",
  });
  factory PluginGroup.fromJson(Map<String, Object?> json) => PluginGroup(
    assetCount: json['assetCount'] == null ? 0 : json['assetCount'] as int,
    author: json['author'] == null ? "" : json['author'] as String,
    description: json['description'] == null
        ? ""
        : json['description'] as String,
    devDir: json['devDir'] as String?,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    extensionId: json['extensionId'] as String?,
    hasUi: json['hasUi'] == null ? false : json['hasUi'] as bool,
    hookCount: json['hookCount'] == null ? 0 : json['hookCount'] as int,
    hookEvents: json['hookEvents'] == null
        ? const []
        : (json['hookEvents'] as List)
              .map((item) => HookEvent.fromJson(item as String))
              .toList(growable: false),
    hookIds: json['hookIds'] == null
        ? const []
        : (json['hookIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    modelSlots: json['modelSlots'] == null
        ? const []
        : (json['modelSlots'] as List)
              .map((item) => PluginModelSlot.fromJson(_jsonObject(item)))
              .toList(growable: false),
    name: json['name'] == null ? "" : json['name'] as String,
    pluginId: json['pluginId'] == null ? "" : json['pluginId'] as String,
    quickActions: json['quickActions'] == null
        ? const []
        : (json['quickActions'] as List)
              .map((item) => PluginQuickAction.fromJson(_jsonObject(item)))
              .toList(growable: false),
    slot: json['slot'] == null
        ? null
        : ExtensionSlot.fromJson(json['slot'] as String),
    updateUrl: json['updateUrl'] as String?,
    version: json['version'] == null ? "" : json['version'] as String,
  );
  Map<String, Object?> toJson() => {
    'assetCount': _encode(assetCount),
    'author': _encode(author),
    'description': _encode(description),
    'devDir': _encode(devDir),
    'enabled': _encode(enabled),
    'extensionId': _encode(extensionId),
    'hasUi': _encode(hasUi),
    'hookCount': _encode(hookCount),
    'hookEvents': _encode(hookEvents),
    'hookIds': _encode(hookIds),
    'modelSlots': _encode(modelSlots),
    'name': _encode(name),
    'pluginId': _encode(pluginId),
    'quickActions': _encode(quickActions),
    'slot': _encode(slot),
    'updateUrl': _encode(updateUrl),
    'version': _encode(version),
  };
}

final class PluginKvEntry {
  final String key;
  final Object? value;
  const PluginKvEntry({required this.key, required this.value});
  factory PluginKvEntry.fromJson(Map<String, Object?> json) =>
      PluginKvEntry(key: json['key'] as String, value: json['value']);
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'value': _encode(value),
  };
}

final class PluginModelSlot {
  final String description;
  final String id;
  final String name;
  const PluginModelSlot({
    this.description = "",
    required this.id,
    required this.name,
  });
  factory PluginModelSlot.fromJson(Map<String, Object?> json) =>
      PluginModelSlot(
        description: json['description'] == null
            ? ""
            : json['description'] as String,
        id: json['id'] as String,
        name: json['name'] as String,
      );
  Map<String, Object?> toJson() => {
    'description': _encode(description),
    'id': _encode(id),
    'name': _encode(name),
  };
}

final class PluginPackagePreview {
  final int assetCount;
  final String description;
  final String? existingVersion;
  final bool hasUi;
  final int hookCount;
  final int modelSlotCount;
  final String name;
  final String pluginId;
  final int quickActionCount;
  final int totalAssetBytes;
  final String? updateUrl;
  final String version;
  const PluginPackagePreview({
    this.assetCount = 0,
    this.description = "",
    this.existingVersion,
    this.hasUi = false,
    this.hookCount = 0,
    this.modelSlotCount = 0,
    this.name = "",
    this.pluginId = "",
    this.quickActionCount = 0,
    this.totalAssetBytes = 0,
    this.updateUrl,
    this.version = "",
  });
  factory PluginPackagePreview.fromJson(Map<String, Object?> json) =>
      PluginPackagePreview(
        assetCount: json['assetCount'] == null ? 0 : json['assetCount'] as int,
        description: json['description'] == null
            ? ""
            : json['description'] as String,
        existingVersion: json['existingVersion'] as String?,
        hasUi: json['hasUi'] == null ? false : json['hasUi'] as bool,
        hookCount: json['hookCount'] == null ? 0 : json['hookCount'] as int,
        modelSlotCount: json['modelSlotCount'] == null
            ? 0
            : json['modelSlotCount'] as int,
        name: json['name'] == null ? "" : json['name'] as String,
        pluginId: json['pluginId'] == null ? "" : json['pluginId'] as String,
        quickActionCount: json['quickActionCount'] == null
            ? 0
            : json['quickActionCount'] as int,
        totalAssetBytes: json['totalAssetBytes'] == null
            ? 0
            : json['totalAssetBytes'] as int,
        updateUrl: json['updateUrl'] as String?,
        version: json['version'] == null ? "" : json['version'] as String,
      );
  Map<String, Object?> toJson() => {
    'assetCount': _encode(assetCount),
    'description': _encode(description),
    'existingVersion': _encode(existingVersion),
    'hasUi': _encode(hasUi),
    'hookCount': _encode(hookCount),
    'modelSlotCount': _encode(modelSlotCount),
    'name': _encode(name),
    'pluginId': _encode(pluginId),
    'quickActionCount': _encode(quickActionCount),
    'totalAssetBytes': _encode(totalAssetBytes),
    'updateUrl': _encode(updateUrl),
    'version': _encode(version),
  };
}

final class PluginQuickAction {
  final String id;
  final QuickActionKind kind;
  final String label;
  final String payload;
  const PluginQuickAction({
    this.id = "",
    this.kind = QuickActionKind.openPanel,
    this.label = "",
    this.payload = "",
  });
  factory PluginQuickAction.fromJson(Map<String, Object?> json) =>
      PluginQuickAction(
        id: json['id'] == null ? "" : json['id'] as String,
        kind: json['kind'] == null
            ? QuickActionKind.openPanel
            : QuickActionKind.fromJson(json['kind'] as String),
        label: json['label'] == null ? "" : json['label'] as String,
        payload: json['payload'] == null ? "" : json['payload'] as String,
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'label': _encode(label),
    'payload': _encode(payload),
  };
}

final class PluginUpdatePreview {
  final List<String> addedHooks;
  final bool assetsChanged;
  final List<String> changedHooks;
  final String currentVersion;
  final String description;
  final bool downgrade;
  final bool hasUpdate;
  final String host;
  final String latestVersion;
  final String name;
  final String? nextUpdateUrl;
  final String pluginId;
  final List<String> removedHooks;
  final String stagedToken;
  final bool uiChanged;
  final String updateUrl;
  const PluginUpdatePreview({
    this.addedHooks = const [],
    this.assetsChanged = false,
    this.changedHooks = const [],
    this.currentVersion = "",
    this.description = "",
    this.downgrade = false,
    this.hasUpdate = false,
    this.host = "",
    this.latestVersion = "",
    this.name = "",
    this.nextUpdateUrl,
    this.pluginId = "",
    this.removedHooks = const [],
    this.stagedToken = "",
    this.uiChanged = false,
    this.updateUrl = "",
  });
  factory PluginUpdatePreview.fromJson(
    Map<String, Object?> json,
  ) => PluginUpdatePreview(
    addedHooks: json['addedHooks'] == null
        ? const []
        : (json['addedHooks'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    assetsChanged: json['assetsChanged'] == null
        ? false
        : json['assetsChanged'] as bool,
    changedHooks: json['changedHooks'] == null
        ? const []
        : (json['changedHooks'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    currentVersion: json['currentVersion'] == null
        ? ""
        : json['currentVersion'] as String,
    description: json['description'] == null
        ? ""
        : json['description'] as String,
    downgrade: json['downgrade'] == null ? false : json['downgrade'] as bool,
    hasUpdate: json['hasUpdate'] == null ? false : json['hasUpdate'] as bool,
    host: json['host'] == null ? "" : json['host'] as String,
    latestVersion: json['latestVersion'] == null
        ? ""
        : json['latestVersion'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    nextUpdateUrl: json['nextUpdateUrl'] as String?,
    pluginId: json['pluginId'] == null ? "" : json['pluginId'] as String,
    removedHooks: json['removedHooks'] == null
        ? const []
        : (json['removedHooks'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    stagedToken: json['stagedToken'] == null
        ? ""
        : json['stagedToken'] as String,
    uiChanged: json['uiChanged'] == null ? false : json['uiChanged'] as bool,
    updateUrl: json['updateUrl'] == null ? "" : json['updateUrl'] as String,
  );
  Map<String, Object?> toJson() => {
    'addedHooks': _encode(addedHooks),
    'assetsChanged': _encode(assetsChanged),
    'changedHooks': _encode(changedHooks),
    'currentVersion': _encode(currentVersion),
    'description': _encode(description),
    'downgrade': _encode(downgrade),
    'hasUpdate': _encode(hasUpdate),
    'host': _encode(host),
    'latestVersion': _encode(latestVersion),
    'name': _encode(name),
    'nextUpdateUrl': _encode(nextUpdateUrl),
    'pluginId': _encode(pluginId),
    'removedHooks': _encode(removedHooks),
    'stagedToken': _encode(stagedToken),
    'uiChanged': _encode(uiChanged),
    'updateUrl': _encode(updateUrl),
  };
}

enum PromptMode {
  tags('tags'),
  hybrid('hybrid'),
  natural('natural');

  const PromptMode(this.value);
  final String value;
  String toJson() => value;
  static PromptMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown PromptMode: $value'),
  );
}

enum ProviderKind {
  openAiCompat('open_ai_compat'),
  anthropic('anthropic'),
  gemini('gemini'),
  ollama('ollama');

  const ProviderKind(this.value);
  final String value;
  String toJson() => value;
  static ProviderKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ProviderKind: $value'),
  );
}

final class ProviderModelInfo {
  final String id;
  final String? label;
  const ProviderModelInfo({required this.id, this.label});
  factory ProviderModelInfo.fromJson(Map<String, Object?> json) =>
      ProviderModelInfo(
        id: json['id'] as String,
        label: json['label'] as String?,
      );
  Map<String, Object?> toJson() => {'id': _encode(id), 'label': _encode(label)};
}

final class ProviderModelList {
  final List<ProviderModelInfo> models;
  const ProviderModelList({required this.models});
  factory ProviderModelList.fromJson(Map<String, Object?> json) =>
      ProviderModelList(
        models: (json['models'] as List)
            .map((item) => ProviderModelInfo.fromJson(_jsonObject(item)))
            .toList(growable: false),
      );
  Map<String, Object?> toJson() => {'models': _encode(models)};
}

final class ProviderSummary {
  final bool enabled;
  final String kind;
  final String name;
  const ProviderSummary({
    required this.enabled,
    required this.kind,
    required this.name,
  });
  factory ProviderSummary.fromJson(Map<String, Object?> json) =>
      ProviderSummary(
        enabled: json['enabled'] as bool,
        kind: json['kind'] as String,
        name: json['name'] as String,
      );
  Map<String, Object?> toJson() => {
    'enabled': _encode(enabled),
    'kind': _encode(kind),
    'name': _encode(name),
  };
}

sealed class Query {
  const Query();
  Map<String, Object?> toJson();
  factory Query.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'director_state' => QueryDirectorState.fromJson(json),
    'get_lan_sync_status' => QueryGetLanSyncStatus.fromJson(json),
    'discover_lan_sync_peers' => QueryDiscoverLanSyncPeers.fromJson(json),
    'list_scenario_kv' => QueryListScenarioKv.fromJson(json),
    'get_plugin_kv' => QueryGetPluginKv.fromJson(json),
    'list_plugin_kv' => QueryListPluginKv.fromJson(json),
    'list_change_logs' => QueryListChangeLogs.fromJson(json),
    'list_scenarios' => QueryListScenarios.fromJson(json),
    'list_player_profiles' => QueryListPlayerProfiles.fromJson(json),
    'check_scenario_health' => QueryCheckScenarioHealth.fromJson(json),
    'list_trash' => QueryListTrash.fromJson(json),
    'diagnostics_snapshot' => QueryDiagnosticsSnapshot.fromJson(json),
    'list_active_tasks' => QueryListActiveTasks.fromJson(json),
    'list_dev_logs' => QueryListDevLogs.fromJson(json),
    'list_web_dav_profiles' => QueryListWebDavProfiles.fromJson(json),
    'list_web_dav_backups' => QueryListWebDavBackups.fromJson(json),
    'list_annotations' => QueryListAnnotations.fromJson(json),
    'list_annotations_for_nodes' => QueryListAnnotationsForNodes.fromJson(json),
    'list_media_library' => QueryListMediaLibrary.fromJson(json),
    'storage_stats' => QueryStorageStats.fromJson(json),
    'list_skills' => QueryListSkills.fromJson(json),
    'list_search_profiles' => QueryListSearchProfiles.fromJson(json),
    'list_extensions' => QueryListExtensions.fromJson(json),
    'inspect_scenario_package' => QueryInspectScenarioPackage.fromJson(json),
    'inspect_plugin_package' => QueryInspectPluginPackage.fromJson(json),
    'list_plugins' => QueryListPlugins.fromJson(json),
    'list_lifecycle_hooks' => QueryListLifecycleHooks.fromJson(json),
    'list_mcp_servers' => QueryListMcpServers.fromJson(json),
    'stage_state' => QueryStageState.fromJson(json),
    'star_map' => QueryStarMap.fromJson(json),
    'export_cognition' => QueryExportCognition.fromJson(json),
    'recall_x_ray' => QueryRecallXRay.fromJson(json),
    'status' => QueryStatus.fromJson(json),
    'get_resource' => QueryGetResource.fromJson(json),
    'list_characters' => QueryListCharacters.fromJson(json),
    'list_worlds' => QueryListWorlds.fromJson(json),
    'get_style_catalog' => QueryGetStyleCatalog.fromJson(json),
    'list_narrative_styles' => QueryListNarrativeStyles.fromJson(json),
    'list_llm_profiles' => QueryListLlmProfiles.fromJson(json),
    'get_media_settings' => QueryGetMediaSettings.fromJson(json),
    'list_image_connections' => QueryListImageConnections.fromJson(json),
    'list_image_prompt_presets' => QueryListImagePromptPresets.fromJson(json),
    'list_image_profiles' => QueryListImageProfiles.fromJson(json),
    'list_image_style_presets' => QueryListImageStylePresets.fromJson(json),
    'list_tts_profiles' => QueryListTtsProfiles.fromJson(json),
    'list_stt_profiles' => QueryListSttProfiles.fromJson(json),
    'recall_settings' => QueryRecallSettings.fromJson(json),
    'app_settings' => QueryAppSettings.fromJson(json),
    'list_sessions' => QueryListSessions.fromJson(json),
    'get_session' => QueryGetSession.fromJson(json),
    'story' => QueryStory.fromJson(json),
    'list_reply_variants' => QueryListReplyVariants.fromJson(json),
    'refs' => QueryRefs.fromJson(json),
    'events' => QueryEvents.fromJson(json),
    'asset_info' => QueryAssetInfo.fromJson(json),
    'remote_media_cache_stats' => QueryRemoteMediaCacheStats.fromJson(json),
    'export_resource' => QueryExportResource.fromJson(json),
    'search' => QuerySearch.fromJson(json),
    _ => throw FormatException('Unknown Query type'),
  };
}

final class QueryDirectorState extends Query {
  final String sessionId;
  const QueryDirectorState({required this.sessionId});
  factory QueryDirectorState.fromJson(Map<String, Object?> json) =>
      QueryDirectorState(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "director_state",
  };
}

final class QueryGetLanSyncStatus extends Query {
  const QueryGetLanSyncStatus();
  factory QueryGetLanSyncStatus.fromJson(Map<String, Object?> json) =>
      QueryGetLanSyncStatus();
  Map<String, Object?> toJson() => {'type': "get_lan_sync_status"};
}

final class QueryDiscoverLanSyncPeers extends Query {
  final int? timeoutMs;
  const QueryDiscoverLanSyncPeers({this.timeoutMs});
  factory QueryDiscoverLanSyncPeers.fromJson(Map<String, Object?> json) =>
      QueryDiscoverLanSyncPeers(timeoutMs: json['timeoutMs'] as int?);
  Map<String, Object?> toJson() => {
    'timeoutMs': _encode(timeoutMs),
    'type': "discover_lan_sync_peers",
  };
}

final class QueryListScenarioKv extends Query {
  final String sessionId;
  const QueryListScenarioKv({required this.sessionId});
  factory QueryListScenarioKv.fromJson(Map<String, Object?> json) =>
      QueryListScenarioKv(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "list_scenario_kv",
  };
}

final class QueryGetPluginKv extends Query {
  final String key;
  final String pluginId;
  final String? sessionId;
  const QueryGetPluginKv({
    required this.key,
    required this.pluginId,
    this.sessionId,
  });
  factory QueryGetPluginKv.fromJson(Map<String, Object?> json) =>
      QueryGetPluginKv(
        key: json['key'] as String,
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "get_plugin_kv",
  };
}

final class QueryListPluginKv extends Query {
  final String pluginId;
  final String? sessionId;
  const QueryListPluginKv({required this.pluginId, this.sessionId});
  factory QueryListPluginKv.fromJson(Map<String, Object?> json) =>
      QueryListPluginKv(
        pluginId: json['pluginId'] as String,
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'pluginId': _encode(pluginId),
    'sessionId': _encode(sessionId),
    'type': "list_plugin_kv",
  };
}

final class QueryListChangeLogs extends Query {
  final int? limit;
  const QueryListChangeLogs({this.limit});
  factory QueryListChangeLogs.fromJson(Map<String, Object?> json) =>
      QueryListChangeLogs(limit: json['limit'] as int?);
  Map<String, Object?> toJson() => {
    'limit': _encode(limit),
    'type': "list_change_logs",
  };
}

final class QueryListScenarios extends Query {
  final Page page;
  const QueryListScenarios({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListScenarios.fromJson(Map<String, Object?> json) =>
      QueryListScenarios(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_scenarios",
  };
}

final class QueryListPlayerProfiles extends Query {
  final Page page;
  const QueryListPlayerProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListPlayerProfiles.fromJson(Map<String, Object?> json) =>
      QueryListPlayerProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_player_profiles",
  };
}

final class QueryCheckScenarioHealth extends Query {
  final Scenario scenario;
  const QueryCheckScenarioHealth({required this.scenario});
  factory QueryCheckScenarioHealth.fromJson(Map<String, Object?> json) =>
      QueryCheckScenarioHealth(
        scenario: Scenario.fromJson(_jsonObject(json['scenario'])),
      );
  Map<String, Object?> toJson() => {
    'scenario': _encode(scenario),
    'type': "check_scenario_health",
  };
}

final class QueryListTrash extends Query {
  const QueryListTrash();
  factory QueryListTrash.fromJson(Map<String, Object?> json) =>
      QueryListTrash();
  Map<String, Object?> toJson() => {'type': "list_trash"};
}

final class QueryDiagnosticsSnapshot extends Query {
  const QueryDiagnosticsSnapshot();
  factory QueryDiagnosticsSnapshot.fromJson(Map<String, Object?> json) =>
      QueryDiagnosticsSnapshot();
  Map<String, Object?> toJson() => {'type': "diagnostics_snapshot"};
}

final class QueryListActiveTasks extends Query {
  const QueryListActiveTasks();
  factory QueryListActiveTasks.fromJson(Map<String, Object?> json) =>
      QueryListActiveTasks();
  Map<String, Object?> toJson() => {'type': "list_active_tasks"};
}

final class QueryListDevLogs extends Query {
  final DevLogCategory? category;
  final DevLogLevel? level;
  final int? limit;
  final String? search;
  final String? traceId;
  const QueryListDevLogs({
    this.category,
    this.level,
    this.limit,
    this.search,
    this.traceId,
  });
  factory QueryListDevLogs.fromJson(Map<String, Object?> json) =>
      QueryListDevLogs(
        category: json['category'] == null
            ? null
            : DevLogCategory.fromJson(json['category'] as String),
        level: json['level'] == null
            ? null
            : DevLogLevel.fromJson(json['level'] as String),
        limit: json['limit'] as int?,
        search: json['search'] as String?,
        traceId: json['traceId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'category': _encode(category),
    'level': _encode(level),
    'limit': _encode(limit),
    'search': _encode(search),
    'traceId': _encode(traceId),
    'type': "list_dev_logs",
  };
}

final class QueryListWebDavProfiles extends Query {
  final Page page;
  const QueryListWebDavProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListWebDavProfiles.fromJson(Map<String, Object?> json) =>
      QueryListWebDavProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_web_dav_profiles",
  };
}

final class QueryListWebDavBackups extends Query {
  final String profileId;
  const QueryListWebDavBackups({required this.profileId});
  factory QueryListWebDavBackups.fromJson(Map<String, Object?> json) =>
      QueryListWebDavBackups(profileId: json['profileId'] as String);
  Map<String, Object?> toJson() => {
    'profileId': _encode(profileId),
    'type': "list_web_dav_backups",
  };
}

final class QueryListAnnotations extends Query {
  final String nodeId;
  const QueryListAnnotations({required this.nodeId});
  factory QueryListAnnotations.fromJson(Map<String, Object?> json) =>
      QueryListAnnotations(nodeId: json['nodeId'] as String);
  Map<String, Object?> toJson() => {
    'nodeId': _encode(nodeId),
    'type': "list_annotations",
  };
}

final class QueryListAnnotationsForNodes extends Query {
  final List<String> nodeIds;
  const QueryListAnnotationsForNodes({required this.nodeIds});
  factory QueryListAnnotationsForNodes.fromJson(Map<String, Object?> json) =>
      QueryListAnnotationsForNodes(
        nodeIds: (json['nodeIds'] as List)
            .map((item) => item as String)
            .toList(growable: false),
      );
  Map<String, Object?> toJson() => {
    'nodeIds': _encode(nodeIds),
    'type': "list_annotations_for_nodes",
  };
}

final class QueryListMediaLibrary extends Query {
  final String? annotationId;
  final bool favoriteOnly;
  final String? keyword;
  final MediaKind? kind;
  final String? nodeId;
  final Page page;
  final String? sessionId;
  const QueryListMediaLibrary({
    this.annotationId,
    this.favoriteOnly = false,
    this.keyword,
    this.kind,
    this.nodeId,
    this.page = const Page(limit: 0, offset: 0),
    this.sessionId,
  });
  factory QueryListMediaLibrary.fromJson(Map<String, Object?> json) =>
      QueryListMediaLibrary(
        annotationId: json['annotationId'] as String?,
        favoriteOnly: json['favoriteOnly'] == null
            ? false
            : json['favoriteOnly'] as bool,
        keyword: json['keyword'] as String?,
        kind: json['kind'] == null
            ? null
            : MediaKind.fromJson(json['kind'] as String),
        nodeId: json['nodeId'] as String?,
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
        sessionId: json['sessionId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'annotationId': _encode(annotationId),
    'favoriteOnly': _encode(favoriteOnly),
    'keyword': _encode(keyword),
    'kind': _encode(kind),
    'nodeId': _encode(nodeId),
    'page': _encode(page),
    'sessionId': _encode(sessionId),
    'type': "list_media_library",
  };
}

final class QueryStorageStats extends Query {
  const QueryStorageStats();
  factory QueryStorageStats.fromJson(Map<String, Object?> json) =>
      QueryStorageStats();
  Map<String, Object?> toJson() => {'type': "storage_stats"};
}

final class QueryListSkills extends Query {
  final Page page;
  const QueryListSkills({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListSkills.fromJson(Map<String, Object?> json) =>
      QueryListSkills(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_skills",
  };
}

final class QueryListSearchProfiles extends Query {
  final Page page;
  const QueryListSearchProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListSearchProfiles.fromJson(Map<String, Object?> json) =>
      QueryListSearchProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_search_profiles",
  };
}

final class QueryListExtensions extends Query {
  final Page page;
  const QueryListExtensions({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListExtensions.fromJson(Map<String, Object?> json) =>
      QueryListExtensions(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_extensions",
  };
}

final class QueryInspectScenarioPackage extends Query {
  final String path;
  const QueryInspectScenarioPackage({required this.path});
  factory QueryInspectScenarioPackage.fromJson(Map<String, Object?> json) =>
      QueryInspectScenarioPackage(path: json['path'] as String);
  Map<String, Object?> toJson() => {
    'path': _encode(path),
    'type': "inspect_scenario_package",
  };
}

final class QueryInspectPluginPackage extends Query {
  final String path;
  const QueryInspectPluginPackage({required this.path});
  factory QueryInspectPluginPackage.fromJson(Map<String, Object?> json) =>
      QueryInspectPluginPackage(path: json['path'] as String);
  Map<String, Object?> toJson() => {
    'path': _encode(path),
    'type': "inspect_plugin_package",
  };
}

final class QueryListPlugins extends Query {
  const QueryListPlugins();
  factory QueryListPlugins.fromJson(Map<String, Object?> json) =>
      QueryListPlugins();
  Map<String, Object?> toJson() => {'type': "list_plugins"};
}

final class QueryListLifecycleHooks extends Query {
  final Page page;
  const QueryListLifecycleHooks({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListLifecycleHooks.fromJson(Map<String, Object?> json) =>
      QueryListLifecycleHooks(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_lifecycle_hooks",
  };
}

final class QueryListMcpServers extends Query {
  final Page page;
  const QueryListMcpServers({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListMcpServers.fromJson(Map<String, Object?> json) =>
      QueryListMcpServers(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_mcp_servers",
  };
}

final class QueryStageState extends Query {
  final String sessionId;
  const QueryStageState({required this.sessionId});
  factory QueryStageState.fromJson(Map<String, Object?> json) =>
      QueryStageState(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "stage_state",
  };
}

final class QueryStarMap extends Query {
  final int? maxDepth;
  final Perspective perspective;
  final String sessionId;
  final String? viewerEntityId;
  const QueryStarMap({
    this.maxDepth,
    this.perspective = Perspective.player,
    required this.sessionId,
    this.viewerEntityId,
  });
  factory QueryStarMap.fromJson(Map<String, Object?> json) => QueryStarMap(
    maxDepth: json['maxDepth'] as int?,
    perspective: json['perspective'] == null
        ? Perspective.player
        : Perspective.fromJson(json['perspective'] as String),
    sessionId: json['sessionId'] as String,
    viewerEntityId: json['viewerEntityId'] as String?,
  );
  Map<String, Object?> toJson() => {
    'maxDepth': _encode(maxDepth),
    'perspective': _encode(perspective),
    'sessionId': _encode(sessionId),
    'type': "star_map",
    'viewerEntityId': _encode(viewerEntityId),
  };
}

final class QueryExportCognition extends Query {
  final Perspective perspective;
  final String sessionId;
  const QueryExportCognition({
    required this.perspective,
    required this.sessionId,
  });
  factory QueryExportCognition.fromJson(Map<String, Object?> json) =>
      QueryExportCognition(
        perspective: Perspective.fromJson(json['perspective'] as String),
        sessionId: json['sessionId'] as String,
      );
  Map<String, Object?> toJson() => {
    'perspective': _encode(perspective),
    'sessionId': _encode(sessionId),
    'type': "export_cognition",
  };
}

final class QueryRecallXRay extends Query {
  final Perspective perspective;
  final String? profileId;
  final String sessionId;
  final String text;
  const QueryRecallXRay({
    this.perspective = Perspective.player,
    this.profileId,
    required this.sessionId,
    this.text = "",
  });
  factory QueryRecallXRay.fromJson(Map<String, Object?> json) =>
      QueryRecallXRay(
        perspective: json['perspective'] == null
            ? Perspective.player
            : Perspective.fromJson(json['perspective'] as String),
        profileId: json['profileId'] as String?,
        sessionId: json['sessionId'] as String,
        text: json['text'] == null ? "" : json['text'] as String,
      );
  Map<String, Object?> toJson() => {
    'perspective': _encode(perspective),
    'profileId': _encode(profileId),
    'sessionId': _encode(sessionId),
    'text': _encode(text),
    'type': "recall_x_ray",
  };
}

final class QueryStatus extends Query {
  const QueryStatus();
  factory QueryStatus.fromJson(Map<String, Object?> json) => QueryStatus();
  Map<String, Object?> toJson() => {'type': "status"};
}

final class QueryGetResource extends Query {
  final String id;
  final ResourceKind kind;
  const QueryGetResource({required this.id, required this.kind});
  factory QueryGetResource.fromJson(Map<String, Object?> json) =>
      QueryGetResource(
        id: json['id'] as String,
        kind: ResourceKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'type': "get_resource",
  };
}

final class QueryListCharacters extends Query {
  final Page page;
  const QueryListCharacters({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListCharacters.fromJson(Map<String, Object?> json) =>
      QueryListCharacters(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_characters",
  };
}

final class QueryListWorlds extends Query {
  final Page page;
  const QueryListWorlds({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListWorlds.fromJson(Map<String, Object?> json) =>
      QueryListWorlds(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_worlds",
  };
}

final class QueryGetStyleCatalog extends Query {
  const QueryGetStyleCatalog();
  factory QueryGetStyleCatalog.fromJson(Map<String, Object?> json) =>
      QueryGetStyleCatalog();
  Map<String, Object?> toJson() => {'type': "get_style_catalog"};
}

final class QueryListNarrativeStyles extends Query {
  final Page page;
  const QueryListNarrativeStyles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListNarrativeStyles.fromJson(Map<String, Object?> json) =>
      QueryListNarrativeStyles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_narrative_styles",
  };
}

final class QueryListLlmProfiles extends Query {
  final Page page;
  const QueryListLlmProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListLlmProfiles.fromJson(Map<String, Object?> json) =>
      QueryListLlmProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_llm_profiles",
  };
}

final class QueryGetMediaSettings extends Query {
  const QueryGetMediaSettings();
  factory QueryGetMediaSettings.fromJson(Map<String, Object?> json) =>
      QueryGetMediaSettings();
  Map<String, Object?> toJson() => {'type': "get_media_settings"};
}

final class QueryListImageConnections extends Query {
  final Page page;
  const QueryListImageConnections({
    this.page = const Page(limit: 0, offset: 0),
  });
  factory QueryListImageConnections.fromJson(Map<String, Object?> json) =>
      QueryListImageConnections(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_image_connections",
  };
}

final class QueryListImagePromptPresets extends Query {
  final Page page;
  const QueryListImagePromptPresets({
    this.page = const Page(limit: 0, offset: 0),
  });
  factory QueryListImagePromptPresets.fromJson(Map<String, Object?> json) =>
      QueryListImagePromptPresets(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_image_prompt_presets",
  };
}

final class QueryListImageProfiles extends Query {
  final Page page;
  const QueryListImageProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListImageProfiles.fromJson(Map<String, Object?> json) =>
      QueryListImageProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_image_profiles",
  };
}

final class QueryListImageStylePresets extends Query {
  final Page page;
  const QueryListImageStylePresets({
    this.page = const Page(limit: 0, offset: 0),
  });
  factory QueryListImageStylePresets.fromJson(Map<String, Object?> json) =>
      QueryListImageStylePresets(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_image_style_presets",
  };
}

final class QueryListTtsProfiles extends Query {
  final Page page;
  const QueryListTtsProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListTtsProfiles.fromJson(Map<String, Object?> json) =>
      QueryListTtsProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_tts_profiles",
  };
}

final class QueryListSttProfiles extends Query {
  final Page page;
  const QueryListSttProfiles({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListSttProfiles.fromJson(Map<String, Object?> json) =>
      QueryListSttProfiles(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_stt_profiles",
  };
}

final class QueryRecallSettings extends Query {
  const QueryRecallSettings();
  factory QueryRecallSettings.fromJson(Map<String, Object?> json) =>
      QueryRecallSettings();
  Map<String, Object?> toJson() => {'type': "recall_settings"};
}

final class QueryAppSettings extends Query {
  const QueryAppSettings();
  factory QueryAppSettings.fromJson(Map<String, Object?> json) =>
      QueryAppSettings();
  Map<String, Object?> toJson() => {'type': "app_settings"};
}

final class QueryListSessions extends Query {
  final Page page;
  const QueryListSessions({this.page = const Page(limit: 0, offset: 0)});
  factory QueryListSessions.fromJson(Map<String, Object?> json) =>
      QueryListSessions(
        page: json['page'] == null
            ? const Page(limit: 0, offset: 0)
            : Page.fromJson(_jsonObject(json['page'])),
      );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'type': "list_sessions",
  };
}

final class QueryGetSession extends Query {
  final String sessionId;
  const QueryGetSession({required this.sessionId});
  factory QueryGetSession.fromJson(Map<String, Object?> json) =>
      QueryGetSession(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "get_session",
  };
}

final class QueryStory extends Query {
  final Page page;
  final String sessionId;
  const QueryStory({
    this.page = const Page(limit: 0, offset: 0),
    required this.sessionId,
  });
  factory QueryStory.fromJson(Map<String, Object?> json) => QueryStory(
    page: json['page'] == null
        ? const Page(limit: 0, offset: 0)
        : Page.fromJson(_jsonObject(json['page'])),
    sessionId: json['sessionId'] as String,
  );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'sessionId': _encode(sessionId),
    'type': "story",
  };
}

final class QueryListReplyVariants extends Query {
  final String sessionId;
  const QueryListReplyVariants({required this.sessionId});
  factory QueryListReplyVariants.fromJson(Map<String, Object?> json) =>
      QueryListReplyVariants(sessionId: json['sessionId'] as String);
  Map<String, Object?> toJson() => {
    'sessionId': _encode(sessionId),
    'type': "list_reply_variants",
  };
}

final class QueryRefs extends Query {
  final RefKind? kind;
  final Page page;
  final String sessionId;
  const QueryRefs({
    this.kind,
    this.page = const Page(limit: 0, offset: 0),
    required this.sessionId,
  });
  factory QueryRefs.fromJson(Map<String, Object?> json) => QueryRefs(
    kind: json['kind'] == null
        ? null
        : RefKind.fromJson(json['kind'] as String),
    page: json['page'] == null
        ? const Page(limit: 0, offset: 0)
        : Page.fromJson(_jsonObject(json['page'])),
    sessionId: json['sessionId'] as String,
  );
  Map<String, Object?> toJson() => {
    'kind': _encode(kind),
    'page': _encode(page),
    'sessionId': _encode(sessionId),
    'type': "refs",
  };
}

final class QueryEvents extends Query {
  final int after;
  final int limit;
  final int waitMs;
  const QueryEvents({this.after = 0, this.limit = 0, this.waitMs = 0});
  factory QueryEvents.fromJson(Map<String, Object?> json) => QueryEvents(
    after: json['after'] == null ? 0 : json['after'] as int,
    limit: json['limit'] == null ? 0 : json['limit'] as int,
    waitMs: json['waitMs'] == null ? 0 : json['waitMs'] as int,
  );
  Map<String, Object?> toJson() => {
    'after': _encode(after),
    'limit': _encode(limit),
    'type': "events",
    'waitMs': _encode(waitMs),
  };
}

final class QueryAssetInfo extends Query {
  final String assetId;
  const QueryAssetInfo({required this.assetId});
  factory QueryAssetInfo.fromJson(Map<String, Object?> json) =>
      QueryAssetInfo(assetId: json['assetId'] as String);
  Map<String, Object?> toJson() => {
    'assetId': _encode(assetId),
    'type': "asset_info",
  };
}

final class QueryRemoteMediaCacheStats extends Query {
  const QueryRemoteMediaCacheStats();
  factory QueryRemoteMediaCacheStats.fromJson(Map<String, Object?> json) =>
      QueryRemoteMediaCacheStats();
  Map<String, Object?> toJson() => {'type': "remote_media_cache_stats"};
}

final class QueryExportResource extends Query {
  final String id;
  final ResourceKind kind;
  const QueryExportResource({required this.id, required this.kind});
  factory QueryExportResource.fromJson(Map<String, Object?> json) =>
      QueryExportResource(
        id: json['id'] as String,
        kind: ResourceKind.fromJson(json['kind'] as String),
      );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'type': "export_resource",
  };
}

final class QuerySearch extends Query {
  final Page page;
  final String text;
  const QuerySearch({
    this.page = const Page(limit: 0, offset: 0),
    required this.text,
  });
  factory QuerySearch.fromJson(Map<String, Object?> json) => QuerySearch(
    page: json['page'] == null
        ? const Page(limit: 0, offset: 0)
        : Page.fromJson(_jsonObject(json['page'])),
    text: json['text'] as String,
  );
  Map<String, Object?> toJson() => {
    'page': _encode(page),
    'text': _encode(text),
    'type': "search",
  };
}

enum QuickActionKind {
  openPanel('open_panel'),
  fillDraft('fill_draft'),
  sendAction('send_action'),
  runAction('run_action');

  const QuickActionKind(this.value);
  final String value;
  String toJson() => value;
  static QuickActionKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown QuickActionKind: $value'),
  );
}

final class QuickActionResult {
  final String? fillDraft;
  final String? notice;
  final bool openPanel;
  final String? sendAction;
  const QuickActionResult({
    this.fillDraft,
    this.notice,
    this.openPanel = false,
    this.sendAction,
  });
  factory QuickActionResult.fromJson(Map<String, Object?> json) =>
      QuickActionResult(
        fillDraft: json['fillDraft'] as String?,
        notice: json['notice'] as String?,
        openPanel: json['openPanel'] == null
            ? false
            : json['openPanel'] as bool,
        sendAction: json['sendAction'] as String?,
      );
  Map<String, Object?> toJson() => {
    'fillDraft': _encode(fillDraft),
    'notice': _encode(notice),
    'openPanel': _encode(openPanel),
    'sendAction': _encode(sendAction),
  };
}

final class QuickPhrase {
  final String id;
  final String label;
  final String text;
  const QuickPhrase({this.id = "", this.label = "", this.text = ""});
  factory QuickPhrase.fromJson(Map<String, Object?> json) => QuickPhrase(
    id: json['id'] == null ? "" : json['id'] as String,
    label: json['label'] == null ? "" : json['label'] as String,
    text: json['text'] == null ? "" : json['text'] as String,
  );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'label': _encode(label),
    'text': _encode(text),
  };
}

enum ReasoningEffort {
  none('none'),
  low('low'),
  medium('medium'),
  high('high'),
  xhigh('xhigh');

  const ReasoningEffort(this.value);
  final String value;
  String toJson() => value;
  static ReasoningEffort fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ReasoningEffort: $value'),
  );
}

final class RecallItem {
  final int depth;
  final String id;
  final bool included;
  final String kind;
  final String reason;
  final num score;
  final List<String> sources;
  final String text;
  const RecallItem({
    this.depth = 0,
    this.id = "",
    this.included = false,
    this.kind = "",
    this.reason = "",
    this.score = 0.0,
    this.sources = const [],
    this.text = "",
  });
  factory RecallItem.fromJson(Map<String, Object?> json) => RecallItem(
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    included: json['included'] == null ? false : json['included'] as bool,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    reason: json['reason'] == null ? "" : json['reason'] as String,
    score: json['score'] == null ? 0.0 : json['score'] as num,
    sources: json['sources'] == null
        ? const []
        : (json['sources'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    text: json['text'] == null ? "" : json['text'] as String,
  );
  Map<String, Object?> toJson() => {
    'depth': _encode(depth),
    'id': _encode(id),
    'included': _encode(included),
    'kind': _encode(kind),
    'reason': _encode(reason),
    'score': _encode(score),
    'sources': _encode(sources),
    'text': _encode(text),
  };
}

final class RecallSettings {
  final bool enableEmbedding;
  final bool enableRerank;
  const RecallSettings({
    this.enableEmbedding = false,
    this.enableRerank = false,
  });
  factory RecallSettings.fromJson(Map<String, Object?> json) => RecallSettings(
    enableEmbedding: json['enableEmbedding'] == null
        ? false
        : json['enableEmbedding'] as bool,
    enableRerank: json['enableRerank'] == null
        ? false
        : json['enableRerank'] as bool,
  );
  Map<String, Object?> toJson() => {
    'enableEmbedding': _encode(enableEmbedding),
    'enableRerank': _encode(enableRerank),
  };
}

final class RecallXRay {
  final List<String> bridgeNodeIds;
  final int budget;
  final List<RecallItem> items;
  final int memoryBudget;
  final int memoryUsed;
  final String mode;
  final Perspective perspective;
  final String query;
  final List<String> selectedEdgeIds;
  final List<String> sentNodeIds;
  final int used;
  const RecallXRay({
    this.bridgeNodeIds = const [],
    this.budget = 0,
    this.items = const [],
    this.memoryBudget = 0,
    this.memoryUsed = 0,
    this.mode = "",
    this.perspective = Perspective.player,
    this.query = "",
    this.selectedEdgeIds = const [],
    this.sentNodeIds = const [],
    this.used = 0,
  });
  factory RecallXRay.fromJson(Map<String, Object?> json) => RecallXRay(
    bridgeNodeIds: json['bridgeNodeIds'] == null
        ? const []
        : (json['bridgeNodeIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    budget: json['budget'] == null ? 0 : json['budget'] as int,
    items: json['items'] == null
        ? const []
        : (json['items'] as List)
              .map((item) => RecallItem.fromJson(_jsonObject(item)))
              .toList(growable: false),
    memoryBudget: json['memoryBudget'] == null
        ? 0
        : json['memoryBudget'] as int,
    memoryUsed: json['memoryUsed'] == null ? 0 : json['memoryUsed'] as int,
    mode: json['mode'] == null ? "" : json['mode'] as String,
    perspective: json['perspective'] == null
        ? Perspective.player
        : Perspective.fromJson(json['perspective'] as String),
    query: json['query'] == null ? "" : json['query'] as String,
    selectedEdgeIds: json['selectedEdgeIds'] == null
        ? const []
        : (json['selectedEdgeIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    sentNodeIds: json['sentNodeIds'] == null
        ? const []
        : (json['sentNodeIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    used: json['used'] == null ? 0 : json['used'] as int,
  );
  Map<String, Object?> toJson() => {
    'bridgeNodeIds': _encode(bridgeNodeIds),
    'budget': _encode(budget),
    'items': _encode(items),
    'memoryBudget': _encode(memoryBudget),
    'memoryUsed': _encode(memoryUsed),
    'mode': _encode(mode),
    'perspective': _encode(perspective),
    'query': _encode(query),
    'selectedEdgeIds': _encode(selectedEdgeIds),
    'sentNodeIds': _encode(sentNodeIds),
    'used': _encode(used),
  };
}

enum RefKind {
  branch('branch'),
  bookmark('bookmark');

  const RefKind(this.value);
  final String value;
  String toJson() => value;
  static RefKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown RefKind: $value'),
  );
}

final class RemoteMediaCacheStats {
  final int fileCount;
  final int totalBytes;
  const RemoteMediaCacheStats({
    required this.fileCount,
    required this.totalBytes,
  });
  factory RemoteMediaCacheStats.fromJson(Map<String, Object?> json) =>
      RemoteMediaCacheStats(
        fileCount: json['fileCount'] as int,
        totalBytes: json['totalBytes'] as int,
      );
  Map<String, Object?> toJson() => {
    'fileCount': _encode(fileCount),
    'totalBytes': _encode(totalBytes),
  };
}

enum RenderMode {
  single('single'),
  naiMultiPanel('nai_multi_panel');

  const RenderMode(this.value);
  final String value;
  String toJson() => value;
  static RenderMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown RenderMode: $value'),
  );
}

final class ReplyVariant {
  final String commitId;
  final int createdAt;
  final FinishReason? finishReason;
  final String? modelName;
  final String nodeId;
  final String preview;
  const ReplyVariant({
    required this.commitId,
    required this.createdAt,
    this.finishReason,
    this.modelName,
    required this.nodeId,
    required this.preview,
  });
  factory ReplyVariant.fromJson(Map<String, Object?> json) => ReplyVariant(
    commitId: json['commitId'] as String,
    createdAt: json['createdAt'] as int,
    finishReason: json['finishReason'] == null
        ? null
        : FinishReason.fromJson(json['finishReason'] as String),
    modelName: json['modelName'] as String?,
    nodeId: json['nodeId'] as String,
    preview: json['preview'] as String,
  );
  Map<String, Object?> toJson() => {
    'commitId': _encode(commitId),
    'createdAt': _encode(createdAt),
    'finishReason': _encode(finishReason),
    'modelName': _encode(modelName),
    'nodeId': _encode(nodeId),
    'preview': _encode(preview),
  };
}

final class ReplyVariants {
  final int activeIndex;
  final String? activeNodeId;
  final String? parentCommitId;
  final List<ReplyVariant> variants;
  const ReplyVariants({
    required this.activeIndex,
    this.activeNodeId,
    this.parentCommitId,
    required this.variants,
  });
  factory ReplyVariants.fromJson(Map<String, Object?> json) => ReplyVariants(
    activeIndex: json['activeIndex'] as int,
    activeNodeId: json['activeNodeId'] as String?,
    parentCommitId: json['parentCommitId'] as String?,
    variants: (json['variants'] as List)
        .map((item) => ReplyVariant.fromJson(_jsonObject(item)))
        .toList(growable: false),
  );
  Map<String, Object?> toJson() => {
    'activeIndex': _encode(activeIndex),
    'activeNodeId': _encode(activeNodeId),
    'parentCommitId': _encode(parentCommitId),
    'variants': _encode(variants),
  };
}

sealed class Request {
  const Request();
  Map<String, Object?> toJson();
  factory Request.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'command' => RequestCommand.fromJson(json),
    'query' => RequestQuery.fromJson(json),
    _ => throw FormatException('Unknown Request type'),
  };
}

final class RequestCommand extends Request {
  final Command command;
  const RequestCommand({required this.command});
  factory RequestCommand.fromJson(Map<String, Object?> json) =>
      RequestCommand(command: Command.fromJson(_jsonObject(json['command'])));
  Map<String, Object?> toJson() => {
    'command': _encode(command),
    'type': "command",
  };
}

final class RequestQuery extends Request {
  final Query query;
  const RequestQuery({required this.query});
  factory RequestQuery.fromJson(Map<String, Object?> json) =>
      RequestQuery(query: Query.fromJson(_jsonObject(json['query'])));
  Map<String, Object?> toJson() => {'query': _encode(query), 'type': "query"};
}

final class RequestUrlResponse {
  final String body;
  final String encoding;
  final Map<String, String> headers;
  final int status;
  const RequestUrlResponse({
    required this.body,
    required this.encoding,
    required this.headers,
    required this.status,
  });
  factory RequestUrlResponse.fromJson(Map<String, Object?> json) =>
      RequestUrlResponse(
        body: json['body'] as String,
        encoding: json['encoding'] as String,
        headers: (json['headers'] as Map).map(
          (key, item) => MapEntry(key as String, item as String),
        ),
        status: json['status'] as int,
      );
  Map<String, Object?> toJson() => {
    'body': _encode(body),
    'encoding': _encode(encoding),
    'headers': _encode(headers),
    'status': _encode(status),
  };
}

final class ResolvedRemoteMedia {
  final int byteLength;
  final String cachePath;
  final bool fromCache;
  final String mimeType;
  const ResolvedRemoteMedia({
    required this.byteLength,
    required this.cachePath,
    required this.fromCache,
    required this.mimeType,
  });
  factory ResolvedRemoteMedia.fromJson(Map<String, Object?> json) =>
      ResolvedRemoteMedia(
        byteLength: json['byteLength'] as int,
        cachePath: json['cachePath'] as String,
        fromCache: json['fromCache'] as bool,
        mimeType: json['mimeType'] as String,
      );
  Map<String, Object?> toJson() => {
    'byteLength': _encode(byteLength),
    'cachePath': _encode(cachePath),
    'fromCache': _encode(fromCache),
    'mimeType': _encode(mimeType),
  };
}

enum ResourceKind {
  settings('settings'),
  scenario('scenario'),
  playerProfile('player_profile'),
  webDav('web_dav'),
  skill('skill'),
  searchProfile('search_profile'),
  mcpServer('mcp_server'),
  plugin('plugin'),
  extensionPack('extension_pack'),
  lifecycleHook('lifecycle_hook'),
  character('character'),
  world('world'),
  narrativeStyle('narrative_style'),
  llmProfile('llm_profile'),
  imageConnection('image_connection'),
  imagePromptPreset('image_prompt_preset'),
  imageProfile('image_profile'),
  imageStylePreset('image_style_preset'),
  ttsProfile('tts_profile'),
  sttProfile('stt_profile');

  const ResourceKind(this.value);
  final String value;
  String toJson() => value;
  static ResourceKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ResourceKind: $value'),
  );
}

final class Scenario {
  final String author;
  final bool autoExtractMemory;
  final List<Character> cast;
  final String? coverAssetId;
  final int createdAt;
  final List<ScenarioDataAsset> dataAssets;
  final ScenarioPlayerPreset? defaultPlayerPreset;
  final int? deletedAt;
  final List<DirectorNote> directorNotes;
  final bool enableAgentTools;
  final bool enableDirector;
  final EpistemicMode epistemicMode;
  final String? group;
  final String id;
  final String? leadCharacterId;
  final List<String> mediaOrigins;
  final List<String> openings;
  final List<ScenarioScript> scripts;
  final List<Skill> skills;
  final StageMode stageMode;
  final NarrativeStyle? style;
  final String summary;
  final List<String> tags;
  final String title;
  final List<TrackerDef> trackers;
  final List<ScenarioUiAsset> uiAssets;
  final String? uiBundleAssetId;
  final int updatedAt;
  final String version;
  final String workId;
  final World? world;
  const Scenario({
    this.author = "",
    this.autoExtractMemory = false,
    this.cast = const [],
    this.coverAssetId,
    this.createdAt = 0,
    this.dataAssets = const [],
    this.defaultPlayerPreset,
    this.deletedAt,
    this.directorNotes = const [],
    this.enableAgentTools = false,
    this.enableDirector = false,
    this.epistemicMode = EpistemicMode.strict,
    this.group,
    this.id = "",
    this.leadCharacterId,
    this.mediaOrigins = const [],
    this.openings = const [],
    this.scripts = const [],
    this.skills = const [],
    this.stageMode = StageMode.inline,
    this.style,
    this.summary = "",
    this.tags = const [],
    this.title = "",
    this.trackers = const [],
    this.uiAssets = const [],
    this.uiBundleAssetId,
    this.updatedAt = 0,
    this.version = "1.0.0",
    this.workId = "",
    this.world,
  });
  factory Scenario.fromJson(Map<String, Object?> json) => Scenario(
    author: json['author'] == null ? "" : json['author'] as String,
    autoExtractMemory: json['autoExtractMemory'] == null
        ? false
        : json['autoExtractMemory'] as bool,
    cast: json['cast'] == null
        ? const []
        : (json['cast'] as List)
              .map((item) => Character.fromJson(_jsonObject(item)))
              .toList(growable: false),
    coverAssetId: json['coverAssetId'] as String?,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    dataAssets: json['dataAssets'] == null
        ? const []
        : (json['dataAssets'] as List)
              .map((item) => ScenarioDataAsset.fromJson(_jsonObject(item)))
              .toList(growable: false),
    defaultPlayerPreset: json['defaultPlayerPreset'] == null
        ? null
        : ScenarioPlayerPreset.fromJson(
            _jsonObject(json['defaultPlayerPreset']),
          ),
    deletedAt: json['deletedAt'] as int?,
    directorNotes: json['directorNotes'] == null
        ? const []
        : (json['directorNotes'] as List)
              .map((item) => DirectorNote.fromJson(_jsonObject(item)))
              .toList(growable: false),
    enableAgentTools: json['enableAgentTools'] == null
        ? false
        : json['enableAgentTools'] as bool,
    enableDirector: json['enableDirector'] == null
        ? false
        : json['enableDirector'] as bool,
    epistemicMode: json['epistemicMode'] == null
        ? EpistemicMode.strict
        : EpistemicMode.fromJson(json['epistemicMode'] as String),
    group: json['group'] as String?,
    id: json['id'] == null ? "" : json['id'] as String,
    leadCharacterId: json['leadCharacterId'] as String?,
    mediaOrigins: json['mediaOrigins'] == null
        ? const []
        : (json['mediaOrigins'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    openings: json['openings'] == null
        ? const []
        : (json['openings'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    scripts: json['scripts'] == null
        ? const []
        : (json['scripts'] as List)
              .map((item) => ScenarioScript.fromJson(_jsonObject(item)))
              .toList(growable: false),
    skills: json['skills'] == null
        ? const []
        : (json['skills'] as List)
              .map((item) => Skill.fromJson(_jsonObject(item)))
              .toList(growable: false),
    stageMode: json['stageMode'] == null
        ? StageMode.inline
        : StageMode.fromJson(json['stageMode'] as String),
    style: json['style'] == null
        ? null
        : NarrativeStyle.fromJson(_jsonObject(json['style'])),
    summary: json['summary'] == null ? "" : json['summary'] as String,
    tags: json['tags'] == null
        ? const []
        : (json['tags'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    title: json['title'] == null ? "" : json['title'] as String,
    trackers: json['trackers'] == null
        ? const []
        : (json['trackers'] as List)
              .map((item) => TrackerDef.fromJson(_jsonObject(item)))
              .toList(growable: false),
    uiAssets: json['uiAssets'] == null
        ? const []
        : (json['uiAssets'] as List)
              .map((item) => ScenarioUiAsset.fromJson(_jsonObject(item)))
              .toList(growable: false),
    uiBundleAssetId: json['uiBundleAssetId'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    version: json['version'] == null ? "1.0.0" : json['version'] as String,
    workId: json['workId'] == null ? "" : json['workId'] as String,
    world: json['world'] == null
        ? null
        : World.fromJson(_jsonObject(json['world'])),
  );
  Map<String, Object?> toJson() => {
    'author': _encode(author),
    'autoExtractMemory': _encode(autoExtractMemory),
    'cast': _encode(cast),
    'coverAssetId': _encode(coverAssetId),
    'createdAt': _encode(createdAt),
    'dataAssets': _encode(dataAssets),
    'defaultPlayerPreset': _encode(defaultPlayerPreset),
    'deletedAt': _encode(deletedAt),
    'directorNotes': _encode(directorNotes),
    'enableAgentTools': _encode(enableAgentTools),
    'enableDirector': _encode(enableDirector),
    'epistemicMode': _encode(epistemicMode),
    'group': _encode(group),
    'id': _encode(id),
    'leadCharacterId': _encode(leadCharacterId),
    'mediaOrigins': _encode(mediaOrigins),
    'openings': _encode(openings),
    'scripts': _encode(scripts),
    'skills': _encode(skills),
    'stageMode': _encode(stageMode),
    'style': _encode(style),
    'summary': _encode(summary),
    'tags': _encode(tags),
    'title': _encode(title),
    'trackers': _encode(trackers),
    'uiAssets': _encode(uiAssets),
    'uiBundleAssetId': _encode(uiBundleAssetId),
    'updatedAt': _encode(updatedAt),
    'version': _encode(version),
    'workId': _encode(workId),
    'world': _encode(world),
  };
}

final class ScenarioDataAsset {
  final String dataAssetId;
  final String name;
  const ScenarioDataAsset({this.dataAssetId = "", required this.name});
  factory ScenarioDataAsset.fromJson(Map<String, Object?> json) =>
      ScenarioDataAsset(
        dataAssetId: json['dataAssetId'] == null
            ? ""
            : json['dataAssetId'] as String,
        name: json['name'] as String,
      );
  Map<String, Object?> toJson() => {
    'dataAssetId': _encode(dataAssetId),
    'name': _encode(name),
  };
}

final class ScenarioDraftResult {
  final List<String> changedFields;
  final Scenario scenario;
  final String summary;
  const ScenarioDraftResult({
    this.changedFields = const [],
    this.scenario = const Scenario(
      author: "",
      autoExtractMemory: false,
      cast: const [],
      coverAssetId: null,
      createdAt: 0,
      dataAssets: const [],
      defaultPlayerPreset: null,
      deletedAt: null,
      directorNotes: const [],
      enableAgentTools: false,
      enableDirector: false,
      epistemicMode: EpistemicMode.strict,
      group: null,
      id: "",
      leadCharacterId: null,
      mediaOrigins: const [],
      openings: const [],
      scripts: const [],
      skills: const [],
      stageMode: StageMode.inline,
      style: null,
      summary: "",
      tags: const [],
      title: "",
      trackers: const [],
      uiAssets: const [],
      uiBundleAssetId: null,
      updatedAt: 0,
      version: "1.0.0",
      workId: "",
      world: null,
    ),
    this.summary = "",
  });
  factory ScenarioDraftResult.fromJson(Map<String, Object?> json) =>
      ScenarioDraftResult(
        changedFields: json['changedFields'] == null
            ? const []
            : (json['changedFields'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        scenario: json['scenario'] == null
            ? const Scenario(
                author: "",
                autoExtractMemory: false,
                cast: const [],
                coverAssetId: null,
                createdAt: 0,
                dataAssets: const [],
                defaultPlayerPreset: null,
                deletedAt: null,
                directorNotes: const [],
                enableAgentTools: false,
                enableDirector: false,
                epistemicMode: EpistemicMode.strict,
                group: null,
                id: "",
                leadCharacterId: null,
                mediaOrigins: const [],
                openings: const [],
                scripts: const [],
                skills: const [],
                stageMode: StageMode.inline,
                style: null,
                summary: "",
                tags: const [],
                title: "",
                trackers: const [],
                uiAssets: const [],
                uiBundleAssetId: null,
                updatedAt: 0,
                version: "1.0.0",
                workId: "",
                world: null,
              )
            : Scenario.fromJson(_jsonObject(json['scenario'])),
        summary: json['summary'] == null ? "" : json['summary'] as String,
      );
  Map<String, Object?> toJson() => {
    'changedFields': _encode(changedFields),
    'scenario': _encode(scenario),
    'summary': _encode(summary),
  };
}

final class ScenarioHealthIssue {
  final String message;
  final String path;
  final String severity;
  const ScenarioHealthIssue({
    this.message = "",
    this.path = "",
    this.severity = "",
  });
  factory ScenarioHealthIssue.fromJson(Map<String, Object?> json) =>
      ScenarioHealthIssue(
        message: json['message'] == null ? "" : json['message'] as String,
        path: json['path'] == null ? "" : json['path'] as String,
        severity: json['severity'] == null ? "" : json['severity'] as String,
      );
  Map<String, Object?> toJson() => {
    'message': _encode(message),
    'path': _encode(path),
    'severity': _encode(severity),
  };
}

enum ScenarioImportMode {
  copy('copy'),
  upgrade('upgrade');

  const ScenarioImportMode(this.value);
  final String value;
  String toJson() => value;
  static ScenarioImportMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ScenarioImportMode: $value'),
  );
}

final class ScenarioPackageMatch {
  final String scenarioId;
  final String title;
  final int updatedAt;
  final String version;
  const ScenarioPackageMatch({
    this.scenarioId = "",
    this.title = "",
    this.updatedAt = 0,
    this.version = "",
  });
  factory ScenarioPackageMatch.fromJson(Map<String, Object?> json) =>
      ScenarioPackageMatch(
        scenarioId: json['scenarioId'] == null
            ? ""
            : json['scenarioId'] as String,
        title: json['title'] == null ? "" : json['title'] as String,
        updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
        version: json['version'] == null ? "" : json['version'] as String,
      );
  Map<String, Object?> toJson() => {
    'scenarioId': _encode(scenarioId),
    'title': _encode(title),
    'updatedAt': _encode(updatedAt),
    'version': _encode(version),
  };
}

final class ScenarioPackagePreview {
  final int assetCount;
  final int dataAssetCount;
  final List<ScenarioPackageMatch> existingMatches;
  final String? existingScenarioId;
  final String? existingTitle;
  final String? existingVersion;
  final bool hasScripts;
  final bool hasUi;
  final List<String> mediaOrigins;
  final int scriptCount;
  final String summary;
  final String title;
  final int totalAssetBytes;
  final String version;
  final String workId;
  const ScenarioPackagePreview({
    this.assetCount = 0,
    this.dataAssetCount = 0,
    this.existingMatches = const [],
    this.existingScenarioId,
    this.existingTitle,
    this.existingVersion,
    this.hasScripts = false,
    this.hasUi = false,
    this.mediaOrigins = const [],
    this.scriptCount = 0,
    this.summary = "",
    this.title = "",
    this.totalAssetBytes = 0,
    this.version = "",
    this.workId = "",
  });
  factory ScenarioPackagePreview.fromJson(
    Map<String, Object?> json,
  ) => ScenarioPackagePreview(
    assetCount: json['assetCount'] == null ? 0 : json['assetCount'] as int,
    dataAssetCount: json['dataAssetCount'] == null
        ? 0
        : json['dataAssetCount'] as int,
    existingMatches: json['existingMatches'] == null
        ? const []
        : (json['existingMatches'] as List)
              .map((item) => ScenarioPackageMatch.fromJson(_jsonObject(item)))
              .toList(growable: false),
    existingScenarioId: json['existingScenarioId'] as String?,
    existingTitle: json['existingTitle'] as String?,
    existingVersion: json['existingVersion'] as String?,
    hasScripts: json['hasScripts'] == null ? false : json['hasScripts'] as bool,
    hasUi: json['hasUi'] == null ? false : json['hasUi'] as bool,
    mediaOrigins: json['mediaOrigins'] == null
        ? const []
        : (json['mediaOrigins'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    scriptCount: json['scriptCount'] == null ? 0 : json['scriptCount'] as int,
    summary: json['summary'] == null ? "" : json['summary'] as String,
    title: json['title'] == null ? "" : json['title'] as String,
    totalAssetBytes: json['totalAssetBytes'] == null
        ? 0
        : json['totalAssetBytes'] as int,
    version: json['version'] == null ? "" : json['version'] as String,
    workId: json['workId'] == null ? "" : json['workId'] as String,
  );
  Map<String, Object?> toJson() => {
    'assetCount': _encode(assetCount),
    'dataAssetCount': _encode(dataAssetCount),
    'existingMatches': _encode(existingMatches),
    'existingScenarioId': _encode(existingScenarioId),
    'existingTitle': _encode(existingTitle),
    'existingVersion': _encode(existingVersion),
    'hasScripts': _encode(hasScripts),
    'hasUi': _encode(hasUi),
    'mediaOrigins': _encode(mediaOrigins),
    'scriptCount': _encode(scriptCount),
    'summary': _encode(summary),
    'title': _encode(title),
    'totalAssetBytes': _encode(totalAssetBytes),
    'version': _encode(version),
    'workId': _encode(workId),
  };
}

final class ScenarioPlayerPreset {
  final String appearance;
  final String? avatarAssetId;
  final bool fixed;
  final String name;
  final String note;
  final String? referenceAssetId;
  const ScenarioPlayerPreset({
    this.appearance = "",
    this.avatarAssetId,
    this.fixed = false,
    this.name = "",
    this.note = "",
    this.referenceAssetId,
  });
  factory ScenarioPlayerPreset.fromJson(Map<String, Object?> json) =>
      ScenarioPlayerPreset(
        appearance: json['appearance'] == null
            ? ""
            : json['appearance'] as String,
        avatarAssetId: json['avatarAssetId'] as String?,
        fixed: json['fixed'] == null ? false : json['fixed'] as bool,
        name: json['name'] == null ? "" : json['name'] as String,
        note: json['note'] == null ? "" : json['note'] as String,
        referenceAssetId: json['referenceAssetId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'appearance': _encode(appearance),
    'avatarAssetId': _encode(avatarAssetId),
    'fixed': _encode(fixed),
    'name': _encode(name),
    'note': _encode(note),
    'referenceAssetId': _encode(referenceAssetId),
  };
}

final class ScenarioScript {
  final HookEvent event;
  final String id;
  final String name;
  final int order;
  final String scriptAssetId;
  const ScenarioScript({
    required this.event,
    required this.id,
    required this.name,
    this.order = 0,
    this.scriptAssetId = "",
  });
  factory ScenarioScript.fromJson(Map<String, Object?> json) => ScenarioScript(
    event: HookEvent.fromJson(json['event'] as String),
    id: json['id'] as String,
    name: json['name'] as String,
    order: json['order'] == null ? 0 : json['order'] as int,
    scriptAssetId: json['scriptAssetId'] == null
        ? ""
        : json['scriptAssetId'] as String,
  );
  Map<String, Object?> toJson() => {
    'event': _encode(event),
    'id': _encode(id),
    'name': _encode(name),
    'order': _encode(order),
    'scriptAssetId': _encode(scriptAssetId),
  };
}

final class ScenarioUiAsset {
  final String imageAssetId;
  final String name;
  const ScenarioUiAsset({required this.imageAssetId, required this.name});
  factory ScenarioUiAsset.fromJson(Map<String, Object?> json) =>
      ScenarioUiAsset(
        imageAssetId: json['imageAssetId'] as String,
        name: json['name'] as String,
      );
  Map<String, Object?> toJson() => {
    'imageAssetId': _encode(imageAssetId),
    'name': _encode(name),
  };
}

final class SearchHit {
  final String id;
  final String kind;
  final String? sessionId;
  final String text;
  final String title;
  const SearchHit({
    required this.id,
    required this.kind,
    this.sessionId,
    required this.text,
    required this.title,
  });
  factory SearchHit.fromJson(Map<String, Object?> json) => SearchHit(
    id: json['id'] as String,
    kind: json['kind'] as String,
    sessionId: json['sessionId'] as String?,
    text: json['text'] as String,
    title: json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'kind': _encode(kind),
    'sessionId': _encode(sessionId),
    'text': _encode(text),
    'title': _encode(title),
  };
}

enum SearchKind {
  tavily('tavily'),
  searxng('searxng'),
  serper('serper');

  const SearchKind(this.value);
  final String value;
  String toJson() => value;
  static SearchKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown SearchKind: $value'),
  );
}

final class SearchProfile {
  final String baseUrl;
  final int createdAt;
  final bool enabled;
  final String id;
  final bool isDefault;
  final String name;
  final SearchKind providerKind;
  final String? secretRef;
  final int updatedAt;
  const SearchProfile({
    this.baseUrl = "",
    this.createdAt = 0,
    this.enabled = false,
    this.id = "",
    this.isDefault = false,
    this.name = "",
    this.providerKind = SearchKind.tavily,
    this.secretRef,
    this.updatedAt = 0,
  });
  factory SearchProfile.fromJson(Map<String, Object?> json) => SearchProfile(
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    id: json['id'] == null ? "" : json['id'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    name: json['name'] == null ? "" : json['name'] as String,
    providerKind: json['providerKind'] == null
        ? SearchKind.tavily
        : SearchKind.fromJson(json['providerKind'] as String),
    secretRef: json['secretRef'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'baseUrl': _encode(baseUrl),
    'createdAt': _encode(createdAt),
    'enabled': _encode(enabled),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'name': _encode(name),
    'providerKind': _encode(providerKind),
    'secretRef': _encode(secretRef),
    'updatedAt': _encode(updatedAt),
  };
}

final class Session {
  final String activeBranchRefId;
  final bool autoExtractMemory;
  final bool autoIllustrate;
  final List<AvoidanceAnchor> avoidanceAnchors;
  final int createdAt;
  final int? deletedAt;
  final DirectorMode directorMode;
  final List<DirectorNote> directorNotes;
  final bool directorPreview;
  final bool enableAgentTools;
  final bool enableDirector;
  final EpistemicMode epistemicMode;
  final String id;
  final String playerAppearance;
  final String? playerAvatarAssetId;
  final String? playerCustomAppearance;
  final String? playerCustomName;
  final String? playerCustomNote;
  final String playerName;
  final String playerNote;
  final PlayerOverrideMode playerOverrideMode;
  final String? playerProfileId;
  final ScenarioPlayerPreset? playerProfileSnapshot;
  final String? playerReferenceAssetId;
  final String? protagonistCharacterId;
  final bool sandbox;
  final String? scenarioId;
  final Scenario scenarioSnapshot;
  final String? styleId;
  final NarrativeStyle? styleOverride;
  final String title;
  final int updatedAt;
  const Session({
    this.activeBranchRefId = "",
    this.autoExtractMemory = false,
    this.autoIllustrate = false,
    this.avoidanceAnchors = const [],
    this.createdAt = 0,
    this.deletedAt,
    this.directorMode = DirectorMode.director,
    this.directorNotes = const [],
    this.directorPreview = false,
    this.enableAgentTools = false,
    this.enableDirector = false,
    this.epistemicMode = EpistemicMode.strict,
    this.id = "",
    this.playerAppearance = "",
    this.playerAvatarAssetId,
    this.playerCustomAppearance,
    this.playerCustomName,
    this.playerCustomNote,
    this.playerName = "",
    this.playerNote = "",
    this.playerOverrideMode = PlayerOverrideMode.scenarioPreset,
    this.playerProfileId,
    this.playerProfileSnapshot,
    this.playerReferenceAssetId,
    this.protagonistCharacterId,
    this.sandbox = false,
    this.scenarioId,
    this.scenarioSnapshot = const Scenario(
      author: "",
      autoExtractMemory: false,
      cast: const [],
      coverAssetId: null,
      createdAt: 0,
      dataAssets: const [],
      defaultPlayerPreset: null,
      deletedAt: null,
      directorNotes: const [],
      enableAgentTools: false,
      enableDirector: false,
      epistemicMode: EpistemicMode.strict,
      group: null,
      id: "",
      leadCharacterId: null,
      mediaOrigins: const [],
      openings: const [],
      scripts: const [],
      skills: const [],
      stageMode: StageMode.inline,
      style: null,
      summary: "",
      tags: const [],
      title: "",
      trackers: const [],
      uiAssets: const [],
      uiBundleAssetId: null,
      updatedAt: 0,
      version: "1.0.0",
      workId: "",
      world: null,
    ),
    this.styleId,
    this.styleOverride,
    this.title = "",
    this.updatedAt = 0,
  });
  factory Session.fromJson(Map<String, Object?> json) => Session(
    activeBranchRefId: json['activeBranchRefId'] == null
        ? ""
        : json['activeBranchRefId'] as String,
    autoExtractMemory: json['autoExtractMemory'] == null
        ? false
        : json['autoExtractMemory'] as bool,
    autoIllustrate: json['autoIllustrate'] == null
        ? false
        : json['autoIllustrate'] as bool,
    avoidanceAnchors: json['avoidanceAnchors'] == null
        ? const []
        : (json['avoidanceAnchors'] as List)
              .map((item) => AvoidanceAnchor.fromJson(_jsonObject(item)))
              .toList(growable: false),
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    deletedAt: json['deletedAt'] as int?,
    directorMode: json['directorMode'] == null
        ? DirectorMode.director
        : DirectorMode.fromJson(json['directorMode'] as String),
    directorNotes: json['directorNotes'] == null
        ? const []
        : (json['directorNotes'] as List)
              .map((item) => DirectorNote.fromJson(_jsonObject(item)))
              .toList(growable: false),
    directorPreview: json['directorPreview'] == null
        ? false
        : json['directorPreview'] as bool,
    enableAgentTools: json['enableAgentTools'] == null
        ? false
        : json['enableAgentTools'] as bool,
    enableDirector: json['enableDirector'] == null
        ? false
        : json['enableDirector'] as bool,
    epistemicMode: json['epistemicMode'] == null
        ? EpistemicMode.strict
        : EpistemicMode.fromJson(json['epistemicMode'] as String),
    id: json['id'] == null ? "" : json['id'] as String,
    playerAppearance: json['playerAppearance'] == null
        ? ""
        : json['playerAppearance'] as String,
    playerAvatarAssetId: json['playerAvatarAssetId'] as String?,
    playerCustomAppearance: json['playerCustomAppearance'] as String?,
    playerCustomName: json['playerCustomName'] as String?,
    playerCustomNote: json['playerCustomNote'] as String?,
    playerName: json['playerName'] == null ? "" : json['playerName'] as String,
    playerNote: json['playerNote'] == null ? "" : json['playerNote'] as String,
    playerOverrideMode: json['playerOverrideMode'] == null
        ? PlayerOverrideMode.scenarioPreset
        : PlayerOverrideMode.fromJson(json['playerOverrideMode'] as String),
    playerProfileId: json['playerProfileId'] as String?,
    playerProfileSnapshot: json['playerProfileSnapshot'] == null
        ? null
        : ScenarioPlayerPreset.fromJson(
            _jsonObject(json['playerProfileSnapshot']),
          ),
    playerReferenceAssetId: json['playerReferenceAssetId'] as String?,
    protagonistCharacterId: json['protagonistCharacterId'] as String?,
    sandbox: json['sandbox'] == null ? false : json['sandbox'] as bool,
    scenarioId: json['scenarioId'] as String?,
    scenarioSnapshot: json['scenarioSnapshot'] == null
        ? const Scenario(
            author: "",
            autoExtractMemory: false,
            cast: const [],
            coverAssetId: null,
            createdAt: 0,
            dataAssets: const [],
            defaultPlayerPreset: null,
            deletedAt: null,
            directorNotes: const [],
            enableAgentTools: false,
            enableDirector: false,
            epistemicMode: EpistemicMode.strict,
            group: null,
            id: "",
            leadCharacterId: null,
            mediaOrigins: const [],
            openings: const [],
            scripts: const [],
            skills: const [],
            stageMode: StageMode.inline,
            style: null,
            summary: "",
            tags: const [],
            title: "",
            trackers: const [],
            uiAssets: const [],
            uiBundleAssetId: null,
            updatedAt: 0,
            version: "1.0.0",
            workId: "",
            world: null,
          )
        : Scenario.fromJson(_jsonObject(json['scenarioSnapshot'])),
    styleId: json['styleId'] as String?,
    styleOverride: json['styleOverride'] == null
        ? null
        : NarrativeStyle.fromJson(_jsonObject(json['styleOverride'])),
    title: json['title'] == null ? "" : json['title'] as String,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'activeBranchRefId': _encode(activeBranchRefId),
    'autoExtractMemory': _encode(autoExtractMemory),
    'autoIllustrate': _encode(autoIllustrate),
    'avoidanceAnchors': _encode(avoidanceAnchors),
    'createdAt': _encode(createdAt),
    'deletedAt': _encode(deletedAt),
    'directorMode': _encode(directorMode),
    'directorNotes': _encode(directorNotes),
    'directorPreview': _encode(directorPreview),
    'enableAgentTools': _encode(enableAgentTools),
    'enableDirector': _encode(enableDirector),
    'epistemicMode': _encode(epistemicMode),
    'id': _encode(id),
    'playerAppearance': _encode(playerAppearance),
    'playerAvatarAssetId': _encode(playerAvatarAssetId),
    'playerCustomAppearance': _encode(playerCustomAppearance),
    'playerCustomName': _encode(playerCustomName),
    'playerCustomNote': _encode(playerCustomNote),
    'playerName': _encode(playerName),
    'playerNote': _encode(playerNote),
    'playerOverrideMode': _encode(playerOverrideMode),
    'playerProfileId': _encode(playerProfileId),
    'playerProfileSnapshot': _encode(playerProfileSnapshot),
    'playerReferenceAssetId': _encode(playerReferenceAssetId),
    'protagonistCharacterId': _encode(protagonistCharacterId),
    'sandbox': _encode(sandbox),
    'scenarioId': _encode(scenarioId),
    'scenarioSnapshot': _encode(scenarioSnapshot),
    'styleId': _encode(styleId),
    'styleOverride': _encode(styleOverride),
    'title': _encode(title),
    'updatedAt': _encode(updatedAt),
  };
}

final class SettledTrackerKey {
  final String key;
  final String subjectEntityId;
  const SettledTrackerKey({this.key = "", this.subjectEntityId = ""});
  factory SettledTrackerKey.fromJson(Map<String, Object?> json) =>
      SettledTrackerKey(
        key: json['key'] == null ? "" : json['key'] as String,
        subjectEntityId: json['subjectEntityId'] == null
            ? ""
            : json['subjectEntityId'] as String,
      );
  Map<String, Object?> toJson() => {
    'key': _encode(key),
    'subjectEntityId': _encode(subjectEntityId),
  };
}

enum SizePreset {
  portrait('portrait'),
  landscape('landscape'),
  square('square'),
  custom('custom');

  const SizePreset(this.value);
  final String value;
  String toJson() => value;
  static SizePreset fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown SizePreset: $value'),
  );
}

final class Skill {
  final int? deletedAt;
  final bool enabled;
  final String? group;
  final String id;
  final String instructions;
  final String name;
  final String triggerHint;
  const Skill({
    this.deletedAt,
    this.enabled = false,
    this.group,
    this.id = "",
    this.instructions = "",
    this.name = "",
    this.triggerHint = "",
  });
  factory Skill.fromJson(Map<String, Object?> json) => Skill(
    deletedAt: json['deletedAt'] as int?,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    group: json['group'] as String?,
    id: json['id'] == null ? "" : json['id'] as String,
    instructions: json['instructions'] == null
        ? ""
        : json['instructions'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    triggerHint: json['triggerHint'] == null
        ? ""
        : json['triggerHint'] as String,
  );
  Map<String, Object?> toJson() => {
    'deletedAt': _encode(deletedAt),
    'enabled': _encode(enabled),
    'group': _encode(group),
    'id': _encode(id),
    'instructions': _encode(instructions),
    'name': _encode(name),
    'triggerHint': _encode(triggerHint),
  };
}

enum StageBeat {
  liveScene('live_scene'),
  turn('turn'),
  decelerate('decelerate'),
  climaxYield('climax_yield'),
  adjudicate('adjudicate');

  const StageBeat(this.value);
  final String value;
  String toJson() => value;
  static StageBeat fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown StageBeat: $value'),
  );
}

enum StageMode {
  inline('inline'),
  immersive('immersive');

  const StageMode(this.value);
  final String value;
  String toJson() => value;
  static StageMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown StageMode: $value'),
  );
}

final class StarEdge {
  final String id;
  final int? invalidAtDepth;
  final String kind;
  final String relation;
  final String source;
  final String target;
  final int validFromDepth;
  final num weight;
  const StarEdge({
    this.id = "",
    this.invalidAtDepth,
    this.kind = "",
    this.relation = "",
    this.source = "",
    this.target = "",
    this.validFromDepth = 0,
    this.weight = 0.0,
  });
  factory StarEdge.fromJson(Map<String, Object?> json) => StarEdge(
    id: json['id'] == null ? "" : json['id'] as String,
    invalidAtDepth: json['invalidAtDepth'] as int?,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    relation: json['relation'] == null ? "" : json['relation'] as String,
    source: json['source'] == null ? "" : json['source'] as String,
    target: json['target'] == null ? "" : json['target'] as String,
    validFromDepth: json['validFromDepth'] == null
        ? 0
        : json['validFromDepth'] as int,
    weight: json['weight'] == null ? 0.0 : json['weight'] as num,
  );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'invalidAtDepth': _encode(invalidAtDepth),
    'kind': _encode(kind),
    'relation': _encode(relation),
    'source': _encode(source),
    'target': _encode(target),
    'validFromDepth': _encode(validFromDepth),
    'weight': _encode(weight),
  };
}

final class StarMap {
  final List<StarEdge> edges;
  final List<StarPoint> points;
  final WorldState state;
  const StarMap({
    this.edges = const [],
    this.points = const [],
    this.state = const WorldState(
      claims: const [],
      clock: const WorldClockState(
        calendar: const CalendarConfig(
          day: 1,
          eraName: null,
          hour: 0,
          minute: 0,
          mode: CalendarMode.relative,
          month: 1,
          monthLengths: const [],
          year: 1,
        ),
        elapsedMinutes: 0,
      ),
      depth: 0,
      edges: const [],
      entities: const [],
      headCommitId: "",
      knowledge: const [],
      rifts: const [],
      threads: const [],
      time: "",
      trackers: const [],
      uiBundleAssetId: null,
    ),
  });
  factory StarMap.fromJson(Map<String, Object?> json) => StarMap(
    edges: json['edges'] == null
        ? const []
        : (json['edges'] as List)
              .map((item) => StarEdge.fromJson(_jsonObject(item)))
              .toList(growable: false),
    points: json['points'] == null
        ? const []
        : (json['points'] as List)
              .map((item) => StarPoint.fromJson(_jsonObject(item)))
              .toList(growable: false),
    state: json['state'] == null
        ? const WorldState(
            claims: const [],
            clock: const WorldClockState(
              calendar: const CalendarConfig(
                day: 1,
                eraName: null,
                hour: 0,
                minute: 0,
                mode: CalendarMode.relative,
                month: 1,
                monthLengths: const [],
                year: 1,
              ),
              elapsedMinutes: 0,
            ),
            depth: 0,
            edges: const [],
            entities: const [],
            headCommitId: "",
            knowledge: const [],
            rifts: const [],
            threads: const [],
            time: "",
            trackers: const [],
            uiBundleAssetId: null,
          )
        : WorldState.fromJson(_jsonObject(json['state'])),
  );
  Map<String, Object?> toJson() => {
    'edges': _encode(edges),
    'points': _encode(points),
    'state': _encode(state),
  };
}

final class StarPoint {
  final int firstDepth;
  final String id;
  final String kind;
  final String? knowledgeStatus;
  final String label;
  final int lastDepth;
  final Modality? modality;
  final String? riftSummary;
  final num salience;
  final num x;
  final num y;
  final String? zone;
  const StarPoint({
    this.firstDepth = 0,
    this.id = "",
    this.kind = "",
    this.knowledgeStatus,
    this.label = "",
    this.lastDepth = 0,
    this.modality,
    this.riftSummary,
    this.salience = 0.0,
    this.x = 0.0,
    this.y = 0.0,
    this.zone,
  });
  factory StarPoint.fromJson(Map<String, Object?> json) => StarPoint(
    firstDepth: json['firstDepth'] == null ? 0 : json['firstDepth'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    kind: json['kind'] == null ? "" : json['kind'] as String,
    knowledgeStatus: json['knowledgeStatus'] as String?,
    label: json['label'] == null ? "" : json['label'] as String,
    lastDepth: json['lastDepth'] == null ? 0 : json['lastDepth'] as int,
    modality: json['modality'] == null
        ? null
        : Modality.fromJson(json['modality'] as String),
    riftSummary: json['riftSummary'] as String?,
    salience: json['salience'] == null ? 0.0 : json['salience'] as num,
    x: json['x'] == null ? 0.0 : json['x'] as num,
    y: json['y'] == null ? 0.0 : json['y'] as num,
    zone: json['zone'] as String?,
  );
  Map<String, Object?> toJson() => {
    'firstDepth': _encode(firstDepth),
    'id': _encode(id),
    'kind': _encode(kind),
    'knowledgeStatus': _encode(knowledgeStatus),
    'label': _encode(label),
    'lastDepth': _encode(lastDepth),
    'modality': _encode(modality),
    'riftSummary': _encode(riftSummary),
    'salience': _encode(salience),
    'x': _encode(x),
    'y': _encode(y),
    'zone': _encode(zone),
  };
}

final class StorageConsumer {
  final int byteLength;
  final String id;
  final String kind;
  final String name;
  const StorageConsumer({
    this.byteLength = 0,
    this.id = "",
    this.kind = "",
    this.name = "",
  });
  factory StorageConsumer.fromJson(Map<String, Object?> json) =>
      StorageConsumer(
        byteLength: json['byteLength'] == null ? 0 : json['byteLength'] as int,
        id: json['id'] == null ? "" : json['id'] as String,
        kind: json['kind'] == null ? "" : json['kind'] as String,
        name: json['name'] == null ? "" : json['name'] as String,
      );
  Map<String, Object?> toJson() => {
    'byteLength': _encode(byteLength),
    'id': _encode(id),
    'kind': _encode(kind),
    'name': _encode(name),
  };
}

final class StorageStats {
  final int audioBytes;
  final int databaseBytes;
  final int imageBytes;
  final int reclaimableBytes;
  final int storyBytes;
  final List<StorageConsumer> topConsumers;
  final int uiBundleBytes;
  const StorageStats({
    this.audioBytes = 0,
    this.databaseBytes = 0,
    this.imageBytes = 0,
    this.reclaimableBytes = 0,
    this.storyBytes = 0,
    this.topConsumers = const [],
    this.uiBundleBytes = 0,
  });
  factory StorageStats.fromJson(Map<String, Object?> json) => StorageStats(
    audioBytes: json['audioBytes'] == null ? 0 : json['audioBytes'] as int,
    databaseBytes: json['databaseBytes'] == null
        ? 0
        : json['databaseBytes'] as int,
    imageBytes: json['imageBytes'] == null ? 0 : json['imageBytes'] as int,
    reclaimableBytes: json['reclaimableBytes'] == null
        ? 0
        : json['reclaimableBytes'] as int,
    storyBytes: json['storyBytes'] == null ? 0 : json['storyBytes'] as int,
    topConsumers: json['topConsumers'] == null
        ? const []
        : (json['topConsumers'] as List)
              .map((item) => StorageConsumer.fromJson(_jsonObject(item)))
              .toList(growable: false),
    uiBundleBytes: json['uiBundleBytes'] == null
        ? 0
        : json['uiBundleBytes'] as int,
  );
  Map<String, Object?> toJson() => {
    'audioBytes': _encode(audioBytes),
    'databaseBytes': _encode(databaseBytes),
    'imageBytes': _encode(imageBytes),
    'reclaimableBytes': _encode(reclaimableBytes),
    'storyBytes': _encode(storyBytes),
    'topConsumers': _encode(topConsumers),
    'uiBundleBytes': _encode(uiBundleBytes),
  };
}

final class StoryCue {
  final String closing;
  final String core;
  final String development;
  final int estimatedTurns;
  final String id;
  final bool isCrisis;
  final String opening;
  final String premiseHash;
  final String? seedId;
  final String title;
  const StoryCue({
    this.closing = "",
    this.core = "",
    this.development = "",
    this.estimatedTurns = 0,
    this.id = "",
    this.isCrisis = false,
    this.opening = "",
    this.premiseHash = "",
    this.seedId,
    this.title = "",
  });
  factory StoryCue.fromJson(Map<String, Object?> json) => StoryCue(
    closing: json['closing'] == null ? "" : json['closing'] as String,
    core: json['core'] == null ? "" : json['core'] as String,
    development: json['development'] == null
        ? ""
        : json['development'] as String,
    estimatedTurns: json['estimatedTurns'] == null
        ? 0
        : json['estimatedTurns'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    isCrisis: json['isCrisis'] == null ? false : json['isCrisis'] as bool,
    opening: json['opening'] == null ? "" : json['opening'] as String,
    premiseHash: json['premiseHash'] == null
        ? ""
        : json['premiseHash'] as String,
    seedId: json['seedId'] as String?,
    title: json['title'] == null ? "" : json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'closing': _encode(closing),
    'core': _encode(core),
    'development': _encode(development),
    'estimatedTurns': _encode(estimatedTurns),
    'id': _encode(id),
    'isCrisis': _encode(isCrisis),
    'opening': _encode(opening),
    'premiseHash': _encode(premiseHash),
    'seedId': _encode(seedId),
    'title': _encode(title),
  };
}

final class StoryNode {
  final String commitId;
  final String content;
  final int createdAt;
  final int depth;
  final String id;
  final bool isOpening;
  final NodeMeta meta;
  final String? modelName;
  final StoryRole role;
  final String sessionId;
  final String? speakerEntityId;
  final String speakerName;
  final String? thinking;
  const StoryNode({
    required this.commitId,
    required this.content,
    required this.createdAt,
    required this.depth,
    required this.id,
    this.isOpening = false,
    this.meta = const NodeMeta(
      cards: const [],
      chronicleError: null,
      chronicleStatus: null,
      dice: const [],
      director: null,
      facts: 0,
      finishReason: null,
      settledTrackers: const [],
      suggestions: const [],
      threads: 0,
      tools: const [],
      trackers: 0,
    ),
    this.modelName,
    required this.role,
    required this.sessionId,
    this.speakerEntityId,
    required this.speakerName,
    this.thinking,
  });
  factory StoryNode.fromJson(Map<String, Object?> json) => StoryNode(
    commitId: json['commitId'] as String,
    content: json['content'] as String,
    createdAt: json['createdAt'] as int,
    depth: json['depth'] as int,
    id: json['id'] as String,
    isOpening: json['isOpening'] == null ? false : json['isOpening'] as bool,
    meta: json['meta'] == null
        ? const NodeMeta(
            cards: const [],
            chronicleError: null,
            chronicleStatus: null,
            dice: const [],
            director: null,
            facts: 0,
            finishReason: null,
            settledTrackers: const [],
            suggestions: const [],
            threads: 0,
            tools: const [],
            trackers: 0,
          )
        : NodeMeta.fromJson(_jsonObject(json['meta'])),
    modelName: json['modelName'] as String?,
    role: StoryRole.fromJson(json['role'] as String),
    sessionId: json['sessionId'] as String,
    speakerEntityId: json['speakerEntityId'] as String?,
    speakerName: json['speakerName'] as String,
    thinking: json['thinking'] as String?,
  );
  Map<String, Object?> toJson() => {
    'commitId': _encode(commitId),
    'content': _encode(content),
    'createdAt': _encode(createdAt),
    'depth': _encode(depth),
    'id': _encode(id),
    'isOpening': _encode(isOpening),
    'meta': _encode(meta),
    'modelName': _encode(modelName),
    'role': _encode(role),
    'sessionId': _encode(sessionId),
    'speakerEntityId': _encode(speakerEntityId),
    'speakerName': _encode(speakerName),
    'thinking': _encode(thinking),
  };
}

final class StoryRef {
  final String headCommitId;
  final String id;
  final RefKind kind;
  final String name;
  final String note;
  final String sessionId;
  final int updatedAt;
  const StoryRef({
    required this.headCommitId,
    required this.id,
    required this.kind,
    required this.name,
    required this.note,
    required this.sessionId,
    required this.updatedAt,
  });
  factory StoryRef.fromJson(Map<String, Object?> json) => StoryRef(
    headCommitId: json['headCommitId'] as String,
    id: json['id'] as String,
    kind: RefKind.fromJson(json['kind'] as String),
    name: json['name'] as String,
    note: json['note'] as String,
    sessionId: json['sessionId'] as String,
    updatedAt: json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'headCommitId': _encode(headCommitId),
    'id': _encode(id),
    'kind': _encode(kind),
    'name': _encode(name),
    'note': _encode(note),
    'sessionId': _encode(sessionId),
    'updatedAt': _encode(updatedAt),
  };
}

enum StoryRole {
  user('user'),
  character('character'),
  narrator('narrator');

  const StoryRole(this.value);
  final String value;
  String toJson() => value;
  static StoryRole fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown StoryRole: $value'),
  );
}

enum StreamMode {
  streaming('streaming'),
  pseudoStream('pseudo_stream');

  const StreamMode(this.value);
  final String value;
  String toJson() => value;
  static StreamMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown StreamMode: $value'),
  );
}

final class SttProfile {
  final String baseUrl;
  final int createdAt;
  final String id;
  final bool isDefault;
  final String language;
  final String model;
  final String name;
  final String prompt;
  final String? secretRef;
  final int updatedAt;
  const SttProfile({
    this.baseUrl = "",
    this.createdAt = 0,
    this.id = "",
    this.isDefault = false,
    this.language = "",
    this.model = "",
    this.name = "",
    this.prompt = "",
    this.secretRef,
    this.updatedAt = 0,
  });
  factory SttProfile.fromJson(Map<String, Object?> json) => SttProfile(
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    language: json['language'] == null ? "" : json['language'] as String,
    model: json['model'] == null ? "" : json['model'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    prompt: json['prompt'] == null ? "" : json['prompt'] as String,
    secretRef: json['secretRef'] as String?,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'baseUrl': _encode(baseUrl),
    'createdAt': _encode(createdAt),
    'id': _encode(id),
    'isDefault': _encode(isDefault),
    'language': _encode(language),
    'model': _encode(model),
    'name': _encode(name),
    'prompt': _encode(prompt),
    'secretRef': _encode(secretRef),
    'updatedAt': _encode(updatedAt),
  };
}

final class StyleAxis {
  final String id;
  final String label;
  final List<StyleAxisOption> options;
  final String selected;
  const StyleAxis({
    this.id = "",
    this.label = "",
    this.options = const [],
    this.selected = "",
  });
  factory StyleAxis.fromJson(Map<String, Object?> json) => StyleAxis(
    id: json['id'] == null ? "" : json['id'] as String,
    label: json['label'] == null ? "" : json['label'] as String,
    options: json['options'] == null
        ? const []
        : (json['options'] as List)
              .map((item) => StyleAxisOption.fromJson(_jsonObject(item)))
              .toList(growable: false),
    selected: json['selected'] == null ? "" : json['selected'] as String,
  );
  Map<String, Object?> toJson() => {
    'id': _encode(id),
    'label': _encode(label),
    'options': _encode(options),
    'selected': _encode(selected),
  };
}

final class StyleAxisOption {
  final String anchor;
  final String content;
  final String id;
  final String label;
  const StyleAxisOption({
    this.anchor = "",
    this.content = "",
    this.id = "",
    this.label = "",
  });
  factory StyleAxisOption.fromJson(Map<String, Object?> json) =>
      StyleAxisOption(
        anchor: json['anchor'] == null ? "" : json['anchor'] as String,
        content: json['content'] == null ? "" : json['content'] as String,
        id: json['id'] == null ? "" : json['id'] as String,
        label: json['label'] == null ? "" : json['label'] as String,
      );
  Map<String, Object?> toJson() => {
    'anchor': _encode(anchor),
    'content': _encode(content),
    'id': _encode(id),
    'label': _encode(label),
  };
}

final class StyleBlock {
  final String content;
  final bool enabled;
  final String id;
  final String title;
  const StyleBlock({
    this.content = "",
    this.enabled = false,
    this.id = "",
    this.title = "",
  });
  factory StyleBlock.fromJson(Map<String, Object?> json) => StyleBlock(
    content: json['content'] == null ? "" : json['content'] as String,
    enabled: json['enabled'] == null ? false : json['enabled'] as bool,
    id: json['id'] == null ? "" : json['id'] as String,
    title: json['title'] == null ? "" : json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'content': _encode(content),
    'enabled': _encode(enabled),
    'id': _encode(id),
    'title': _encode(title),
  };
}

final class StyleCatalog {
  final List<StyleAxis> axes;
  final List<StyleComponent> components;
  final List<NarrativeStyle> recipes;
  const StyleCatalog({
    this.axes = const [],
    this.components = const [],
    this.recipes = const [],
  });
  factory StyleCatalog.fromJson(Map<String, Object?> json) => StyleCatalog(
    axes: json['axes'] == null
        ? const []
        : (json['axes'] as List)
              .map((item) => StyleAxis.fromJson(_jsonObject(item)))
              .toList(growable: false),
    components: json['components'] == null
        ? const []
        : (json['components'] as List)
              .map((item) => StyleComponent.fromJson(_jsonObject(item)))
              .toList(growable: false),
    recipes: json['recipes'] == null
        ? const []
        : (json['recipes'] as List)
              .map((item) => NarrativeStyle.fromJson(_jsonObject(item)))
              .toList(growable: false),
  );
  Map<String, Object?> toJson() => {
    'axes': _encode(axes),
    'components': _encode(components),
    'recipes': _encode(recipes),
  };
}

final class StyleComponent {
  final String category;
  final String content;
  final String id;
  final bool recommended;
  final String summary;
  final String title;
  const StyleComponent({
    this.category = "",
    this.content = "",
    this.id = "",
    this.recommended = false,
    this.summary = "",
    this.title = "",
  });
  factory StyleComponent.fromJson(Map<String, Object?> json) => StyleComponent(
    category: json['category'] == null ? "" : json['category'] as String,
    content: json['content'] == null ? "" : json['content'] as String,
    id: json['id'] == null ? "" : json['id'] as String,
    recommended: json['recommended'] == null
        ? false
        : json['recommended'] as bool,
    summary: json['summary'] == null ? "" : json['summary'] as String,
    title: json['title'] == null ? "" : json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'category': _encode(category),
    'content': _encode(content),
    'id': _encode(id),
    'recommended': _encode(recommended),
    'summary': _encode(summary),
    'title': _encode(title),
  };
}

final class StyleReviewResult {
  final List<String> issues;
  final List<String> keep;
  final String nextGuidance;
  final String summary;
  const StyleReviewResult({
    this.issues = const [],
    this.keep = const [],
    this.nextGuidance = "",
    this.summary = "",
  });
  factory StyleReviewResult.fromJson(Map<String, Object?> json) =>
      StyleReviewResult(
        issues: json['issues'] == null
            ? const []
            : (json['issues'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        keep: json['keep'] == null
            ? const []
            : (json['keep'] as List)
                  .map((item) => item as String)
                  .toList(growable: false),
        nextGuidance: json['nextGuidance'] == null
            ? ""
            : json['nextGuidance'] as String,
        summary: json['summary'] == null ? "" : json['summary'] as String,
      );
  Map<String, Object?> toJson() => {
    'issues': _encode(issues),
    'keep': _encode(keep),
    'nextGuidance': _encode(nextGuidance),
    'summary': _encode(summary),
  };
}

enum TaskKind {
  chat('chat'),
  chronicle('chronicle'),
  media('media'),
  lanSync('lan_sync');

  const TaskKind(this.value);
  final String value;
  String toJson() => value;
  static TaskKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown TaskKind: $value'),
  );
}

final class Thread {
  final ClockKind clockKind;
  final String? deadline;
  final int depth;
  final int? dueWorldTime;
  final List<String> evidenceClaimIds;
  final int firstDepth;
  final String id;
  final List<String> involvedEntityIds;
  final String kind;
  final String? ownerEntityId;
  final int pressure;
  final int pressureMax;
  final ThreadStatus status;
  final String summary;
  final String title;
  final String triggerCondition;
  final Visibility visibility;
  const Thread({
    this.clockKind = ClockKind.objectiveDeadline,
    this.deadline,
    this.depth = 0,
    this.dueWorldTime,
    this.evidenceClaimIds = const [],
    this.firstDepth = 0,
    this.id = "",
    this.involvedEntityIds = const [],
    this.kind = "",
    this.ownerEntityId,
    this.pressure = 0,
    this.pressureMax = 4,
    this.status = ThreadStatus.open,
    this.summary = "",
    this.title = "",
    this.triggerCondition = "",
    this.visibility = Visibility.public,
  });
  factory Thread.fromJson(Map<String, Object?> json) => Thread(
    clockKind: json['clockKind'] == null
        ? ClockKind.objectiveDeadline
        : ClockKind.fromJson(json['clockKind'] as String),
    deadline: json['deadline'] as String?,
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    dueWorldTime: json['dueWorldTime'] as int?,
    evidenceClaimIds: json['evidenceClaimIds'] == null
        ? const []
        : (json['evidenceClaimIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    firstDepth: json['firstDepth'] == null ? 0 : json['firstDepth'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    involvedEntityIds: json['involvedEntityIds'] == null
        ? const []
        : (json['involvedEntityIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    kind: json['kind'] == null ? "" : json['kind'] as String,
    ownerEntityId: json['ownerEntityId'] as String?,
    pressure: json['pressure'] == null ? 0 : json['pressure'] as int,
    pressureMax: json['pressureMax'] == null ? 4 : json['pressureMax'] as int,
    status: json['status'] == null
        ? ThreadStatus.open
        : ThreadStatus.fromJson(json['status'] as String),
    summary: json['summary'] == null ? "" : json['summary'] as String,
    title: json['title'] == null ? "" : json['title'] as String,
    triggerCondition: json['triggerCondition'] == null
        ? ""
        : json['triggerCondition'] as String,
    visibility: json['visibility'] == null
        ? Visibility.public
        : Visibility.fromJson(json['visibility'] as String),
  );
  Map<String, Object?> toJson() => {
    'clockKind': _encode(clockKind),
    'deadline': _encode(deadline),
    'depth': _encode(depth),
    'dueWorldTime': _encode(dueWorldTime),
    'evidenceClaimIds': _encode(evidenceClaimIds),
    'firstDepth': _encode(firstDepth),
    'id': _encode(id),
    'involvedEntityIds': _encode(involvedEntityIds),
    'kind': _encode(kind),
    'ownerEntityId': _encode(ownerEntityId),
    'pressure': _encode(pressure),
    'pressureMax': _encode(pressureMax),
    'status': _encode(status),
    'summary': _encode(summary),
    'title': _encode(title),
    'triggerCondition': _encode(triggerCondition),
    'visibility': _encode(visibility),
  };
}

final class ThreadPatch {
  final ClockKind? clockKind;
  final int? dueWorldTime;
  final List<String> evidenceClaimIds;
  final String id;
  final List<String> involvedEntityIds;
  final String kind;
  final String? ownerEntityId;
  final int? pressureDelta;
  final int? pressureMax;
  final ThreadStatus status;
  final String summary;
  final String title;
  final String triggerCondition;
  final Visibility visibility;
  const ThreadPatch({
    this.clockKind,
    this.dueWorldTime,
    this.evidenceClaimIds = const [],
    this.id = "",
    this.involvedEntityIds = const [],
    this.kind = "",
    this.ownerEntityId,
    this.pressureDelta,
    this.pressureMax,
    this.status = ThreadStatus.open,
    this.summary = "",
    this.title = "",
    this.triggerCondition = "",
    this.visibility = Visibility.public,
  });
  factory ThreadPatch.fromJson(Map<String, Object?> json) => ThreadPatch(
    clockKind: json['clockKind'] == null
        ? null
        : ClockKind.fromJson(json['clockKind'] as String),
    dueWorldTime: json['dueWorldTime'] as int?,
    evidenceClaimIds: json['evidenceClaimIds'] == null
        ? const []
        : (json['evidenceClaimIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    id: json['id'] == null ? "" : json['id'] as String,
    involvedEntityIds: json['involvedEntityIds'] == null
        ? const []
        : (json['involvedEntityIds'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    kind: json['kind'] == null ? "" : json['kind'] as String,
    ownerEntityId: json['ownerEntityId'] as String?,
    pressureDelta: json['pressureDelta'] as int?,
    pressureMax: json['pressureMax'] as int?,
    status: json['status'] == null
        ? ThreadStatus.open
        : ThreadStatus.fromJson(json['status'] as String),
    summary: json['summary'] == null ? "" : json['summary'] as String,
    title: json['title'] == null ? "" : json['title'] as String,
    triggerCondition: json['triggerCondition'] == null
        ? ""
        : json['triggerCondition'] as String,
    visibility: json['visibility'] == null
        ? Visibility.public
        : Visibility.fromJson(json['visibility'] as String),
  );
  Map<String, Object?> toJson() => {
    'clockKind': _encode(clockKind),
    'dueWorldTime': _encode(dueWorldTime),
    'evidenceClaimIds': _encode(evidenceClaimIds),
    'id': _encode(id),
    'involvedEntityIds': _encode(involvedEntityIds),
    'kind': _encode(kind),
    'ownerEntityId': _encode(ownerEntityId),
    'pressureDelta': _encode(pressureDelta),
    'pressureMax': _encode(pressureMax),
    'status': _encode(status),
    'summary': _encode(summary),
    'title': _encode(title),
    'triggerCondition': _encode(triggerCondition),
    'visibility': _encode(visibility),
  };
}

enum ThreadStatus {
  open('open'),
  resolved('resolved'),
  dormant('dormant'),
  abandoned('abandoned');

  const ThreadStatus(this.value);
  final String value;
  String toJson() => value;
  static ThreadStatus fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown ThreadStatus: $value'),
  );
}

final class ToolTrace {
  final String name;
  final String summary;
  const ToolTrace({this.name = "", this.summary = ""});
  factory ToolTrace.fromJson(Map<String, Object?> json) => ToolTrace(
    name: json['name'] == null ? "" : json['name'] as String,
    summary: json['summary'] == null ? "" : json['summary'] as String,
  );
  Map<String, Object?> toJson() => {
    'name': _encode(name),
    'summary': _encode(summary),
  };
}

final class TrackerDef {
  final Object? initialValue;
  final bool injectInPrompt;
  final String key;
  final TrackerKind kind;
  final String label;
  final int? max;
  final num? maxStep;
  final int? min;
  final List<String> options;
  final bool showInHud;
  final String unit;
  const TrackerDef({
    this.initialValue,
    this.injectInPrompt = true,
    this.key = "",
    this.kind = TrackerKind.bar,
    this.label = "",
    this.max,
    this.maxStep,
    this.min,
    this.options = const [],
    this.showInHud = false,
    this.unit = "",
  });
  factory TrackerDef.fromJson(Map<String, Object?> json) => TrackerDef(
    initialValue: json['initialValue'],
    injectInPrompt: json['injectInPrompt'] == null
        ? true
        : json['injectInPrompt'] as bool,
    key: json['key'] == null ? "" : json['key'] as String,
    kind: json['kind'] == null
        ? TrackerKind.bar
        : TrackerKind.fromJson(json['kind'] as String),
    label: json['label'] == null ? "" : json['label'] as String,
    max: json['max'] as int?,
    maxStep: json['maxStep'] as num?,
    min: json['min'] as int?,
    options: json['options'] == null
        ? const []
        : (json['options'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    showInHud: json['showInHud'] == null ? false : json['showInHud'] as bool,
    unit: json['unit'] == null ? "" : json['unit'] as String,
  );
  Map<String, Object?> toJson() => {
    'initialValue': _encode(initialValue),
    'injectInPrompt': _encode(injectInPrompt),
    'key': _encode(key),
    'kind': _encode(kind),
    'label': _encode(label),
    'max': _encode(max),
    'maxStep': _encode(maxStep),
    'min': _encode(min),
    'options': _encode(options),
    'showInHud': _encode(showInHud),
    'unit': _encode(unit),
  };
}

enum TrackerKind {
  bar('bar'),
  counter('counter'),
  text('text'),
  bool('bool'),
  enumValue('enum'),
  list('list');

  const TrackerKind(this.value);
  final String value;
  String toJson() => value;
  static TrackerKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown TrackerKind: $value'),
  );
}

final class TrackerState {
  final TrackerDef definition;
  final Object? value;
  const TrackerState({
    this.definition = const TrackerDef(
      initialValue: null,
      injectInPrompt: true,
      key: "",
      kind: TrackerKind.bar,
      label: "",
      max: null,
      maxStep: null,
      min: null,
      options: const [],
      showInHud: false,
      unit: "",
    ),
    this.value,
  });
  factory TrackerState.fromJson(Map<String, Object?> json) => TrackerState(
    definition: json['definition'] == null
        ? const TrackerDef(
            initialValue: null,
            injectInPrompt: true,
            key: "",
            kind: TrackerKind.bar,
            label: "",
            max: null,
            maxStep: null,
            min: null,
            options: const [],
            showInHud: false,
            unit: "",
          )
        : TrackerDef.fromJson(_jsonObject(json['definition'])),
    value: json['value'],
  );
  Map<String, Object?> toJson() => {
    'definition': _encode(definition),
    'value': _encode(value),
  };
}

enum Transport {
  stdio('stdio'),
  streamableHttp('streamable_http');

  const Transport(this.value);
  final String value;
  String toJson() => value;
  static Transport fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Transport: $value'),
  );
}

final class TrashItem {
  final int deletedAt;
  final int expiresAt;
  final String id;
  final TrashKind kind;
  final String title;
  const TrashItem({
    required this.deletedAt,
    required this.expiresAt,
    required this.id,
    required this.kind,
    required this.title,
  });
  factory TrashItem.fromJson(Map<String, Object?> json) => TrashItem(
    deletedAt: json['deletedAt'] as int,
    expiresAt: json['expiresAt'] as int,
    id: json['id'] as String,
    kind: TrashKind.fromJson(json['kind'] as String),
    title: json['title'] as String,
  );
  Map<String, Object?> toJson() => {
    'deletedAt': _encode(deletedAt),
    'expiresAt': _encode(expiresAt),
    'id': _encode(id),
    'kind': _encode(kind),
    'title': _encode(title),
  };
}

enum TrashKind {
  scenario('scenario'),
  session('session'),
  character('character'),
  world('world'),
  narrativeStyle('narrative_style'),
  skill('skill'),
  playerProfile('player_profile');

  const TrashKind(this.value);
  final String value;
  String toJson() => value;
  static TrashKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown TrashKind: $value'),
  );
}

final class TtsProfile {
  final String baseUrl;
  final int createdAt;
  final Map<String, AudioReference> emotionReferences;
  final FishAudioParams? fishAudioParams;
  final AudioFormat format;
  final GptSovitsParams? gptsovitsParams;
  final String id;
  final String instructions;
  final bool isDefault;
  final MimoParams? mimoParams;
  final MiniMaxParams? minimaxParams;
  final String model;
  final String name;
  final String? narratorVoiceId;
  final OpenAiTtsParams? openaiParams;
  final TtsProviderKind providerKind;
  final AudioReference? reference;
  final String? secretRef;
  final num speed;
  final int updatedAt;
  final String voiceId;
  final num? volume;
  const TtsProfile({
    this.baseUrl = "",
    this.createdAt = 0,
    this.emotionReferences = const {},
    this.fishAudioParams,
    this.format = AudioFormat.mp3,
    this.gptsovitsParams,
    this.id = "",
    this.instructions = "",
    this.isDefault = false,
    this.mimoParams,
    this.minimaxParams,
    this.model = "",
    this.name = "",
    this.narratorVoiceId,
    this.openaiParams,
    this.providerKind = TtsProviderKind.openAi,
    this.reference,
    this.secretRef,
    this.speed = 1.0,
    this.updatedAt = 0,
    this.voiceId = "",
    this.volume,
  });
  factory TtsProfile.fromJson(Map<String, Object?> json) => TtsProfile(
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    emotionReferences: json['emotionReferences'] == null
        ? const {}
        : (json['emotionReferences'] as Map).map(
            (key, item) => MapEntry(
              key as String,
              AudioReference.fromJson(_jsonObject(item)),
            ),
          ),
    fishAudioParams: json['fishAudioParams'] == null
        ? null
        : FishAudioParams.fromJson(_jsonObject(json['fishAudioParams'])),
    format: json['format'] == null
        ? AudioFormat.mp3
        : AudioFormat.fromJson(json['format'] as String),
    gptsovitsParams: json['gptsovitsParams'] == null
        ? null
        : GptSovitsParams.fromJson(_jsonObject(json['gptsovitsParams'])),
    id: json['id'] == null ? "" : json['id'] as String,
    instructions: json['instructions'] == null
        ? ""
        : json['instructions'] as String,
    isDefault: json['isDefault'] == null ? false : json['isDefault'] as bool,
    mimoParams: json['mimoParams'] == null
        ? null
        : MimoParams.fromJson(_jsonObject(json['mimoParams'])),
    minimaxParams: json['minimaxParams'] == null
        ? null
        : MiniMaxParams.fromJson(_jsonObject(json['minimaxParams'])),
    model: json['model'] == null ? "" : json['model'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    narratorVoiceId: json['narratorVoiceId'] as String?,
    openaiParams: json['openaiParams'] == null
        ? null
        : OpenAiTtsParams.fromJson(_jsonObject(json['openaiParams'])),
    providerKind: json['providerKind'] == null
        ? TtsProviderKind.openAi
        : TtsProviderKind.fromJson(json['providerKind'] as String),
    reference: json['reference'] == null
        ? null
        : AudioReference.fromJson(_jsonObject(json['reference'])),
    secretRef: json['secretRef'] as String?,
    speed: json['speed'] == null ? 1.0 : json['speed'] as num,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    voiceId: json['voiceId'] == null ? "" : json['voiceId'] as String,
    volume: json['volume'] as num?,
  );
  Map<String, Object?> toJson() => {
    'baseUrl': _encode(baseUrl),
    'createdAt': _encode(createdAt),
    'emotionReferences': _encode(emotionReferences),
    'fishAudioParams': _encode(fishAudioParams),
    'format': _encode(format),
    'gptsovitsParams': _encode(gptsovitsParams),
    'id': _encode(id),
    'instructions': _encode(instructions),
    'isDefault': _encode(isDefault),
    'mimoParams': _encode(mimoParams),
    'minimaxParams': _encode(minimaxParams),
    'model': _encode(model),
    'name': _encode(name),
    'narratorVoiceId': _encode(narratorVoiceId),
    'openaiParams': _encode(openaiParams),
    'providerKind': _encode(providerKind),
    'reference': _encode(reference),
    'secretRef': _encode(secretRef),
    'speed': _encode(speed),
    'updatedAt': _encode(updatedAt),
    'voiceId': _encode(voiceId),
    'volume': _encode(volume),
  };
}

enum TtsProviderKind {
  openAi('open_ai'),
  fishAudio('fish_audio'),
  miMo('mi_mo'),
  miniMax('mini_max'),
  gptSovits('gpt_sovits');

  const TtsProviderKind(this.value);
  final String value;
  String toJson() => value;
  static TtsProviderKind fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown TtsProviderKind: $value'),
  );
}

enum TtsScriptMode {
  rule('rule'),
  director('director');

  const TtsScriptMode(this.value);
  final String value;
  String toJson() => value;
  static TtsScriptMode fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown TtsScriptMode: $value'),
  );
}

enum Via {
  witnessed('witnessed'),
  heard('heard'),
  told('told'),
  inferred('inferred');

  const Via(this.value);
  final String value;
  String toJson() => value;
  static Via fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Via: $value'),
  );
}

enum Visibility {
  public('public'),
  secret('secret');

  const Visibility(this.value);
  final String value;
  String toJson() => value;
  static Visibility fromJson(String value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => throw FormatException('Unknown Visibility: $value'),
  );
}

final class VoiceEmotionOverride {
  final String? instructions;
  final num? pitch;
  final num? speed;
  final String? voiceId;
  const VoiceEmotionOverride({
    this.instructions,
    this.pitch,
    this.speed,
    this.voiceId,
  });
  factory VoiceEmotionOverride.fromJson(Map<String, Object?> json) =>
      VoiceEmotionOverride(
        instructions: json['instructions'] as String?,
        pitch: json['pitch'] as num?,
        speed: json['speed'] as num?,
        voiceId: json['voiceId'] as String?,
      );
  Map<String, Object?> toJson() => {
    'instructions': _encode(instructions),
    'pitch': _encode(pitch),
    'speed': _encode(speed),
    'voiceId': _encode(voiceId),
  };
}

final class WebDavBackup {
  final bool encrypted;
  final String modified;
  final String name;
  final int size;
  const WebDavBackup({
    this.encrypted = false,
    this.modified = "",
    this.name = "",
    this.size = 0,
  });
  factory WebDavBackup.fromJson(Map<String, Object?> json) => WebDavBackup(
    encrypted: json['encrypted'] == null ? false : json['encrypted'] as bool,
    modified: json['modified'] == null ? "" : json['modified'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    size: json['size'] == null ? 0 : json['size'] as int,
  );
  Map<String, Object?> toJson() => {
    'encrypted': _encode(encrypted),
    'modified': _encode(modified),
    'name': _encode(name),
    'size': _encode(size),
  };
}

final class WebDavProfile {
  final String baseUrl;
  final int createdAt;
  final String id;
  final String name;
  final String remoteDir;
  final String secretRef;
  final int updatedAt;
  final String username;
  const WebDavProfile({
    this.baseUrl = "",
    this.createdAt = 0,
    this.id = "",
    this.name = "",
    this.remoteDir = "",
    this.secretRef = "",
    this.updatedAt = 0,
    this.username = "",
  });
  factory WebDavProfile.fromJson(Map<String, Object?> json) => WebDavProfile(
    baseUrl: json['baseUrl'] == null ? "" : json['baseUrl'] as String,
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    id: json['id'] == null ? "" : json['id'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    remoteDir: json['remoteDir'] == null ? "" : json['remoteDir'] as String,
    secretRef: json['secretRef'] == null ? "" : json['secretRef'] as String,
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
    username: json['username'] == null ? "" : json['username'] as String,
  );
  Map<String, Object?> toJson() => {
    'baseUrl': _encode(baseUrl),
    'createdAt': _encode(createdAt),
    'id': _encode(id),
    'name': _encode(name),
    'remoteDir': _encode(remoteDir),
    'secretRef': _encode(secretRef),
    'updatedAt': _encode(updatedAt),
    'username': _encode(username),
  };
}

final class World {
  final CalendarConfig calendar;
  final int createdAt;
  final int? deletedAt;
  final String? group;
  final String id;
  final String name;
  final String premise;
  final List<WorldSeedEntity> seedEntities;
  final List<WorldSeedFact> seedFacts;
  final List<Thread> seedThreads;
  final List<String> tags;
  final int updatedAt;
  const World({
    this.calendar = const CalendarConfig(
      day: 1,
      eraName: null,
      hour: 0,
      minute: 0,
      mode: CalendarMode.relative,
      month: 1,
      monthLengths: const [],
      year: 1,
    ),
    this.createdAt = 0,
    this.deletedAt,
    this.group,
    this.id = "",
    this.name = "",
    this.premise = "",
    this.seedEntities = const [],
    this.seedFacts = const [],
    this.seedThreads = const [],
    this.tags = const [],
    this.updatedAt = 0,
  });
  factory World.fromJson(Map<String, Object?> json) => World(
    calendar: json['calendar'] == null
        ? const CalendarConfig(
            day: 1,
            eraName: null,
            hour: 0,
            minute: 0,
            mode: CalendarMode.relative,
            month: 1,
            monthLengths: const [],
            year: 1,
          )
        : CalendarConfig.fromJson(_jsonObject(json['calendar'])),
    createdAt: json['createdAt'] == null ? 0 : json['createdAt'] as int,
    deletedAt: json['deletedAt'] as int?,
    group: json['group'] as String?,
    id: json['id'] == null ? "" : json['id'] as String,
    name: json['name'] == null ? "" : json['name'] as String,
    premise: json['premise'] == null ? "" : json['premise'] as String,
    seedEntities: json['seedEntities'] == null
        ? const []
        : (json['seedEntities'] as List)
              .map((item) => WorldSeedEntity.fromJson(_jsonObject(item)))
              .toList(growable: false),
    seedFacts: json['seedFacts'] == null
        ? const []
        : (json['seedFacts'] as List)
              .map((item) => WorldSeedFact.fromJson(_jsonObject(item)))
              .toList(growable: false),
    seedThreads: json['seedThreads'] == null
        ? const []
        : (json['seedThreads'] as List)
              .map((item) => Thread.fromJson(_jsonObject(item)))
              .toList(growable: false),
    tags: json['tags'] == null
        ? const []
        : (json['tags'] as List)
              .map((item) => item as String)
              .toList(growable: false),
    updatedAt: json['updatedAt'] == null ? 0 : json['updatedAt'] as int,
  );
  Map<String, Object?> toJson() => {
    'calendar': _encode(calendar),
    'createdAt': _encode(createdAt),
    'deletedAt': _encode(deletedAt),
    'group': _encode(group),
    'id': _encode(id),
    'name': _encode(name),
    'premise': _encode(premise),
    'seedEntities': _encode(seedEntities),
    'seedFacts': _encode(seedFacts),
    'seedThreads': _encode(seedThreads),
    'tags': _encode(tags),
    'updatedAt': _encode(updatedAt),
  };
}

final class WorldClockState {
  final CalendarConfig calendar;
  final int elapsedMinutes;
  const WorldClockState({
    this.calendar = const CalendarConfig(
      day: 1,
      eraName: null,
      hour: 0,
      minute: 0,
      mode: CalendarMode.relative,
      month: 1,
      monthLengths: const [],
      year: 1,
    ),
    this.elapsedMinutes = 0,
  });
  factory WorldClockState.fromJson(Map<String, Object?> json) =>
      WorldClockState(
        calendar: json['calendar'] == null
            ? const CalendarConfig(
                day: 1,
                eraName: null,
                hour: 0,
                minute: 0,
                mode: CalendarMode.relative,
                month: 1,
                monthLengths: const [],
                year: 1,
              )
            : CalendarConfig.fromJson(_jsonObject(json['calendar'])),
        elapsedMinutes: json['elapsedMinutes'] == null
            ? 0
            : json['elapsedMinutes'] as int,
      );
  Map<String, Object?> toJson() => {
    'calendar': _encode(calendar),
    'elapsedMinutes': _encode(elapsedMinutes),
  };
}

final class WorldSeedEntity {
  final String description;
  final String kind;
  final String name;
  final Visibility visibility;
  const WorldSeedEntity({
    this.description = "",
    this.kind = "",
    this.name = "",
    this.visibility = Visibility.public,
  });
  factory WorldSeedEntity.fromJson(Map<String, Object?> json) =>
      WorldSeedEntity(
        description: json['description'] == null
            ? ""
            : json['description'] as String,
        kind: json['kind'] == null ? "" : json['kind'] as String,
        name: json['name'] == null ? "" : json['name'] as String,
        visibility: json['visibility'] == null
            ? Visibility.public
            : Visibility.fromJson(json['visibility'] as String),
      );
  Map<String, Object?> toJson() => {
    'description': _encode(description),
    'kind': _encode(kind),
    'name': _encode(name),
    'visibility': _encode(visibility),
  };
}

final class WorldSeedFact {
  final String predicate;
  final String subject;
  final String value;
  final Visibility visibility;
  const WorldSeedFact({
    this.predicate = "",
    this.subject = "",
    this.value = "",
    this.visibility = Visibility.public,
  });
  factory WorldSeedFact.fromJson(Map<String, Object?> json) => WorldSeedFact(
    predicate: json['predicate'] == null ? "" : json['predicate'] as String,
    subject: json['subject'] == null ? "" : json['subject'] as String,
    value: json['value'] == null ? "" : json['value'] as String,
    visibility: json['visibility'] == null
        ? Visibility.public
        : Visibility.fromJson(json['visibility'] as String),
  );
  Map<String, Object?> toJson() => {
    'predicate': _encode(predicate),
    'subject': _encode(subject),
    'value': _encode(value),
    'visibility': _encode(visibility),
  };
}

final class WorldState {
  final List<Claim> claims;
  final WorldClockState clock;
  final int depth;
  final List<ClaimEdge> edges;
  final List<Entity> entities;
  final String headCommitId;
  final List<Knowledge> knowledge;
  final List<EpistemicRift> rifts;
  final List<Thread> threads;
  final String time;
  final List<TrackerState> trackers;
  final String? uiBundleAssetId;
  const WorldState({
    this.claims = const [],
    this.clock = const WorldClockState(
      calendar: const CalendarConfig(
        day: 1,
        eraName: null,
        hour: 0,
        minute: 0,
        mode: CalendarMode.relative,
        month: 1,
        monthLengths: const [],
        year: 1,
      ),
      elapsedMinutes: 0,
    ),
    this.depth = 0,
    this.edges = const [],
    this.entities = const [],
    this.headCommitId = "",
    this.knowledge = const [],
    this.rifts = const [],
    this.threads = const [],
    this.time = "",
    this.trackers = const [],
    this.uiBundleAssetId,
  });
  factory WorldState.fromJson(Map<String, Object?> json) => WorldState(
    claims: json['claims'] == null
        ? const []
        : (json['claims'] as List)
              .map((item) => Claim.fromJson(_jsonObject(item)))
              .toList(growable: false),
    clock: json['clock'] == null
        ? const WorldClockState(
            calendar: const CalendarConfig(
              day: 1,
              eraName: null,
              hour: 0,
              minute: 0,
              mode: CalendarMode.relative,
              month: 1,
              monthLengths: const [],
              year: 1,
            ),
            elapsedMinutes: 0,
          )
        : WorldClockState.fromJson(_jsonObject(json['clock'])),
    depth: json['depth'] == null ? 0 : json['depth'] as int,
    edges: json['edges'] == null
        ? const []
        : (json['edges'] as List)
              .map((item) => ClaimEdge.fromJson(_jsonObject(item)))
              .toList(growable: false),
    entities: json['entities'] == null
        ? const []
        : (json['entities'] as List)
              .map((item) => Entity.fromJson(_jsonObject(item)))
              .toList(growable: false),
    headCommitId: json['headCommitId'] == null
        ? ""
        : json['headCommitId'] as String,
    knowledge: json['knowledge'] == null
        ? const []
        : (json['knowledge'] as List)
              .map((item) => Knowledge.fromJson(_jsonObject(item)))
              .toList(growable: false),
    rifts: json['rifts'] == null
        ? const []
        : (json['rifts'] as List)
              .map((item) => EpistemicRift.fromJson(_jsonObject(item)))
              .toList(growable: false),
    threads: json['threads'] == null
        ? const []
        : (json['threads'] as List)
              .map((item) => Thread.fromJson(_jsonObject(item)))
              .toList(growable: false),
    time: json['time'] == null ? "" : json['time'] as String,
    trackers: json['trackers'] == null
        ? const []
        : (json['trackers'] as List)
              .map((item) => TrackerState.fromJson(_jsonObject(item)))
              .toList(growable: false),
    uiBundleAssetId: json['uiBundleAssetId'] as String?,
  );
  Map<String, Object?> toJson() => {
    'claims': _encode(claims),
    'clock': _encode(clock),
    'depth': _encode(depth),
    'edges': _encode(edges),
    'entities': _encode(entities),
    'headCommitId': _encode(headCommitId),
    'knowledge': _encode(knowledge),
    'rifts': _encode(rifts),
    'threads': _encode(threads),
    'time': _encode(time),
    'trackers': _encode(trackers),
    'uiBundleAssetId': _encode(uiBundleAssetId),
  };
}

// JSON object factories only read this wrapper. JSON decoding already
// produces typed string-keyed maps; retain validation for raw callers.
Map<String, Object?> _jsonObject(Object? value) => value is Map<String, Object?>
    ? value
    : Map<String, Object?>.from(value as Map);

Object? _encode(Object? value) {
  if (value == null || value is String || value is num || value is bool)
    return value;
  if (value is List) return value.map(_encode).toList(growable: false);
  if (value is Map)
    return value.map((key, item) => MapEntry(key as String, _encode(item)));
  return (value as dynamic).toJson();
}
