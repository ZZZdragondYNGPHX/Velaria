import 'models.dart';

const _credentialKeys = {
  'key',
  'apikey',
  'token',
  'accesstoken',
  'refreshtoken',
  'idtoken',
  'clientsecret',
  'passwd',
  'secret',
  'password',
  'auth',
  'authorization',
  'sig',
  'signature',
  'xapikey',
  'xgoogapikey',
};

enum LlmEndpointPurpose { chat, embedding, rerank }

class LlmEndpointPreview {
  const LlmEndpointPreview(
    this.urls, {
    required this.direct,
    this.purpose = LlmEndpointPurpose.chat,
  }) : error = null;
  const LlmEndpointPreview.invalid(this.error)
    : urls = const [],
      direct = false,
      purpose = LlmEndpointPurpose.chat;

  final List<String> urls;
  final bool direct;
  final LlmEndpointPurpose purpose;
  final String? error;

  String get displayText {
    if (error != null) return error!;
    final joined = urls.join('\n');
    final suffix = direct ? '（原样直发）' : '';
    return switch (purpose) {
      LlmEndpointPurpose.embedding => '向量端点 · $joined（仅用于记忆检索，不作正文生成）',
      LlmEndpointPurpose.rerank => '精排端点 · $joined（仅用于召回重排，不作正文生成）',
      LlmEndpointPurpose.chat => '实际请求：$joined$suffix',
    };
  }
}

class GeminiEndpointSyncResult {
  const GeminiEndpointSyncResult({
    required this.baseUrl,
    required this.updated,
    required this.lockedDirectWithModel,
  });

  final String baseUrl;
  final bool updated;
  final bool lockedDirectWithModel;
}

String _decodeQueryParamName(String pair) {
  final rawKey = pair.split('=').first;
  try {
    return Uri.decodeQueryComponent(rawKey);
  } on FormatException {
    return rawKey;
  }
}

/// 当 Gemini 地址已粘贴完整 `/models/<old>`（可选 `:generateContent` / `:streamGenerateContent`）
/// 且未以 `#` 锁定直发时，将模型段同步替换为新选中的 [modelId]，保留前缀、方法尾缀与非 `alt` 查询参数。
GeminiEndpointSyncResult syncGeminiEndpointModel(
  String baseUrl,
  String modelId,
) {
  final trimmed = baseUrl.trim();
  final cleanModel = modelId.trim().replaceFirst(RegExp(r'^(models/)+'), '');
  if (trimmed.isEmpty || cleanModel.isEmpty) {
    return GeminiEndpointSyncResult(
      baseUrl: baseUrl,
      updated: false,
      lockedDirectWithModel: false,
    );
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) {
    return GeminiEndpointSyncResult(
      baseUrl: baseUrl,
      updated: false,
      lockedDirectWithModel: false,
    );
  }
  final rawPath = uri.removeFragment().path.replaceFirst(RegExp(r'/+$'), '');
  if (trimmed.endsWith('#')) {
    return GeminiEndpointSyncResult(
      baseUrl: baseUrl,
      updated: false,
      lockedDirectWithModel: rawPath.contains('/models/'),
    );
  }
  if (uri.hasFragment) {
    return GeminiEndpointSyncResult(
      baseUrl: baseUrl,
      updated: false,
      lockedDirectWithModel: false,
    );
  }
  final match = RegExp(
    r'^(.*?/models/)([^/:]+)(:(?:streamGenerateContent|generateContent))?$',
  ).firstMatch(rawPath);
  if (match == null) {
    return GeminiEndpointSyncResult(
      baseUrl: baseUrl,
      updated: false,
      lockedDirectWithModel: false,
    );
  }
  final nextPath = '${match.group(1)}$cleanModel${match.group(3) ?? ''}';
  final keptPairs = <String>[
    for (final pair in uri.query.split('&'))
      if (pair.isNotEmpty && _decodeQueryParamName(pair) != 'alt') pair,
  ];
  final replaced = uri.replace(path: nextPath);
  final nextUri = keptPairs.isEmpty
      ? Uri.parse(replaced.toString().split('?').first)
      : replaced.replace(query: keptPairs.join('&'));
  final nextUrl = nextUri.toString();
  return GeminiEndpointSyncResult(
    baseUrl: nextUrl,
    updated: nextUrl != trimmed,
    lockedDirectWithModel: false,
  );
}

