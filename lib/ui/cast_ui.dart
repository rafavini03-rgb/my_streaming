import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../cast/cast.dart';
import '../cast/controller.dart';
import '../cast/discovery.dart';
import '../core/app.dart';
import '../core/local_server.dart';
import '../native.dart';
import 'theme.dart';
import 'versions_ui.dart';

class CastButton extends StatelessWidget {
  final VoidCallback? onConnected;
  const CastButton({super.key, this.onConnected});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cast,
        builder: (_, _) => IconButton(
          tooltip: cast.active ? 'Conectado a ${cast.device!.name}' : 'Assistir na TV',
          icon: Icon(cast.active ? Icons.cast_connected : Icons.cast, color: cast.active ? accent : Colors.white),
          onPressed: () => showCastSheet(context, onConnected: onConnected),
        ),
      );
}

Future<void> showCastSheet(BuildContext context, {VoidCallback? onConnected}) async {
  if (cast.active) return showRemote(context);
  final ok = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, constraints: const BoxConstraints(maxWidth: 560), builder: (_) => const _DeviceSheet());
  if (ok == true) onConnected?.call();
}

class _DeviceSheet extends StatefulWidget {
  const _DeviceSheet();
  @override
  State<_DeviceSheet> createState() => _DeviceSheetState();
}

class _DeviceSheetState extends State<_DeviceSheet> {
  final found = <CastDevice>[];
  StreamSubscription<CastDevice>? _sub;
  Timer? _tick;
  bool searching = true;
  String? address, problem;

  @override
  void initState() {
    super.initState();
    _search();
    _openBrowserMode();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
  }

  void _search() {
    _sub?.cancel();
    setState(() {
      searching = true;
      problem = null;
    });
    _sub = Discovery.search(app.client).listen((d) => setState(() => found.any((x) => x.id == d.id) ? null : found.add(d)),
        onError: (_) {}, onDone: () => mounted ? setState(() => searching = false) : null);
  }

  Future<void> _openBrowserMode() async {
    try {
      await app.server.start();
      app.server.tvEnabled = true;
      final ips = await LocalServer.addresses();
      if (mounted && ips.isNotEmpty) setState(() => address = '${ips.first}:${app.server.port}');
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    if (cast.device?.kind != CastKind.browser) app.server.tvEnabled = false;
    super.dispose();
  }

  Future<void> _connect(CastDevice d) async {
    setState(() => problem = null);
    try {
      await cast.connect(d);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => problem = 'Não consegui conectar a ${d.name}. Confira se ela está ligada e no mesmo Wi-Fi.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final online = app.server.tv.online;
    return ListenableBuilder(
      listenable: cast,
      builder: (_, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: Text('Assistir na TV', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600))),
              if (searching || cast.connecting)
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              else
                TextButton(onPressed: _search, child: const Text('Procurar de novo')),
            ]),
            if (problem != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(problem!, style: const TextStyle(color: Color(0xFFFF8A8A)))),
            for (final d in found)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(d.kind == CastKind.chromecast ? Icons.cast : Icons.tv),
                title: Text(d.name),
                subtitle: Text(cast.connecting && cast.device?.id == d.id ? 'Conectando' : d.kindLabel, style: const TextStyle(color: muted)),
                onTap: cast.connecting ? null : () => _connect(d),
              ),
            if (found.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(searching ? 'Procurando TVs no seu Wi-Fi.' : 'Nenhuma TV encontrada. Ela precisa estar ligada e no mesmo Wi-Fi deste aparelho.', style: const TextStyle(color: muted))),
            const Divider(height: 28),
            const Text('Sua TV não apareceu?', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if (address != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.language),
                title: Text(online ? 'TV conectada pelo navegador' : 'Abra o navegador da TV e digite'),
                subtitle: online
                    ? const Text('Toque em Usar para assistir nela', style: TextStyle(color: muted))
                    : SelectableText(address!, style: const TextStyle(fontSize: 24, color: Colors.white, fontWeight: FontWeight.w600)),
                trailing: online
                    ? FilledButton(onPressed: () => _connect(CastDevice(CastKind.browser, 'browser', 'Navegador da TV', address!.split(':').first)), child: const Text('Usar'))
                    : null,
              ),
            if (Native.canMirror)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.screen_share_outlined),
                title: const Text('Espelhar a tela'),
                subtitle: const Text('Mostra a tela inteira na TV. Neste modo o aparelho fica ocupado com o vídeo.', style: TextStyle(color: muted)),
                onTap: () async {
                  if (!await Native.openMirroring() && context.mounted) setState(() => problem = 'Este aparelho não tem espelhamento de tela.');
                },
              ),
          ]),
        ),
      ),
    );
  }
}

