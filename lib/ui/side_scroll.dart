import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

/// Deixa arrastar qualquer lista com o mouse, como se faz com o dedo. O padrão
/// do Flutter no computador só aceita a roda, que não move as listas de lado.
class DragScroll extends MaterialScrollBehavior {
  const DragScroll();
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// Lista de lado, com setas nas pontas quando há mais para ver no computador.
class SideScroll extends StatefulWidget {
  final bool arrows, small;
  final Widget Function(ScrollController) builder;
  const SideScroll({super.key, required this.arrows, this.small = false, required this.builder});
  @override
  State<SideScroll> createState() => _SideScrollState();
}

class _SideScrollState extends State<SideScroll> {
  final _c = ScrollController();
  bool _before = false, _after = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool _waiting = false;

  /// Os avisos podem chegar durante a montagem da tela; as setas mudam depois.
  bool _update(Notification _) {
    if (_waiting) return false;
    _waiting = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _waiting = false;
        if (!mounted || !_c.hasClients) return;
        final b = _c.position.extentBefore > 1, a = _c.position.extentAfter > 1;
        if (b == _before && a == _after) return;
        setState(() {
          _before = b;
          _after = a;
        });
      })
      ..ensureVisualUpdate();
    return false;
  }

  void _move(int way) {
    final p = _c.position;
    _c.animateTo((p.pixels + way * p.viewportDimension * .8).clamp(0, p.maxScrollExtent), duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
  }

  Widget _arrow(int way) {
    final size = widget.small ? 32.0 : 48.0;
    return Align(
      alignment: Alignment(way.toDouble(), widget.small ? 0 : -.1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        // Fora do controle remoto e do Tab: eles já movem a lista de item em item.
        child: ExcludeFocus(
          child: IconButton(
              tooltip: way < 0 ? 'Voltar a lista' : 'Avançar a lista',
              onPressed: () => _move(way),
              iconSize: size * .65,
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(backgroundColor: const Color(0xE624242C), fixedSize: Size.square(size), minimumSize: Size.square(size), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: Icon(way < 0 ? Icons.chevron_left : Icons.chevron_right, color: Colors.white)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.builder(_c);
    if (!widget.arrows) return list;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _update,
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: _update,
        child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [list, if (_before) _arrow(-1), if (_after) _arrow(1)]),
      ),
    );
  }
}
