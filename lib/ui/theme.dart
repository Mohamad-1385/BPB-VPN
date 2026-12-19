import 'package:flutter/material.dart';

import '../models/theme_color.dart';

// The app's look in one place: the design values below, and [buildTheme], which applies
// them to every Material component. Restyle here rather than in individual widgets.
//
// The visual language is "Aether": frosted-glass cards floating over a soft aurora wash,
// with a coloured glow on the things that matter (the power button, the connected status).

// region shapes

// Corner radii follow the card's role: the big status card is the hero and gets the
// extra-large shape; the smaller cards around it share one radius so they read as a group.

/// Status card.
const kHeroRadius = 30.0;

/// Traffic, usage and banner cards.
const kCardRadius = 22.0;

/// Material's default card radius, for the other cards in the app.
const kSmallCardRadius = 16.0;

/// Dialogs (Material's default radius).
const kDialogRadius = 30.0;

/// Menus and dropdown lists.
const kMenuRadius = 16.0;

/// Text fields and dropdown fields, like the small cards they sit in.
const kInputRadius = 16.0;

/// Superellipse ("squircle") corners everywhere: they blend into the edges more smoothly
/// than circular ones.
RoundedSuperellipseBorder roundedShape(
  double radius, {
  BorderSide side = BorderSide.none,
}) => RoundedSuperellipseBorder(
  borderRadius: BorderRadius.circular(radius),
  side: side,
);

// endregion

// region glass & aurora

/// The frosted-glass surface of the home cards: a light diagonal gradient, a hairline rim and
/// a soft drop shadow — over [AuroraBackground] it reads as glass, over plain surfaces as a
/// clean card. [glow] adds a coloured outer bloom (the connected status, the power button).
BoxDecoration glassDecoration(
  ColorScheme scheme, {
  double radius = kCardRadius,
  Color? glow,
  double glowBlur = 32,
  double glowAlpha = 0.38,
}) {
  final dark = scheme.brightness == Brightness.dark;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          ? const [
              Color(0x2EFFFFFF), // 18% white — the lit top edge
              Color(0x14FFFFFF), // 8% white
              Color(0x09FFFFFF), // 3.5% white
            ]
          : const [
              Color(0xF2FFFFFF), // 95% white — the lit top edge
              Color(0xD9FFFFFF), // 85% white
              Color(0x8CFFFFFF), // 55% white
            ],
    ),
    border: Border.all(
      color: dark
          ? const Color(0x24FFFFFF) // 14% white rim
          : const Color(0xF2FFFFFF),
      width: 0.8,
    ),
    boxShadow: [
      if (glow != null)
        BoxShadow(
          color: glow.withValues(alpha: glowAlpha),
          blurRadius: glowBlur,
          spreadRadius: -4,
          offset: const Offset(0, 8),
        ),
      BoxShadow(
        color: dark
            ? Colors.black.withValues(alpha: 0.40)
            : Colors.black.withValues(alpha: 0.08),
        blurRadius: 24,
        spreadRadius: -6,
        offset: const Offset(0, 10),
      ),
    ],
  );
}

/// The app background: a deep night-to-ink wash (dark) or a cool paper wash (light), with
/// three soft aurora blobs of the theme's own colour. Everything is static and clipped into
/// repaint boundaries, so it costs one paint and never animates.
class AuroraBackground extends StatelessWidget {
  const AuroraBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF0B1020), Color(0xFF070A12)]
              : const [Color(0xFFF4F7FF), Color(0xFFEDF1FB)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _AuroraPainter(
                a: scheme.primary,
                b: scheme.tertiary,
                c: scheme.secondary,
                strength: dark ? 0.26 : 0.30,
              ),
            ),
          ),
          RepaintBoundary(child: child),
        ],
      ),
    );
  }
}

/// Three fixed radial glows; painted once (the painter itself never changes state).
class _AuroraPainter extends CustomPainter {
  const _AuroraPainter({
    required this.a,
    required this.b,
    required this.c,
    required this.strength,
  });

