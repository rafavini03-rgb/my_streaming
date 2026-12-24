import 'package:material_ui/material_ui.dart' hide Title;

import '../core/app.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import '../native.dart';
import 'auth_pages.dart' show confirm;
import 'cast_ui.dart' show pickFile;
import 'player.dart';
import 'theme.dart';

String gb(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '${(bytes / (1 << 20)).round()} MB';

/// Para guardar, 4K só se for a única opção: ocupa muito espaço.
FileRef _pickForDevice(List<FileRef> files) {
  final small = [for (final f in files) if (f.quality != '2160p') f];
  final from = small.isEmpty ? files : small;
  int q(FileRef f) => int.tryParse(f.quality.replaceAll('p', '')) ?? 700;
  return from.reduce((a, b) => q(b) > q(a) ? b : a);
}

/// Pergunta antes de gastar dados móveis. Nulo: a pessoa desistiu.
Future<bool?> _askMobile(BuildContext context, int size) async {
  if (!await Native.isMetered()) return false;
  if (!context.mounted) return null;
  return showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
              title: const Text('Você está sem Wi-Fi'),
              content: Text('${size > 0 ? 'O download tem ${gb(size)} e pode' : 'O download pode'} gastar seus dados móveis.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Baixar agora')),
                FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('Esperar o Wi-Fi')),
              ]));
}

Future<void> _downloadOne(BuildContext context, Title t, Episode? e) async {
  final files = e?.files ?? t.files;
  final f = files.length == 1 ? files.first : await pickFile(context, files);
  if (f == null || !context.mounted) return;
  final mobile = await _askMobile(context, f.size);
  if (mobile == null) return;
  await app.downloads.add(t, e, f, allowMobile: mobile);
}

Future<void> downloadMany(BuildContext context, Title t, List<Episode> episodes) async {
  final todo = [for (final e in episodes) if (e.files.isNotEmpty && app.downloads.find(t.id, e.key) == null) (e, _pickForDevice(e.files))];
  if (todo.isEmpty) return toast(context, 'Esta temporada já está nos downloads.');
  final size = todo.fold(0, (a, x) => a + x.$2.size);
  if (!await confirm(context, 'Baixar ${todo.length == 1 ? '1 episódio' : '${todo.length} episódios'}?', 'Vai ocupar ${gb(size)} neste aparelho por 30 dias.', 'Baixar') || !context.mounted) return;
  final mobile = await _askMobile(context, size);
  if (mobile == null) return;
  for (final (e, f) in todo) {
    await app.downloads.add(t, e, f, allowMobile: mobile);
  }
}

class DownloadButton extends StatelessWidget {
  final Title t;
  final Episode? e;
  final bool labeled;
  const DownloadButton(this.t, this.e, {super.key, this.labeled = false});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.downloads,
        builder: (context, _) {
          final d = app.downloads.find(t.id, e?.key ?? 'm');
          final (icon, label) = switch (d?.state) {
            null => (const Icon(Icons.download_outlined, color: Colors.white), 'Baixar'),
            DownloadState.done => (const Icon(Icons.download_done, color: accent), 'Baixado'),
            DownloadState.failed => (const Icon(Icons.error_outline, color: accent), 'Falhou'),
            DownloadState.running => (
                SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, value: d!.fraction, backgroundColor: Colors.white24)),
                d.fraction == null ? 'Baixando' : '${(d.fraction! * 100).floor()}%'
              ),
            _ => (const Icon(Icons.schedule, color: muted), 'Na fila'),
          };
          void tap() => d == null ? _downloadOne(context, t, e) : showDownloadOptions(context, d);
          if (!labeled) return IconButton(tooltip: label, icon: icon, onPressed: tap);
          return TextButton(
            onPressed: tap,
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), minimumSize: const Size(72, 60)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(height: 24, child: Center(widthFactor: 1, child: icon)),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(fontSize: 12.5, color: d == null ? muted : Colors.white)),
            ]),
          );
        },
      );
}