/// 与 Rust 的 resolve_chat_endpoint 和 model_endpoint 保持一致。
/// 按协议、地址、模型、流式模式与推理强度预览；显式填写 `/embeddings` 或 `/rerank` 时原样识别。
LlmEndpointPreview previewLlmEndpoint({
  required String endpoint,
  required LlmBackendKindVm backend,
  required String model,
  LlmReasoningEffortVm? reasoningEffort,
  LlmStreamModeVm streamMode = LlmStreamModeVm.streaming,
}) {
  final uri = Uri.tryParse(endpoint.trim());
  if (uri == null || uri.host.isEmpty || uri.host.contains(RegExp(r'%20|\s'))) {
    return const LlmEndpointPreview.invalid('请填写完整接口地址，包含 https:// 和主机名');
  }
  if (uri.userInfo.isNotEmpty) {
    return const LlmEndpointPreview.invalid('接口地址不能包含用户名或密码');
  }
  if (uri.scheme != 'https' &&
      !(uri.scheme == 'http' &&
          const {'localhost', '127.0.0.1', '::1'}.contains(uri.host))) {
    return const LlmEndpointPreview.invalid('请使用 HTTPS，仅本机回环地址支持 HTTP');
  }
  if (uri.fragment.isNotEmpty) {
    return const LlmEndpointPreview.invalid('接口地址不能包含片段，请删除 # 后的内容');
  }
  final Set<String> keys;
  try {
    keys = uri.queryParameters.keys.toSet();
  } on FormatException {
    return const LlmEndpointPreview.invalid('查询参数编码无效');
  }
  if (keys.any(
    (key) => _credentialKeys.contains(
      key.trim().toLowerCase().replaceAll(RegExp('[-_]'), ''),
    ),
  )) {
    return const LlmEndpointPreview.invalid('查询参数不能包含凭据，请使用 API 密钥或请求头');
  }
  final direct = uri.hasFragment;
  final base = uri.removeFragment();
  final path = base.path.replaceFirst(RegExp(r'/+$'), '');
  Uri withSuffix(String suffix, {String prefix = '/v1'}) {
    if (direct) return base;
    final root = path.isEmpty ? prefix : path;
    return base.replace(
      path: root.endsWith('/$suffix') ? root : '$root/$suffix',
    );
  }

  Uri gemini() {
    final streaming = streamMode == LlmStreamModeVm.streaming;
    var url = base;
    if (!direct) {
      final method = streaming ? 'streamGenerateContent' : 'generateContent';
      final resource = path.replaceFirst(
        RegExp(r':(streamGenerateContent|generateContent)$'),
        '',
      );
      final pinned =
          resource != path || RegExp(r'/models/[^:]+$').hasMatch(path);
      final prefix = path.isEmpty ? '/v1beta' : path;
      final id = model.trim().replaceFirst(RegExp(r'^(models/)+'), '');
      url = base.replace(
        path: "${pinned ? resource : '$prefix/models/$id'}:$method",
      );
      final pairs = [
        for (final pair in url.query.split('&'))
          if (pair.isNotEmpty &&
              Uri.decodeQueryComponent(pair.split('=').first) != 'alt')
            pair,
        if (streaming) 'alt=sse',
      ];
      return pairs.isEmpty
          ? Uri.parse(url.toString().split('?').first)
          : url.replace(query: pairs.join('&'));
    }
    if (streaming &&
        url.path.endsWith(':streamGenerateContent') &&
        !keys.contains('alt')) {
      url = url.replace(
        query: url.query.isEmpty ? 'alt=sse' : '${url.query}&alt=sse',
      );
    }
    return url;
  }

  final responses =
      path.endsWith('/responses') ||
      (!path.endsWith('/chat/completions') &&
          reasoningEffort != null &&
          base.host == 'api.openai.com');
  final Uri resolved;
  final LlmEndpointPurpose purpose;
  if (!direct && path.endsWith('/embeddings')) {
    resolved = base.replace(path: path);
    purpose = LlmEndpointPurpose.embedding;
  } else if (!direct && path.endsWith('/rerank')) {
    resolved = base.replace(path: path);
    purpose = LlmEndpointPurpose.rerank;
  } else {
    purpose = LlmEndpointPurpose.chat;
    resolved = switch (backend) {
      LlmBackendKindVm.openAiCompat => withSuffix(
        responses ? 'responses' : 'chat/completions',
      ),
      LlmBackendKindVm.anthropic => withSuffix('messages'),
      LlmBackendKindVm.ollama => withSuffix('chat', prefix: '/api'),
      LlmBackendKindVm.gemini => gemini(),
    };
  }
  return LlmEndpointPreview(
    <String>[resolved.toString()],
    direct: direct,
    purpose: purpose,
  );
}
