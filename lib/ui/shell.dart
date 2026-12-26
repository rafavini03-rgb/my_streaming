import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Title;
import 'package:url_launcher/url_launcher.dart';

import '../core/app.dart';
import '../core/downloads.dart' show DownloadState;
import '../core/models.dart';
import '../core/parser.dart' show normalize;
import 'admin.dart';
import 'auth_pages.dart';
import 'cast_ui.dart';
import 'details.dart';
import 'downloads_ui.dart';
import 'identify.dart';
import 'player.dart';
import 'show_art.dart';
import 'side_scroll.dart';
import 'theme.dart';

bool wide(BuildContext c) => MediaQuery.sizeOf(c).width >= 800;
double side(BuildContext c) => wide(c) ? 40 : 16;

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String tab = 'Início'; // pelo nome, porque a aba Shows pode aparecer depois
  static const _all = [
    ('Início', Icons.home_outlined, Icons.home, HomeTab()),
    ('Filmes', Icons.movie_outlined, Icons.movie, BrowseTab(Browse.movies, key: ValueKey('f'))),
    ('Séries', Icons.tv_outlined, Icons.tv, BrowseTab(Browse.series, key: ValueKey('s'))),
    ('Shows', Icons.music_note_outlined, Icons.music_note, BrowseTab(Browse.shows, key: ValueKey('w'))),
    ('Infantil', Icons.child_care_outlined, Icons.child_care, BrowseTab(Browse.kids, key: ValueKey('i'))),
    ('Minha lista', Icons.bookmark_border, Icons.bookmark, MyListTab()),
    ('Baixados', Icons.download_outlined, Icons.download, DownloadsTab()),
    ('Buscar', Icons.search, Icons.search, SearchTab()),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: app, builder: _page);

  Widget _page(BuildContext context, Widget? _) {
    if (app.profile == null) return const Scaffold(); // saindo do perfil
    final w = wide(context);
    // No perfil infantil tudo já é infantil.
    // No celular a busca fica no topo, para as abas caberem embaixo.
    final hidden = {if (app.profile!.kids) 'Infantil', if (!w) 'Buscar', if (!app.titles.any((t) => t.isShow)) 'Shows'};
    final tabs = [for (final t in _all) if (!hidden.contains(t.$1)) t];
    final tab = tabs.indexWhere((t) => t.$1 == this.tab).clamp(0, tabs.length);
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (did, _) => did ? null : setState(() => this.tab = 'Início'),
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: side(context),
          title: Row(children: [
            const Brand(),
            if (w) ...[
              const SizedBox(width: 24),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (var i = 0; i < tabs.length; i++)
                      TextButton(onPressed: () => setState(() => this.tab = tabs[i].$1), child: Text(tabs[i].$1, style: TextStyle(fontSize: 15, color: tab == i ? Colors.white : muted, fontWeight: tab == i ? FontWeight.w700 : FontWeight.w400))),
                  ]),
                ),
              ),
            ],
          ]),
          actions: [
            if (!w) IconButton(tooltip: 'Buscar', icon: const Icon(Icons.search, color: Colors.white), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: const Text('Buscar')), body: const SearchTab(focus: true))))),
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
          Expanded(child: tabs[tab].$4),
        ]),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          const CastBar(),
          if (!w)
            NavigationBar(
                labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: tabs.length > 6 && MediaQuery.sizeOf(context).width < 400 ? 10 : 11, overflow: TextOverflow.ellipsis)),
                selectedIndex: tab,
                onDestinationSelected: (i) => setState(() => this.tab = tabs[i].$1),
                destinations: [for (final t in tabs) NavigationDestination(icon: t.$1 == 'Baixados' ? const _DownloadsTabIcon() : Icon(t.$2), selectedIcon: Icon(t.$3), label: t.$1 == 'Minha lista' ? 'Lista' : t.$1, tooltip: t.$1)]),
        ]),
      ),
    );
  }
}

