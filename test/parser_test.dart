import 'package:meu_streaming/core/config.dart';
import 'package:meu_streaming/core/drive.dart';
import 'package:meu_streaming/core/models.dart';
import 'package:meu_streaming/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meu_streaming/core/parser.dart';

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
}
