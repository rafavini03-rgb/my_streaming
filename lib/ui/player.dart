import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../cast/controller.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/versions.dart';
import 'cast_ui.dart';
import 'theme.dart';
import 'versions_ui.dart';

/// Toca aqui ou na TV, se houver uma conectada.
Future<void> startWatching(BuildContext context, PlayTarget t, {FileRef? file}) async {
  if (cast.active) {
    try {
      await cast.play(t, file: file);
    } catch (e) {
      if (context.mounted) toast(context, friendly(e));
    }
    return;
  }
  await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => PlayerPage(t, file: file)));
}

class PlayerPage extends StatefulWidget {
  final PlayTarget target;
  final FileRef? file;
  const PlayerPage(this.target, {super.key, this.file});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final player = Player(configuration: const PlayerConfiguration(title: 'Meu Streaming', bufferSize: 64 * 1024 * 1024));
  late final video = VideoController(player);
  final _subs = <StreamSubscription>[];
  late PlayTarget target = widget.target;
  FileRef? file;
  List<(String, String)> extraSubs = [];
  Timer? _hide, _save, _slow;
  bool stalled = false;
  bool visible = true, full = false, leaving = false;
  String? error;
  double? drag;
  int _load = 0;
  Duration _from = Duration.zero; // onde o vídeo atual começou
  Duration pos = Duration.zero, dur = Duration.zero;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable().catchError((_) {});
    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    _subs.addAll([
      player.stream.position.listen((p) => setState(() => pos = p)),
      player.stream.duration.listen((d) => setState(() {
            dur = d;
            if (d > Duration.zero) error = null;
          })),
      player.stream.buffering.listen((v) => setState(() => _watchStall(v))),
      player.stream.playing.listen((v) {
        setState(() {});
        if (!v) _persist();
      }),
      player.stream.completed.listen((v) {
        if (v) _finished();
      }),
      player.stream.error.listen((e) {
        // O mpv avisa problemas pequenos por aqui; só importa se nada abrir.
        final n = _load;
        Timer(const Duration(seconds: 5), () {
          if (mounted && n == _load && dur == Duration.zero) setState(() => error ??= 'Não consegui abrir este vídeo.');
        });
      }),
    ]);
    _save = Timer.periodic(const Duration(seconds: 30), (_) {
      if (player.state.playing) _persist();
    });
    _open(widget.target, file: widget.file);
    _poke();
  }

  Future<void> _open(PlayTarget t, {FileRef? file, Duration? from}) async {
    final n = ++_load;
    _slow?.cancel();
    setState(() {
      target = t;
      error = null;
      stalled = false;
      this.file = file; // se falhar, a lista mostra qual foi
      pos = dur = Duration.zero;
      extraSubs = [];
    });
    try {
      final (f, v) = await app.openFirst(file != null ? [file] : app.versions(t));
      if (n != _load || !mounted) return;
      this.file = f;
      final start = _from = from ?? Duration(seconds: t.progress?.started ?? false ? t.progress!.pos - 3 : 0);
      extraSubs = v.subs;
      await player.open(Media(v.url, start: start));
      // Legenda que acompanha o arquivo já entra ligada.
      if (v.subs.isNotEmpty && n == _load) {
        final s = v.subs.firstWhere((s) => s.$2.contains('pt') || s.$2 == 'Legenda', orElse: () => v.subs.first);
        await player.setSubtitleTrack(SubtitleTrack.uri(s.$1, title: s.$2));
      }
    } catch (e) {
      if (mounted && n == _load) setState(() => error = friendly(e));
    }
  }

  /// Uma versão mais leve do que a que está tocando, se houver.
  FileRef? get lighter {
    final f = file;
    if (f == null) return null;
    return app.versions(target).where((x) => x.height > 0 && x.height < f.height).fold<FileRef?>(null, (a, b) => a == null || b.height > a.height ? b : a);
  }

  /// Parado por mais de 8 segundos: a internet não dá conta desta versão.
  void _watchStall(bool waiting) {
    _slow?.cancel();
    if (!waiting) {
      stalled = false;
    } else {
      _slow = Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => stalled = true);
      });
    }
  }

  Future<void> _switchTo(FileRef f) async {
    final at = dur > Duration.zero ? pos : _from;
    await app.chooseVersion(target.title, f);
    if (mounted) await _open(target, file: f, from: at);
  }

  Future<void> _versions() async {
    _hide?.cancel();
    final f = await pickVersion(context, target, current: file);
    if (!mounted) return;
    if (f != null && f != file) await _switchTo(f);
    _poke();
  }

  void _persist() {
    if (dur > Duration.zero && pos.inSeconds > 5) app.setProgress(target.title.id, target.key, pos, dur);
  }

  Episode? get next => target.episode == null ? null : target.title.nextAfter(target.episode!);

  void _finished() {
    if (leaving || dur == Duration.zero) return;
    app.setProgress(target.title.id, target.key, dur, dur);
    final n = next;
    n == null ? _exit(persist: false) : _open(PlayTarget(target.title, n, null));
  }

  void _playNext() {
    final n = next!;
    _persist();
    _open(PlayTarget(target.title, n, null));
  }

  Future<void> _exit({bool persist = true}) async {
    if (leaving) return;
    leaving = true;
    if (persist) _persist();
    if (full) await defaultExitNativeFullscreen();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _hide?.cancel();
    _save?.cancel();
    _slow?.cancel();
    if (!leaving) _persist();
    player.dispose();
    WakelockPlus.disable().catchError((_) {});
    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([]);
    }
    super.dispose();
  }

  void _poke() {
    if (!visible) setState(() => visible = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && player.state.playing && drag == null) setState(() => visible = false);
    });
  }

  void _seek(Duration d) {
    final to = d < Duration.zero ? Duration.zero : (d > dur ? dur : d);
    player.seek(to);
    setState(() => pos = to);
    _poke();
  }

  Future<void> _fullscreen() async {
    full = !full;
    await (full ? defaultEnterNativeFullscreen() : defaultExitNativeFullscreen());
    setState(() {});
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final wasVisible = visible;
    _poke();
    switch (e.logicalKey) {
      case LogicalKeyboardKey.space || LogicalKeyboardKey.mediaPlayPause:
        player.playOrPause();
      // No controle remoto, a primeira tecla só mostra os botões.
      case LogicalKeyboardKey.select || LogicalKeyboardKey.enter when !wasVisible:
        player.playOrPause();
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.mediaRewind:
        _seek(pos - const Duration(seconds: 10));
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.mediaFastForward:
        _seek(pos + const Duration(seconds: 10));
      case LogicalKeyboardKey.keyF when app.isPc:
        _fullscreen();
      case LogicalKeyboardKey.escape:
        full ? _fullscreen() : _exit();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _tracks() async {
    _hide?.cancel();
    await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (c) => StatefulBuilder(builder: (c, set) {
              final s = player.state;
              String name(String id, String? title, String? lang, String kind) =>
                  id == 'no' ? 'Desligada' : id == 'auto' ? 'Automático' : [?title, if (lang != null) lang.toUpperCase()].join(' · ').ifEmpty('$kind $id');
              Widget item(String label, bool on, Future<void> Function() f) => ListTile(
                  dense: true,
                  title: Text(label, style: const TextStyle(fontSize: 16)),
                  trailing: on ? const Icon(Icons.check, color: accent) : null,
                  onTap: () async {
                    await f();
                    await Future.delayed(const Duration(milliseconds: 150));
                    if (c.mounted) set(() {});
                  });
              Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(t, style: const TextStyle(color: muted, fontWeight: FontWeight.w600)));
              final embedded = s.tracks.subtitle.where((t) => t.id != 'auto' && !extraSubs.any((x) => x.$2 == t.title));
              return SafeArea(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .8),
                  child: ListView(shrinkWrap: true, children: [
                    head('Áudio'),
                    for (final t in s.tracks.audio.where((t) => t.id != 'no' && t.id != 'auto'))
                      item(name(t.id, t.title, t.language, 'Áudio'), s.track.audio.id == t.id || s.track.audio.id == 'auto' && s.tracks.audio.length == 3, () => player.setAudioTrack(t)),
                    head('Legenda'),
                    for (final t in embedded) item(name(t.id, t.title, t.language, 'Legenda'), s.track.subtitle.id == t.id, () => player.setSubtitleTrack(t)),
                    for (final x in extraSubs) item(x.$2, s.track.subtitle.id == x.$1 || s.track.subtitle.title == x.$2, () => player.setSubtitleTrack(SubtitleTrack.uri(x.$1, title: x.$2))),
                    head('Velocidade'),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(spacing: 8, children: [
                        for (final r in [0.75, 1.0, 1.25, 1.5, 2.0]) ChoiceChip(label: Text('${'$r'.replaceAll('.0', '').replaceAll('.', ',')}x'), selected: s.rate == r, onSelected: (_) async {
                          await player.setRate(r);
                          set(() {});
                        }),
                      ]),
                    ),
                    const SizedBox(height: 16),
                  ]),
                ),
              );
            }));
    _poke();
  }

  void _toTv() {
    _persist();
    final t = PlayTarget(target.title, target.episode, app.stateOf(target.title.id).progress[target.key]);
    final at = pos;
    final f = file;
    final messenger = ScaffoldMessenger.of(context);
    _exit();
    cast.play(t, file: target.files.length > 1 ? null : f, from: at).catchError((Object e) {
      messenger.showSnackBar(SnackBar(content: Text(friendly(e))));
    });
  }

  @override
  Widget build(BuildContext context) {
    final playing = player.state.playing, waiting = error == null && (player.state.buffering || dur == Duration.zero);
    final left = dur - pos;
    final offerNext = next != null && dur > const Duration(minutes: 3) && left < const Duration(seconds: 40);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: MouseRegion(
          cursor: visible ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (_) => _poke(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (app.isPc) {
                player.playOrPause();
                _poke();
              } else if (visible) {
                setState(() => visible = false);
              } else {
                _poke();
              }
            },
            onDoubleTapDown: (d) {
              if (app.isPc) return;
              final w = MediaQuery.sizeOf(context).width;
              _seek(pos + Duration(seconds: d.localPosition.dx < w / 2 ? -10 : 10));
            },
            onDoubleTap: () => app.isPc ? _fullscreen() : null,
            child: Stack(fit: StackFit.expand, children: [
              Video(controller: video, controls: NoVideoControls, fill: Colors.black, subtitleViewConfiguration: SubtitleViewConfiguration(style: TextStyle(fontSize: app.isPc ? 40 : 52, height: 1.3, color: Colors.white, shadows: const [Shadow(blurRadius: 6), Shadow(blurRadius: 3)]), padding: const EdgeInsets.fromLTRB(24, 0, 24, 48))),
              if (waiting) const Center(child: CircularProgressIndicator()),
              if (error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: () => _open(target, file: file, from: _from), child: const Text('Tentar de novo')),
                      if (target.files.length > 1) TextButton(onPressed: _versions, child: const Text('Escolher outra versão')),
                    ]),
                  ),
                ),
              AnimatedOpacity(
                opacity: visible || error != null ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !visible && error == null,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB0000000), Color(0x00000000), Color(0x00000000), Color(0xD0000000)])),
                    child: SafeArea(
                      child: Column(children: [
                        Row(children: [
                          IconButton(tooltip: 'Voltar', icon: const Icon(Icons.arrow_back), onPressed: _exit),
                          const SizedBox(width: 8),
                          Expanded(child: Text(target.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                          if (target.files.length > 1)
                            TextButton.icon(onPressed: _versions, icon: const Icon(Icons.high_quality_outlined), label: Text(file == null ? 'Versão' : file!.height > 0 ? qualityName(file!.height) : file!.version, maxLines: 1)),
                          CastButton(onConnected: _toTv),
                          IconButton(tooltip: 'Áudio, legenda e velocidade', icon: const Icon(Icons.subtitles_outlined), onPressed: _tracks),
                          const SizedBox(width: 8),
                        ]),
                        const Spacer(),
                        if (error == null && !waiting)
                          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            IconButton(iconSize: 44, tooltip: 'Voltar 10 segundos', icon: const Icon(Icons.replay_10), onPressed: () => _seek(pos - const Duration(seconds: 10))),
                            const SizedBox(width: 36),
                            IconButton(iconSize: 72, tooltip: playing ? 'Pausar' : 'Continuar', icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), onPressed: () {
                              player.playOrPause();
                              _poke();
                            }),
                            const SizedBox(width: 36),
                            IconButton(iconSize: 44, tooltip: 'Avançar 10 segundos', icon: const Icon(Icons.forward_10), onPressed: () => _seek(pos + const Duration(seconds: 10))),
                          ]),
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(children: [
                            Text(fmt(drag == null ? pos : Duration(seconds: drag!.round()))),
                            Expanded(
                              child: Slider(
                                  value: (drag ?? pos.inSeconds.toDouble()).clamp(0, dur.inSeconds < 1 ? 1 : dur.inSeconds.toDouble()),
                                  max: dur.inSeconds < 1 ? 1 : dur.inSeconds.toDouble(),
                                  onChanged: dur.inSeconds < 1 ? null : (v) => setState(() => drag = v),
                                  onChangeEnd: (v) {
                                    drag = null;
                                    _seek(Duration(seconds: v.round()));
                                  }),
                            ),
                            Text(fmt(dur)),
                            if (next != null) IconButton(tooltip: 'Próximo episódio', icon: const Icon(Icons.skip_next), onPressed: _playNext),
                            if (app.isPc) IconButton(tooltip: full ? 'Sair da tela cheia' : 'Tela cheia', icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen), onPressed: _fullscreen),
                          ]),
                        ),
                        const SizedBox(height: 8),
                      ]),
                    ),
                  ),
                ),
              ),
              if (stalled && error == null && lighter != null)
                Positioned(right: 24, bottom: 88, child: FilledButton.icon(onPressed: () => _switchTo(lighter!), icon: const Icon(Icons.speed), label: Text('Está travando? Usar ${qualityName(lighter!.height)}'))),
              if (offerNext) Positioned(right: 24, bottom: 88, child: FilledButton.icon(onPressed: _playNext, icon: const Icon(Icons.skip_next), label: const Text('Próximo episódio'))),
            ]),
          ),
        ),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