Future<void> showDownloadOptions(BuildContext context, DownloadItem d) => showModalBottomSheet(
    context: context,
    builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(d.label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600))),
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(_status(d), textAlign: TextAlign.center, style: const TextStyle(color: muted))),
            if (d.state == DownloadState.failed)
              ListTile(leading: const Icon(Icons.refresh), title: const Text('Tentar de novo'), onTap: () {
                Navigator.pop(c);
                app.downloads.retry(d);
              }),
            if (d.state == DownloadState.waitingWifi)
              ListTile(leading: const Icon(Icons.signal_cellular_alt), title: const Text('Baixar com dados móveis'), onTap: () {
                Navigator.pop(c);
                app.downloads.retry(d, allowMobile: true);
              }),
            ListTile(leading: const Icon(Icons.delete_outline), title: Text(d.done ? 'Apagar deste aparelho' : 'Cancelar download'), onTap: () {
              Navigator.pop(c);
              app.downloads.remove(d);
            }),
          ]),
        ));

String _status(DownloadItem d) => switch (d.state) {
      DownloadState.done => '${gb(d.total)} · ${d.daysLeft <= 1 ? 'apaga em até 1 dia' : 'apaga em ${d.daysLeft} dias'}',
      DownloadState.running => d.total > 0 ? 'Baixando ${gb(d.received)} de ${gb(d.total)}' : 'Baixando',
      DownloadState.waitingWifi => 'Esperando o Wi-Fi',
      DownloadState.failed => d.error ?? 'Não consegui baixar.',
      DownloadState.waiting => app.offline ? 'Esperando conexão' : d.error ?? 'Na fila',
    };

/// Um grupo de vídeos baixados: uma série, uma saga ou os filmes soltos.
class DownloadFolder {
  final String key, name;
  final IconData icon;
  final List<DownloadItem> items;
  DownloadFolder(this.key, this.name, this.icon, this.items);

  int get bytes => items.fold(0, (a, d) => a + d.received);

  /// Séries por temporada. Vazio quando não é série.
  Map<int, List<DownloadItem>> get seasons {
    final out = <int, List<DownloadItem>>{};
    if (!key.startsWith('t')) return out;
    for (final d in items) {
      (out[_ep(d).$1] ??= []).add(d);
    }
    return {for (final s in out.keys.toList()..sort((a, b) => (a == 0 ? 9999 : a).compareTo(b == 0 ? 9999 : b))) s: out[s]!};
  }

  static (int, int) _ep(DownloadItem d) {
    final m = RegExp(r'^s(\d+)e(\d+)$').firstMatch(d.key);
    return m == null ? (1, 0) : (int.parse(m[1]!), int.parse(m[2]!));
  }

  static List<DownloadFolder> of(List<DownloadItem> items, Title Function(DownloadItem) title) {
    final series = <String, List<DownloadItem>>{};
    final films = <DownloadItem>[];
    for (final d in items) {
      d.key == 'm' ? films.add(d) : (series[d.titleId] ??= []).add(d);
    }
    final sagas = Saga.of([for (final d in films) title(d)]);
    final inSaga = {for (final s in sagas) for (final t in s.films) t.id};
    final loose = [for (final d in films) if (!inSaga.contains(d.titleId)) d]..sort((a, b) => a.label.compareTo(b.label));
    final folders = [
      for (final e in series.entries)
        DownloadFolder('t${e.key}', title(e.value.first).name, Icons.tv_outlined, e.value..sort((a, b) {
              final x = _ep(a), y = _ep(b);
              return x.$1 != y.$1 ? x.$1.compareTo(y.$1) : x.$2.compareTo(y.$2);
            })),
      for (final s in sagas) DownloadFolder('g${s.id}', s.name, Icons.movie_filter_outlined, [for (final t in s.films) films.firstWhere((d) => d.titleId == t.id)]),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [if (loose.isNotEmpty) DownloadFolder('m', 'Filmes', Icons.movie_outlined, loose), ...folders];
  }
}

/// Aba Baixados: tudo o que está neste aparelho, em pastas.
class DownloadsTab extends StatelessWidget {
  const DownloadsTab({super.key});

