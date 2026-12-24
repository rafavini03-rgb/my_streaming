import 'package:material_ui/material_ui.dart' hide Title;
import 'package:url_launcher/url_launcher.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/parser.dart' show normalize;
import 'admin.dart';
import 'auth_pages.dart';
import 'cast_ui.dart';
import 'details.dart';
import 'downloads_ui.dart';
import 'player.dart';
import 'theme.dart';

bool wide(BuildContext c) => MediaQuery.sizeOf(c).width >= 800;
double side(BuildContext c) => wide(c) ? 40 : 16;

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  static const tabs = [
    ('Início', Icons.home_outlined, Icons.home),
    ('Filmes', Icons.movie_outlined, Icons.movie),
    ('Séries', Icons.tv_outlined, Icons.tv),
    ('Minha lista', Icons.bookmark_border, Icons.bookmark),
    ('Buscar', Icons.search, Icons.search),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: app, builder: _page);

  Widget _page(BuildContext context, Widget? _) {
    if (app.profile == null) return const Scaffold(); // saindo do perfil
    final w = wide(context);
    final page = switch (tab) {
      0 => const HomeTab(),
      1 => const BrowseTab(series: false, key: ValueKey('f')),
      2 => const BrowseTab(series: true, key: ValueKey('s')),
      3 => const MyListTab(),
      _ => const SearchTab(),
    };
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (did, _) => did ? null : setState(() => tab = 0),
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: side(context),
          title: Row(children: [
            const Brand(),
            if (w) ...[
              const SizedBox(width: 24),
              for (var i = 0; i < tabs.length; i++)
                TextButton(onPressed: () => setState(() => tab = i), child: Text(tabs[i].$1, style: TextStyle(fontSize: 15, color: tab == i ? Colors.white : muted, fontWeight: tab == i ? FontWeight.w700 : FontWeight.w400))),
            ],
          ]),
          actions: [
            const DownloadsIcon(),
            const CastButton(),
            Padding(
              padding: EdgeInsets.only(right: side(context) - 8),
              child: IconButton(tooltip: 'Perfil e ajustes', icon: ProfileAvatar(app.profile!), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MorePage()))),
            ),
          ],
        ),
        body: Column(children: [
          if (app.offline) const _Notice('Sem conexão. Os vídeos baixados continuam funcionando.'),
          if (app.update != null) _UpdateNotice(app.update!),
          Expanded(child: page),
        ]),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          const CastBar(),
          if (!w)
            NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: (i) => setState(() => tab = i),
                destinations: [for (final t in tabs) NavigationDestination(icon: Icon(t.$2), selectedIcon: Icon(t.$3), label: t.$1)]),
        ]),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice(this.text);
  @override
  Widget build(BuildContext context) => Container(width: double.infinity, color: panelHigh, padding: EdgeInsets.symmetric(horizontal: side(context), vertical: 8), child: Text(text, style: const TextStyle(fontSize: 14)));
}

class _UpdateNotice extends StatelessWidget {
  final Map<String, dynamic> u;
  const _UpdateNotice(this.u);
  @override
  Widget build(BuildContext context) {
    final url = Uri.tryParse('${u[app.isPc ? 'windows' : 'android'] ?? ''}');
    if (url == null || url.scheme != 'https') return const SizedBox.shrink();
    return Material(
      color: accent,
      child: InkWell(
        onTap: () => launchUrl(url, mode: LaunchMode.externalApplication),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: side(context), vertical: 10),
          child: Row(children: [Expanded(child: Text('Versão ${u['version']} disponível', style: const TextStyle(fontWeight: FontWeight.w600))), const Text('Baixar'), const SizedBox(width: 6), const Icon(Icons.download, size: 20)]),
        ),
      ),
    );
  }
}

void openDetails(BuildContext context, Title t) => Navigator.push(context, MaterialPageRoute(builder: (_) => DetailsPage(t.id)));

