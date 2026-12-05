# Catalog: поиск фильмов/сериалов (TMDB v3) и аниме (Jikan v4) для формы
# записи. Сервер — прокси: ключ TMDB остаётся здесь, клиент видит один
# формат item-а для всех трёх типов и привычный конверт ошибок.
#
# HTTP — стандартный urllib в run_in_threadpool: запросов мало, а лишняя
# зависимость (httpx) — ещё одна версия, которую надо сверять с Python 3.9.

import json
import os
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, Request
from starlette.concurrency import run_in_threadpool

from .auth import require_auth
from .errors import ApiError, json_response, validation_error

router = APIRouter()

TYPES = ("movie", "series", "anime")
TIMEOUT_SECONDS = 8

TMDB_API = "https://api.themoviedb.org/3"
TMDB_POSTER = "https://image.tmdb.org/t/p/w500"
JIKAN_API = "https://api.jikan.moe/v4"

# жанры TMDB меняются редко — один запрос на процесс для каждого вида
_genre_cache: Dict[str, Dict[int, str]] = {}


def _not_configured() -> ApiError:
    return ApiError(
        503, "CATALOG_NOT_CONFIGURED", "TMDB_API_KEY is not set on the server"
    )


def _unavailable(message: str = "External catalog is unavailable") -> ApiError:
    return ApiError(502, "CATALOG_UNAVAILABLE", message)


def _fetch_json(url: str) -> Dict[str, Any]:
    """GET url -> JSON-объект; любой сбой внешнего API становится 502."""
    request = urllib.request.Request(
        url, headers={"Accept": "application/json", "User-Agent": "WatchList/1.0"}
    )
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            decoded = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        # 429 — Jikan пускает ~3 запроса/с; пусть пользователь повторит позже
        if e.code == 429:
            raise _unavailable("External catalog rate limit, try again later")
        raise _unavailable("External catalog answered %d" % e.code)
    except (urllib.error.URLError, OSError, ValueError):
        # URLError/таймаут (socket.timeout — подкласс OSError), битый JSON
        raise _unavailable()
    if not isinstance(decoded, dict):
        raise _unavailable("External catalog sent an unexpected body")
    return decoded


async def _get(url: str) -> Dict[str, Any]:
    # urllib блокирующий — уводим его из event loop-а
    return await run_in_threadpool(_fetch_json, url)


def _tmdb_key() -> str:
    # читается на каждый запрос: ключ можно задать без правки кода
    key = os.environ.get("TMDB_API_KEY", "").strip()
    if not key:
        raise _not_configured()
    return key


def _tmdb_url(path: str, **params: Any) -> str:
    params["api_key"] = _tmdb_key()
    return TMDB_API + path + "?" + urllib.parse.urlencode(params)


def _year(date: Any) -> Optional[int]:
    """'2013-04-07' -> 2013; пустая/кривая дата -> None."""
    if isinstance(date, str) and len(date) >= 4 and date[:4].isdigit():
        return int(date[:4])
    return None


async def _tmdb_genres(kind: str) -> Dict[int, str]:
    """kind = 'movie' | 'tv'; словарь id -> название по-русски."""
    if kind not in _genre_cache:
        body = await _get(_tmdb_url("/genre/%s/list" % kind, language="ru"))
        genres = body.get("genres")
        if not isinstance(genres, list):
            raise _unavailable("External catalog sent an unexpected body")
        _genre_cache[kind] = {
            g["id"]: g["name"]
            for g in genres
            if isinstance(g, dict) and isinstance(g.get("id"), int)
            and isinstance(g.get("name"), str)
        }
    return _genre_cache[kind]


def _str(value: Any) -> str:
    return value if isinstance(value, str) else ""


