import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_message.dart';
import 'catalog_item.dart';
import 'result.dart';
import 'token_store.dart';
import 'watch_entry.dart';

// Поиск тайтла для формы: свой сервер ходит в TMDB / Jikan, ключ TMDB
// остаётся на сервере. Скелет — как у HttpWatchEntryRepository
class CatalogApi {
  CatalogApi(this.baseUrl, this.tokens, {this.onUnauthorized});

  final String baseUrl;
  final TokenStore tokens;
  final void Function()? onUnauthorized;

  // сервер сам ждёт внешний API до 8 с — даём ему ответить своей 502
  static const _timeout = Duration(seconds: 12);

  // GET /catalog/search?type=&q=  →  {"items":[...]}
  Future<Result<List<CatalogItem>>> search(TitleType type, String q) => _get(
    '/catalog/search',
    {'type': type.name, 'q': q},
    (data) => (data['items'] as List)
        .map((e) => CatalogItem.fromJson(e as Map<String, dynamic>))
        .toList(),
  );

  // GET /catalog/details — нужен сериалам: эпизоды есть только там
  Future<Result<CatalogItem>> details(TitleType type, String externalId) =>
      _get('/catalog/details', {
        'type': type.name,
        'externalId': externalId,
      }, CatalogItem.fromJson);

  Future<Result<T>> _get<T>(
    String path,
    Map<String, String> query,
    T Function(Map<String, dynamic> data) parse,
  ) async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl$path').replace(queryParameters: query),
            headers: {'Authorization': 'Bearer ${await tokens.read() ?? ''}'},
          )
          .timeout(_timeout);
      if (res.statusCode == 401) {
        await tokens.clear(); // мёртвый пропуск — как в repository
        onUnauthorized?.call();
        return const Err('Сессия истекла — войдите снова');
      }
      // слой 2: 400 / 502 / 503 — русский текст из конверта
      if (res.statusCode != 200) return Err(apiMessage(res));
      return Ok(parse(jsonDecode(res.body) as Map<String, dynamic>));
      // слой 1: упавшая дорога; в web она приходит ClientException-ом
    } on SocketException {
      return const Err('Нет сети — повторите попытку');
    } on http.ClientException {
      return const Err('Нет сети — повторите попытку');
    } on TimeoutException {
      return const Err('Сервер не отвечает');
      // слой 3: тело-сюрприз
    } on FormatException {
      return const Err('Ответ не тот, что обещан');
    } on TypeError {
      return const Err('Ответ не тот, что обещан');
    }
  }
}
