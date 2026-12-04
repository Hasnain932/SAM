part of 'main.dart';

// ---------------------------------------------------------------------------
// App colours: one palette (soft white + blue), read through the k... getters in
// theme_widgets.dart.
// ---------------------------------------------------------------------------
class AppPalette {
  final String id;
  final String label;
  final bool light;
  final Color bgTop, bgMid, bgBottom, surface, surfaceHi;
  final Color glass, glassBorder, accentLine, outline;
  final Color accent, accent2, button, present, violet;
  final Color absent, absent2, muted, labelBlue, glow;
  final Color text, textDim, hint, nameText;
  final Color fillLo, fillMid, fillHi;
  final Color subtleCard, panelField, track, fieldFill;
  final Color cardA, cardB;
  final Color navBar;
  final Color mint, amber;

  const AppPalette({
    required this.id,
    required this.label,
    required this.light,
    required this.bgTop,
    required this.bgMid,
    required this.bgBottom,
    required this.surface,
    required this.surfaceHi,
    required this.glass,
    required this.glassBorder,
    required this.accentLine,
    required this.outline,
    required this.accent,
    required this.accent2,
    required this.button,
    required this.present,
    required this.violet,
    required this.absent,
    required this.absent2,
    required this.muted,
    required this.labelBlue,
    required this.glow,
    required this.text,
    required this.textDim,
    required this.hint,
    required this.nameText,
    required this.fillLo,
    required this.fillMid,
    required this.fillHi,
    required this.subtleCard,
    required this.panelField,
    required this.track,
    required this.fieldFill,
    required this.cardA,
    required this.cardB,
    required this.navBar,
    required this.mint,
    required this.amber,
  });

  // The one and only app palette: the navy-blue glass look, lightened so it
  // matches the app icon (indigo -> blue -> teal) instead of being too dark.
  static const navy = AppPalette(
    id: 'navy',
    label: 'Soft Blue',
    light: true,
    bgTop: Color(0xFFF1F5FC),
    bgMid: Color(0xFFE9F0FA),
    bgBottom: Color(0xFFDFE9F7),
    surface: Color(0xFFF8FAFE),
    surfaceHi: Color(0xFFE6EEFB),
    glass: Color(0xFFF9FBFE),
    glassBorder: Color(0xFFD3E1F6),
    accentLine: Color(0xFF9DB8EE),
    outline: Color(0x1F1E3A8A),
    accent: Color(0xFF0E9AD0),
    accent2: Color(0xFF2563EB),
    button: Color(0xFF2563EB),
    present: Color(0xFF0E9AD0),
    violet: Color(0xFF3B8BEB),
    absent: Color(0xFFE8445F),
    absent2: Color(0xFFD12348),
    muted: Color(0xFF5B6B8C),
    labelBlue: Color(0xFF1E4FC2),
    glow: Color(0x00000000),
    text: Color(0xFF0F2350),
    textDim: Color(0xFF3E4E70),
    hint: Color(0xFF8794B0),
    nameText: Color(0xFF0F2350),
    fillLo: Color(0x0F2563EB),
    fillMid: Color(0x1A2563EB),
    fillHi: Color(0x2E2563EB),
    subtleCard: Color(0xFFF3F7FD),
    panelField: Color(0xFFE8F0FC),
    track: Color(0xFFD3E1F8),
    fieldFill: Color(0xFFF1F6FD),
    cardA: Color(0xFFE2ECFF),
    cardB: Color(0xFFD5EBFA),
    navBar: Color(0xFFE9F0FA),
    mint: Color(0xFF0E9F8E),
    amber: Color(0xFFD97706),
  );

  static const all = [navy];

  static AppPalette byId(String id) => navy;
}

// The palette that is on screen right now.
AppPalette _pal = AppPalette.navy;

// The app has a single colour theme now (no theme picker). This small
// controller only exists so the rest of the app keeps working unchanged.
class ThemeController {
  static final ValueNotifier<String> current = ValueNotifier<String>('navy');
  static String get effective => current.value;
  static Future<void> init() async {}
  static void startListening() {}
}