class Poster extends StatelessWidget {
  final Title t;
  final double width;
  const Poster(this.t, {super.key, this.width = 120});
  @override
  Widget build(BuildContext context) => SizedBox(
      width: width,
      child: Tappable(label: t.name, onTap: () => openDetails(context, t), child: AspectRatio(aspectRatio: 2 / 3, child: Img(imageUrl(t.poster, 'w342'), fallback: t.name))));
}

class _ContinueCard extends StatelessWidget {
  final Title t;
  final double width;
  const _ContinueCard(this.t, this.width);
  @override
  Widget build(BuildContext context) {
    final x = app.target(t)!;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Tappable(
          label: 'Continuar ${x.label}',
          onTap: () => startWatching(context, x),
          onLongPress: () => showModalBottomSheet(
              context: context,
              builder: (c) => SafeArea(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      ListTile(leading: const Icon(Icons.info_outline), title: const Text('Ver detalhes'), onTap: () {
                        Navigator.pop(c);
                        openDetails(context, t);
                      }),
                      ListTile(leading: const Icon(Icons.close), title: const Text('Tirar de Continuar assistindo'), onTap: () {
                        Navigator.pop(c);
                        app.clearProgress(t.id);
                      }),
                    ]),
                  )),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(fit: StackFit.expand, children: [
              Img(imageUrl(x.episode?.still ?? t.backdrop, 'w500'), fallback: t.name),
              const Center(child: CircleAvatar(radius: 22, backgroundColor: Colors.black54, child: Icon(Icons.play_arrow, color: Colors.white, size: 28))),
              Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: x.progress?.fraction ?? 0, minHeight: 4, backgroundColor: Colors.white24)),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (x.episode != null) Text('T${x.episode!.s}:E${x.episode!.e} ${x.episode!.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
      ]),
    );
  }
}

class RowSection extends StatelessWidget {
  final String title;
  final List<Title> items;
  final bool resume;
  const RowSection(this.title, this.items, {super.key, this.resume = false});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final w = wide(context);
    final cw = resume ? (w ? 280.0 : 220.0) : (w ? 160.0 : 116.0);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: side(context)), child: Text(title, style: TextStyle(fontSize: w ? 21 : 18, fontWeight: FontWeight.w600))),
        const SizedBox(height: 10),
        SizedBox(
          height: resume ? cw * 9 / 16 + 52 : cw * 1.5 + 8,
          child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: side(context)),
              itemCount: items.length > 30 ? 30 : items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) => Align(alignment: Alignment.topLeft, child: resume ? _ContinueCard(items[i], cw) : Poster(items[i], width: cw))),
        ),
      ]),
    );
  }
}

/// Gêneros com mais títulos primeiro.
List<String> genresOf(List<Title> l) {
  final n = <String, int>{};
  for (final t in l) {
    for (final g in t.genres) {
      n[g] = (n[g] ?? 0) + 1;
    }
  }
  return n.keys.toList()..sort((a, b) => n[b] != n[a] ? n[b]!.compareTo(n[a]!) : a.compareTo(b));
}

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  String? _heroId; // o destaque não troca enquanto a pessoa está na tela
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final all = app.titles;
          if (all.isEmpty) return const _EmptyLibrary();
          final cats = {for (final t in all) ...t.cats}.toList()..sort();
          final hero = all.where((t) => t.id == _heroId).firstOrNull ??
              all.where((t) => t.backdrop != null && app.stateOf(t.id).progress.isEmpty).firstOrNull ??
              all.where((t) => t.backdrop != null).firstOrNull ??
              all.first;
          _heroId = hero.id;
          return RefreshIndicator(
            onRefresh: () async {
              await app.refreshAll();
              if (app.admin) await app.syncLibrary();
            },
            child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              _Hero(hero),
              RowSection('Continuar assistindo', app.continueWatching, resume: true),
              RowSection('Minha lista', [for (final t in all) if (app.stateOf(t.id).favorite) t]),
              RowSection('Adicionados recentemente', all),
              RowSection('Porque você gostou', app.recommended),
              for (final l in app.lists.values) RowSection(l.name, [for (final id in l.items) if (app.catalog[id] != null && all.contains(app.catalog[id])) app.catalog[id]!]),
              for (final c in cats) RowSection(c, [for (final t in all) if (t.cats.contains(c)) t]),
              RowSection('Filmes', [for (final t in all) if (!t.isSeries) t]),
              RowSection('Séries', [for (final t in all) if (t.isSeries) t]),
              for (final g in genresOf(all).take(10)) RowSection(g, [for (final t in all) if (t.genres.contains(g)) t]),
            ]),
          );
        },
      );
}

