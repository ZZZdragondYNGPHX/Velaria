import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import 'micro_assets.dart';
import 'micro_frontend_bridge.dart';

bool get isVelariaDesktopWebViewPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

const _channel = MethodChannel('app.velaria/desktop_webview');

/// 单窗口只有一个原生子窗口。路由遮挡只隐藏，另一个可见面板接管时才卸载。
class VelariaDesktopWebViewCoordinator with WidgetsBindingObserver {
  VelariaDesktopWebViewCoordinator._() {
    // 卸载后继续回复迟到的请求，避免积压在通道中。
    _channel.setMethodCallHandler(_receive);
  }

  static final instance = VelariaDesktopWebViewCoordinator._();

  final _hosts = <_DesktopState>[];
  _DesktopState? _owner;
  int _sequence = 0;
  int _suppressed = 0;

  /// 返回本次压制对应的幂等释放函数，允许非路由浮层嵌套使用。
  VoidCallback suppress() {
    _suppressed++;
    _owner?._hide();
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (--_suppressed == 0) WidgetsBinding.instance.ensureVisualUpdate();
    };
  }

  void _attach(_DesktopState host) {
    _hosts.add(host);
    if (_hosts.length == 1) {
      WidgetsBinding.instance.addObserver(this);
      _observeFrame();
    }
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _owner?._hide();
    } else if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _detach(_DesktopState host) {
    _hosts.remove(host);
    if (_hosts.isEmpty) WidgetsBinding.instance.removeObserver(this);
    if (_owner == host) {
      host._unmount();
      _owner = null;
    }
  }

  Future<Object?> _receive(MethodCall call) async {
    final args = call.arguments as Map;
    final host = _owner;
    final id = args['instanceId'];
    if (host == null || !host._matches(id)) return null;
    switch (call.method) {
      case 'resolveAsset':
        final key = args['assetId'];
        if (key is! String) return null;
        final asset = await host._config.bridge.assetAccess?.resolve(key);
        if (!host._matches(id) || asset == null) return null;
        return {'mimeType': asset.mimeType, 'bytes': asset.bytes};
      case 'resolveRemoteMedia':
        final rawRelPath = args['relPath'];
        if (rawRelPath is! String) return null;
        final config = host._config;
        final reader = config.effectiveRemoteMediaReader;
        final sessionId = host._session;
        if (reader == null || sessionId == null || sessionId.isEmpty) {
          return null;
        }
        final relPath = parseRemoteMediaRelPath(rawRelPath);
        if (relPath == null) return null;
        MicroImage? media;
        try {
          media = await reader(sessionId, relPath);
        } catch (_) {
          return null;
        }
        if (!host._matches(id) ||
            !host._config.remoteMediaEnabled ||
            media == null ||
            media.bytes.isEmpty ||
            !kAllowedRemoteMediaMimes.contains(media.mimeType)) {
          return null;
        }
        return {'mimeType': media.mimeType, 'bytes': media.bytes};
      case 'onPageFinished':
        host._ready = true;
        host._pushTheme();
        final rect = host._visibleRect();
        if (_suppressed == 0 && rect != null) {
          host._show(rect);
          host._pushState();
          host._attachStory();
        }
      case 'onMessage':
        await host._message(args['message'] as String);
      case 'onLoadError':
        host._fail(args['reason'] as String);
    }
    return null;
  }

  // 只跟随 Flutter 已安排的帧，不驱动空闲帧。祖先滚动、平移和窗口缩放
  // 不一定触发宿主 build，必须在布局和绘制完成后统一测量。
  bool _queued = false;
  void _observeFrame() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (_hosts.isEmpty) return;
      _observeFrame();
      if (_suppressed == 0) {
        for (final host in _hosts.reversed) {
          final rect = host._visibleRect();
          if (rect == null) continue;
          if (_owner != host) {
            _owner?._unmount();
            _owner = host;
          }
          if (host._id == null) {
            host._mount(++_sequence, rect);
          } else {
            host._show(rect);
          }
          return;
        }
      }
      _owner?._hide();
    });
  }
}

/// PopupRoute 退出动画期间，下层路由已经 isCurrent，且可能没有次级动画。
class VelariaDesktopRouteObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! TransitionRoute || !isVelariaDesktopWebViewPlatform) return;
    final release = VelariaDesktopWebViewCoordinator.instance.suppress();
    unawaited(route.completed.whenComplete(release));
  }
}

class VelariaDesktopWebView extends StatefulWidget {
  const VelariaDesktopWebView({
    super.key,
    required this.config,
    this.availability,
  });
  final VelariaSandboxedWebViewConfig config;
  final Future<String?>? availability;

  /// null 表示运行时可用。抽屉与宿主可复用一次探测。
  static Future<String?> unavailableReason() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'isAvailable',
      );
      if (result?['available'] == true) return null;
      return result?['reason'] as String? ?? '未找到桌面 WebView 运行时';
    } on MissingPluginException {
      return '当前环境未提供桌面 WebView';
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }

  @override
  State<VelariaDesktopWebView> createState() => _DesktopState();
}