/// Com um ponto enquanto algo baixa.
class _DownloadsTabIcon extends StatelessWidget {
  const _DownloadsTabIcon();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: app.downloads,
      builder: (_, _) => Badge(isLabelVisible: app.downloads.items.any((d) => d.state == DownloadState.running), smallSize: 8, backgroundColor: accent, child: const Icon(Icons.download_outlined)));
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
      child: Tappable(label: t.name, onTap: () => openDetails(context, t), child: AspectRatio(aspectRatio: 2 / 3, child: ShowCover.of(t) ? ShowCover(t) : Img(imageUrl(t.poster, 'w342'), fallback: t.name))));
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
              ShowCover.of(t) ? ShowCover(t, wide: true, label: false) : Img(imageUrl(x.episode?.still ?? t.backdrop, 'w500'), fallback: t.name),
              const Center(child: CircleAvatar(radius: 22, backgroundColor: Colors.black54, child: Icon(Icons.play_arrow, color: Colors.white, size: 28))),
              Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: x.progress?.fraction ?? 0, minHeight: 4, backgroundColor: Colors.white24)),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (x.episode != null) Text('T${x.episode!.s}:E${x.episode!.number} ${x.episode!.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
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
          child: SideScroll(arrows: app.isPc, builder: (c) => ListView.separated(
              controller: c,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: side(context)),
              itemCount: items.length > 30 ? 30 : items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) => Align(alignment: Alignment.topLeft, child: resume ? _ContinueCard(items[i], cw) : Poster(items[i], width: cw)))),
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
  /// Os mais novos, alternando filme e série para os dois aparecerem.
  static List<Title> highlights(List<Title> all) {
    final art = [for (final t in all) if (t.backdrop != null) t];
    if (art.isEmpty) return all.take(1).toList();
    final first = [for (final t in art) if (t.isSeries == art.first.isSeries) t], second = [for (final t in art) if (t.isSeries != art.first.isSeries) t];
    return [
      for (var i = 0; i < 8; i++) ...[if (i < first.length) first[i], if (i < second.length) second[i]]
    ].take(8).toList();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final all = app.titles;
          if (all.isEmpty) return const _EmptyLibrary();
          final cats = ({for (final t in all) ...t.cats}..remove('Shows')).toList()..sort();
          return RefreshIndicator(
            onRefresh: () async {
              await app.refreshAll();
              if (app.admin) await app.syncLibrary();
            },
            child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              Highlights(highlights(all)),
              if (app.unidentified.isNotEmpty) const _UnidentifiedNotice(),
              RowSection('Continuar assistindo', app.continueWatching, resume: true),
              RowSection('Adicionados recentemente', all),
              RowSection('Minha lista', [for (final t in all) if (app.stateOf(t.id).favorite) t]),
              SagaRow(app.sagas),
              RowSection('Porque você gostou', app.recommended),
              for (final l in app.lists.values) RowSection(l.name, [for (final id in l.items) if (app.catalog[id] != null && all.contains(app.catalog[id])) app.catalog[id]!]),
              for (final c in cats) RowSection(c, [for (final t in all) if (t.cats.contains(c)) t]),
              RowSection('Shows', [for (final t in all) if (t.isShow) t]),
              RowSection('Filmes', [for (final t in all) if (Browse.movies.has(t)) t]),
              RowSection('Séries', [for (final t in all) if (t.isSeries) t]),
              for (final g in genresOf(all).take(10)) RowSection(g, [for (final t in all) if (t.genres.contains(g)) t]),
            ]),
          );
        },
      );
}

/// Só o dono vê: leva aos títulos que ficaram sem capa.
class _UnidentifiedNotice extends StatelessWidget {
  const _UnidentifiedNotice();
  @override
  Widget build(BuildContext context) {
    final n = app.unidentified.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(side(context), 20, side(context), 0),
      child: Material(
        color: panelHigh,
        borderRadius: BorderRadius.circular(6),
        child: ListTile(
            leading: const Icon(Icons.manage_search),
            title: Text(n == 1 ? '1 título não foi reconhecido' : '$n títulos não foram reconhecidos'),
            subtitle: const Text('Pesquise e escolha o certo', style: TextStyle(color: muted)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UnidentifiedPage()))),
      ),
    );
  }
}

/// Destaques no topo do Início, que passam sozinhos.
class Highlights extends StatefulWidget {
  final List<Title> items;
  const Highlights(this.items, {super.key});
  @override
  State<Highlights> createState() => _HighlightsState();
}

