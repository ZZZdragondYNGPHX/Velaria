import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'micro_assets.dart';
import 'micro_frontend_bridge.dart';

/// Android WebView 的单文档源。随机路径仅对本次挂载有效，不映射任何文件系统路径。
class LoopbackMicroServer {
  LoopbackMicroServer._(
    this._server,
    this.indexUri,
    this.mountNonce,
    this._config,
  ) : _session = _config.bridge.sessionId;

  final HttpServer _server;
  final Uri indexUri;
  final String mountNonce;
  final VelariaSandboxedWebViewConfig _config;
  final String? _session;
  bool _closed = false;
  late final _assetRoot = indexUri.resolve('asset/');
  late final Uri remoteBaseUri = Uri.http(
    indexUri.authority,
    '/remote/$mountNonce',
  );
  late final String _remotePrefix = '/remote/$mountNonce/';
  late final _html = _config.htmlFor(
    _assetRoot.toString(),
    remoteBaseUrl: remoteBaseUri.toString(),
  );

  static Future<LoopbackMicroServer> start(
    VelariaSandboxedWebViewConfig config,
  ) async {
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final socket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final index = Uri.http('127.0.0.1:${socket.port}', '/$nonce/index.html');
    final server = LoopbackMicroServer._(socket, index, nonce, config);
    socket.listen(server._serve);
    return server;
  }

  bool get _current => !_closed && _config.bridge.sessionId == _session;

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Content-Security-Policy', _config.cspHeader);
      final uri = request.uri;
      response.statusCode = HttpStatus.notFound;
      if (_current &&
          request.method == 'GET' &&
          request.headers.value(HttpHeaders.hostHeader) == indexUri.authority &&
          !uri.hasScheme &&
          !uri.hasAuthority) {
        if (!uri.hasQuery && !uri.hasFragment && uri.path == indexUri.path) {
          response.statusCode = HttpStatus.ok;
          response.headers.contentType = ContentType.html;
          response.write(_html);
        } else if (!uri.hasQuery &&
            !uri.hasFragment &&
            uri.path.startsWith(_assetRoot.path)) {
          response.headers.set(
            'Content-Security-Policy',
            "default-src 'none'; style-src 'unsafe-inline'",
          );
          final id = uri.path.substring(_assetRoot.path.length);
          if (isMicroAssetId(id)) {
            final image = await _config.bridge.assetAccess?.resolve(id);
            if (!_current) return;
            if (image != null) {
              response.statusCode = HttpStatus.ok;
              response.headers
                ..set(
                  HttpHeaders.cacheControlHeader,
                  'private, max-age=31536000, immutable',
                )
                ..contentType = ContentType.parse(image.mimeType);
              response.add(image.bytes);
            }
          }
        } else if (uri.path.startsWith(_remotePrefix)) {
          response.headers.set(
            'Content-Security-Policy',
            "default-src 'none'; style-src 'unsafe-inline'",
          );
          final reader = _config.effectiveRemoteMediaReader;
          final sessionId = _session;
          final rawTarget = uri.toString();
          if (reader != null &&
              sessionId != null &&
              sessionId.isNotEmpty &&
              rawTarget.startsWith(_remotePrefix)) {
            final relPath = parseRemoteMediaRelPath(
              rawTarget.substring(_remotePrefix.length),
            );
            if (relPath != null) {
              MicroImage? media;
              try {
                media = await reader(sessionId, relPath);
              } catch (_) {
                media = null;
              }
              if (!_current || !_config.remoteMediaEnabled) return;
              if (media != null &&
                  media.bytes.isNotEmpty &&
                  kAllowedRemoteMediaMimes.contains(media.mimeType)) {
                response.statusCode = HttpStatus.ok;
                response.headers
                  ..set(
                    HttpHeaders.cacheControlHeader,
                    'private, max-age=31536000, immutable',
                  )
                  ..contentType = ContentType.parse(media.mimeType);
                response.add(media.bytes);
              }
            }
          }
        }
      }
    } on SocketException {
      // WebView can cancel an image request during navigation.
    } finally {
      try {
        await response.close();
      } on IOException {
        // A forced shutdown has already closed this connection.
      }
    }
  }

  void invalidate() => _closed = true;

  Future<void> close() async {
    invalidate();
    await _server.close(force: true);
  }
}
