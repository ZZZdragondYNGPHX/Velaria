import 'package:flutter/material.dart';

const kImmersiveCanvas = Color(0xff090d19);

/// Velaria 四大材质态。
enum VelaMaterialKind {
  /// 浅色前台：暖绒纸页
  stageLight,

  /// 浅色设置：冷静石膏工坊
  workshopLight,

  /// 深色前台：暗场剧幕
  stageDark,

  /// 深色设置：黑曜石工坊
  workshopDark,
}

/// 严格圆角阶梯（8 / 12 / 18 / 999）。
abstract final class VelaRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 18;
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}

/// 统一动效曲线与节奏常数。
abstract final class VelaMotion {
  static const Curve curve = Curves.easeOutCubic;

  /// 微反馈（悬停、按钮、切换）
  static const int microMs = 150;

  /// MD3 零重叠顺序转场（FadeThrough）：
  /// 入场 175ms（前 35% 即 61.25ms 严格保持 opacity 0.0），离场 55ms（即使中途打断也必然 < 55ms 清零，数学上封死 A→B→C 叠影）。
  static const int fadeThroughMs = 175;
  static const int fadeThroughReverseMs = 55;
  static const Curve fadeThroughOutCurve = Curves.easeIn;
  static const Curve fadeThroughInCurve = Interval(
    0.35,
    1.0,
    curve: Curves.easeOutCubic,
  );

  /// 透明等待期指针保护：当 `animation.value <= 0.001` 时禁用点击，防止不可见层抢占交互。
  static Widget guardTransparentPointer({
    required Animation<double> animation,
    required Widget child,
  }) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (_, inner) => IgnorePointer(
        ignoring: animation.value <= 0.001,
        child: inner,
      ),
    );
  }

  /// 抽屉、弹框与边栏展开
  static const int drawerMs = 200;

  /// CG 交叉淡变与舞台转场
  static const int cgFadeMs = 360;

  /// 原文引文回跳呼吸脉冲
  static const int anchorPulseMs = 1200;

  /// 星图三波星光召回涟漪
  static const int recallRippleMs = 1800;
}

/// 应用级减动效开关容器，与系统 `MediaQuery.disableAnimationsOf` 合并生效。
class VelaMotionScope extends InheritedWidget {
  const VelaMotionScope({
    super.key,
    required this.reduceMotion,
    required super.child,
  });

  final bool reduceMotion;

  static VelaMotionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VelaMotionScope>();

  @override
  bool updateShouldNotify(VelaMotionScope oldWidget) =>
      reduceMotion != oldWidget.reduceMotion;
}

/// 判断当前上下文是否应启用减动效（系统设置或应用开关任一开启即生效）。
bool velaReduceMotion(BuildContext context) {
  final systemDisabled = MediaQuery.disableAnimationsOf(context);
  final appReduced = VelaMotionScope.maybeOf(context)?.reduceMotion ?? false;
  return systemDisabled || appReduced;
}

/// 根据减动效偏好返回统一动效时长（减动效时归零）。
Duration velaDuration(BuildContext context, int ms) {
  if (ms <= 0 || velaReduceMotion(context)) {
    return Duration.zero;
  }
  return Duration(milliseconds: ms);
}

/// 跨平台优雅 CJK 排版与等宽数字基准。
abstract final class VelaTypography {
  static const String serifFamily = 'Noto Serif CJK SC';
  static const List<String> serifFallback = <String>[
    'Source Han Serif SC',
    'Songti SC',
    'STSong',
    'Georgia',
    'serif',
  ];

  static const String sansFamily = 'Noto Sans CJK SC';
  static const List<String> sansFallback = <String>[
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'Noto Sans SC',
    'sans-serif',
  ];

  static const String monoFamily = 'JetBrains Mono';
  static const List<String> monoFallback = <String>[
    'Noto Sans Mono CJK SC',
    'Fira Code',
    'SFMono-Regular',
    'Menlo',
    'Consolas',
    'monospace',
  ];