class _HighlightsState extends State<Highlights> {
  final _pages = PageController();
  Timer? _timer;
  int page = 0;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      // Parado com o player ou os detalhes abertos, e com o controle da TV nos botões.
      if (!mounted || _focused || widget.items.length < 2 || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (MediaQuery.disableAnimationsOf(context)) return;
      _go((page + 1) % widget.items.length);
    });
  }

  void _go(int i) => _pages.animateToPage(i, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);

  @override
  void didUpdateWidget(Highlights old) {
    super.didUpdateWidget(old);
    if (page >= widget.items.length) {
      page = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(0);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = wide(context), h = MediaQuery.sizeOf(context).height, n = widget.items.length;
    Widget arrow(IconData i, String tip, int to) => IconButton(tooltip: tip, icon: Icon(i, size: 36, color: Colors.white), style: IconButton.styleFrom(backgroundColor: Colors.black45), onPressed: () => _go(to % n));
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) => _focused = v,
      child: SizedBox(
        height: w ? (h * .62).clamp(360, 620) : (h * .5).clamp(320, 480),
        child: Stack(children: [
          PageView.builder(
              controller: _pages,
              itemCount: n,
              onPageChanged: (i) {
                setState(() => page = i);
                _wait();
              },
              itemBuilder: (_, i) => _Hero(widget.items[i])),
          if (n > 1 && w) ...[
            Positioned(right: 88, bottom: 24, child: arrow(Icons.chevron_left, 'Destaque anterior', page - 1 + n)),
            Positioned(right: 32, bottom: 24, child: arrow(Icons.chevron_right, 'Próximo destaque', page + 1)),
          ],
          if (n > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < n; i++)
                    AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: i == page ? 18 : 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(color: i == page ? accent : Colors.white38, borderRadius: BorderRadius.circular(3))),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  final Title t;
  const _Hero(this.t);
  @override
  Widget build(BuildContext context) {
    final w = wide(context);
    final target = app.target(t);
    final fav = app.stateOf(t.id).favorite;
    return GestureDetector(
      onTap: () => openDetails(context, t),
      child: Stack(fit: StackFit.expand, children: [
        ShowCover.of(t) ? ShowCover(t, wide: true, label: false) : Img(imageUrl(t.backdrop, 'w1280'), alignment: Alignment.topCenter),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x000B0B0F), Color(0x000B0B0F), Color(0x990B0B0F), bg]))),
        if (w) const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xCC0B0B0F), Color(0x000B0B0F), Color(0x000B0B0F)]))),
        Positioned(
          left: side(context),
          right: side(context) + (w ? 120 : 0),
          bottom: 20,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.isShow ? 'Show adicionado recentemente' : t.isSeries ? 'Série adicionada recentemente' : 'Filme adicionado recentemente', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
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
      if (t.age.isNotEmpty) AgeBadge(t.age),
      if (t.year != null) Text('${t.year}'),
      if (t.isSeries) Text(n == 1 ? '1 temporada' : '$n temporadas') else if (t.runtime > 0) Text(minutes(t.runtime)),
      if (t.genres.isNotEmpty) Text(t.genres.take(3).join(', '), style: const TextStyle(color: muted)),
    ]);
  }
}

/// Classificação indicativa, nas cores usadas no Brasil.
class AgeBadge extends StatelessWidget {
  final String age;
  const AgeBadge(this.age, {super.key});
  static const _colors = {'L': Color(0xFF00A54F), '6': Color(0xFF00897B), '10': Color(0xFF0C9BD7), '12': Color(0xFFF7C600), '14': Color(0xFFEF7D00), '16': Color(0xFFDB0812), '18': Color(0xFF000000)};
  @override
  Widget build(BuildContext context) => Semantics(
        label: age == 'L' ? 'Livre para todos os públicos' : 'Não recomendado para menores de $age anos',
        excludeSemantics: true,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: _colors[age], borderRadius: BorderRadius.circular(5), border: age == '18' ? Border.all(color: Colors.white54) : null),
          child: Text(age, style: TextStyle(fontSize: 14, height: 1, fontWeight: FontWeight.w800, color: age == '12' || age == '14' ? Colors.black : Colors.white)),
        ),
      );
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
            Text(app.profile?.kids ?? false ? 'Aqui aparecem títulos de Família e Kids e os da pasta Infantil.' : app.admin ? 'Escolha as pastas do Drive ou do computador. As capas aparecem sozinhas.' : 'Assim que o acervo tiver vídeos, eles aparecem sozinhos.', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
            if (app.admin && !app.syncing) ...[const SizedBox(height: 20), FilledButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LibraryPage())), child: const Text('Escolher pastas'))],
          ]),
        ),
      );
}

