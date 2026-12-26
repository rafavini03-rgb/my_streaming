import 'dart:io';

import 'package:meu_streaming/core/config.dart';
import 'package:meu_streaming/core/drive.dart';
import 'package:meu_streaming/core/models.dart';
import 'package:meu_streaming/core/music.dart';
import 'package:meu_streaming/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meu_streaming/core/downloads.dart';
import 'package:meu_streaming/core/parser.dart';
import 'package:meu_streaming/core/tmdb.dart';
import 'package:meu_streaming/core/versions.dart';
import 'package:meu_streaming/ui/downloads_ui.dart';

void main() {
  void check(String path, String title, {int? y, int? s, int? e, String? id, String? cat}) {
    test(path, () {
      final p = parsePath(path)!;
      expect([p.title, p.year, p.season, p.episode, p.imdbId, p.category], [title, y, s, e, id, cat]);
    });
  }

  check('Filmes/Cidade.de.Deus.2002.1080p.BluRay.x264.mkv', 'Cidade de Deus', y: 2002);
  check('Blade Runner 2049 (2017).mp4', 'Blade Runner 2049', y: 2017);
  check('1917 (2019).mkv', '1917', y: 2019);
  check('1917.mkv', '1917');
  check('2012.2009.720p.mkv', '2012', y: 2009);
  check('Filmes/A Origem (2010) [tt1375666]/video.mkv', 'A Origem', y: 2010, id: 'tt1375666');
  check('Séries/Breaking.Bad.S01E02.1080p.WEB-DL.mkv', 'Breaking Bad', s: 1, e: 2);
  check('Séries/Breaking Bad/Temporada 2/03 - Bit by a Dead Bee.mkv', 'Breaking Bad', s: 2, e: 3);
  check('Séries/Dark/S01E01.mkv', 'Dark', s: 1, e: 1);
  check('Séries/Dark/1ª Temporada/Episódio 05.mkv', 'Dark', s: 1, e: 5);
  check('Friends 3x07.avi', 'Friends', s: 3, e: 7);
  check('Animes/Naruto/Season 01/Naruto - 012.mkv', 'Naruto', s: 1, e: 12, cat: 'Animes');
  check('Animes/Naruto/Naruto Episódio 12.mkv', 'Naruto', s: 1, e: 12, cat: 'Animes');
  check('Natal/Esqueceram de Mim (1990).mkv', 'Esqueceram de Mim', y: 1990, cat: 'Natal');
  check('WALL-E (2008).mkv', 'WALL-E', y: 2008);
  check('Se7en.1995.mkv', 'Se7en', y: 1995);
  check('Apollo 13 (1995).mkv', 'Apollo 13', y: 1995);
  check('The.Office.US.T02E10.Dual.mkv', 'The Office US', s: 2, e: 10);
  check('Séries/The Last of Us (2023)/Season 1/The.Last.of.Us.S01E03.1080p.mkv', 'The Last of Us', y: 2023, s: 1, e: 3);
  check('Séries/Dark/Especiais/S00E01.mkv', 'Dark', s: 0, e: 1);

  // Versões do mesmo filme: o nome fica igual, para virarem um título só.
  for (final n in ['Premonição 6 4K.mkv', 'Premonição 6 (IMAX).mkv', 'IMAX - Premonição 6.mkv', '4K Premonição 6 Dual Áudio.mkv',
      'Premonição.6.IMAX.2160p.HDR.mkv', 'Premonição 6 Full HD.mp4', 'Premonição 6 Versão Estendida.mkv', 'Premonição 6/IMAX 4K.mkv', 'Premonição 6/1080p.mkv']) {
    test(n, () => expect(parsePath(n)!.key, 'mv:premonicao 6:'));
  }
  check('Velozes e Furiosos 1 IMAX 2001 1080p.mkv', 'Velozes e Furiosos 1', y: 2001);
  check('4K/Duna (2021).mkv', 'Duna', y: 2021, cat: '4K');

  test('resolução e versão pelo nome', () {
    FileRef f(String n, [int q = 0]) => FileRef('drive', n, n, 1, const [], q);
    expect(f('Filme.IMAX.2160p.HDR10.mkv').version, '4K · IMAX · HDR');
    expect(f('Filme 4K Dual Áudio.mkv').version, '4K · Dual áudio');
    expect(f('Filme UHD.mkv').version, '4K');
    expect(f('Filme - Versão do Diretor.mkv').version, 'Versão do diretor');
    expect(f('Filme.mkv').version, 'MKV');
    expect(f('Filme 4K.mkv', 1080).version, '1080p', reason: 'vale o que está no vídeo');
    expect([qualityOf(3840, 1600), qualityOf(1920, 800), qualityOf(1280, 536), qualityOf(720, 480), qualityOf(1440, 1080), qualityOf(0, 0)], [2160, 1080, 720, 480, 1080, 0]);
  });

  test('ordem automática das versões', () {
    FileRef f(String n) => FileRef('drive', n, n, 1);
    final files = [f('a 2160p.mkv'), f('a 3D 1080p.mkv'), f('a 480p.mp4'), f('a 1080p.mkv'), f('a 720p.mkv')];
    expect([for (final x in rankFiles(files)) x.name], ['a 1080p.mkv', 'a 720p.mkv', 'a 2160p.mkv', 'a 480p.mp4', 'a 3D 1080p.mkv']);
    expect(rankFiles(files, tv: true).first.name, 'a 480p.mp4');
    expect(byQuality(files).first.name, 'a 2160p.mkv');
  });

  test('nome incompleto no TMDB: subtítulo e número do primeiro filme', () {
    final r = [{'id': 1, 'title': 'Premonição 5'}, {'id': 2, 'title': 'Premonição 6: Laços de Sangue'}];
    expect(Tmdb.pick(r, const ParsedFile('Premonição 6')), 2);
    final v = [{'id': 3, 'title': 'Velozes e Furiosos: Desafio em Tóquio'}, {'id': 4, 'title': 'Velozes e Furiosos'}];
    expect(Tmdb.pick(v, const ParsedFile('Velozes e Furiosos')), 4);
    expect(Tmdb.pick([v.first], const ParsedFile('Velozes e Furiosos'), exact: true), isNull);
  });

  test('resolução lida do arquivo', () async {
    // Cabeçalhos mínimos: MP4 com a faixa no fim e MKV com 3840x1600.
    List<int> u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
    List<int> box(String t, List<int> b) => [...u32(b.length + 8), ...t.codeUnits, ...b];
    List<int> trak(int w, int h) => box('trak', box('tkhd', [...List.filled(76, 0), ...u32(w << 16), ...u32(h << 16)]));
    final dir = Directory.systemTemp.createTempSync('versoes');
    File put(String n, List<int> b) => File('${dir.path}/$n')..writeAsBytesSync(b);
    final mp4 = put('a.mp4', [...box('ftyp', List.filled(16, 0)), ...box('mdat', List.filled(5000, 9)), ...box('moov', [...box('mvhd', List.filled(100, 0)), ...trak(0, 0), ...trak(1920, 800)])]);
    expect(await probeQuality(mp4), 1080);
    final video = [0xE0, 0x88, 0xB0, 0x82, 0x0F, 0x00, 0xBA, 0x82, 0x06, 0x40];
    final tracks = [0x16, 0x54, 0xAE, 0x6B, 0x80 | (video.length + 2), 0xAE, 0x80 | video.length, ...video];
    final mkv = put('a.mkv', [0x1A, 0x45, 0xDF, 0xA3, 0x84, 1, 2, 3, 4, 0x18, 0x53, 0x80, 0x67, 0x01, 255, 255, 255, 255, 255, 255, 255, 0xEC, 0x83, 0, 0, 0, ...tracks, ...List.filled(20, 0)]);
    expect(await probeQuality(mkv), 2160);
    expect(await probeQuality(put('b.mkv', mkv.readAsBytesSync().sublist(0, 32))), 0);
    expect(await probeQuality(put('c.mp4', List.filled(100, 0))), 0);
    expect(await probeQuality(put('d.mp4', [])), 0);
    dir.deleteSync(recursive: true);
  });

  check('Shows/Coldplay - Live in Buenos Aires (2022) 1080p.mkv', 'Coldplay - Live in Buenos Aires', y: 2022, cat: 'Shows');
  check('Shows/Rock in Rio 2019 - Iron Maiden.mp4', 'Rock in Rio 2019 - Iron Maiden', cat: 'Shows');
  check('Música/Shows/Ivete Sangalo DVD Ao Vivo no Maracanã 4K.mp4', 'Ivete Sangalo DVD Ao Vivo no Maracanã', cat: 'Shows');
  check('Shows/Zezé e Luciano e 20 anos.mp4', 'Zezé e Luciano e 20 anos', cat: 'Shows');
  check('Shows/Friends/S01E02.mkv', 'Friends', s: 1, e: 2);

  test('shows: pela pasta, ou pelo TMDB quando é ao vivo', () {
    Title t(String n, List<String> g) => Title('m1', false, name: n, genres: g);
    expect((Title('x1', false)..cats = ['Shows']).isShow, isTrue);
    expect(t('Taylor Swift: The Eras Tour', ['Música', 'Documentário']).isShow, isTrue);
    expect(t('O Rei do Show', ['Música', 'Drama']).isShow, isFalse);
    expect(t('Ao Vivo', ['Drama']).isShow, isFalse);
    expect(Tmdb.pick([{'id': 1, 'title': 'Queen: Rock Montreal'}], const ParsedFile('Queen - Rock in Rio', category: 'Shows')), isNull);
  });

  test('artista pelo nome do show', () {
    expect(MusicCatalog.artistsIn('Coldplay - Live in Buenos Aires'), ['Coldplay']);
    expect(MusicCatalog.artistsIn('Rock in Rio 2019 - Iron Maiden'), ['Iron Maiden']);
    expect(MusicCatalog.artistsIn('Ivete Sangalo DVD Ao Vivo no Maracanã'), ['Ivete Sangalo']);
    expect(MusicCatalog.artistsIn('Queen Live at Wembley'), ['Queen']);
    expect(MusicCatalog.artistsIn('Sandy e Junior').first, 'Sandy e Junior');
    expect(MusicCatalog.artistsIn('Legião Urbana Acústico MTV 1992'), ['Legião Urbana']);
    expect(imageUrl('https://a.b/c.jpg', 'w500'), 'https://a.b/c.jpg');
  });

  test('trailer é ignorado', () => expect(parsePath('Filmes/Trailer.mkv'), isNull));
  test('chave ignora acentos', () => expect(parsePath('Família.S01E01.mkv')!.key, parsePath('familia 1x02.mkv')!.key));
  test('idioma da legenda', () => expect(subtitleLang('Filme.pt-BR.srt', 'Filme'), 'pt-br'));

  test('pasta infantil em qualquer nível, mesmo com um só título', () {
    expect(parsePath('Infantil/Moana (2016).mp4')!.category, 'Infantil');
    expect(parsePath('Filmes/Crianças/Moana (2016).mp4')!.category, 'Infantil');
    expect(parsePath('Filmes/Moana (2016).mp4')!.category, isNull);
    expect(CatalogSync.categories(CatalogSync.group('d', [ScannedFile('1', 'Kids/Moana (2016).mp4', 1)]).values), {'Infantil'});
    expect((Title('m1', false)..cats = ['Infantil']).forKids, isTrue);
  });

  test('ligação ao acervo: código de convite ou trecho do Firebase', () {
    const c = AppConfig('meu-proj', 'AIzaX_1-2');
    expect(AppConfig.parse(c.toCode())!.projectId, 'meu-proj');
    final f = AppConfig.parse('const firebaseConfig = {\n  apiKey: "AIzaX_1-2",\n  authDomain: "a.b",\n  projectId: "meu-proj",\n};')!;
    expect([f.projectId, f.apiKey], ['meu-proj', 'AIzaX_1-2']);
    expect(AppConfig.parse('qualquer coisa'), isNull);
  });

  group('biblioteca Meu Streaming', () {
    const r = 'Meu Streaming';
    void lib(String path, List<Object?> want) => test(path, () {
          final p = parsePath('$r/$path')!;
          expect([p.title, p.year, p.season, p.episode, p.lastEpisode, p.category, p.age, p.folder, p.extra], want);
        });
    lib('Filmes/RAMBO/Rambo - Até o Fim (2019) 1080p {18}.mkv', ['Rambo - Até o Fim', 2019, null, null, null, null, '18', 'RAMBO', null]);
    lib('Filmes/Velozes e Furiosos/Velozes e Furiosos (2001) 1080p IMAX {14}.mkv', ['Velozes e Furiosos', 2001, null, null, null, null, '14', 'Velozes e Furiosos', 'IMAX']);
    lib('Filmes/Marvel/Homem Aranha/Tom Holland/Homem-Aranha - Sem Volta para Casa (2021) 720p Versão Estendida {12}.mp4',
        ['Homem-Aranha - Sem Volta para Casa', 2021, null, null, null, null, '12', 'Marvel/Homem Aranha/Tom Holland', 'Versão Estendida']);
    lib('Filmes/Monstros S.A/Monstros S.A. (2001) 1080p {L}.mkv', ['Monstros S.A.', 2001, null, null, null, null, 'L', 'Monstros S.A', null]);
    lib('Filmes/Star Wars Episódio 4 (1977) 1080p {10}.mkv', ['Star Wars Episódio 4', 1977, null, null, null, null, '10', null, null]);
    lib('Filmes/2001 - Uma Odisseia no Espaço (1968) 1080p {10}.mkv', ['2001 - Uma Odisseia no Espaço', 1968, null, null, null, null, '10', null, null]);
    lib('4K/Filmes/Velozes e Furiosos (2001) 2160p {14}.mkv', ['Velozes e Furiosos', 2001, null, null, null, null, '14', null, null]);
    lib('Séries/How I Met Your Mother {12}/Temporada 1/How I Met Your Mother S01E01 720p.mp4', ['How I Met Your Mother', null, 1, 1, null, null, '12', null, null]);
    lib('Séries/How I Met Your Mother {12}/Temporada 9/How I Met Your Mother S09E23-E24 - Last Forever 720p.mp4', ['How I Met Your Mother', null, 9, 23, 24, null, '12', null, null]);
    lib('Séries/Breaking Bad {16}/Temporada 4/Breaking Bad S04E01E02 - Box Cutter 720p.mp4', ['Breaking Bad', null, 4, 1, 2, null, '16', null, null]);
    lib('Séries/Breaking Bad {16}/Temporada 4/Breaking Bad S04E01 - Box Cutter 720p.mp4', ['Breaking Bad', null, 4, 1, null, null, '16', null, null]);
    lib('Shows/Coldplay - Live in São Paulo (2017) 1080p.mp4', ['Coldplay - Live in São Paulo', 2017, null, null, null, 'Shows', null, null, null]);

    test('4K e 1080p são duas versões, com legenda, e cópia pela metade fica de fora', () {
      final g = CatalogSync.group('hd:x', [
        for (final (i, n) in [
          'Filmes/Velozes e Furiosos/Velozes e Furiosos (2001) 1080p IMAX {14}.mkv',
          'Filmes/Velozes e Furiosos/Velozes e Furiosos (2001) 1080p IMAX {14}.srt',
          '4K/Filmes/Velozes e Furiosos (2001) 2160p {14}.mkv',
          'Filmes/Rocky/Rocky (1976) 1080p Corte Raro {12}.mkv',
          'Filmes/Rocky/Rocky II (1979) 1080p {12}.mkv.parcial',
          'Filmes/desktop.ini',
        ].indexed)
          ScannedFile('$i', '$r/$n', 1)
      ]);
      expect(g.keys, unorderedEquals(['mv:velozes e furiosos:2001', 'mv:rocky:1976']));
      final v = [for (final (_, f) in g['mv:velozes e furiosos:2001']!.files) f];
      expect(byQuality(v).map((f) => f.version), ['4K', '1080p · IMAX']);
      expect(v.expand((f) => f.subs).single.name, endsWith('.srt'));
      expect(g['mv:rocky:1976']!.files.single.$2.version, '1080p · Corte Raro');
      final f = FileRef.fromMap(v.last.toMap());
      expect([f.age, f.folder], ['14', 'Velozes e Furiosos']);
    });
  });

  test('coleções pelas pastas, juntando com as do TMDB', () {
    Title film(String id, String? dir, [int saga = 0, String name = '', String? age]) => Title(id, false,
        name: id, year: 2000, sagaId: saga, saga: saga == 0 ? null : name, rated: '10', files: [FileRef('hd', id, '$id.mkv', 1, const [], 0, '', age, dir)]);
    final all = [
      film('a1', 'Marvel/Homem Aranha/Tom Holland', 1, 'Homem-Aranha (MCU)'), film('a2', 'Marvel/Homem Aranha/Tom Holland', 1, 'Homem-Aranha (MCU)'),
      film('a3', 'Marvel/Homem Aranha'), film('a4', 'Marvel'), film('a5', null, 1, 'Homem-Aranha (MCU)'),
      film('r1', 'RAMBO', 2, 'Rambo'), film('r2', null, 2, 'Rambo'),
      film('h1', 'Ação', 3, 'Harry Potter'), film('h2', null, 3, 'Harry Potter'), film('x1', 'Ação'), film('x2', 'Ação'),
      film('u1', 'Pai/Filho'), film('u2', 'Pai/Filho'), film('s1', 'Sozinho'),
    ];
    final s = Saga.of(all);
    expect([for (final x in s) '${x.name} ${x.films.length}'], ['Ação 3', 'Harry Potter 2', 'Marvel 5', 'Pai 2', 'RAMBO 2']);
    expect(s[2].parts.single.name, 'Homem Aranha');
    expect([for (final t in s[2].parts.single.parts.single.films) t.id], ['a1', 'a2', 'a5']);
    expect(s[3].parts, isEmpty);
    expect(Saga.having(s, all.first)!.name, 'Tom Holland');
    expect(Saga.find(s, Saga.having(s, all.first)!.id)!.films.length, 3);
    expect([film('z', null).age, film('z', null, 0, '', '18').age], ['10', '18']);
  });

  test('nome da saga sem a palavra coleção', () {
    for (final n in ['Velozes e Furiosos - Coleção', 'Velozes e Furiosos (Coleção)', 'Coleção Velozes e Furiosos', 'Velozes e Furiosos Collection']) {
      expect(Tmdb.sagaName(n), 'Velozes e Furiosos');
    }
    expect(Tmdb.sagaName('Coleção'), 'Coleção');
  });

  test('baixados em pastas: filmes, sagas e séries por temporada', () {
    Title film(String id, String n, [int saga = 0, String date = '']) => Title(id, false, name: n, sagaId: saga, saga: 'Velozes', date: date);
    final titles = {
      for (final t in [film('m1', 'Solto'), film('m2', 'Velozes 2', 9, '2003-01-01'), film('m3', 'Velozes 1', 9, '2001-01-01'), film('m4', 'Outra saga', 8), Title('t5', true, name: 'Dark')]) t.id: t
    };
    DownloadItem item(String id, String key) => DownloadItem('$id$key', id, key, titles[id]!.name, const FileRef('drive', 'x', 'x.mp4', 1), const {}, received: 10);
    final f = DownloadFolder.of([item('t5', 's2e1'), item('m2', 'm'), item('t5', 's1e10'), item('m1', 'm'), item('t5', 's1e2'), item('m3', 'm'), item('m4', 'm')], (d) => titles[d.titleId]!);
    expect([for (final x in f) x.name], ['Filmes', 'Dark', 'Velozes']);
    expect([for (final d in f[0].items) d.titleId], ['m4', 'm1']);
    expect(f[1].seasons.map((s, l) => MapEntry(s, [for (final d in l) d.key])), {1: ['s1e2', 's1e10'], 2: ['s2e1']});
    expect([for (final d in f[2].items) d.titleId], ['m3', 'm2']);
    expect(f[1].bytes, 30);
  });
}