  /// 书页正文排版：默认 17px / 1.82 行高，可选衬线或无衬线。
  static TextStyle reading({
    bool serif = true,
    double scale = 1.0,
    Color? color,
    FontWeight fontWeight = FontWeight.w400,
    FontStyle fontStyle = FontStyle.normal,
  }) {
    final fontSize = (serif ? 17.0 : 16.5) * scale;
    return TextStyle(
      fontFamily: serif ? serifFamily : sansFamily,
      fontFamilyFallback: serif ? serifFallback : sansFallback,
      fontSize: fontSize,
      height: 1.82,
      letterSpacing: serif ? 0.2 : 0.1,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      color: color,
    );
  }

  /// 标题衬线排版。
  static TextStyle editorialTitle({
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: serifFamily,
      fontFamilyFallback: serifFallback,
      fontSize: fontSize,
      height: 1.35,
      letterSpacing: 0.15,
      fontWeight: fontWeight,
      color: color,
    );
  }

  /// 界面常规无衬线排版。
  static TextStyle ui({
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w400,
    double height = 1.48,
    Color? color,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: sansFamily,
      fontFamilyFallback: sansFallback,
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      color: color,
    );
  }

  /// 数据、计数、时间戳专用等宽数字排版，强制启用 `FontFeature.tabularFigures()`。
  static TextStyle tabular({
    double fontSize = 12.5,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    bool monospace = false,
  }) {
    return TextStyle(
      fontFamily: monospace ? monoFamily : sansFamily,
      fontFamilyFallback: monospace ? monoFallback : sansFallback,
      fontSize: fontSize,
      height: 1.35,
      fontWeight: fontWeight,
      color: color,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }

  /// 等宽代码与提示词快照排版。
  static TextStyle mono({
    double fontSize = 12.5,
    Color? color,
    double height = 1.55,
  }) {
    return TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      height: height,
      color: color,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }
}

/// 三源融合视觉系统核心主题扩展：
/// 暖绒纸页 / 冷静石膏工坊 / 暗场剧幕 / 黑曜石工坊。
@immutable
class VelaTheme extends ThemeExtension<VelaTheme> {
  const VelaTheme({
    required this.kind,
    required this.brightness,
    required this.isWorkshop,
    required this.canvas,
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceHover,
    required this.surfaceActive,
    required this.frosted,
    required this.scrim,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.inkSoft,
    required this.inkFaint,
    required this.terracotta,
    required this.terracottaInk,
    required this.terracottaSoft,
    required this.teaGold,
    required this.teaGoldSoft,
    required this.teaGoldBorder,
    required this.teaGoldBright,
    required this.entity,
    required this.entityFill,
    required this.event,
    required this.eventFill,
    required this.loop,
    required this.rift,
    required this.success,
    required this.danger,
    required this.dotGrid,
    required this.vignette,
    required this.shadowColor,
  });

  final VelaMaterialKind kind;
  final Brightness brightness;
  final bool isWorkshop;

  /// 画布底色
  final Color canvas;

  /// 主精装页 / 面板表层
  final Color surface;

  /// 次层 / 浮层
  final Color surfaceAlt;

  /// 悬停态底色
  final Color surfaceHover;

  /// 激活态底色
  final Color surfaceActive;

  /// 克制磨砂条底色
  final Color frosted;

  /// 弹框与抽屉遮罩
  final Color scrim;

  /// 1px 细边
  final Color border;

  /// 强调细边
  final Color borderStrong;

  /// 主墨色
  final Color ink;

  /// 柔墨 / 次墨色
  final Color inkSoft;

  /// 淡墨 / 辅助说明色
  final Color inkFaint;

  /// 主操作强调色：赤陶丝绒
  final Color terracotta;
  final Color terracottaInk;
  final Color terracottaSoft;

  /// 点睛强调色：琥珀茶金（荧光笔 / 扫光 / 灯箱拉帘 / 金边 / 星图高光）
  final Color teaGold;
  final Color teaGoldSoft;
  final Color teaGoldBorder;
  final Color teaGoldBright;

  /// 星盘矿物语义色
  final Color entity;
  final Color entityFill;
  final Color event;
  final Color eventFill;
  final Color loop;
  final Color rift;
  final Color success;
  final Color danger;

  /// 手稿点阵与暗角
  final Color dotGrid;
  final Color vignette;
  final Color shadowColor;