class PosterGrid extends StatelessWidget {
  final List<Title> items;
  final String empty;
  final Widget? header;
  const PosterGrid(this.items, {super.key, required this.empty, this.header});
  @override
  Widget build(BuildContext context) => items.isEmpty
      ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(empty, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 16))))
      : CustomScrollView(slivers: [
          if (header != null) SliverToBoxAdapter(child: header),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 32),
            sliver: SliverGrid.builder(gridDelegate: _grid(context), itemCount: items.length, itemBuilder: (_, i) => Poster(items[i], width: double.infinity)),
          ),
        ]);
}

SliverGridDelegate _grid(BuildContext context) => SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: wide(context) ? 180 : 132, childAspectRatio: 2 / 3, crossAxisSpacing: 10, mainAxisSpacing: 10);

/// Capa da saga, com o nome e quantos filmes o acervo tem.
class SagaCard extends StatelessWidget {
  final Saga saga;
  const SagaCard(this.saga, {super.key});
  @override
  Widget build(BuildContext context) => Tappable(
        label: 'Saga ${saga.name}, ${saga.films.length} filmes',
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SagaPage(saga.id))),
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(fit: StackFit.expand, children: [
            Img(imageUrl(saga.poster, 'w342')),
            const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Color(0x000B0B0F), Color(0xF20B0B0F)]))),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(saga.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.2)),
                Text('${saga.films.length} filmes', style: const TextStyle(fontSize: 13, color: Color(0xFFD0D0D8))),
              ]),
            ),
          ]),
        ),
      );
}

class SagaGrid extends StatelessWidget {
  final List<Saga> items;
  const SagaGrid(this.items, {super.key});
  @override
  Widget build(BuildContext context) => GridView.builder(padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 32), gridDelegate: _grid(context), itemCount: items.length, itemBuilder: (_, i) => SagaCard(items[i]));
}

class SagaRow extends StatelessWidget {
  final List<Saga> items;
  final String title;
  const SagaRow(this.items, {super.key, this.title = 'Sagas'});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final w = wide(context), cw = w ? 160.0 : 116.0;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: side(context)), child: Text(title, style: TextStyle(fontSize: w ? 21 : 18, fontWeight: FontWeight.w600))),
        const SizedBox(height: 10),
        SizedBox(
          height: cw * 1.5 + 8,
          child: SideScroll(arrows: app.isPc, builder: (c) => ListView.separated(
              controller: c,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: side(context)),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) => Align(alignment: Alignment.topLeft, child: SizedBox(width: cw, child: SagaCard(items[i]))))),
        ),
      ]),
    );
  }
}

/// Os filmes de uma saga, na ordem em que saíram.
class SagaPage extends StatelessWidget {
  final String id;
  const SagaPage(this.id, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final saga = Saga.find(app.sagas, id);
          return Scaffold(
            appBar: AppBar(title: Text(saga?.name ?? 'Saga')),
            bottomNavigationBar: const CastBar(),
            body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: PosterGrid(saga?.films ?? const [],
                    empty: 'Esta saga saiu do acervo.',
                    header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (saga != null && saga.parts.isNotEmpty) ...[SagaRow(saga.parts, title: 'Coleções'), const SizedBox(height: 20)],
                      Padding(padding: EdgeInsets.symmetric(horizontal: side(context)), child: const Text('Na ordem de lançamento', style: TextStyle(color: muted))),
                    ])),
              ),
            ]),
          );
        },
      );
}

enum Sort { recent, name, year, rating }

enum Browse {
  movies('Filmes', 'Nenhum filme por aqui.'),
  series('Séries', 'Nenhuma série por aqui.'),
  shows('Shows', 'Aqui aparece tudo o que estiver em uma pasta chamada Shows.'),
  kids('Infantil', 'Aqui aparecem títulos de Família e Kids, e tudo o que estiver em uma pasta chamada Infantil.');

  final String title, empty;
  const Browse(this.title, this.empty);
  bool has(Title t) => switch (this) { movies => !t.isSeries && !t.isShow, shows => t.isShow, series => t.isSeries, kids => t.forKids };
}

