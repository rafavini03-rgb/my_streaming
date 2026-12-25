import 'dart:io';
import 'dart:typed_data';

import 'models.dart';

/// Resolução pelo tamanho da imagem. A largura conta porque filmes em formato
/// de cinema têm menos altura: 3840x1600 ainda é 4K.
int qualityOf(int width, int height) {
  if (width <= 0 || height <= 0) return 0;
  final long = width > height ? width : height, short = width > height ? height : width;
  if (long > 5200 || short > 2900) return 4320;
  if (long > 2700 || short > 1500) return 2160;
  if (long > 2000 || short > 1120) return 1440;
  if (long > 1400 || short > 760) return 1080;
  if (long > 1000 || short > 600) return 720;
  return short > 400 || long > 700 ? 480 : 360;
}

final _qualities = {
  4320: RegExp(r'\b(4320p|8k)\b'),
  2160: RegExp(r'\b(2160[pi]?|4k|uhd|ultra ?hd)\b'),
  1440: RegExp(r'\b(1440p|2k|qhd)\b'),
  1080: RegExp(r'\b(1080[pi]?|full ?hd|fhd)\b'),
  720: RegExp(r'\b720[pi]?\b'),
  480: RegExp(r'\b(480[pi]?|576[pi]?|dvd ?rip|dvd)\b'),
  360: RegExp(r'\b(360p|240p)\b'),
};

final _editions = {
  'IMAX': RegExp(r'\bimax\b'),
  'Open Matte': RegExp(r'\bopen ?matte\b'),
  'Versão do diretor': RegExp(r'\b(directors? ?s? ?cut|versao do diretor|corte do diretor)\b'),
  'Estendida': RegExp(r'\b(extended|estendid[ao]|versao estendida)\b'),
  'Sem cortes': RegExp(r'\b(unrated|uncut|sem cortes)\b'),
  'Remasterizado': RegExp(r'\b(remastered|remasterizad[ao])\b'),
  '3D': RegExp(r'\b(3d|h ?sbs|half ?sbs|h ?ou)\b'),
  'Dolby Vision': RegExp(r'\b(dolby ?vision|dovi|dv)\b'),
  'HDR': RegExp(r'\bhdr(10)?\b'),
  'Dual áudio': RegExp(r'\b(dual|dual ?audio)\b'),
  'Dublado': RegExp(r'\b(dublado|dub)\b'),
  'Legendado': RegExp(r'\b(legendado|leg)\b'),
};

const _accents = {'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'é': 'e', 'ê': 'e', 'í': 'i', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ú': 'u', 'ç': 'c'};
String _plain(String s) => s
    .toLowerCase()
    .replaceAllMapped(RegExp('[áàâãéêíóôõúç]'), (m) => _accents[m[0]]!)
    .replaceAll(RegExp(r"['’]"), '')
    .replaceAll(RegExp('[^a-z0-9]+'), ' ');

/// Resolução escrita no nome; 0 quando não há.
int qualityIn(String name) {
  final s = _plain(name);
  for (final e in _qualities.entries) {
    if (e.value.hasMatch(s)) return e.key;
  }
  return 0;
}

/// O que diferencia esta versão, pelo nome: "IMAX · HDR".
String editionIn(String name) {
  final s = _plain(name);
  return [for (final e in _editions.entries) if (e.value.hasMatch(s)) e.key].join(' · ');
}

String qualityName(int q) => switch (q) { 0 => '', 4320 => '8K', 2160 => '4K', _ => '${q}p' };

/// Os arquivos de um título, da melhor escolha automática para a pior.
///
/// 4K só entra sozinho quando não há 1080p ou 720p: costuma travar fora de casa
/// e muitas TVs e celulares não o aceitam. Na TV, MP4 é o que mais funciona.
List<FileRef> rankFiles(List<FileRef> files, {bool tv = false}) {
  int score(FileRef f) =>
      (tv && const {'mp4', 'm4v'}.contains(f.ext) ? 100000 : 0) +
      (f.edition.contains('3D') ? -50000 : 0) +
      (f.height > 1080 ? 6000 - f.height ~/ 10 : (f.height == 0 ? 7000 : f.height * 10)) +
      (f.isDrive ? 0 : 1);
  final order = {for (final (i, f) in files.indexed) f: i};
  return [...files]..sort((a, b) {
      final c = score(b).compareTo(score(a));
      return c != 0 ? c : order[a]!.compareTo(order[b]!);
    });
}

/// Para mostrar na lista: da maior resolução para a menor.
List<FileRef> byQuality(List<FileRef> files) => [...files]..sort((a, b) {
    final c = b.height.compareTo(a.height);
    return c != 0 ? c : b.size.compareTo(a.size);
  });

