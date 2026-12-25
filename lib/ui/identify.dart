import 'package:material_ui/material_ui.dart' hide Title;

import '../core/app.dart';
import '../core/models.dart';
import '../core/tmdb.dart' show TmdbHit;
import 'shell.dart' show openDetails;
import 'show_art.dart';
import 'theme.dart';

/// Pesquisa manual, para o dono dizer qual é o filme ou a série de um arquivo.
/// Com [replace], a tela de detalhes aberta dá lugar à do título escolhido.
Future<void> identify(BuildContext context, Title t, {bool replace = false}) async {
  final nav = Navigator.of(context);
  final id = await nav.push<String>(MaterialPageRoute(builder: (_) => ShowCover.of(t) ? ShowArtPage(t) : IdentifyPage(t)));
  if (id == null || !replace || !nav.mounted) return;
  final now = app.catalog[id];
  if (now == null || now.deleted || id == t.id) return;
  nav.pop();
  openDetails(nav.context, now);
}

/// Lista do que o app não reconheceu sozinho.
class UnidentifiedPage extends StatelessWidget {
  const UnidentifiedPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Identificar títulos')),
        body: ListenableBuilder(
          listenable: app,
          builder: (context, _) {
            final all = app.unidentified;
            if (all.isEmpty) {
              return const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Todos os títulos foram reconhecidos. Para trocar um que ficou errado, abra-o e toque no lápis.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 16))));
            }
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(children: [
                  for (final t in all)
                    ListTile(
                        leading: Icon(t.isSeries ? Icons.tv_outlined : Icons.movie_outlined),
                        title: Text(t.name),
                        subtitle: Text(t.allFiles.firstOrNull?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted)),
                        trailing: const Icon(Icons.search),
                        onTap: () => identify(context, t)),
                ]),
              ),
            );
          },
        ),
      );
}

class IdentifyPage extends StatefulWidget {
  final Title title;
  const IdentifyPage(this.title, {super.key});
  @override
  State<IdentifyPage> createState() => _IdentifyPageState();
}

class _IdentifyPageState extends State<IdentifyPage> {
  late final text = TextEditingController(text: widget.title.name);
  List<TmdbHit>? hits;
  String? error, saving;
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
    final n = ++_n;
    setState(() {
      hits = null;
      error = null;
    });
    try {
      final r = await app.searchTmdb(text.text);
      if (mounted && n == _n) setState(() => hits = r);
    } catch (e) {
      if (mounted && n == _n) setState(() => error = friendly(e));
    }
  }

  Future<void> _choose(TmdbHit h) async {
    setState(() => saving = h.id);
    final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    try {
      final now = await app.fixTitle(widget.title, h.id);
      messenger.showSnackBar(SnackBar(content: Text(now ? 'Pronto. A mudança chega às outras contas em cerca de 1 minuto.' : 'Salvo. O computador que guarda este vídeo aplica a mudança em até 10 minutos.')));
      if (mounted) nav.pop(h.id);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = null);
      toast(context, friendly(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget note(String t) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 16))));
    return PopScope(
      canPop: saving == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('Qual é este título?')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Arquivo: ${widget.title.allFiles.firstOrNull?.name ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted)),
                  const SizedBox(height: 12),
                  TextField(
                      controller: text,
                      enabled: saving == null,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: InputDecoration(labelText: 'Nome, ou link do IMDb', suffixIcon: IconButton(tooltip: 'Pesquisar', icon: const Icon(Icons.search), onPressed: _search))),
                ]),
              ),
              Expanded(
                child: error != null
                    ? note(error!)
                    : hits == null
                        ? const Center(child: CircularProgressIndicator())
                        : hits!.isEmpty
                            ? note('Nada encontrado. Tente o nome original ou cole o link do IMDb.')
                            : ListView(children: [for (final h in hits!) _tile(h)]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _tile(TmdbHit h) => InkWell(
        onTap: saving == null ? () => _choose(h) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 60, height: 90, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Img(imageUrl(h.poster, 'w342')))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(h.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                Text([h.isSeries ? 'Série' : 'Filme', if (h.year != null) '${h.year}', if (h.originalName.isNotEmpty && h.originalName != h.name) h.originalName].join(' · '), style: const TextStyle(color: muted)),
                if (h.overview.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(h.overview, maxLines: 2, overflow: TextOverflow.ellipsis)),
              ]),
            ),
            if (saving == h.id) const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
        ),
      );
}
