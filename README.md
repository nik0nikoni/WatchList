# watch_list

A new Flutter project.

## Backend

Сервер — порт шаблона на **Python (FastAPI)**, в папке `server/`.
Запуск (Windows): `cd server && python -m venv .venv && .venv\Scripts\pip install -r requirements.txt`, затем `.venv\Scripts\python -m app.main` → http://localhost:8080 (env `PORT`, `JWT_SECRET`).

### Статистика библиотеки

`GET /entries/stats` (с token-ом) → `{"total","byStatus":{"planned",…},"favorites","averageRating"|null}` —
по всем записям пользователя одним SQL; главная и профиль берут числа отсюда, а не из загруженной страницы.

### Каталог (TMDB + Jikan)

Форма новой записи ищет тайтл через сервер — `GET /catalog/search?type=movie|series|anime&q=...`
(от 2 символов) и `GET /catalog/details?type=series&externalId=...` (число эпизодов сериала);
оба маршрута требуют token. Аниме ищется в Jikan (MyAnimeList, без ключа), фильмы и сериалы — в TMDB,
для них нужен ключ в переменной окружения `TMDB_API_KEY` (в git не хранится):

```powershell
cd server
$env:TMDB_API_KEY="ваш_ключ"; .venv\Scripts\python -m app.main
```

Ключ: зарегистрироваться на themoviedb.org → Settings → API → «API Key (v3 auth)».
Без ключа поиск фильмов/сериалов отвечает **503** `CATALOG_NOT_CONFIGURED` (аниме работает);
сбой или таймаут внешнего API, его 429 — **502** `CATALOG_UNAVAILABLE`.
`details` поддерживается только для `type=series`: у фильма эпизод один, у аниме число эпизодов
уже есть в поиске — для `movie`/`anime` ответ 400 `VALIDATION_ERROR`.
`posterUrl` записи принимает `/files/{id}`, `https://image.tmdb.org/t/p/...` и `https://cdn.myanimelist.net/...`.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
