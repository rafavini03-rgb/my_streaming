import 'package:material_ui/material_ui.dart' hide Title;
import 'package:url_launcher/url_launcher.dart';

import '../cast/controller.dart';
import '../core/app.dart';
import '../core/local_server.dart' show randomToken;
import '../core/models.dart';
import 'cast_ui.dart';
import 'downloads_ui.dart';
import 'identify.dart';
import 'player.dart';
import 'shell.dart';
import 'show_art.dart';
import 'theme.dart';
import 'versions_ui.dart';

class DetailsPage extends StatefulWidget {
  final String id;
  const DetailsPage(this.id, {super.key});
  @override
  State<DetailsPage> createState() => _DetailsPageState();
}

class _DetailsPageState extends State<DetailsPage> {
  int? season;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([app, app.downloads, cast]),
        builder: (context, _) {
          final t = app.catalog[widget.id];
          if (t == null || t.deleted) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Este título saiu do acervo.')));
          final s = app.stateOf(t.id);
          final target = app.target(t);
          final w = wide(context);
          final version = target == null ? null : app.versions(target, tv: cast.active).firstOrNull;
          final cur = season ?? target?.episode?.s ?? t.seasons.firstOrNull;
          final resuming = target?.progress?.started ?? false;
          final saga = app.sagas.where((s) => s.films.contains(t)).firstOrNull;
          final similar = [
            for (final x in app.titles)
              if (x.id != t.id && !(saga?.films.contains(x) ?? false) && x.genres.any(t.genres.contains)) x
          ]..sort((a, b) => b.genres.where(t.genres.contains).length.compareTo(a.genres.where(t.genres.contains).length));
          return Scaffold(
            bottomNavigationBar: const CastBar(),
            body: CustomScrollView(slivers: [
              SliverAppBar(
                pinned: true,
                expandedHeight: w ? 440 : 260,
                actions: [
                  const CastButton(),
                  if (app.admin) IconButton(tooltip: ShowCover.of(t) ? 'Trocar imagem' : 'Corrigir identificação', icon: const Icon(Icons.edit_outlined), onPressed: () => identify(context, t, replace: true)),
                  const SizedBox(width: 8),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(fit: StackFit.expand, children: [
                    ShowCover.of(t) ? ShowCover(t, wide: true, label: false) : Img(imageUrl(t.backdrop, 'w1280'), alignment: Alignment.topCenter),
                    const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x800B0B0F), Color(0x000B0B0F), bg]))),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: side(context)),
                sliver: SliverToBoxAdapter(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t.name, style: TextStyle(fontFamily: 'Bebas', fontSize: w ? 64 : 42, height: 1)),
                        const SizedBox(height: 8),
                        TitleFacts(t),
                        const SizedBox(height: 16),
                        if (app.admin && !t.identified && !t.isShow) ...[
                          OutlinedButton.icon(onPressed: () => identify(context, t, replace: true), icon: const Icon(Icons.manage_search), label: const Text('Não reconhecido. Pesquisar título')),
                          const SizedBox(height: 12),
                        ],
                        if (target != null && target.files.isNotEmpty)
                          SizedBox(
                            width: w ? 320 : double.infinity,
                            child: FilledButton.icon(
                                onPressed: () => startWatching(context, target),
                                icon: const Icon(Icons.play_arrow),
                                label: Text('${resuming ? 'Continuar' : 'Assistir'}${target.episode == null ? '' : ' T${target.episode!.s}:E${target.episode!.e}'}')),
                          ),
                        if (target != null && version != null && target.files.length > 1) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: w ? 320 : double.infinity,
                            child: OutlinedButton.icon(
                                onPressed: () async {
                                  final f = await pickVersion(context, target, current: version);
                                  if (f != null) await app.chooseVersion(t, f, tv: cast.active);
                                },
                                icon: const Icon(Icons.high_quality_outlined),
                                label: Text('${version.version} · ${target.files.length} versões', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ),
                        ],
                        if (resuming && target != null) ...[
                          const SizedBox(height: 8),
                          SizedBox(width: w ? 320 : double.infinity, child: LinearProgressIndicator(value: target.progress!.fraction, backgroundColor: Colors.white24)),
                          const SizedBox(height: 4),
                          Text('Faltam ${minutes(((target.progress!.dur - target.progress!.pos) / 60).ceil())}', style: const TextStyle(color: muted, fontSize: 13)),
                        ],
                        const SizedBox(height: 8),
                        Wrap(children: [
                          _Act(s.favorite ? Icons.check : Icons.add, 'Minha lista', s.favorite, () => app.setFavorite(t.id, !s.favorite)),
                          _Act(s.like > 0 ? Icons.thumb_up : Icons.thumb_up_outlined, 'Gostei', s.like > 0, () => app.setLike(t.id, s.like > 0 ? 0 : 1)),
                          _Act(s.like < 0 ? Icons.thumb_down : Icons.thumb_down_outlined, 'Não gostei', s.like < 0, () => app.setLike(t.id, s.like < 0 ? 0 : -1)),
                          _Act(Icons.playlist_add, 'Listas', app.lists.values.any((l) => l.items.contains(t.id)), () => _lists(context, t)),
                          if (!t.isSeries && t.files.isNotEmpty) DownloadButton(t, null, labeled: true),
                          if (t.imdbId != null) _Act(Icons.open_in_new, 'IMDb', false, () => launchUrl(Uri.parse('https://www.imdb.com/title/${t.imdbId}/'), mode: LaunchMode.externalApplication)),
                        ]),
                        const SizedBox(height: 8),
                        if (t.overview.isNotEmpty) Text(t.overview, style: const TextStyle(fontSize: 16, height: 1.5)),
                        if (!t.identified && !t.isShow) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Não encontrei este título. As capas aparecem quando ele for identificado.', style: TextStyle(color: muted))),
                        if (t.cast.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text('${ShowCover.of(t) ? 'Artista' : 'Elenco'}: ${t.cast.join(', ')}', style: const TextStyle(color: muted))),
                        if (t.isSeries && cur != null) ...[
                          const SizedBox(height: 28),
                          if (t.seasons.length > 1)
                            DropdownMenu<int>(
                                initialSelection: cur,
                                requestFocusOnTap: false,
                                onSelected: (v) => setState(() => season = v),
                                dropdownMenuEntries: [for (final n in [...t.seasons.where((n) => n > 0), if (t.seasons.contains(0)) 0]) DropdownMenuEntry(value: n, label: n == 0 ? 'Especiais' : 'Temporada $n')])
                          else
                            Text(cur == 0 ? 'Especiais' : 'Temporada $cur', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                          TextButton.icon(
                              onPressed: () => downloadMany(context, t, [for (final e in t.episodes) if (e.s == cur) e]),
                              icon: const Icon(Icons.download_outlined),
                              label: const Text('Baixar temporada')),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
              if (t.isSeries)
                SliverList.list(children: [
                  for (final e in t.episodes)
                    if (e.s == cur) _EpisodeTile(t, e, s.progress[e.key]),
                ]),
              if (saga != null) SliverToBoxAdapter(child: RowSection('Saga ${saga.name}', saga.films)),
              if (similar.isNotEmpty) SliverToBoxAdapter(child: RowSection('Parecidos', similar)),
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
            ]),
          );
        },
      );
}