class BrowseTab extends StatefulWidget {
  final Browse kind;
  const BrowseTab(this.kind, {super.key});
  @override
  State<BrowseTab> createState() => _BrowseTabState();
}

class _BrowseTabState extends State<BrowseTab> {
  String? filter;
  static const _sagas = 'Sagas';
  Sort sort = Sort.recent;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) {
          final all = [for (final t in app.titles) if (widget.kind.has(t)) t];
          final kids = widget.kind == Browse.kids;
          final cats = {for (final t in all) ...t.cats}.toList()..sort();
          final sagas = widget.kind == Browse.series || widget.kind == Browse.shows ? const <Saga>[] : Saga.of(all);
          if (filter == _sagas && sagas.isEmpty) filter = null;
          final options = {if (sagas.isNotEmpty) _sagas, if (kids) ...['Filmes', 'Séries'], ...cats, ...genresOf(all)}.where((o) => kids ? o != 'Infantil' : o != 'Shows').toList();
          bool passes(Title t) => switch (filter) {
                null => true,
                'Filmes' when kids => !t.isSeries,
                'Séries' when kids => t.isSeries,
                final f => t.genres.contains(f) || t.cats.contains(f),
              };
          final shown = [for (final t in all) if (passes(t)) t];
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
                Expanded(child: Text(widget.kind.title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
                const SizedBox(height: 44),
                if (filter != _sagas) PopupMenuButton<Sort>(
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
              child: SideScroll(arrows: app.isPc, small: true, builder: (c) => ListView(controller: c, scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: side(context)), children: [
                for (final g in [null, ...options])
                  Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(g ?? 'Todos'), showCheckmark: false, selected: filter == g, onSelected: (_) => setState(() => filter = g))),
              ])),
            ),
            Expanded(child: filter == _sagas ? SagaGrid(sagas) : PosterGrid(shown, empty: widget.kind.empty)),
          ]);
        },
      );
}

class SearchTab extends StatefulWidget {
  final bool focus;
  const SearchTab({super.key, this.focus = false});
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
                    if (words.every(normalize('${t.name} ${t.originalName} ${t.genres.join(' ')} ${t.cast.join(' ')} ${t.year}${t.isShow ? ' shows' : ''}').contains)) t
                ];
          return Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side(context), 8, side(context), 12),
              child: TextField(autofocus: widget.focus || app.isPc, onChanged: (v) => setState(() => q = v), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Título, ator ou gênero')),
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
              child: SideScroll(arrows: app.isPc, small: true, builder: (c) => ListView(controller: c, scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: side(context)), children: [
                for (final (id, name) in [(null, 'Minha lista'), ('like', 'Gostei'), for (final x in app.lists.values) (x.id, x.name)])
                  Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(name), showCheckmark: false, selected: l == null && list != 'like' ? id == null : list == id, onSelected: (_) => setState(() => list = id))),
                ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('Nova lista'), onPressed: () => editList(context, null)),
              ])),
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
            item(Icons.lightbulb_outline, app.admin ? 'Sugestões recebidas' : 'Enviar sugestão', app.admin ? 'Pedidos de todas as contas' : 'Peça um filme, uma série ou uma melhoria', const SuggestionsPage()),
            if (app.admin) ...[
              const Divider(),
              item(Icons.folder_open, 'Acervo', 'Pastas do Drive e do computador', const LibraryPage()),
              item(Icons.manage_search, 'Identificar títulos', 'Pesquisar os que não foram reconhecidos', const UnidentifiedPage()),
              item(Icons.group_outlined, 'Contas', 'Quem pode entrar no acervo', const MembersPage()),
              item(Icons.system_update_outlined, 'Nova versão do app', 'Avisar todos os aparelhos', const UpdatePage()),
            ],
            const Divider(),
            ListTile(leading: const Icon(Icons.logout), title: const Text('Sair da conta'), subtitle: Text(app.email, style: const TextStyle(color: muted)), onTap: () async {
              if (await confirmLeave(context) && context.mounted) leave(app.signOut);
            }),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Versão ${app.version}. Capas e informações do TMDB; artistas dos shows, do TheAudioDB e do Deezer. Este produto usa a API do TMDB, mas não é endossado nem certificado pelo TMDB.', style: const TextStyle(color: muted, fontSize: 13)),
            ),
          ]),
        ),
      ),
    );
  }
}
