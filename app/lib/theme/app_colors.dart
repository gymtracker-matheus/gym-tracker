import 'package:flutter/material.dart';

// GYM TRACKER R002: paleta própria (fundo #101419 / #F3F5F7, superfícies #20282E / #FFFFFF,
// destaque #39D7AB / #12866B). No tema claro o verde é escurecido onde vira texto ou fundo de botão
// (#0F7A61 destaque, 4,8:1; #0B5C49 botão, 7,9:1 com branco) para atender ao contraste WCAG.
// Cores semânticas (info, alerta, erro, sucesso) mantidas.
@immutable
class GymColors extends ThemeExtension<GymColors> {
  const GymColors({
    required this.pageBg,
    required this.bg,
    required this.bgRaised,
    required this.bgRaised2,
    required this.border,
    required this.navBg,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.ember,
    required this.emberDeep,
    required this.onEmber,
    required this.emberSoft,
    required this.emberShadow,
    required this.accent,
    required this.accentSoft,
    required this.brass,
    required this.sage,
    required this.sageSoft,
    required this.mutedFill,
    required this.heatEmpty,
    required this.info,
    required this.warn,
    required this.danger,
  });

  final Color pageBg;
  final Color bg;
  final Color bgRaised;
  final Color bgRaised2;
  final Color border;
  final Color navBg;
  final Color text;
  final Color textSecondary;
  final Color textTertiary;
  final Color ember;
  final Color emberDeep;
  final Color onEmber;
  final Color emberSoft;
  final Color emberShadow;
  final Color accent;
  final Color accentSoft;
  final Color brass;
  final Color sage;
  final Color sageSoft;
  final Color mutedFill;
  final Color heatEmpty;
  final Color info;
  final Color warn;
  final Color danger;