class _DesktopState extends State<VelariaDesktopWebView> {
  final _coordinator = VelariaDesktopWebViewCoordinator.instance;
  VelariaSandboxedWebViewConfig get _config => widget.config;
  int? _id;
  String? _session;
  static const _probing = '正在检测桌面 WebView';
  String? _previewReason = _probing;
  bool _ready = false;
  String? _lastPushedState;
  int _lastHostScriptSeq = 0;
  bool _visible = false;
  Rect _rect = Rect.zero;
  bool _enabled = false;
  ModalRoute<dynamic>? _route;
  double? _rawContentHeight;
  VoidCallback? _detachStory;

  @override
  void initState() {
    super.initState();
    _lastHostScriptSeq = _config.bridge.hostScriptListenable.value?.seq ?? 0;
    _config.bridge.stateListenable.addListener(_pushState);
    _config.bridge.hostScriptListenable.addListener(_pushHostScript);
    unawaited(_probe());
  }

  Future<void> _probe() async {
    final reason =
        await (widget.availability ??
            VelariaDesktopWebView.unavailableReason());
    if (!mounted) return;
    setState(() => _previewReason = reason);
    if (reason == null) _coordinator._attach(this);
  }

  @override
  void didUpdateWidget(VelariaDesktopWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.config;
    if (_config.bridge != old.bridge) {
      old.bridge.stateListenable.removeListener(_pushState);
      old.bridge.hostScriptListenable.removeListener(_pushHostScript);
      _lastHostScriptSeq = _config.bridge.hostScriptListenable.value?.seq ?? 0;
      _config.bridge.stateListenable.addListener(_pushState);
      _config.bridge.hostScriptListenable.addListener(_pushHostScript);
    }
    if (_id == null) return;
    if (old.story != _config.story ||
        old.bridge.assetAccess != _config.bridge.assetAccess ||
        old.remoteMediaEnabled != _config.remoteMediaEnabled ||
        old.effectiveRemoteMediaReader != _config.effectiveRemoteMediaReader ||
        _session != _config.bridge.sessionId ||
        old.cspHeader != _config.cspHeader ||
        old.rawHtml != _config.rawHtml ||
        (_config.rawHtml.isEmpty &&
            old.sandboxedHtml != _config.sandboxedHtml) ||
        old.enableDispatchApi != _config.enableDispatchApi) {
      _unmount();
      return;
    }
    if (old.theme != _config.theme) {
      _send('setBackground', {
        'backgroundArgb': _config.background.toARGB32(),
      });
      _pushTheme();
    }
    if (_config.bridge != old.bridge) _pushState();
  }

  @override
  void dispose() {
    _config.bridge.stateListenable.removeListener(_pushState);
    _config.bridge.hostScriptListenable.removeListener(_pushHostScript);
    _coordinator._detach(this);
    super.dispose();
  }