/// Faixa no rodapé enquanto a TV toca.
class CastBar extends StatelessWidget {
  const CastBar({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cast,
        builder: (_, _) {
          if (!cast.active) return const SizedBox.shrink();
          final t = cast.playing, s = cast.status;
          final f = s.duration.inSeconds == 0 ? 0.0 : (s.position.inSeconds / s.duration.inSeconds).clamp(0.0, 1.0);
          return Material(
            color: panelHigh,
            child: InkWell(
              onTap: () => showRemote(context),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                LinearProgressIndicator(value: s.state == CastState.loading ? null : f, minHeight: 2, backgroundColor: Colors.white12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(children: [
                    const Icon(Icons.cast_connected, color: accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t?.label ?? 'Escolha o que assistir', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(cast.error ?? cast.device!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
                      ]),
                    ),
                    if (t != null) IconButton(tooltip: s.state == CastState.paused ? 'Continuar' : 'Pausar', icon: Icon(s.state == CastState.paused ? Icons.play_arrow : Icons.pause), onPressed: cast.toggle),
                    IconButton(tooltip: 'Desconectar da TV', icon: const Icon(Icons.close), onPressed: cast.disconnect),
                  ]),
                ),
              ]),
            ),
          );
        },
      );
}

Future<void> showRemote(BuildContext context) => showModalBottomSheet(
    context: context, isScrollControlled: true, constraints: const BoxConstraints(maxWidth: 560), builder: (_) => const _Remote());

class _Remote extends StatefulWidget {
  const _Remote();
  @override
  State<_Remote> createState() => _RemoteState();
}

class _RemoteState extends State<_Remote> {
  double? drag;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cast,
        builder: (context, _) {
          if (!cast.active) {
            return const SizedBox(height: 160, child: Center(child: Text('A TV foi desconectada.')));
          }
          final t = cast.playing, s = cast.status;
          final total = s.duration.inSeconds.toDouble();
          final next = t?.episode == null ? null : t!.title.nextAfter(t.episode!);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(cast.device!.name, style: const TextStyle(color: muted)),
                const SizedBox(height: 4),
                Text(t?.label ?? 'Escolha um título para tocar na TV', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                if (cast.error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(cast.error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF8A8A)))),
                if (t != null) ...[
                  Slider(
                      value: (drag ?? s.position.inSeconds.toDouble()).clamp(0, total <= 0 ? 1 : total),
                      max: total <= 0 ? 1 : total,
                      onChanged: total <= 0 ? null : (v) => setState(() => drag = v),
                      onChangeEnd: (v) {
                        cast.seek(Duration(seconds: v.round()));
                        setState(() => drag = null);
                      }),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(fmt(Duration(seconds: (drag ?? s.position.inSeconds).round()))), Text(fmt(s.duration))]),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton(iconSize: 36, tooltip: 'Voltar 10 segundos', icon: const Icon(Icons.replay_10), onPressed: () => cast.seek(s.position - const Duration(seconds: 10))),
                    const SizedBox(width: 16),
                    s.state == CastState.loading
                        ? const SizedBox(width: 72, height: 72, child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                        : IconButton.filled(iconSize: 48, tooltip: s.state == CastState.paused ? 'Continuar' : 'Pausar', icon: Icon(s.state == CastState.paused ? Icons.play_arrow : Icons.pause), onPressed: cast.toggle),
                    const SizedBox(width: 16),
                    IconButton(iconSize: 36, tooltip: 'Avançar 10 segundos', icon: const Icon(Icons.forward_10), onPressed: () => cast.seek(s.position + const Duration(seconds: 10))),
                  ]),
                ],
                if (cast.device!.kind != CastKind.browser)
                  Row(children: [const Icon(Icons.volume_up, color: muted), Expanded(child: Slider(value: cast.volume, onChanged: (v) => setState(() => cast.volume = v), onChangeEnd: cast.setVolume))]),
                Wrap(spacing: 12, alignment: WrapAlignment.center, children: [
                  if (t != null && t.files.length > 1)
                    OutlinedButton.icon(
                        onPressed: () async {
                          final f = await pickVersion(context, t, current: cast.file);
                          if (f == null || f == cast.file) return;
                          final at = cast.status.position;
                          await app.chooseVersion(t.title, f, tv: true);
                          await cast.play(t, file: f, from: at).catchError((Object e) {
                            if (context.mounted) toast(context, friendly(e));
                          });
                        },
                        icon: const Icon(Icons.high_quality_outlined),
                        label: Text(cast.file?.version ?? 'Versão')),
                  if (next != null) OutlinedButton.icon(onPressed: () => cast.play(PlayTarget(t!.title, next, null)).catchError((_) {}), icon: const Icon(Icons.skip_next), label: const Text('Próximo episódio')),
                  TextButton(
                      onPressed: () {
                        cast.disconnect();
                        Navigator.pop(context);
                      },
                      child: const Text('Desconectar da TV')),
                ]),
              ]),
            ),
          );
        },
      );
}

