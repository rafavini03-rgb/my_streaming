import 'package:material_ui/material_ui.dart' hide Title;

import '../core/app.dart';
import '../core/models.dart';
import '../core/versions.dart';
import 'theme.dart';

String gb(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '${(bytes / (1 << 20)).round()} MB';

/// Escolha entre as versões do mesmo filme ou episódio.
Future<FileRef?> pickVersion(BuildContext context, PlayTarget t, {FileRef? current, String title = 'Escolher versão'}) {
  final minutes = t.episode?.runtime ?? t.title.runtime;
  return showModalBottomSheet<FileRef>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (c) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .8),
              child: ListView(shrinkWrap: true, children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
                for (final f in byQuality(t.files)) _tile(c, f, minutes, f == current),
              ]),
            ),
          ));
}

Widget _tile(BuildContext context, FileRef f, int minutes, bool on) {
  final speed = f.mbps(minutes);
  final kept = app.downloads.local(f) != null;
  final facts = [
    if (kept) 'Baixado neste aparelho' else f.place,
    if (f.size > 0) gb(f.size),
    if (!kept && speed > 0) 'usa uns $speed Mbps',
  ].join(' · ');
  return ListTile(
    selected: on,
    selectedColor: Colors.white,
    title: Text(f.version, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text('$facts\n${f.name}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted)),
    isThreeLine: true,
    trailing: on ? const Icon(Icons.check, color: accent) : null,
    onTap: () => Navigator.pop(context, f),
  );
}