class _Hero extends StatelessWidget {
  final Title t;
  const _Hero(this.t);
  @override
  Widget build(BuildContext context) {
    final w = wide(context);
    final size = MediaQuery.sizeOf(context);
    final target = app.target(t);
    final fav = app.stateOf(t.id).favorite;
    return SizedBox(
      height: w ? (size.height * .62).clamp(360, 620) : (size.height * .5).clamp(320, 480),
      child: Stack(fit: StackFit.expand, children: [
        Img(imageUrl(t.backdrop, 'w1280'), alignment: Alignment.topCenter),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x000B0B0F), Color(0x000B0B0F), Color(0x990B0B0F), bg]))),
        if (w) const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xCC0B0B0F), Color(0x000B0B0F), Color(0x000B0B0F)]))),
        Positioned(
          left: side(context),
          right: side(context),
          bottom: 8,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Bebas', fontSize: w ? 68 : 46, height: 1)),
                const SizedBox(height: 8),
                TitleFacts(t),
                if (w && t.overview.isNotEmpty) ...[const SizedBox(height: 10), Text(t.overview, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, height: 1.4))],
                const SizedBox(height: 16),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  if (target != null) FilledButton.icon(onPressed: () => startWatching(context, target), icon: const Icon(Icons.play_arrow), label: Text(target.progress?.started ?? false ? 'Continuar' : 'Assistir')),
                  OutlinedButton.icon(onPressed: () => app.setFavorite(t.id, !fav), icon: Icon(fav ? Icons.check : Icons.add), label: const Text('Minha lista')),
                  if (w) OutlinedButton.icon(onPressed: () => openDetails(context, t), icon: const Icon(Icons.info_outline), label: const Text('Detalhes')),
                ]),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class TitleFacts extends StatelessWidget {
  final Title t;
  const TitleFacts(this.t, {super.key});
  @override
  Widget build(BuildContext context) {
    final n = t.seasons.where((s) => s > 0).length;
    return Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (t.rating > 0) Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.star_rounded, size: 18, color: Color(0xFFFFC857)), const SizedBox(width: 3), Text('${t.rating}'.replaceAll('.', ','))]),
      if (t.year != null) Text('${t.year}'),
      if (t.isSeries) Text(n == 1 ? '1 temporada' : '$n temporadas') else if (t.runtime > 0) Text(minutes(t.runtime)),
      if (t.genres.isNotEmpty) Text(t.genres.take(3).join(', '), style: const TextStyle(color: muted)),
    ]);
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.video_library_outlined, size: 56, color: muted),
            const SizedBox(height: 16),
            Text(app.syncing ? app.syncStatus : 'Nenhum vídeo por aqui ainda', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(app.profile?.kids ?? false ? 'Títulos dos gêneros Família e Kids aparecem neste perfil.' : app.admin ? 'Escolha as pastas do Drive ou do computador. As capas aparecem sozinhas.' : 'Assim que o acervo tiver vídeos, eles aparecem sozinhos.', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
            if (app.admin && !app.syncing) ...[const SizedBox(height: 20), FilledButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LibraryPage())), child: const Text('Escolher pastas'))],
          ]),
        ),
      );
}