  bool get isDark => brightness == Brightness.dark;

  /// 浅色前台「暖绒纸页」
  static const VelaTheme stageLight = VelaTheme(
    kind: VelaMaterialKind.stageLight,
    brightness: Brightness.light,
    isWorkshop: false,
    canvas: Color(0xFFF5F1E9),
    surface: Color(0xFFFCFBF7),
    surfaceAlt: Color(0xFFEFE9DF),
    surfaceHover: Color(0xFFE8E0D4),
    surfaceActive: Color(0xFFDFD5C6),
    frosted: Color(0xE0FCFBF7),
    scrim: Color(0x6B211D19),
    border: Color(0xFFDFD6C7),
    borderStrong: Color(0xFFC8BCA8),
    ink: Color(0xFF211D19),
    inkSoft: Color(0xFF645C54),
    inkFaint: Color(0xFF91887E),
    terracotta: Color(0xFFC85228),
    terracottaInk: Color(0xFFFFFBF7),
    terracottaSoft: Color(0x1AC85228),
    teaGold: Color(0xFFA6752D),
    teaGoldSoft: Color(0x1FA6752D),
    teaGoldBorder: Color(0x52A6752D),
    teaGoldBright: Color(0xFFD49424),
    entity: Color(0xFF2C5266),
    entityFill: Color(0xFFEAF1F3),
    event: Color(0xFFB85D3B),
    eventFill: Color(0xFFF7EAE3),
    loop: Color(0xFFC88A2B),
    rift: Color(0xFF7A4B7B),
    success: Color(0xFF25855A),
    danger: Color(0xFFB83232),
    dotGrid: Color(0x2166523A),
    vignette: Color(0x1A725634),
    shadowColor: Color(0x17211D19),
  );

  /// 浅色设置「冷静石膏工坊」
  static const VelaTheme workshopLight = VelaTheme(
    kind: VelaMaterialKind.workshopLight,
    brightness: Brightness.light,
    isWorkshop: true,
    canvas: Color(0xFFECEAE5),
    surface: Color(0xFFF7F6F3),
    surfaceAlt: Color(0xFFE3E0D9),
    surfaceHover: Color(0xFFDCD8D0),
    surfaceActive: Color(0xFFD2CEC5),
    frosted: Color(0xE6F7F6F3),
    scrim: Color(0x661C1B19),
    border: Color(0xFFDCD8D0),
    borderStrong: Color(0xFFC4BFB6),
    ink: Color(0xFF211D19),
    inkSoft: Color(0xFF645C54),
    inkFaint: Color(0xFF8C8780),
    terracotta: Color(0xFFC85228),
    terracottaInk: Color(0xFFFFFBF7),
    terracottaSoft: Color(0x1AC85228),
    teaGold: Color(0xFFA6752D),
    teaGoldSoft: Color(0x1CA6752D),
    teaGoldBorder: Color(0x4DA6752D),
    teaGoldBright: Color(0xFFD49424),
    entity: Color(0xFF2C5266),
    entityFill: Color(0xFFE8EFF1),
    event: Color(0xFFB85D3B),
    eventFill: Color(0xFFF4E8E2),
    loop: Color(0xFFC88A2B),
    rift: Color(0xFF7A4B7B),
    success: Color(0xFF25855A),
    danger: Color(0xFFB83232),
    dotGrid: Color(0x1A595651),
    vignette: Color(0x1445423D),
    shadowColor: Color(0x141F1C18),
  );

