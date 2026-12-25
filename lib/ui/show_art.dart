import 'package:material_ui/material_ui.dart' hide Title;

import '../core/app.dart';
import '../core/models.dart';
import '../core/music.dart';
import 'identify.dart';
import 'shell.dart' show side;
import 'theme.dart';

/// Show que não está no TMDB: a capa é a foto do artista, com o nome por cima.
class ShowCover extends StatelessWidget {
  final Title t;
  final bool wide, label;
  const ShowCover(this.t, {super.key, this.wide = false, this.label = true});

  static bool of(Title t) => t.isShow && !t.identified;

  @override
  Widget build(BuildContext context) {
    final url = imageUrl(wide ? t.backdrop : t.poster, 'w500');
    final color = profileColors[t.name.codeUnits.fold(0, (a, c) => a + c) % (profileColors.length - 1)];
    final plain = DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, bg, .25)!, Color.lerp(color, bg, .85)!])),
        child: Align(alignment: const Alignment(0, -.35), child: Icon(Icons.music_note, size: 56, color: Colors.white.withValues(alpha: .35))));
    return Stack(fit: StackFit.expand, children: [
      plain,
      if (url != null) Img(url, onError: plain),
      if (label) ...[
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [.35, 1], colors: [Color(0x00000000), Color(0xE6000000)]))),
        Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(t.name, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Bebas', fontSize: 19, height: 1.05)),
          ),
        ),
      ],
    ]);
  }
}

/// Troca da imagem de um show, só para o dono.
class ShowArtPage extends StatefulWidget {
  final Title title;
  const ShowArtPage(this.title, {super.key});
  @override
  State<ShowArtPage> createState() => _ShowArtPageState();
}

class _ShowArtPageState extends State<ShowArtPage> {
  late final text = TextEditingController(text: widget.title.cast.firstOrNull ?? MusicCatalog.artistsIn(widget.title.name).lastOrNull ?? widget.title.name);
  List<ShowArt>? found;
  String? error;
  bool saving = false;
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = text.text.trim(), n = ++_n;
    if (q.isEmpty) return;
    if (q.startsWith('https://')) {
      return setState(() {
        error = null;
        found = [ShowArt('Imagem do link', 'Link', q)];
      });
    }
    setState(() => found = error = null);
    try {
      final r = await app.searchShowArt(q);
      if (mounted && n == _n) setState(() => found = r);
    } catch (e) {
      if (mounted && n == _n) setState(() => error = friendly(e));
    }
  }

  Future<void> _choose(ShowArt a) async {
    setState(() => saving = true);
    final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    try {
      await app.setShowArt(widget.title.id, a);
      messenger.showSnackBar(const SnackBar(content: Text('Pronto. A imagem chega às outras contas em cerca de 1 minuto.')));
      if (mounted) nav.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      toast(context, friendly(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget note(String t) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 16))));
    return Scaffold(
      appBar: AppBar(title: const Text('Imagem do show')),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
                controller: text,
                enabled: !saving,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(labelText: 'Artista, disco ou link de uma imagem', suffixIcon: IconButton(tooltip: 'Pesquisar', icon: const Icon(Icons.search), onPressed: _search))),
            TextButton(
                onPressed: saving
                    ? null
                    : () async {
                        final nav = Navigator.of(context);
                        final id = await nav.push<String>(MaterialPageRoute(builder: (_) => IdentifyPage(widget.title)));
                        if (id != null && mounted) nav.pop(id);
                      },
                child: const Text('Procurar este show no TMDB')),
          ]),
        ),
        Expanded(
          child: error != null
              ? note(error!)
              : found == null || saving
                  ? const Center(child: CircularProgressIndicator())
                  : found!.isEmpty
                      ? note('Nada encontrado. Tente só o nome do artista, ou cole o link de uma imagem.')
                      : GridView.builder(
                          padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 32),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, mainAxisExtent: 210, crossAxisSpacing: 10, mainAxisSpacing: 10),
                          itemCount: found!.length,
                          itemBuilder: (_, i) {
                            final a = found![i];
                            return Tappable(
                                label: '${a.kind}: ${a.name}',
                                onTap: () => _choose(a),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Expanded(child: Img(a.image, fallback: 'Não consegui abrir esta imagem')),
                                  Padding(padding: const EdgeInsets.all(6), child: Text('${a.kind}: ${a.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                                ]));
                          }),
        ),
      ]),
    );
  }
}
