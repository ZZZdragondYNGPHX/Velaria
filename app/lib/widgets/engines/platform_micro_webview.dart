import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import 'desktop_micro_webview.dart';
import 'loopback_micro_server.dart';
import 'micro_frontend_bridge.dart';

export 'micro_frontend_bridge.dart'
    show
        kVelariaWebViewDefaultHeight,
        kVelariaWebViewMaxHeight,
        kVelariaWebViewMinHeight;

const String _kMeasureScrollHeightJs =
    '(function(){'
    'if(typeof window.__velariaMeasureHeight==="function"){return window.__velariaMeasureHeight();}'
    'var b=document.body;if(!b)return 0;'
    'var h=b.offsetHeight||0;'
    'var bt=b.getBoundingClientRect?b.getBoundingClientRect().top:0;'
    'var c=b.children;'
    'for(var i=0;i<c.length;i++){'
    'var r=c[i].getBoundingClientRect&&c[i].getBoundingClientRect();'
    'if(r&&(r.height>0||r.width>0)){var bm=r.bottom-bt;if(bm>h)h=bm;}'
    '}return Math.ceil(h);'
    '})()';

/// 桌面运行时由宿主异步探测，移动端依赖已注册的平台实现。
VelariaWebViewBuilder? resolveVelariaPlatformWebViewBuilder() {
  if (kIsWeb) return null;
  if (isVelariaDesktopWebViewPlatform) {
    return (_, config) => VelariaDesktopWebView(config: config);
  }
  final platform = defaultTargetPlatform;
  if (platform != TargetPlatform.android && platform != TargetPlatform.iOS) {
    return null;
  }
  if (WebViewPlatform.instance == null) return null;
  return (BuildContext context, VelariaSandboxedWebViewConfig config) =>
      VelariaPlatformWebView(config: config);
}

/// 基于官方 `webview_flutter` 的沙箱微前端渲染宿主：
/// - 严格对接 `window.VelariaHost.postMessage(raw)` 同步 `sendAction` 与异步 `dispatch` Promise 桥；
/// - 导航白名单彻底拦截外链与本地文件逃逸；
/// - 支持暖纸/暗幕配色无刷瞬切、活态状态实时推送、内容高度自适应与智能滚动手势协同。
class VelariaPlatformWebView extends StatefulWidget {
  const VelariaPlatformWebView({super.key, required this.config});

  final VelariaSandboxedWebViewConfig config;

  @override
  State<VelariaPlatformWebView> createState() => _VelariaPlatformWebViewState();
}