  final Color a;
  final Color b;
  final Color c;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    void blob(Color color, Offset center, double radius, double alpha) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    blob(a, Offset(size.width * 0.9, -size.height * 0.02), size.width * 0.85, strength);
    blob(b, Offset(-size.width * 0.25, size.height * 0.32), size.width * 0.75, strength * 0.8);
    blob(c, Offset(size.width * 1.05, size.height * 0.72), size.width * 0.7, strength * 0.7);
  }

  @override
  bool shouldRepaint(_AuroraPainter old) =>
      old.a != a || old.b != b || old.c != c || old.strength != strength;
}

/// The Aether app mark: a rounded tile with the letter A over a theme-coloured gradient.
class AetherMark extends StatelessWidget {
  const AetherMark({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.33),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.45),
            blurRadius: 18,
            spreadRadius: -2,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Image.asset(
        'assets/images/aether_logo.png',
        fit: BoxFit.cover,
        // The bundled shield; falls back to the letter if the asset is missing.
        errorBuilder: (_, _, _) => Container(
          alignment: Alignment.center,
          color: scheme.primary,
          child: Text(
            'A',
            style: TextStyle(
              color: scheme.onPrimary,
              fontSize: size * 0.56,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

// endregion

// region form spacing

/// Space between stacked fields in a form card (fragments, noises).
const kFieldGap = 16.0;

/// Space on each side of the "–" between a min and a max field.
const kRangeDashGap = 12.0;

// endregion

/// The app theme for [brightness], with the palette seeded from [color] (picked in Settings).
ThemeData buildTheme(Brightness brightness, ThemeColor color) {
  final scheme = ColorScheme.fromSeed(
    seedColor: color.seed,
    brightness: brightness,
  );
  final theme = _buildTheme(scheme);
  // No letter spacing: Material's (up to 0.5) is tuned for Roboto. It's applied to the finished
  // theme's text styles, which already carry the colors and font; to turn it off, return
  // `theme` instead.
  // return theme.copyWith(textTheme: _withoutLetterSpacing(theme.textTheme));
  return theme;
}

/// Scales the localized theme's Baloo [TextTheme] styles by 1.1× without touching
/// explicit `monospace` styles or overriding system accessibility text scaling.
ThemeData scaleThemeText(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(fontSizeFactor: 1.1),
  primaryTextTheme: theme.primaryTextTheme.apply(fontSizeFactor: 1.1),
);

ThemeData _buildTheme(ColorScheme scheme) {
  final inputDecoration = InputDecorationTheme(
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(kInputRadius),
    ),
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Baloo',
    // The home and wizard paint their own aurora (their Scaffolds opt in with a transparent
    // background); every other page keeps the theme's surface.
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 20),
    ),
    // Superellipse corners for every card and dialog.
    cardTheme: CardThemeData(shape: roundedShape(kSmallCardRadius)),
    dialogTheme: DialogThemeData(shape: roundedShape(kDialogRadius)),
    // One style for every text and dropdown field. For filled fields instead of outlined:
    // InputDecorationTheme(filled: true, border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: …)).
    inputDecorationTheme: inputDecoration,
    menuTheme: MenuThemeData(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(roundedShape(kMenuRadius)),
      ),
    ),
    // DropdownMenu doesn't fall back to the theme's inputDecorationTheme (it'd get Flutter's
    // 4 px corners), so its field gets the same one.
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: inputDecoration,
      menuStyle: MenuStyle(
        shape: WidgetStatePropertyAll(roundedShape(kMenuRadius)),
      ),
    ),
    // Floating messages, shaped like the small cards.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: roundedShape(kSmallCardRadius),
    ),
    // Material Symbols Rounded variable axes; tweak here to restyle every icon.
    iconTheme: IconThemeData(
      color: scheme.onSurfaceVariant,
      fill: 0,
      weight: 400,
      grade: 0,
      opticalSize: 24,
    ),
  );
}