  Rect? _visibleRect() {
    final route = _route;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        !_enabled ||
        route?.isCurrent == false ||
        route?.offstage == true ||
        (route?.animation?.isCompleted == false) ||
        (route?.secondaryAnimation?.isDismissed == false)) {
      return null;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize || box.size.isEmpty) {
      return null;
    }
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (!rect.isFinite) return null;
    // GTK/Win32 子窗口不受 Flutter 视口裁剪，部分越界时禁止穿透。
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport != null) {
      final clip = MatrixUtils.transformRect(
        viewport.getTransformTo(null),
        viewport.paintBounds,
      );
      if (clip.inflate(0.5).intersect(rect) != rect) return null;
    }
    return rect;
  }

  bool _matches(Object? id) =>
      mounted &&
      _id != null &&
      _id == id &&
      _session == _config.bridge.sessionId;

  void _fail(String reason) {
    _coordinator._detach(this);
    setState(() => _previewReason = reason);
  }

  void _send(String method, [Map<String, Object?> args = const {}]) {
    final id = _id;
    if (id == null) return;
    unawaited(
      _channel
          .invokeMethod<void>(method, {'instanceId': id, ...args})
          .catchError((Object e) {
            if (_matches(id)) _fail('$e');
          }),
    );
  }

  Map<String, Object> get _bounds => {
    'x': _rect.left,
    'y': _rect.top,
    'width': _rect.width,
    'height': _rect.height,
    'visible': _visible,
  };

  static final _random = Random.secure();
  static String _generateNonce() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  void _mount(int id, Rect rect) {
    _id = id;
    _config.bridge.assetAccess?.onMount?.call();
    _session = _config.bridge.sessionId;
    _rect = rect;
    _visible = !_config.immersive;
    final nonce = _generateNonce();
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    _send('mount', {
      ..._bounds,
      'mountNonce': nonce,
      'cspHeader': _config.cspHeader,
      'html': _config.htmlFor(
        isWindows
            ? 'https://velaria.local/asset/$nonce/'
            : 'velaria-app://local/asset/$nonce/',
        remoteBaseUrl: isWindows
            ? 'https://velaria.local/remote/$nonce'
            : 'velaria-app://local/remote/$nonce',
      ),
      'backgroundArgb': _config.background.toARGB32(),
    });
  }

  void _attachStory() {
    if (!_ready || !_visible || !_matches(_id)) return;
    _detachStory ??= _config.story?.attach((script) {
      if (_visible && _matches(_id)) _send('evalJs', {'script': script});
    });
  }

  void _hide() {
    _detachStory?.call();
    _detachStory = null;
    if (!_visible) return;
    _visible = false;
    _send('setBounds', _bounds);
  }

  void _show(Rect rect) {
    if (_config.immersive && !_ready) return;
    if (_visible && _rect == rect) return;
    final restoring = !_visible;
    _visible = true;
    _rect = rect;
    _send('setBounds', _bounds);
    if (restoring) {
      _pushState();
      _attachStory();
    }
  }

  void _unmount() {
    _detachStory?.call();
    _detachStory = null;
    _send('unmount');
    _id = null;
    _ready = false;
    _lastPushedState = null;
    _visible = false;
    _rawContentHeight = null;
  }

  void _applyMeasuredHeight(double parsed) {
    if (_rawContentHeight == parsed) return;
    setState(() => _rawContentHeight = parsed);
  }

  Future<void> _message(String raw) async {
    final resize = tryParseVelariaResizeMessage(raw);
    if (resize.handled) {
      if (!_config.fixedHeight && _ready && resize.height != null) {
        _applyMeasuredHeight(resize.height!);
      }
      return;
    }
    final id = _id;
    // 只在受理时检查，已发起的异步请求可在遮挡期间正常完成。
    final foreground =
        _coordinator._owner == this && _visible && _visibleRect() != null;
    final handler = _config.onAsyncBridgeMessage;
    if (foreground && handler == null) {
      _config.onBridgeMessage(raw);
      return;
    }
    final script = foreground
        ? await handler!(raw)
        : await _config.bridge.handleAsyncBridgeMessage(
            raw,
            allowDispatch: _config.enableDispatchApi,
            foreground: false,
          );
    if (script != null && _matches(id)) _send('evalJs', {'script': script});
  }

  void _pushState() {
    if (!_visible || !_ready || !_matches(_id)) return;
    final state = _config.bridge.encodedState;
    if (_lastPushedState == state) return;
    _lastPushedState = state;
    _send('evalJs', {'script': statePushScript(state)});
  }

  void _pushHostScript() {
    final entry = _config.bridge.hostScriptListenable.value;
    if (entry == null || entry.seq <= _lastHostScriptSeq) return;
    _lastHostScriptSeq = entry.seq;
    if (!_ready || !_matches(_id)) return;
    _send('evalJs', {'script': entry.script});
  }

  void _pushTheme() {
    if (!_ready) return;
    final theme = _config.theme;
    final payload = encodeSafeInlineJson({
      'kind': theme.kind.name,
      'brightness': theme.isDark ? 'dark' : 'light',
      'vars': buildVelariaThemeCssVars(theme),
    });
    _send('evalJs', {'script': 'window.__velariaUpdateTheme?.($payload);'});
  }

  @override
  Widget build(BuildContext context) {
    _route = ModalRoute.of(context);
    _enabled = TickerMode.valuesOf(context).enabled;
    if (_config.immersive && _previewReason == _probing) {
      return const ColoredBox(color: kImmersiveCanvas);
    }
    if (_previewReason case final reason?) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final preview = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '互动面板预览 · $reason',
                style: TextStyle(color: _config.theme.inkSoft, fontSize: 12),
              ),
              if (_config.previewBuilder case final builder?) builder(context),
            ],
          );
          return constraints.hasBoundedHeight
              ? SingleChildScrollView(child: preview)
              : preview;
        },
      );
    }
    if (_config.fixedHeight) {
      return SizedBox.expand(child: ColoredBox(color: _config.background));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final targetHeight = resolveVelariaAdaptiveWebViewHeight(
          measuredHeight: _rawContentHeight,
          minHeight: _config.minHeight ?? kVelariaWebViewMinHeight,
          maxHeight: _config.maxHeight ?? kVelariaWebViewMaxHeight,
          initialHeight: _config.initialHeight ?? kVelariaWebViewDefaultHeight,
          maxConstraint: constraints.hasBoundedHeight
              ? constraints.maxHeight
              : null,
        );
        return AnimatedContainer(
          key: const Key('vela_desktop_webview_box'),
          duration: velaDuration(context, VelaMotion.microMs),
          curve: VelaMotion.curve,
          width: double.infinity,
          height: targetHeight,
          child: ColoredBox(color: _config.theme.canvas),
        );
      },
    );
  }
}