  static const dark = GymColors(
    pageBg: Color(0xFF101419),
    bg: Color(0xFF101419),
    bgRaised: Color(0xFF20282E),
    bgRaised2: Color(0xFF2A343B),
    border: Color(0xFF3A464E),
    navBg: Color(0xE6101419),
    text: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFA3AEB6),
    textTertiary: Color(0xFF8A969F),
    ember: Color(0xFF39D7AB),
    emberDeep: Color(0xFF2BB892),
    onEmber: Color(0xFF06221A),
    emberSoft: Color(0x2639D7AB),
    emberShadow: Color(0x80000000),
    accent: Color(0xFF39D7AB),
    accentSoft: Color(0x2939D7AB),
    brass: Color(0xFFD4A65A),
    sage: Color(0xFF8FA377),
    sageSoft: Color(0x298FA377),
    mutedFill: Color(0xFF263037),
    heatEmpty: Color(0xFF1B2228),
    info: Color(0xFF7FA8C9),
    warn: Color(0xFFE0B15A),
    danger: Color(0xFFE5674C),
  );

  static const amoled = GymColors(
    pageBg: Color(0xFF000000),
    bg: Color(0xFF000000),
    bgRaised: Color(0xFF12171B),
    bgRaised2: Color(0xFF1E252A),
    border: Color(0xFF2E373D),
    navBg: Color(0xE6000000),
    text: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFA3AEB6),
    textTertiary: Color(0xFF8A969F),
    ember: Color(0xFF39D7AB),
    emberDeep: Color(0xFF2BB892),
    onEmber: Color(0xFF06221A),
    emberSoft: Color(0x2639D7AB),
    emberShadow: Color(0x80000000),
    accent: Color(0xFF39D7AB),
    accentSoft: Color(0x2939D7AB),
    brass: Color(0xFFD4A65A),
    sage: Color(0xFF8FA377),
    sageSoft: Color(0x298FA377),
    mutedFill: Color(0xFF1A2025),
    heatEmpty: Color(0xFF151A1E),
    info: Color(0xFF7FA8C9),
    warn: Color(0xFFE0B15A),
    danger: Color(0xFFE5674C),
  );

  static const light = GymColors(
    pageBg: Color(0xFFF3F5F7),
    bg: Color(0xFFF3F5F7),
    bgRaised: Color(0xFFFFFFFF),
    bgRaised2: Color(0xFFE6EAEE),
    border: Color(0xFFD5DBE1),
    navBg: Color(0xF2FFFFFF),
    text: Color(0xFF111820),
    textSecondary: Color(0xFF4A5661),
    textTertiary: Color(0xFF5F6B76),
    ember: Color(0xFF0B5C49),
    emberDeep: Color(0xFF08493A),
    onEmber: Color(0xFFFFFFFF),
    emberSoft: Color(0x1F12866B),
    emberShadow: Color(0x2612866B),
    accent: Color(0xFF0F7A61),
    accentSoft: Color(0x1F12866B),
    brass: Color(0xFF8A6B41),
    sage: Color(0xFF3D7A52),
    sageSoft: Color(0x1F3D7A52),
    mutedFill: Color(0xFFE3E8EC),
    heatEmpty: Color(0xFFE1E6EA),
    info: Color(0xFF3268A0),
    warn: Color(0xFF9A6A12),
    danger: Color(0xFFC0392B),
  );

  @override
  GymColors copyWith({
    Color? pageBg,
    Color? bg,
    Color? bgRaised,
    Color? bgRaised2,
    Color? border,
    Color? navBg,
    Color? text,
    Color? textSecondary,
    Color? textTertiary,
    Color? ember,
    Color? emberDeep,
    Color? onEmber,
    Color? emberSoft,
    Color? emberShadow,
    Color? accent,
    Color? accentSoft,
    Color? brass,
    Color? sage,
    Color? sageSoft,
    Color? mutedFill,
    Color? heatEmpty,
    Color? info,
    Color? warn,
    Color? danger,
  }) {
    return GymColors(
      pageBg: pageBg ?? this.pageBg,
      bg: bg ?? this.bg,
      bgRaised: bgRaised ?? this.bgRaised,
      bgRaised2: bgRaised2 ?? this.bgRaised2,
      border: border ?? this.border,
      navBg: navBg ?? this.navBg,
      text: text ?? this.text,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      ember: ember ?? this.ember,
      emberDeep: emberDeep ?? this.emberDeep,
      onEmber: onEmber ?? this.onEmber,
      emberSoft: emberSoft ?? this.emberSoft,
      emberShadow: emberShadow ?? this.emberShadow,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      brass: brass ?? this.brass,
      sage: sage ?? this.sage,
      sageSoft: sageSoft ?? this.sageSoft,
      mutedFill: mutedFill ?? this.mutedFill,
      heatEmpty: heatEmpty ?? this.heatEmpty,
      info: info ?? this.info,
      warn: warn ?? this.warn,
      danger: danger ?? this.danger,
    );
  }

  @override
  GymColors lerp(GymColors? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return GymColors(
      pageBg: c(pageBg, other.pageBg),
      bg: c(bg, other.bg),
      bgRaised: c(bgRaised, other.bgRaised),
      bgRaised2: c(bgRaised2, other.bgRaised2),
      border: c(border, other.border),
      navBg: c(navBg, other.navBg),
      text: c(text, other.text),
      textSecondary: c(textSecondary, other.textSecondary),
      textTertiary: c(textTertiary, other.textTertiary),
      ember: c(ember, other.ember),
      emberDeep: c(emberDeep, other.emberDeep),
      onEmber: c(onEmber, other.onEmber),
      emberSoft: c(emberSoft, other.emberSoft),
      emberShadow: c(emberShadow, other.emberShadow),
      accent: c(accent, other.accent),
      accentSoft: c(accentSoft, other.accentSoft),
      brass: c(brass, other.brass),
      sage: c(sage, other.sage),
      sageSoft: c(sageSoft, other.sageSoft),
      mutedFill: c(mutedFill, other.mutedFill),
      heatEmpty: c(heatEmpty, other.heatEmpty),
      info: c(info, other.info),
      warn: c(warn, other.warn),
      danger: c(danger, other.danger),
    );
  }
}

extension GymColorsX on BuildContext {
  GymColors get gc => Theme.of(this).extension<GymColors>()!;
}