  /// 深色前台「暗场剧幕」
  static const VelaTheme stageDark = VelaTheme(
    kind: VelaMaterialKind.stageDark,
    brightness: Brightness.dark,
    isWorkshop: false,
    canvas: Color(0xFF141316),
    surface: Color(0xFF1B1C22),
    surfaceAlt: Color(0xFF23252E),
    surfaceHover: Color(0xFF2A2D38),
    surfaceActive: Color(0xFF323643),
    frosted: Color(0xDB1B1C22),
    scrim: Color(0xB80A0B0F),
    border: Color.fromRGBO(255, 255, 255, 0.09),
    borderStrong: Color.fromRGBO(255, 255, 255, 0.17),
    ink: Color(0xFFEFEAE1),
    inkSoft: Color(0xFF9B958C),
    inkFaint: Color(0xFF6F6A63),
    terracotta: Color(0xFFE06D44),
    terracottaInk: Color(0xFF16110F),
    terracottaSoft: Color(0x26E06D44),
    teaGold: Color(0xFFDDA958),
    teaGoldSoft: Color(0x24DDA958),
    teaGoldBorder: Color(0x57DDA958),
    teaGoldBright: Color(0xFFF2C66D),
    entity: Color(0xFF6FA3B5),
    entityFill: Color(0xFF1E2F36),
    event: Color(0xFFD97757),
    eventFill: Color(0xFF38221B),
    loop: Color(0xFFE0A94D),
    rift: Color(0xFFB584B8),
    success: Color(0xFF4EA67B),
    danger: Color(0xFFE06060),
    dotGrid: Color(0x16EFEAE1),
    vignette: Color(0x700A0806),
    shadowColor: Color(0x66000000),
  );

  /// 深色设置「黑曜石工坊」
  static const VelaTheme workshopDark = VelaTheme(
    kind: VelaMaterialKind.workshopDark,
    brightness: Brightness.dark,
    isWorkshop: true,
    canvas: Color(0xFF0E1015),
    surface: Color(0xFF151821),
    surfaceAlt: Color(0xFF1C202C),
    surfaceHover: Color(0xFF232837),
    surfaceActive: Color(0xFF2B3143),
    frosted: Color(0xE0151821),
    scrim: Color(0xC407080C),
    border: Color.fromRGBO(255, 255, 255, 0.07),
    borderStrong: Color.fromRGBO(255, 255, 255, 0.14),
    ink: Color(0xFFEFEAE1),
    inkSoft: Color(0xFF9B958C),
    inkFaint: Color(0xFF676A75),
    terracotta: Color(0xFFE06D44),
    terracottaInk: Color(0xFF16110F),
    terracottaSoft: Color(0x26E06D44),
    teaGold: Color(0xFFDDA958),
    teaGoldSoft: Color(0x21DDA958),
    teaGoldBorder: Color(0x52DDA958),
    teaGoldBright: Color(0xFFF2C66D),
    entity: Color(0xFF6FA3B5),
    entityFill: Color(0xFF1B2B33),
    event: Color(0xFFD97757),
    eventFill: Color(0xFF321E18),
    loop: Color(0xFFE0A94D),
    rift: Color(0xFFB584B8),
    success: Color(0xFF4EA67B),
    danger: Color(0xFFE06060),
    dotGrid: Color(0x14ECEAE4),
    vignette: Color(0x7A06070B),
    shadowColor: Color(0x73000000),
  );

  /// 按亮暗与工坊域获取对应主题。
  static VelaTheme resolve({
    required Brightness brightness,
    bool workshop = false,
  }) {
    if (brightness == Brightness.dark) {
      return workshop ? workshopDark : stageDark;
    }
    return workshop ? workshopLight : stageLight;
  }

  /// 获取当前 `Theme` 携带的 `VelaTheme`，若未挂载则按当前亮度回退。
  static VelaTheme of(BuildContext context) {
    final ext = Theme.of(context).extension<VelaTheme>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark
        ? stageDark
        : stageLight;
  }

  static VelaTheme? maybeOf(BuildContext context) =>
      Theme.of(context).extension<VelaTheme>();

  /// 返回同明暗下的工坊材质。
  VelaTheme toWorkshop() => isDark ? workshopDark : workshopLight;

  /// 返回同明暗下的前台剧幕/纸页材质。
  VelaTheme toStage() => isDark ? stageDark : stageLight;

