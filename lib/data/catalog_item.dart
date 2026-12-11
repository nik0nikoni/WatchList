// Результат поиска в каталоге (GET /catalog/search): заготовка для формы,
// а не запись библиотеки — id у неё внешний (TMDB / MyAnimeList)
class CatalogItem {
  const CatalogItem({
    required this.source,
    required this.externalId,
    required this.name,
    required this.originalName,
    required this.year,
    required this.episodes,
    required this.genres,
    required this.description,
    required this.posterUrl,
  });

  final String source; // 'tmdb' | 'jikan'
  final String externalId;
  final String name;
  final String originalName;
  final int? year; // у анонсов даты ещё нет
  final int? episodes; // у сериала — только в details, у онгоинга — null
  final String genres; // «экшен, драма» — как в поле формы
  final String description;
  final String? posterUrl; // полный https-адрес внешнего постера

  // cast-ы падают TypeError-ом на чужом теле — его ловит слой 3
  factory CatalogItem.fromJson(Map<String, dynamic> json) => CatalogItem(
    source: json['source'] as String,
    externalId: json['externalId'] as String,
    name: json['name'] as String,
    originalName: json['originalName'] as String? ?? '',
    year: json['year'] as int?,
    episodes: json['episodes'] as int?,
    genres: json['genres'] as String? ?? '',
    description: json['description'] as String? ?? '',
    posterUrl: json['posterUrl'] as String?,
  );
}