class PosterGrid extends StatelessWidget {
  final List<Title> items;
  final String empty;
  const PosterGrid(this.items, {super.key, required this.empty});
  @override
  Widget build(BuildContext context) => items.isEmpty
      ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(empty, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 16))))
      : GridView.builder(
          padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 32),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: wide(context) ? 180 : 132, childAspectRatio: 2 / 3, crossAxisSpacing: 10, mainAxisSpacing: 10),
          itemCount: items.length,
          itemBuilder: (_, i) => Poster(items[i], width: double.infinity));
}

enum Sort { recent, name, year, rating }

class BrowseTab extends StatefulWidget {
  final bool series;
  const BrowseTab({super.key, required this.series});
  @override
  State<BrowseTab> createState() => _BrowseTabState();
}

class _BrowseTabState extends State<BrowseTab> {
  String? filter;
  Sort sort = Sort.recent;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final all = [for (final t in app.titles) if (t.isSeries == widget.series) t];
          final cats = {for (final t in all) ...t.cats}.toList()..sort();
          final options = {...cats, ...genresOf(all)}.toList();
          final shown = [for (final t in all) if (filter == null || t.genres.contains(filter) || t.cats.contains(filter)) t];
          switch (sort) {
            case Sort.recent:
              break;
            case Sort.name:
              shown.sort((a, b) => normalize(a.name).compareTo(normalize(b.name)));
            case Sort.year:
              shown.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
            case Sort.rating:
              shown.sort((a, b) => b.rating.compareTo(a.rating));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side(context), 8, side(context) - 8, 0),
              child: Row(children: [
                Expanded(child: Text(widget.series ? 'Séries' : 'Filmes', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
                PopupMenuButton<Sort>(
                  tooltip: 'Ordenar',
                  initialValue: sort,
                  onSelected: (v) => setState(() => sort = v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: Sort.recent, child: Text('Adicionados recentemente')),
                    PopupMenuItem(value: Sort.name, child: Text('Nome')),
                    PopupMenuItem(value: Sort.year, child: Text('Ano')),
                    PopupMenuItem(value: Sort.rating, child: Text('Nota')),
                  ],
                  child: const Padding(padding: EdgeInsets.all(12), child: Row(children: [Icon(Icons.sort, size: 20), SizedBox(width: 6), Text('Ordenar')])),
                ),
              ]),
            ),
            SizedBox(
              height: 52,
              child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: side(context)), children: [
                for (final g in [null, ...options])
                  Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(g ?? 'Todos'), showCheckmark: false, selected: filter == g, onSelected: (_) => setState(() => filter = g))),
              ]),
            ),
            Expanded(child: PosterGrid(shown, empty: widget.series ? 'Nenhuma série por aqui.' : 'Nenhum filme por aqui.')),
          ]);
        },
      );
}

class SearchTab extends StatefulWidget {
  const SearchTab({super.key});
  @override
  State<SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<SearchTab> {
  String q = '';
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final words = normalize(q).split(' ').where((w) => w.isNotEmpty).toList();
          final hits = words.isEmpty
              ? app.titles
              : [
                  for (final t in app.titles)
                    if (words.every(normalize('${t.name} ${t.originalName} ${t.genres.join(' ')} ${t.cast.join(' ')} ${t.year}').contains)) t
                ];
          return Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 12),
              child: TextField(autofocus: app.isPc, onChanged: (v) => setState(() => q = v), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Título, ator ou gênero')),
            ),
            Expanded(child: PosterGrid(hits, empty: 'Nada encontrado para "$q". Você pode pedir este título em Enviar sugestão, no menu do perfil.')),
          ]);
        },
      );
}

class MyListTab extends StatefulWidget {
  const MyListTab({super.key});
  @override
  State<MyListTab> createState() => _MyListTabState();
}