  @override
  VelaTheme copyWith({
    VelaMaterialKind? kind,
    Brightness? brightness,
    bool? isWorkshop,
    Color? canvas,
    Color? surface,
    Color? surfaceAlt,
    Color? surfaceHover,
    Color? surfaceActive,
    Color? frosted,
    Color? scrim,
    Color? border,
    Color? borderStrong,
    Color? ink,
    Color? inkSoft,
    Color? inkFaint,
    Color? terracotta,
    Color? terracottaInk,
    Color? terracottaSoft,
    Color? teaGold,
    Color? teaGoldSoft,
    Color? teaGoldBorder,
    Color? teaGoldBright,
    Color? entity,
    Color? entityFill,
    Color? event,
    Color? eventFill,
    Color? loop,
    Color? rift,
    Color? success,
    Color? danger,
    Color? dotGrid,
    Color? vignette,
    Color? shadowColor,
  }) {
    return VelaTheme(
      kind: kind ?? this.kind,
      brightness: brightness ?? this.brightness,
      isWorkshop: isWorkshop ?? this.isWorkshop,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      surfaceActive: surfaceActive ?? this.surfaceActive,
      frosted: frosted ?? this.frosted,
      scrim: scrim ?? this.scrim,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      inkFaint: inkFaint ?? this.inkFaint,
      terracotta: terracotta ?? this.terracotta,
      terracottaInk: terracottaInk ?? this.terracottaInk,
      terracottaSoft: terracottaSoft ?? this.terracottaSoft,
      teaGold: teaGold ?? this.teaGold,
      teaGoldSoft: teaGoldSoft ?? this.teaGoldSoft,
      teaGoldBorder: teaGoldBorder ?? this.teaGoldBorder,
      teaGoldBright: teaGoldBright ?? this.teaGoldBright,
      entity: entity ?? this.entity,
      entityFill: entityFill ?? this.entityFill,
      event: event ?? this.event,
      eventFill: eventFill ?? this.eventFill,
      loop: loop ?? this.loop,
      rift: rift ?? this.rift,
      success: success ?? this.success,
      danger: danger ?? this.danger,
      dotGrid: dotGrid ?? this.dotGrid,
      vignette: vignette ?? this.vignette,
      shadowColor: shadowColor ?? this.shadowColor,
    );
  }

