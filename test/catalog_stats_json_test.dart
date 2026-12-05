import 'package:flutter_test/flutter_test.dart';
import 'package:watch_list/data/catalog_item.dart';
import 'package:watch_list/data/library_stats.dart';
import 'package:watch_list/data/watch_entry.dart';

// Граница JSON для каталога и сводки: null-поля и тела вне контракта
void main() {
  group('CatalogItem.fromJson', () {
    final json = <String, dynamic>{
      'source': 'jikan',
      'externalId': '16498',
      'name': 'Attack on Titan',
      'originalName': 'Shingeki no Kyojin',
      'year': 2013,
      'episodes': 25,
      'genres': 'action, drama',
      'description': 'Centuries ago...',
      'posterUrl': 'https://cdn.myanimelist.net/images/anime/10/47347l.jpg',
    };

    test('разбирает полный item', () {
      final item = CatalogItem.fromJson(json);
      expect(item.source, 'jikan');
      expect(item.externalId, '16498');
      expect(item.originalName, 'Shingeki no Kyojin');
      expect(item.year, 2013);
      expect(item.episodes, 25);
      expect(item.posterUrl, startsWith('https://'));
    });

    test('null там, где сервер его допускает: год, эпизоды, постер', () {
      final item = CatalogItem.fromJson({
        ...json,
        'year': null,
        'episodes': null,
        'posterUrl': null,
      });
      expect(item.year, isNull);
      expect(item.episodes, isNull);
      expect(item.posterUrl, isNull);
    });

    test('тело вне контракта — TypeError, его ловит слой 3', () {
      expect(
        () => CatalogItem.fromJson({...json, 'externalId': 16498}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('LibraryStats.fromJson', () {
    final json = <String, dynamic>{
      'total': 24,
      'byStatus': {
        'planned': 20,
        'watching': 1,
        'completed': 0,
        'onHold': 3,
        'dropped': 0,
      },
      'favorites': 1,
      'averageRating': 8.5,
    };

    test('счётчики по статусам — по именам enum-а', () {
      final stats = LibraryStats.fromJson(json);
      expect(stats.total, 24);
      expect(stats.count(WatchStatus.planned), 20);
      expect(stats.count(WatchStatus.onHold), 3);
      expect(stats.favorites, 1);
      expect(stats.averageRating, 8.5);
    });

    test('averageRating: null без оценок, целое число — тоже double', () {
      expect(
        LibraryStats.fromJson({...json, 'averageRating': null}).averageRating,
        isNull,
      );
      expect(
        LibraryStats.fromJson({...json, 'averageRating': 9}).averageRating,
        9.0,
      );
    });
  });
}