  static Title _title(DownloadItem d) {
    final t = app.catalog[d.titleId];
    return t == null || t.deleted ? Title.fromMap(d.titleId, d.snapshot) : t;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([app, app.downloads]),
        builder: (context, _) {
          final kids = app.profile?.kids ?? false;
          final all = [for (final d in app.downloads.items) if (!kids || _title(d).forKids) d];
          if (all.isEmpty) {
            return const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Nada baixado ainda. Abra um filme ou uma série e toque em Baixar.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 16))));
          }
          final folders = DownloadFolder.of(all, _title);
          final busy = [for (final d in all) if (!d.done) d];
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: ListView(key: const PageStorageKey('baixados'), padding: const EdgeInsets.only(bottom: 32), children: [
                const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text('Baixados', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('${gb(all.fold(0, (a, d) => a + d.received))} neste aparelho. Cada vídeo é apagado 30 dias depois de baixado.', style: const TextStyle(color: muted))),
                if (busy.isNotEmpty) ...[
                  const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text('Baixando agora', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                  for (final d in busy) _DownloadTile(d, d.label),
                  const Divider(),
                ],
                for (final f in folders) _folder(context, f, open: folders.length == 1),
              ]),
            ),
          );
        },
      );

  Widget _folder(BuildContext context, DownloadFolder f, {required bool open}) {
    final n = f.items.length;
    final seasons = f.seasons;
    final what = seasons.isEmpty ? (n == 1 ? '1 filme' : '$n filmes') : _episodes(n);
    return ExpansionTile(
      key: PageStorageKey('pasta-${f.key}'),
      initiallyExpanded: open,
      controlAffinity: ListTileControlAffinity.leading,
      shape: const Border(),
      title: Row(children: [Icon(f.icon, size: 20, color: muted), const SizedBox(width: 10), Expanded(child: Text(f.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)))]),
      subtitle: Text('$what · ${gb(f.bytes)}', style: const TextStyle(color: muted)),
      trailing: _erase(context, f.name, f.items),
      children: seasons.isEmpty
          ? [for (final d in f.items) _DownloadTile(d, d.label)]
          : [
              for (final s in seasons.entries)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: ExpansionTile(
                    key: PageStorageKey('pasta-${f.key}-${s.key}'),
                    initiallyExpanded: seasons.length == 1,
                    controlAffinity: ListTileControlAffinity.leading,
                    shape: const Border(),
                    title: Text(s.key == 0 ? 'Especiais' : 'Temporada ${s.key}'),
                    subtitle: Text(_episodes(s.value.length), style: const TextStyle(color: muted)),
                    trailing: _erase(context, '${f.name}, ${s.key == 0 ? 'especiais' : 'temporada ${s.key}'}', s.value),
                    children: [for (final d in s.value) _DownloadTile(d, _episodeName(d))],
                  ),
                ),
            ],
    );
  }

  static String _episodes(int n) => n == 1 ? '1 episódio' : '$n episódios';

  static String _episodeName(DownloadItem d) {
    final e = _title(d).episode(d.key) ?? Title.fromMap(d.titleId, d.snapshot).episode(d.key);
    return e == null ? d.label : '${e.e}. ${e.title}';
  }

  Widget _erase(BuildContext context, String name, List<DownloadItem> items) => IconButton(
      tooltip: 'Apagar $name deste aparelho',
      icon: const Icon(Icons.delete_outline, color: muted),
      onPressed: () async {
        final n = items.length;
        if (!await confirm(context, 'Apagar $name?', n == 1 ? '1 vídeo sai deste aparelho. Ele continua no acervo.' : '$n vídeos saem deste aparelho. Eles continuam no acervo.', 'Apagar')) return;
        for (final d in items.toList()) {
          await app.downloads.remove(d);
        }
      });
}

class _DownloadTile extends StatelessWidget {
  final DownloadItem d;
  final String name;
  const _DownloadTile(this.d, this.name);
  @override
  Widget build(BuildContext context) {
    final t = Title.fromMap(d.titleId, d.snapshot);
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      leading: SizedBox(width: 96, height: 54, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Img(imageUrl(t.episodes.firstOrNull?.still ?? t.backdrop, 'w500')))),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_status(d), style: const TextStyle(color: muted)),
        if (d.state == DownloadState.running) Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: d.fraction, backgroundColor: Colors.white24)),
      ]),
      trailing: IconButton(tooltip: 'Opções', icon: const Icon(Icons.more_vert), onPressed: () => showDownloadOptions(context, d)),
      onTap: () => d.done ? startWatching(context, app.downloads.target(d)!, file: d.file) : showDownloadOptions(context, d),
    );
  }
}