class _VelariaPlatformWebViewState extends State<VelariaPlatformWebView>
    with WidgetsBindingObserver {
  bool _visible = false;

  bool get _foreground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _visible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _syncStorySubscription();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncStorySubscription();
  }

  void _syncStorySubscription() {
    if (!_foreground ||
        !_pageReady ||
        _loadError != null ||
        widget.config.bridge.sessionId != _loadedSessionId) {
      _detachStory?.call();
      _detachStory = null;
      return;
    }
    // 重新订阅会立即补发当前快照，取消 Promise 等宿主脚本始终独立传递。
    _detachStory ??= widget.config.story?.attach((script) {
      if (widget.config.bridge.sessionId == _loadedSessionId) {
        unawaited(_runJsSafe(script));
      }
    });
  }

  late final WebViewController _controller;
  bool _configured = false;
  bool _pageReady = false;
  String? _loadError;
  double? _rawContentHeight;
  VoidCallback? _detachStory;
  LoopbackMicroServer? _server;
  int _loadSeq = 0;
  String? _loadedSessionId;
  int _lastHostScriptSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastHostScriptSeq =
        widget.config.bridge.hostScriptListenable.value?.seq ?? 0;
    widget.config.bridge.stateListenable.addListener(_onBridgeStateChanged);
    widget.config.bridge.hostScriptListenable.addListener(
      _onBridgeHostScript,
    );
    _controller = WebViewController();
    unawaited(_initAndLoad(fromInit: true));
  }

  Future<void> _initAndLoad({
    bool fromInit = false,
    bool updateBackground = false,
  }) async {
    _detachStory?.call();
    _detachStory = null;
    final seq = ++_loadSeq;
    unawaited(_server?.close());
    _server = null;
    _loadedSessionId = widget.config.bridge.sessionId;
    if (!fromInit &&
        mounted &&
        (_pageReady || _loadError != null || _rawContentHeight != null)) {
      setState(() {
        _pageReady = false;
        _loadError = null;
        _rawContentHeight = null;
      });
    } else {
      _pageReady = false;
      _loadError = null;
      _rawContentHeight = null;
    }

    try {
      if (!_configured) {
        await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        if (!mounted || seq != _loadSeq) return;
        await _controller.setBackgroundColor(widget.config.background);
        if (!mounted || seq != _loadSeq) return;
        await _controller.addJavaScriptChannel(
          'VelariaHost',
          onMessageReceived: _handleJsChannelMessage,
        );
        if (!mounted || seq != _loadSeq) return;
        await _controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _handleNavigationRequest,
            onPageFinished: (url) => _handlePageFinished(url, seq),
          ),
        );
        if (!mounted || seq != _loadSeq) return;
        _configured = true;
      } else {
        if (updateBackground) {
          await _controller.setBackgroundColor(widget.config.background);
          if (!mounted || seq != _loadSeq) return;
        }
        await _controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _handleNavigationRequest,
            onPageFinished: (url) => _handlePageFinished(url, seq),
          ),
        );
        if (!mounted || seq != _loadSeq) return;
      }
      if (Platform.isAndroid &&
          (widget.config.bridge.assetAccess != null ||
              widget.config.remoteMediaEnabled)) {
        final server = await LoopbackMicroServer.start(widget.config);
        if (!mounted || seq != _loadSeq) {
          await server.close();
          return;
        }
        widget.config.bridge.assetAccess?.onMount?.call();
        _server = server;
        await _controller.loadRequest(server.indexUri);
      } else {
        await _controller.loadHtmlString(widget.config.sandboxedHtml);
      }
    } catch (error) {
      if (!mounted || seq != _loadSeq) return;
      unawaited(_server?.close());
      _server = null;
      setState(() {
        _pageReady = false;
        _loadError = '$error';
      });
    }
  }

  Future<void> _setBackgroundColorSafe(Color color) async {
    try {
      await _controller.setBackgroundColor(color);
    } catch (_) {}
  }

  Future<void> _runJsSafe(String script) async {
    if (!mounted) return;
    try {
      await _controller.runJavaScript(script);
    } catch (_) {}
  }

  bool _tryHandleInternalResizeMessage(String rawJson) {
    final resize = tryParseVelariaResizeMessage(rawJson);
    if (!resize.handled) return false;
    if (!widget.config.fixedHeight &&
        _pageReady &&
        _loadError == null &&
        resize.height != null) {
      _applyMeasuredHeight(resize.height!);
    }
    return true;
  }

  void _applyMeasuredHeight(double parsed) {
    if (_rawContentHeight == parsed) return;
    setState(() => _rawContentHeight = parsed);
  }

  Future<void> _handleJsChannelMessage(JavaScriptMessage msg) async {
    if (!mounted || _loadError != null) return;
    if (widget.config.bridge.sessionId != _loadedSessionId) return;
    if (_tryHandleInternalResizeMessage(msg.message)) return;
    final seq = _loadSeq;
    final config = widget.config;
    final foreground = _foreground;
    final handler = config.onAsyncBridgeMessage;
    if (foreground && handler == null) {
      config.onBridgeMessage(msg.message);
      return;
    }
    final callbackJs = foreground
        ? await handler!(msg.message)
        : await config.bridge.handleAsyncBridgeMessage(
            msg.message,
            allowDispatch: config.enableDispatchApi,
            foreground: false,
          );
    if (callbackJs != null &&
        mounted &&
        seq == _loadSeq &&
        widget.config.bridge.sessionId == _loadedSessionId) {
      await _runJsSafe(callbackJs);
    }
  }

  NavigationDecision _handleNavigationRequest(NavigationRequest request) {
    if (!mounted) return NavigationDecision.prevent;
    if (Platform.isAndroid &&
        (widget.config.bridge.assetAccess != null ||
            widget.config.remoteMediaEnabled)) {
      return request.url == _server?.indexUri.toString() ||
              request.url == 'about:blank'
          ? NavigationDecision.navigate
          : NavigationDecision.prevent;
    }
    final uri = Uri.tryParse(request.url);
    if (uri != null &&
        uri.scheme != 'https' &&
        uri.scheme != 'velaria-app' &&
        widget.config.isUrlAllowed(uri)) {
      return NavigationDecision.navigate;
    }
    return NavigationDecision.prevent;
  }

  Future<void> _handlePageFinished(String url, int seq) async {
    if (_server != null && url != _server!.indexUri.toString()) return;
    if (!mounted || seq != _loadSeq) return;
    if (widget.config.bridge.sessionId != _loadedSessionId) return;
    if (!_pageReady || _loadError != null) {
      setState(() {
        _pageReady = true;
        _loadError = null;
      });
    }
    await _pushThemeToWebView(widget.config.theme);
    if (!mounted ||
        seq != _loadSeq ||
        widget.config.bridge.sessionId != _loadedSessionId) {
      return;
    }
    await _pushStateToWebView();
    if (!mounted ||
        seq != _loadSeq ||
        widget.config.bridge.sessionId != _loadedSessionId) {
      return;
    }
    _syncStorySubscription();
    await _measureContentHeight(seq);
  }

  Future<void> _pushStateToWebView() {
    final payload = widget.config.bridge.encodedState;
    return _runJsSafe(statePushScript(payload));
  }

  Future<void> _pushThemeToWebView(VelaTheme theme) {
    final payload = encodeSafeInlineJson(<String, Object?>{
      'kind': theme.kind.name,
      'brightness': theme.isDark ? 'dark' : 'light',
      'vars': buildVelariaThemeCssVars(theme),
    });
    return _runJsSafe(
      'window.__velariaUpdateTheme && window.__velariaUpdateTheme($payload);',
    );
  }

  Future<void> _measureContentHeight(int expectedSeq) async {
    if (!mounted || expectedSeq != _loadSeq || widget.config.fixedHeight) {
      return;
    }
    try {
      final raw = await _controller.runJavaScriptReturningResult(
        _kMeasureScrollHeightJs,
      );
      if (!mounted || expectedSeq != _loadSeq) return;
      final parsed = _parseMeasuredHeight(raw);
      if (parsed == null || !parsed.isFinite || parsed <= 0) return;
      _applyMeasuredHeight(parsed);
    } catch (_) {}
  }

  static double? _parseMeasuredHeight(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) {
      final cleaned = raw.trim().replaceAll('"', '').replaceAll("'", '');
      return double.tryParse(cleaned);
    }
    return null;
  }

  void _onBridgeStateChanged() {
    if (!mounted || !_pageReady || _loadError != null) return;
    if (widget.config.bridge.sessionId != _loadedSessionId) return;
    final seq = _loadSeq;
    unawaited(() async {
      await _pushStateToWebView();
      if (!mounted ||
          seq != _loadSeq ||
          widget.config.bridge.sessionId != _loadedSessionId) {
        return;
      }
      await _measureContentHeight(seq);
    }());
  }

  void _onBridgeHostScript() {
    final entry = widget.config.bridge.hostScriptListenable.value;
    if (entry == null || entry.seq <= _lastHostScriptSeq) return;
    _lastHostScriptSeq = entry.seq;
    if (!mounted || !_pageReady || _loadError != null) return;
    if (widget.config.bridge.sessionId != _loadedSessionId) return;
    unawaited(_runJsSafe(entry.script));
  }

  static bool _themeChanged(VelaTheme a, VelaTheme b) {
    if (a.kind != b.kind || a.canvas != b.canvas) return true;
    return !mapEquals(buildVelariaThemeCssVars(a), buildVelariaThemeCssVars(b));
  }

  @override
  void didUpdateWidget(covariant VelariaPlatformWebView oldWidget) {
    super.didUpdateWidget(oldWidget);

    final bridgeChanged = oldWidget.config.bridge != widget.config.bridge;
    if (bridgeChanged) {
      oldWidget.config.bridge.stateListenable.removeListener(
        _onBridgeStateChanged,
      );
      oldWidget.config.bridge.hostScriptListenable.removeListener(
        _onBridgeHostScript,
      );
      _lastHostScriptSeq =
          widget.config.bridge.hostScriptListenable.value?.seq ?? 0;
      widget.config.bridge.stateListenable.addListener(_onBridgeStateChanged);
      widget.config.bridge.hostScriptListenable.addListener(
        _onBridgeHostScript,
      );
    }

    final hasRaw =
        widget.config.rawHtml.isNotEmpty || oldWidget.config.rawHtml.isNotEmpty;
    final htmlChanged = hasRaw
        ? (widget.config.rawHtml != oldWidget.config.rawHtml ||
              widget.config.enableDispatchApi !=
                  oldWidget.config.enableDispatchApi)
        : widget.config.sandboxedHtml != oldWidget.config.sandboxedHtml;

    final themeChanged = _themeChanged(
      oldWidget.config.theme,
      widget.config.theme,
    );

    final sessionChanged = widget.config.bridge.sessionId != _loadedSessionId;
    final remoteChanged =
        widget.config.remoteMediaEnabled !=
            oldWidget.config.remoteMediaEnabled ||
        widget.config.effectiveRemoteMediaReader !=
            oldWidget.config.effectiveRemoteMediaReader;
    if (htmlChanged ||
        widget.config.story != oldWidget.config.story ||
        sessionChanged ||
        remoteChanged ||
        (bridgeChanged &&
            (widget.config.bridge.assetAccess != null ||
                oldWidget.config.bridge.assetAccess != null))) {
      unawaited(_initAndLoad(updateBackground: themeChanged));
      return;
    }

    if (themeChanged) {
      unawaited(_setBackgroundColorSafe(widget.config.background));
      if (_pageReady && _loadError == null) {
        unawaited(_pushThemeToWebView(widget.config.theme));
      }
    }

    if (bridgeChanged && _pageReady && _loadError == null) {
      _onBridgeStateChanged();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _detachStory?.call();
    ++_loadSeq;
    _server?.invalidate();
    unawaited(_server?.close());
    unawaited(_controller.removeJavaScriptChannel('VelariaHost'));
    // webview_flutter 在 Debug 下要求 HTML 非空。
    unawaited(_controller.loadHtmlString('<!doctype html>'));
    widget.config.bridge.stateListenable.removeListener(_onBridgeStateChanged);
    widget.config.bridge.hostScriptListenable.removeListener(
      _onBridgeHostScript,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.config.theme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasFixedHeight =
            widget.config.fixedHeight || constraints.hasTightHeight;
        final minH = widget.config.minHeight ?? kVelariaWebViewMinHeight;
        final maxH = widget.config.maxHeight ?? kVelariaWebViewMaxHeight;
        final initialH =
            widget.config.initialHeight ?? kVelariaWebViewDefaultHeight;
        final targetHeight = resolveVelariaAdaptiveWebViewHeight(
          measuredHeight: _rawContentHeight,
          minHeight: minH,
          maxHeight: maxH,
          initialHeight: initialH,
          maxConstraint: constraints.hasBoundedHeight
              ? constraints.maxHeight
              : null,
        );
        final effectiveUpper = constraints.hasBoundedHeight &&
                constraints.maxHeight < maxH
            ? constraints.maxHeight
            : maxH;
        final scrollThreshold = hasFixedHeight
            ? constraints.maxHeight
            : effectiveUpper;
        final needsInnerScroll =
            _rawContentHeight != null && _rawContentHeight! > scrollThreshold;

        final gestureRecognizers = widget.config.fixedHeight
            ? const <Factory<OneSequenceGestureRecognizer>>{
                Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
              }
            : <Factory<OneSequenceGestureRecognizer>>{
                const Factory<HorizontalDragGestureRecognizer>(
                  HorizontalDragGestureRecognizer.new,
                ),
                if (needsInnerScroll)
                  const Factory<VerticalDragGestureRecognizer>(
                    VerticalDragGestureRecognizer.new,
                  ),
              };

        final content = ColoredBox(
          color: widget.config.background,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              WebViewWidget(
                controller: _controller,
                gestureRecognizers: gestureRecognizers,
              ),
              if (_loadError != null)
                ColoredBox(
                  key: const Key('vela_platform_webview_error'),
                  color: theme.canvas,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 16,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.error_outline_rounded,
                            size: 22,
                            color: theme.terracotta,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '互动面板加载失败',
                            style: VelaTypography.ui(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: theme.ink,
                            ),
                          ),
                          const SizedBox(height: 12),
                          VelaPillButton(
                            key: const Key('vela_platform_webview_retry_btn'),
                            label: '重试',
                            icon: Icons.refresh_rounded,
                            variant: VelaButtonVariant.secondary,
                            size: VelaButtonSize.sm,
                            onPressed: () => unawaited(_initAndLoad()),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                IgnorePointer(
                  ignoring: _pageReady,
                  child: AnimatedOpacity(
                    opacity: _pageReady ? 0.0 : 1.0,
                    duration: velaDuration(context, VelaMotion.microMs),
                    curve: VelaMotion.curve,
                    child: ColoredBox(
                      color: widget.config.background,
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.widgets_outlined,
                              size: 15,
                              color: theme.teaGold.withValues(alpha: 0.72),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '加载互动面板…',
                              style: VelaTypography.ui(
                                fontSize: 12,
                                color: theme.inkFaint,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

        if (hasFixedHeight) {
          return SizedBox.expand(child: content);
        }

        return AnimatedContainer(
          key: const Key('vela_platform_webview_box'),
          duration: velaDuration(context, VelaMotion.microMs),
          curve: VelaMotion.curve,
          height: targetHeight,
          child: content,
        );
      },
    );
  }
}
