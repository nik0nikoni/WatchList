import 'watch_entry.dart';

// Сводка по ВСЕЙ библиотеке (GET /entries/stats): список приходит ломтями,
// поэтому считать её по загруженной странице нельзя — числа врали бы
class LibraryStats {
  const LibraryStats({
    required this.total,
    required this.byStatus,
    required this.favorites,
    required this.averageRating,
  });

  final int total;
  final Map<WatchStatus, int> byStatus;
  final int favorites;
  final double? averageRating; // null — ни одной оценки

  int count(WatchStatus status) => byStatus[status] ?? 0;

  // ключи byStatus совпадают с именами enum-а: planned, onHold, …
  factory LibraryStats.fromJson(Map<String, dynamic> json) {
    final byStatus = json['byStatus'] as Map<String, dynamic>;
    return LibraryStats(
      total: json['total'] as int,
      byStatus: {
        for (final s in WatchStatus.values) s: byStatus[s.name] as int? ?? 0,
      },
      favorites: json['favorites'] as int,
      // 8.5 или 9.0 — в JSON это num; int-ом может прийти и целое
      averageRating: (json['averageRating'] as num?)?.toDouble(),
    );
  }
}