/// Lê a resolução no começo do próprio arquivo, sem abrir o vídeo inteiro.
/// Devolve 0 se o formato não for MP4, MKV, WebM ou AVI.
Future<int> probeQuality(File file) async {
  RandomAccessFile? f;
  try {
    f = await file.open();
    final head = await f.read(12);
    if (head.length < 12) return 0;
    final (w, h) = head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3
        ? await _mkv(f)
        : String.fromCharCodes(head, 0, 4) == 'RIFF'
            ? await _avi(f)
            : await _mp4(f);
    return qualityOf(w, h);
  } on FileSystemException {
    return 0;
  } on RangeError {
    return 0; // cabeçalho cortado
  } finally {
    await f?.close();
  }
}

Future<Uint8List> _at(RandomAccessFile f, int pos, int n) async {
  await f.setPosition(pos);
  return f.read(n);
}

Future<(int, int)> _avi(RandomAccessFile f) async {
  final d = ByteData.sublistView(await _at(f, 64, 8));
  return (d.getUint32(0, Endian.little), d.getUint32(4, Endian.little));
}

Future<(int, int)> _mp4(RandomAccessFile f) async {
  final end = await f.length();
  var pos = 0;
  while (pos + 8 <= end) {
    final h = ByteData.sublistView(await _at(f, pos, 16));
    var size = h.getUint32(0), start = 8;
    final type = String.fromCharCodes(Uint8List.sublistView(h, 4, 8));
    if (size == 1) {
      size = h.getUint64(8);
      start = 16;
    } else if (size == 0) {
      size = end - pos;
    }
    if (size < start) return (0, 0);
    if (type == 'moov') {
      if (size > 64 << 20) return (0, 0);
      return _tkhd(await _at(f, pos + start, size - start));
    }
    pos += size;
  }
  return (0, 0);
}

/// A maior faixa com imagem dentro do "moov"; as de áudio têm tamanho zero.
(int, int) _tkhd(Uint8List moov) {
  var best = (0, 0);
  final d = ByteData.sublistView(moov);
  void walk(int from, int to) {
    var p = from;
    while (p + 8 <= to) {
      final size = d.getUint32(p), type = String.fromCharCodes(moov, p + 4, p + 8);
      if (size < 8 || p + size > to) return;
      if (type == 'trak') walk(p + 8, p + size);
      if (type == 'tkhd') {
        final w = d.getUint32(p + size - 8) >> 16, h = d.getUint32(p + size - 4) >> 16;
        if (w * h > best.$1 * best.$2) best = (w, h);
      }
      p += size;
    }
  }

  walk(0, moov.length);
  return best;
}

Future<(int, int)> _mkv(RandomAccessFile f) async {
  // Número de tamanho variável do EBML: (valor, bytes usados).
  (int, int) number(Uint8List b, int p, {required bool id}) {
    var n = 1;
    while (n <= 8 && b[p] & (0x80 >> (n - 1)) == 0) {
      n++;
    }
    if (n > 8) throw RangeError('EBML');
    var v = id ? b[p] : b[p] & (0xFF >> n);
    var unknown = !id && v == 0xFF >> n;
    for (var i = 1; i < n; i++) {
      v = v << 8 | b[p + i];
      unknown = unknown && b[p + i] == 0xFF;
    }
    return (unknown ? -1 : v, n);
  }

  final end = await f.length();
  var pos = 0;
  while (pos < end) {
    final b = await _at(f, pos, 16);
    final (id, a) = number(b, 0, id: true);
    final (size, c) = number(b, a, id: false);
    if (id == 0x18538067) {
      pos += a + c; // Segment: entra nele
      continue;
    }
    if (id == 0x1F43B675) return (0, 0); // já são as imagens; não havia Tracks antes
    if (size < 0) return (0, 0);
    if (id != 0x1654AE6B) {
      pos += a + c + size;
      continue;
    }
    if (size > 16 << 20) return (0, 0);
    final t = await _at(f, pos + a + c, size);
    var best = (0, 0);
    void walk(int from, int to) {
      var p = from, w = 0, h = 0;
      while (p < to) {
        final (id, a) = number(t, p, id: true);
        final (size, c) = number(t, p + a, id: false);
        final s = p + a + c;
        if (size < 0 || s + size > to) return;
        if (id == 0xAE || id == 0xE0) walk(s, s + size); // TrackEntry, Video
        if (id == 0xB0 || id == 0xBA) {
          var v = 0;
          for (var i = 0; i < size; i++) {
            v = v << 8 | t[s + i];
          }
          id == 0xB0 ? w = v : h = v;
        }
        p = s + size;
      }
      if (w * h > best.$1 * best.$2) best = (w, h);
    }

    walk(0, t.length);
    return best;
  }
  return (0, 0);
}
