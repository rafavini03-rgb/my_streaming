import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/firebase.dart';
import '../core/models.dart';

const bg = Color(0xFF0B0B0F);
const panel = Color(0xFF17171D);
const panelHigh = Color(0xFF24242C);
const accent = Color(0xFFE5383B);
const muted = Color(0xFFA9A9B4);
const profileColors = [
  Color(0xFFE5383B), Color(0xFF2A9D8F), Color(0xFFF4A261), Color(0xFF3A86FF), Color(0xFF8338EC), Color(0xFFFFBE0B),
  Color(0xFFFF6FA3), Color(0xFF6C757D),
];

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark)
      .copyWith(primary: accent, onPrimary: Colors.white, surface: bg, onSurface: Colors.white);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: const AppBarTheme(backgroundColor: bg, surfaceTintColor: Colors.transparent),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: shape, minimumSize: const Size(48, 48), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: shape, minimumSize: const Size(48, 48), foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(48, 44))),
    inputDecorationTheme: const InputDecorationTheme(filled: true, fillColor: panelHigh, border: OutlineInputBorder(borderSide: BorderSide.none)),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: panel, surfaceTintColor: Colors.transparent, showDragHandle: true),
    dialogTheme: const DialogThemeData(backgroundColor: panel, surfaceTintColor: Colors.transparent),
    snackBarTheme: const SnackBarThemeData(backgroundColor: panelHigh, contentTextStyle: TextStyle(color: Colors.white), behavior: SnackBarBehavior.floating),
    chipTheme: const ChipThemeData(backgroundColor: panel, selectedColor: accent, side: BorderSide(color: Colors.white24), labelStyle: TextStyle(color: Colors.white)),
    navigationBarTheme: const NavigationBarThemeData(backgroundColor: Color(0xFF101015), indicatorColor: Color(0x33E5383B), surfaceTintColor: Colors.transparent, height: 64),
  );
}

class Brand extends StatelessWidget {
  final double size;
  const Brand({super.key, this.size = 30});
  @override
  Widget build(BuildContext context) =>
      Text('MEU STREAMING', style: TextStyle(fontFamily: 'Bebas', fontSize: size, color: accent, letterSpacing: 1, height: 1));
}

/// Traduz os erros para uma frase que ajude a resolver.
String friendly(Object e) {
  if (e is ApiException) {
    final c = e.code;
    if (c.contains('INVALID_LOGIN_CREDENTIALS') || c.contains('INVALID_PASSWORD') || c.contains('EMAIL_NOT_FOUND')) return 'E-mail ou senha incorretos.';
    if (c.contains('EMAIL_EXISTS')) return 'Este e-mail já tem conta. Toque em "Já tenho conta".';
    if (c.contains('WEAK_PASSWORD')) return 'Use uma senha com pelo menos 6 letras ou números.';
    if (c.contains('INVALID_EMAIL')) return 'Confira o e-mail digitado.';
    if (c.contains('TOO_MANY')) return 'Muitas tentativas. Espere alguns minutos e tente de novo.';
    if (c.contains('API key not valid') || c.contains('API_KEY_INVALID')) return 'A chave do Firebase não é válida. Confira a configuração.';
    if (c.contains('OPERATION_NOT_ALLOWED') || c.contains('CONFIGURATION_NOT_FOUND')) return 'Ative o login por e-mail e senha no Firebase.';
    if (e.denied) return 'Esta conta não tem permissão para isso.';
    if (c.contains('TMDB') && e.status == 401) return 'A chave do TMDB não é válida.';
    return c;
  }
  if (e is FormatException || e is ArgumentError) return 'O texto colado não está no formato esperado.';
  return 'Não consegui conectar. Confira a internet e tente de novo.';
}

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

class Img extends StatelessWidget {
  final String? url;
  final BoxFit fit;
  final Alignment alignment;
  final String fallback;
  final Widget? onError;
  const Img(this.url, {super.key, this.fit = BoxFit.cover, this.alignment = Alignment.center, this.fallback = '', this.onError});
  @override
  Widget build(BuildContext context) {
    Widget none() => Container(
        color: panelHigh,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(10),
        child: Text(fallback, textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)));
    if (url == null) return none();
    return CachedNetworkImage(
        imageUrl: url!,
        width: double.infinity,
        height: double.infinity,
        fit: fit,
        alignment: alignment,
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (_, _) => const ColoredBox(color: panelHigh),
        errorWidget: (_, _, _) => onError ?? none());
  }
}

/// Item clicável que cresce com o mouse ou com o controle remoto.
class Tappable extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String label;
  const Tappable({super.key, required this.child, required this.onTap, this.onLongPress, required this.label});
  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  bool _hover = false, _focus = false;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onTap,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) {
            setState(() => _focus = v);
            if (v) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 200));
          },
          actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
          child: GestureDetector(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTap: widget.onLongPress,
            child: AnimatedScale(
              scale: _hover || _focus ? 1.05 : 1,
              duration: const Duration(milliseconds: 140),
              child: Container(
                foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: _focus ? Border.all(color: Colors.white, width: 3) : null),
                child: ClipRRect(borderRadius: BorderRadius.circular(6), child: widget.child),
              ),
            ),
          ),
        ),
      );
}

class ProfileAvatar extends StatelessWidget {
  final Profile p;
  final double size;
  const ProfileAvatar(this.p, {super.key, this.size = 32});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: profileColors[p.color % profileColors.length], borderRadius: BorderRadius.circular(size * .12)),
        child: Text(p.name.isEmpty ? '?' : p.name.characters.first.toUpperCase(),
            style: TextStyle(fontFamily: 'Bebas', fontSize: size * .62, height: 1.1, color: Colors.white)),
      );
}

String fmt(Duration d) {
  final m = '${d.inMinutes % 60}'.padLeft(d.inHours > 0 ? 2 : 1, '0'), s = '${d.inSeconds % 60}'.padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
}

String minutes(int m) => m >= 60 ? '${m ~/ 60}h${m % 60 == 0 ? '' : ' ${m % 60}min'}' : '$m min';

/// Coluna centralizada para formulários.
class FormPage extends StatelessWidget {
  final List<Widget> children;
  final bool back;
  const FormPage({super.key, required this.children, this.back = false});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: back ? AppBar() : null,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ),
          ),
        ),
      );
}

/// O "G" do Google, nas cores oficiais.
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox(width: 20, height: 20, child: CustomPaint(painter: _GooglePainter()));
}

class _GooglePainter extends CustomPainter {
  const _GooglePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * .2;
    final r = Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w);
    void arc(double from, double sweep, int color) => canvas.drawArc(r, from * math.pi / 180, sweep * math.pi / 180, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = Color(color));
    arc(-150, 108, 0xFFEA4335);
    arc(150, 60, 0xFFFBBC05);
    arc(45, 105, 0xFF34A853);
    arc(0, 45, 0xFF4285F4);
    canvas.drawRect(Rect.fromLTWH(size.width / 2, size.height / 2 - w / 2, size.width / 2 - w * .05, w), Paint()..color = const Color(0xFF4285F4));
  }

  @override
  bool shouldRepaint(CustomPainter old) => false;
}