class _Act extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback f;
  const _Act(this.icon, this.label, this.on, this.f);
  @override
  Widget build(BuildContext context) => Semantics(
        selected: on,
        child: TextButton(
          onPressed: f,
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), minimumSize: const Size(72, 60)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: on ? accent : Colors.white),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 12.5, color: on ? Colors.white : muted)),
          ]),
        ),
      );
}

class _EpisodeTile extends StatelessWidget {
  final Title t;
  final Episode e;
  final Progress? p;
  const _EpisodeTile(this.t, this.e, this.p);
  @override
  Widget build(BuildContext context) {
    final w = wide(context);
    void play([FileRef? f]) => startWatching(context, PlayTarget(t, e, (p?.done ?? false) ? null : p), file: f);
    return InkWell(
      onTap: play,
      onLongPress: () => showModalBottomSheet(
          context: context,
          builder: (c) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(
                      leading: const Icon(Icons.check),
                      title: Text(p?.done ?? false ? 'Marcar como não visto' : 'Marcar como visto'),
                      onTap: () {
                        Navigator.pop(c);
                        app.setProgress(t.id, e.key, Duration(seconds: p?.done ?? false ? 0 : 100), const Duration(seconds: 100));
                      }),
                  if (e.files.length > 1)
                    ListTile(
                        leading: const Icon(Icons.high_quality_outlined),
                        title: const Text('Escolher versão'),
                        onTap: () async {
                          Navigator.pop(c);
                          final target = PlayTarget(t, e, null);
                          final f = await pickVersion(context, target, current: app.versions(target, tv: cast.active).first);
                          if (f == null) return;
                          await app.chooseVersion(t, f, tv: cast.active);
                          play(f);
                        }),
                ]),
              )),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side(context), vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: w ? 220 : 128,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(fit: StackFit.expand, children: [
                  Img(imageUrl(e.still ?? t.backdrop, 'w500')),
                  if (p != null && (p!.started || p!.done)) Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: p!.done ? 1 : p!.fraction, minHeight: 4, backgroundColor: Colors.white24)),
                ]),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${e.e}. ${e.title}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                Text([if (e.runtime > 0) minutes(e.runtime), if (p?.done ?? false) 'Visto'].join(' · '), style: const TextStyle(color: muted, fontSize: 13)),
                if (e.overview.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(e.overview, maxLines: w ? 4 : 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, height: 1.4, fontSize: 14))),
              ]),
            ),
          ),
          DownloadButton(t, e),
        ]),
      ),
    );
  }
}

Future<void> _lists(BuildContext context, Title t) => showModalBottomSheet(
    context: context,
    builder: (c) => ListenableBuilder(
          listenable: app,
          builder: (c, _) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              for (final l in app.lists.values)
                CheckboxListTile(
                    title: Text(l.name),
                    value: l.items.contains(t.id),
                    onChanged: (v) => app.saveList(UserList(l.id, l.name, v! ? [...l.items, t.id] : [for (final i in l.items) if (i != t.id) i]))),
              ListTile(leading: const Icon(Icons.add), title: const Text('Nova lista'), onTap: () => editList(c, null, first: t.id)),
            ]),
          ),
        ));

Future<void> editList(BuildContext context, UserList? l, {String? first}) async {
  final c = TextEditingController(text: l?.name);
  final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
            title: Text(l == null ? 'Nova lista' : 'Renomear lista'),
            content: TextField(controller: c, autofocus: true, maxLength: 40, decoration: const InputDecoration(labelText: 'Nome', counterText: ''), onSubmitted: (v) => Navigator.pop(d, v)),
            actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Salvar'))],
          ));
  if (name == null || name.trim().isEmpty) return;
  await app.saveList(UserList(l?.id ?? randomToken(9), name.trim(), l?.items ?? [?first]));
}
