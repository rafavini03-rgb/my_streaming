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
              SizedBox(height: 24, child: Center(child: icon)),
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

/// Atalho no topo, só quando há algo baixado ou baixando.
class DownloadsIcon extends StatelessWidget {
  const DownloadsIcon({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.downloads,
        builder: (context, _) {
          final all = app.downloads.items;
          if (all.isEmpty) return const SizedBox.shrink();
          final busy = all.any((d) => d.state == DownloadState.running);
          return IconButton(
              tooltip: 'Downloads',
              icon: Icon(busy ? Icons.downloading : Icons.download_done, color: Colors.white),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadsPage())));
        },
      );
}

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Downloads')),
        body: ListenableBuilder(
          listenable: app.downloads,
          builder: (context, _) {
            final kids = app.profile?.kids ?? false;
            final all = [for (final d in app.downloads.items) if (!kids || Title.fromMap(d.titleId, d.snapshot).forKids) d];
            if (all.isEmpty) {
              return const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Nada baixado ainda. Abra um filme ou uma série e toque em Baixar.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 16))));
            }
            final used = all.fold(0, (a, d) => a + d.received);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
                  Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('${gb(used)} neste aparelho. Cada vídeo é apagado 30 dias depois de baixado.', style: const TextStyle(color: muted))),
                  for (final d in all) _tile(context, d),
                ]),
              ),
            );
          },
        ),
      );

  Widget _tile(BuildContext context, DownloadItem d) {
    final t = Title.fromMap(d.titleId, d.snapshot);
    final still = t.episodes.firstOrNull?.still ?? t.backdrop;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      leading: SizedBox(width: 96, height: 54, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Img(imageUrl(still, 'w500')))),
      title: Text(d.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_status(d), style: const TextStyle(color: muted)),
        if (d.state == DownloadState.running) Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: d.fraction, backgroundColor: Colors.white24)),
      ]),
      trailing: IconButton(tooltip: 'Opções', icon: const Icon(Icons.more_vert), onPressed: () => showDownloadOptions(context, d)),
      onTap: () => d.done ? startWatching(context, app.downloads.target(d)!, file: d.file) : showDownloadOptions(context, d),
    );
  }
}