  @override
  VelaTheme lerp(covariant ThemeExtension<VelaTheme>? other, double t) {
    if (other is! VelaTheme) return this;
    return VelaTheme(
      kind: t < 0.5 ? kind : other.kind,
      brightness: t < 0.5 ? brightness : other.brightness,
      isWorkshop: t < 0.5 ? isWorkshop : other.isWorkshop,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      surfaceActive: Color.lerp(surfaceActive, other.surfaceActive, t)!,
      frosted: Color.lerp(frosted, other.frosted, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSoft: Color.lerp(inkSoft, other.inkSoft, t)!,
      inkFaint: Color.lerp(inkFaint, other.inkFaint, t)!,
      terracotta: Color.lerp(terracotta, other.terracotta, t)!,
      terracottaInk: Color.lerp(terracottaInk, other.terracottaInk, t)!,
      terracottaSoft: Color.lerp(terracottaSoft, other.terracottaSoft, t)!,
      teaGold: Color.lerp(teaGold, other.teaGold, t)!,
      teaGoldSoft: Color.lerp(teaGoldSoft, other.teaGoldSoft, t)!,
      teaGoldBorder: Color.lerp(teaGoldBorder, other.teaGoldBorder, t)!,
      teaGoldBright: Color.lerp(teaGoldBright, other.teaGoldBright, t)!,
      entity: Color.lerp(entity, other.entity, t)!,
      entityFill: Color.lerp(entityFill, other.entityFill, t)!,
      event: Color.lerp(event, other.event, t)!,
      eventFill: Color.lerp(eventFill, other.eventFill, t)!,
      loop: Color.lerp(loop, other.loop, t)!,
      rift: Color.lerp(rift, other.rift, t)!,
      success: Color.lerp(success, other.success, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dotGrid: Color.lerp(dotGrid, other.dotGrid, t)!,
      vignette: Color.lerp(vignette, other.vignette, t)!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
    );
  }
}

/// 构建完整 Material 3 `ThemeData`，彻底消除默认灰紫与 Material 后台感。
ThemeData buildVelaThemeData(VelaTheme tokens) {
  final colorScheme = ColorScheme(
    brightness: tokens.brightness,
    primary: tokens.terracotta,
    onPrimary: tokens.terracottaInk,
    secondary: tokens.teaGold,
    onSecondary: tokens.isDark ? const Color(0xFF16120D) : const Color(0xFFFFFBF5),
    error: tokens.danger,
    onError: Colors.white,
    surface: tokens.surface,
    onSurface: tokens.ink,
    surfaceContainerLowest: tokens.canvas,
    surfaceContainerLow: tokens.surface,
    surfaceContainer: tokens.surfaceAlt,
    surfaceContainerHigh: tokens.surfaceHover,
    surfaceContainerHighest: tokens.surfaceActive,
    onSurfaceVariant: tokens.inkSoft,
    outline: tokens.border,
    outlineVariant: tokens.borderStrong,
    shadow: tokens.shadowColor,
    scrim: tokens.scrim,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: tokens.brightness,
    colorScheme: colorScheme,
    fontFamily: VelaTypography.sansFamily,
    fontFamilyFallback: VelaTypography.sansFallback,
  );

  return base.copyWith(
    scaffoldBackgroundColor: tokens.canvas,
    canvasColor: tokens.canvas,
    dividerColor: tokens.border,
    visualDensity: tokens.isWorkshop
        ? VisualDensity.compact
        : VisualDensity.standard,
    extensions: <ThemeExtension<dynamic>>[tokens],
    textTheme: base.textTheme
        .apply(
          fontFamily: VelaTypography.sansFamily,
          fontFamilyFallback: VelaTypography.sansFallback,
          bodyColor: tokens.ink,
          displayColor: tokens.ink,
        )
        .copyWith(
          headlineSmall: VelaTypography.editorialTitle(
            fontSize: 22,
            color: tokens.ink,
          ),
          titleLarge: VelaTypography.editorialTitle(
            fontSize: 19,
            color: tokens.ink,
          ),
          titleMedium: VelaTypography.ui(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: tokens.ink,
          ),
          bodyLarge: VelaTypography.ui(
            fontSize: 14.5,
            color: tokens.ink,
          ),
          bodyMedium: VelaTypography.ui(
            fontSize: 14,
            height: 1.58,
            color: tokens.ink,
          ),
          bodySmall: VelaTypography.ui(
            fontSize: 12.5,
            height: 1.45,
            color: tokens.inkSoft,
          ),
          labelMedium: VelaTypography.ui(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: tokens.inkSoft,
          ),
        ),
    dividerTheme: DividerThemeData(
      color: tokens.border,
      thickness: 1,
      space: 1,
    ),
    iconTheme: IconThemeData(color: tokens.inkSoft, size: 18),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surface,
      isDense: tokens.isWorkshop,
      hintStyle: VelaTypography.ui(fontSize: 13.5, color: tokens.inkFaint),
      labelStyle: VelaTypography.ui(fontSize: 13.5, color: tokens.inkSoft),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: VelaRadius.mdAll,
        borderSide: BorderSide(color: tokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: VelaRadius.mdAll,
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: VelaRadius.mdAll,
        borderSide: BorderSide(color: tokens.teaGold, width: 1.4),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 380),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: VelaRadius.smAll,
        border: Border.all(color: tokens.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: tokens.shadowColor,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      textStyle: VelaTypography.ui(fontSize: 12, color: tokens.ink),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll<double>(5),
      radius: const Radius.circular(VelaRadius.pill),
      thumbColor: WidgetStatePropertyAll<Color>(
        tokens.inkFaint.withValues(alpha: 0.35),
      ),
    ),
  );
}

/// 便捷作用域：将子树切换至与当前明暗匹配的「工坊」材质（石膏浅底 / 黑曜石暗底）。
/// 始终保持固定的 `Theme` 祖先层级，切换 `enabled` 时绝不重建子树状态（如舞台草稿与滚动位置）。
class VelaWorkshopScope extends StatelessWidget {
  const VelaWorkshopScope({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final parentTheme = Theme.of(context);
    if (!enabled) {
      return Theme(data: parentTheme, child: child);
    }
    final parentTokens = VelaTheme.of(context);
    final workshopTokens = parentTokens.toWorkshop();
    if (parentTokens.kind == workshopTokens.kind) {
      return Theme(data: parentTheme, child: child);
    }
    return Theme(
      data: buildVelaThemeData(workshopTokens),
      child: child,
    );
  }
}