def _int_or_none(value: Any) -> Optional[int]:
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def _tmdb_item(raw: Dict[str, Any], kind: str, genres: Dict[int, str]) -> Dict[str, Any]:
    """Один результат TMDB (movie или tv) -> item каталога."""
    is_movie = kind == "movie"
    poster = raw.get("poster_path")
    # в поиске жанры — genre_ids, в /tv/{id} — genres[{id,name}]
    ids = raw.get("genre_ids")
    if not isinstance(ids, list):
        ids = [g.get("id") for g in raw.get("genres") or [] if isinstance(g, dict)]
    return {
        "source": "tmdb",
        "externalId": str(raw.get("id")),
        "name": _str(raw.get("title" if is_movie else "name")),
        "originalName": _str(raw.get("original_title" if is_movie else "original_name")),
        "year": _year(raw.get("release_date" if is_movie else "first_air_date")),
        # у фильма один «эпизод»; у сериала число есть только в details
        "episodes": 1 if is_movie else _int_or_none(raw.get("number_of_episodes")),
        "genres": ", ".join(genres[i].lower() for i in ids if i in genres),
        "description": _str(raw.get("overview")),
        "posterUrl": TMDB_POSTER + poster if isinstance(poster, str) and poster else None,
    }


def _jikan_item(raw: Dict[str, Any]) -> Dict[str, Any]:
    year = _int_or_none(raw.get("year"))
    if year is None:
        # у многих тайтлов year = null, а дата выхода есть в aired
        year = _int_or_none(
            (((raw.get("aired") or {}).get("prop") or {}).get("from") or {}).get("year")
        )
    jpg = (raw.get("images") or {}).get("jpg") or {}
    poster = jpg.get("large_image_url") or jpg.get("image_url")
    return {
        "source": "jikan",
        "externalId": str(raw.get("mal_id")),
        "name": _str(raw.get("title_english")) or _str(raw.get("title")),
        "originalName": _str(raw.get("title")),
        "year": year,
        "episodes": _int_or_none(raw.get("episodes")),
        "genres": ", ".join(
            g["name"].lower()
            for g in raw.get("genres") or []
            if isinstance(g, dict) and isinstance(g.get("name"), str)
        ),
        "description": _str(raw.get("synopsis")),
        "posterUrl": poster if isinstance(poster, str) and poster else None,
    }


def _results(body: Dict[str, Any], key: str) -> List[Dict[str, Any]]:
    items = body.get(key)
    if not isinstance(items, list):
        raise _unavailable("External catalog sent an unexpected body")
    return [item for item in items if isinstance(item, dict)]


def _check_type(value: Optional[str]) -> str:
    if value not in TYPES:
        raise validation_error("type must be one of: " + ", ".join(TYPES))
    return value


@router.get("/catalog/search")
async def search(request: Request, user_id: int = Depends(require_auth)):
    """GET /catalog/search?type=movie|series|anime&q=  -> {items}"""
    kind = _check_type(request.query_params.get("type"))
    q = request.query_params.get("q", "").strip()
    if len(q) < 2:
        raise validation_error("q must be at least 2 characters")

    if kind == "anime":
        url = JIKAN_API + "/anime?" + urllib.parse.urlencode(
            {"q": q, "limit": 10, "sfw": "true"}
        )
        items = [_jikan_item(raw) for raw in _results(await _get(url), "data")]
    else:
        tmdb_kind = "movie" if kind == "movie" else "tv"
        params = {"query": q, "language": "ru-RU"}
        if tmdb_kind == "movie":
            params["include_adult"] = "false"
        body = await _get(_tmdb_url("/search/" + tmdb_kind, **params))
        genres = await _tmdb_genres(tmdb_kind)
        items = [_tmdb_item(raw, tmdb_kind, genres) for raw in _results(body, "results")]

    return json_response({"items": items})


@router.get("/catalog/details")
async def details(request: Request, user_id: int = Depends(require_auth)):
    """GET /catalog/details?type=series&externalId=  -> item с episodes.

    Нужен только сериалам: у фильма episodes = 1, у аниме они есть в поиске.
    """
    kind = _check_type(request.query_params.get("type"))
    if kind != "series":
        raise validation_error("details are available only for type=series")
    external_id = request.query_params.get("externalId", "")
    if not external_id.isdigit():
        raise validation_error("externalId must be a TMDB id")

    raw = await _get(_tmdb_url("/tv/" + external_id, language="ru-RU"))
    genres = await _tmdb_genres("tv")
    return json_response(_tmdb_item(raw, "tv", genres))