class _MyListTabState extends State<MyListTab> {
  String? list; // nulo: favoritos; "like": gostei
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final l = app.lists[list];
          final all = app.titles;
          final items = l != null
              ? [for (final t in all) if (l.items.contains(t.id)) t]
              : [for (final t in all) if (list == 'like' ? app.stateOf(t.id).like > 0 : app.stateOf(t.id).favorite) t];
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side(context), 8, side(context) - 8, 0),
              child: Row(children: [
                Expanded(child: Text(l?.name ?? (list == 'like' ? 'Gostei' : 'Minha lista'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
                if (l != null) ...[
                  IconButton(tooltip: 'Renomear lista', icon: const Icon(Icons.edit_outlined), onPressed: () => editList(context, l)),
                  IconButton(
                      tooltip: 'Excluir lista',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(context, 'Excluir a lista ${l.name}?', 'Os títulos continuam no catálogo.', 'Excluir')) {
                          await app.removeList(l.id);
                          if (mounted) setState(() => list = null);
                        }
                      }),
                ],
              ]),
            ),
            SizedBox(
              height: 52,
              child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: side(context)), children: [
                for (final (id, name) in [(null, 'Minha lista'), ('like', 'Gostei'), for (final x in app.lists.values) (x.id, x.name)])
                  Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(name), showCheckmark: false, selected: l == null && list != 'like' ? id == null : list == id, onSelected: (_) => setState(() => list = id))),
                ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('Nova lista'), onPressed: () => editList(context, null)),
              ]),
            ),
            Expanded(child: PosterGrid(items, empty: 'Nada aqui ainda. Abra um título e toque em ${l != null ? 'Listas' : list == 'like' ? 'Gostei' : 'Minha lista'}.')),
          ]);
        },
      );
}

class MorePage extends StatelessWidget {
  const MorePage({super.key});
  @override
  Widget build(BuildContext context) {
    Widget item(IconData i, String t, String s, Widget page) => ListTile(
        leading: Icon(i), title: Text(t), subtitle: Text(s, style: const TextStyle(color: muted)), trailing: const Icon(Icons.chevron_right, color: muted), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)));
    void leave(VoidCallback f) {
      Navigator.popUntil(context, (r) => r.isFirst);
      f();
    }

    return Scaffold(
      appBar: AppBar(title: Text(app.profile?.name ?? '')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(children: [
            ListTile(leading: const Icon(Icons.switch_account_outlined), title: const Text('Trocar de perfil'), onTap: () => leave(app.switchProfile)),
            item(Icons.download_outlined, 'Downloads', 'Vídeos para assistir sem internet', const DownloadsPage()),
            item(Icons.lightbulb_outline, app.admin ? 'Sugestões recebidas' : 'Enviar sugestão', app.admin ? 'Pedidos de todas as contas' : 'Peça um filme, uma série ou uma melhoria', const SuggestionsPage()),
            if (app.admin) ...[
              const Divider(),
              item(Icons.folder_open, 'Acervo', 'Pastas do Drive e do computador', const LibraryPage()),
              item(Icons.group_outlined, 'Contas', 'Quem pode entrar e código de convite', const MembersPage()),
              item(Icons.system_update_outlined, 'Nova versão do app', 'Avisar todos os aparelhos', const UpdatePage()),
            ],
            const Divider(),
            ListTile(leading: const Icon(Icons.logout), title: const Text('Sair da conta'), subtitle: Text(app.email, style: const TextStyle(color: muted)), onTap: () async {
              if (await confirmLeave(context) && context.mounted) leave(app.signOut);
            }),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Versão ${app.version}. Capas e informações do TMDB. Este produto usa a API do TMDB, mas não é endossado nem certificado pelo TMDB.', style: const TextStyle(color: muted, fontSize: 13)),
            ),
          ]),
        ),
      ),
    );
  }
}
