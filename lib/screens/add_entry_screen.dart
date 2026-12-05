import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/catalog_api.dart';
import '../data/catalog_item.dart';
import '../data/file_api.dart';
import '../data/result.dart';
import '../data/watch_entry.dart';
import '../models/library_model.dart';
import '../widgets/error_view.dart';
import '../widgets/poster_placeholder.dart';

class AddEntryScreen extends StatelessWidget {
  final int? id; // null — новая запись, иначе — редактирование записи с этим id

  const AddEntryScreen({super.key, this.id});

  @override
  Widget build(BuildContext context) {
    final id = this.id;
    if (id == null) return const _EntryForm(initial: null);

    // редактирование: запись берётся из модели — те же три состояния
    final model = context.watch<LibraryModel>();
    final entry = model.byId(id);
    if (entry != null) return _EntryForm(key: ValueKey(id), initial: entry);

    final Widget body;
    if (model.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (model.error != null) {
      body = ErrorView(
        message: model.error!,
        onRetry: () => context.read<LibraryModel>().load(),
      );
    } else {
      body = Center(child: Text('Запись #$id не существует'));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Редактирование')),
      body: body,
    );
  }
}

class _EntryForm extends StatefulWidget {
  final WatchEntry? initial; // null — новая запись

  const _EntryForm({super.key, required this.initial});

  @override
  State<_EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<_EntryForm> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();
  final _episodesCtrl = TextEditingController();
  final _watchedCtrl = TextEditingController();
  final _genresCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  TitleType _type = TitleType.anime;
  WatchStatus _status = WatchStatus.planned;
  int? _rating;
  bool _favorite = false;
  bool _saving = false; // пока «запрос» летит, повторный submit заблокирован
  String? _posterUrl; // L5: путь файла на сервере после POST /files
  bool _uploading = false;
  // поля «Описание» в форме нет: текст приходит из каталога или из записи
  String _description = '';

  // каталог (только для новой записи): поиск с паузой, ответы по номеру
  final _catalogCtrl = TextEditingController();
  Timer? _debounce;
  int _catalogSeq = 0; // ответ на устаревший запрос узнаётся по номеру
  bool _catalogLoading = false;
  String? _catalogError;
  List<CatalogItem>? _catalogResults; // null — под полем пусто

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    // в режиме редактирования форма заполняется данными записи из модели
    final entry = widget.initial;
    if (entry != null) {
      final media = entry.media;
      _titleCtrl.text = media.name;
      _yearCtrl.text = '${media.year}';
      _episodesCtrl.text = '${media.episodes}';
      _watchedCtrl.text = '${entry.watchedEpisodes}';
      _genresCtrl.text = media.genres;
      _noteCtrl.text = entry.note;
      _type = media.type;
      _status = entry.status;
      _rating = entry.myRating;
      _favorite = entry.isFavorite;
      _posterUrl = entry.posterUrl;
      _description = media.description;
    }
  }

  // галерея → POST /files → url запоминается и уйдёт с записью при сохранении
  Future<void> _pickPoster() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 800, // постеру хватит; заодно держимся под лимитом 5 МБ
      imageQuality: 85,
    );
    if (file == null || !mounted) return; // пользователь передумал
    final files = context.read<FileApi>();
    setState(() => _uploading = true);
    final result = await files.upload(file.path);
    if (!mounted) return;
    setState(() => _uploading = false);
    switch (result) {
      case Ok(:final value):
        setState(() => _posterUrl = value);
      case Err(:final msg):
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  // каждое нажатие откладывает поиск: запрос уходит, когда ввод замер
  void _onCatalogChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      _resetCatalog();
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 400),
      () => _searchCatalog(q),
    );
  }

  // результаты и летящие ответы забываются (смена типа, пустое поле)
  void _resetCatalog() {
    _debounce?.cancel();
    _catalogSeq++;
    setState(() {
      _catalogLoading = false;
      _catalogError = null;
      _catalogResults = null;
    });
  }

  Future<void> _searchCatalog(String q) async {
    final seq = ++_catalogSeq;
    final catalog = context.read<CatalogApi>();
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    final result = await catalog.search(_type, q);
    // пользователь уже ввёл другое или ушёл с экрана — ответ не нужен
    if (!mounted || seq != _catalogSeq) return;
    setState(() {
      _catalogLoading = false;
      switch (result) {
        case Ok(:final value):
          _catalogResults = value;
        case Err(:final msg):
          _catalogError = msg;
          _catalogResults = null;
      }
    });
  }

  // выбор из каталога лишь заполняет поля — их можно править, валидаторы те же
  Future<void> _pickCatalogItem(CatalogItem item) async {
    final seq = ++_catalogSeq;
    _debounce?.cancel();
    final catalog = context.read<CatalogApi>();
    setState(() {
      _catalogResults = null;
      _titleCtrl.text = item.name;
      _yearCtrl.text = item.year?.toString() ?? '';
      _genresCtrl.text = item.genres;
      _description = item.description;
      _posterUrl = item.posterUrl;
      _episodesCtrl.text = switch (_type) {
        TitleType.movie => '1',
        // у онгоинга число эпизодов неизвестно — поле остаётся пустым
        TitleType.anime => item.episodes?.toString() ?? '',
        TitleType.series => '',
      };
      // у сериала эпизоды есть только в details — отдельный запрос
      _catalogLoading = _type == TitleType.series;
    });
    if (_type != TitleType.series) return;

    final result = await catalog.details(_type, item.externalId);
    if (!mounted || seq != _catalogSeq) return;
    setState(() {
      _catalogLoading = false;
      switch (result) {
        case Ok(:final value):
          _episodesCtrl.text = value.episodes?.toString() ?? '';
        case Err(:final msg):
          _catalogError = msg; // эпизоды можно ввести руками
      }
    });
  }

  @override
  void dispose() {
    // кто создаёт контроллер, тот его и освобождает
    _titleCtrl.dispose();
    _yearCtrl.dispose();
    _episodesCtrl.dispose();
    _watchedCtrl.dispose();
    _genresCtrl.dispose();
    _noteCtrl.dispose();
    _catalogCtrl.dispose();
    _debounce?.cancel(); // иначе таймер выстрелит в мёртвый State
    super.dispose();
  }

  // валидный submit ПИШЕТ через модель (а та — через repository), затем уходит
  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return; // валидация L3, нетронута

    final initial = widget.initial;
    final title = _titleCtrl.text.trim();
    final entry = WatchEntry(
      // 0 — временный id: настоящую идентичность даст хранилище (на L5: сервер)
      id: initial?.id ?? 0,
      media: MediaTitle(
        name: title,
        type: _type,
        year: int.parse(_yearCtrl.text),
        genres: _genresCtrl.text.trim(),
        description: _description,
        episodes: int.parse(_episodesCtrl.text),
      ),
      status: _status,
      myRating: _rating,
      watchedEpisodes: int.tryParse(_watchedCtrl.text) ?? 0,
      note: _noteCtrl.text.trim(),
      isFavorite: _favorite,
      posterUrl: _posterUrl,
    );

    setState(() => _saving = true);
    final model = context.read<LibraryModel>(); // read: это действие, не build
    final error = _isEdit ? await model.update(entry) : await model.add(entry);
    if (!mounted) return; // экран может умереть, пока «запрос» летит
    setState(() => _saving = false);

    final messenger = ScaffoldMessenger.of(context);
    if (error != null) {
      // данные остаются в полях — можно повторить
      messenger.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          _isEdit ? 'Изменения сохранены: $title' : 'Добавлено: $title',
        ),
      ),
    );
    context.pop(); // список позади УЖЕ обновлён — notifyListeners известил его
  }

  // --- валидаторы: null = поле валидно ---

  String? _validateTitle(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Название обязательно';
    if (text.length > 100) return 'Не длиннее 100 символов';
    return null;
  }

  String? _validateYear(String? value) {
    final year = int.tryParse(value ?? '');
    if (year == null) return 'Введите год';
    final maxYear = DateTime.now().year + 5;
    if (year < 1888 || year > maxYear) return 'Год от 1888 до $maxYear';
    return null;
  }

  String? _validateEpisodes(String? value) {
    final episodes = int.tryParse(value ?? '');
    if (episodes == null) return 'Введите число';
    if (episodes < 1) return 'Минимум 1 эпизод';
    if (_type == TitleType.movie && episodes != 1) return 'У фильма 1 эпизод';
    return null;
  }

  String? _validateWatched(String? value) {
    final watched = int.tryParse(value ?? '') ?? 0; // пусто = 0
    final episodes = int.tryParse(_episodesCtrl.text);
    if (episodes == null) return null; // ошибку уже показывает поле «Эпизодов»
    if (watched > episodes) return 'Больше, чем эпизодов ($episodes)';
    if (_status == WatchStatus.completed && watched != episodes) {
      return 'Просмотрено — значит все $episodes';
    }
    if (_status == WatchStatus.planned && watched > 0) {
      return 'В планах — ещё не начато';
    }
    return null;
  }

  String? _validateGenres(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null; // необязательное поле
    if (text.split(',').any((g) => g.trim().isEmpty)) {
      return 'Перечислите через запятую: экшен, драма';
    }
    return null;
  }

  String? _validateRating(int? rating) {
    if (rating != null && _status == WatchStatus.planned) {
      return 'Нельзя оценить то, что ещё не смотрели';
    }
    return null;
  }

  // под полем поиска: грузится / ошибка / ничего не найдено / список
  Widget _catalogView(ThemeData theme) {
    if (_catalogLoading) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: LinearProgressIndicator(),
      );
    }
    final error = _catalogError;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(error, style: TextStyle(color: theme.colorScheme.error)),
      );
    }
    final items = _catalogResults;
    if (items == null) return const SizedBox.shrink();
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('Ничего не найдено'),
      );
    }
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      margin: const EdgeInsets.only(top: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final item in items)
            ListTile(
              leading: _CatalogThumb(url: item.posterUrl),
              title: Text(item.name),
              subtitle: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: item.year?.toString() ?? '—'),
                    if (_type == TitleType.anime &&
                        item.originalName.isNotEmpty &&
                        item.originalName != item.name)
                      TextSpan(text: '  ·  ${item.originalName}', style: muted),
                  ],
                ),
              ),
              onTap: () => _pickCatalogItem(item),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Редактирование' : 'Новая запись')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                // превью: тот же виджет, что в списке — постер или градиент
                ListenableBuilder(
                  listenable: _titleCtrl,
                  builder: (context, _) => PosterPlaceholder(
                    type: _type,
                    name: _titleCtrl.text,
                    posterUrl: _posterUrl,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _uploading || _saving ? null : _pickPoster,
                        icon: _uploading
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.image_outlined),
                        label: Text(
                          _posterUrl == null
                              ? 'Выбрать постер'
                              : 'Заменить постер',
                        ),
                      ),
                      if (_posterUrl != null)
                        TextButton(
                          onPressed: _uploading || _saving
                              ? null
                              : () => setState(() => _posterUrl = null),
                          child: const Text('Убрать постер'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _titleCtrl,
              textInputAction: TextInputAction.next,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Название',
                hintText: 'Например, Cowboy Bebop',
                prefixIcon: Icon(Icons.movie_outlined),
              ),
              validator: _validateTitle,
            ),
            const SizedBox(height: 20),
            Text('Тип', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<TitleType>(
              segments: TitleType.values
                  .map((t) => ButtonSegment(value: t, label: Text(t.label)))
                  .toList(),
              selected: {_type},
              onSelectionChanged: (selection) {
                setState(() => _type = selection.first);
                // результаты другого типа больше не подходят
                if (!_isEdit) {
                  _catalogCtrl.clear();
                  _resetCatalog();
                }
              },
            ),
            if (!_isEdit) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _catalogCtrl,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Найти в каталоге',
                  hintText: 'Название, от 2 символов',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _catalogCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _catalogCtrl.clear();
                            _resetCatalog();
                          },
                        ),
                ),
                onChanged: _onCatalogChanged,
              ),
              _catalogView(theme),
            ],
            const SizedBox(height: 20),
            DropdownButtonFormField<WatchStatus>(
              initialValue: _status,
              decoration: const InputDecoration(labelText: 'Статус'),
              items: WatchStatus.values
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                  .toList(),
              onChanged: (value) => setState(() => _status = value!),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _yearCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Год выхода'),
                    validator: _validateYear,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _episodesCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(5),
                    ],
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Эпизодов'),
                    validator: _validateEpisodes,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _watchedCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(5),
              ],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Просмотрено эпизодов',
                hintText: '0',
              ),
              validator: _validateWatched,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _genresCtrl,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Жанры',
                hintText: 'экшен, драма',
              ),
              validator: _validateGenres,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int?>(
              initialValue: _rating,
              decoration: const InputDecoration(
                labelText: 'Моя оценка',
                prefixIcon: Icon(Icons.star_rounded),
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('Без оценки')),
                for (var i = 10; i >= 1; i--)
                  DropdownMenuItem(value: i, child: Text('$i')),
              ],
              onChanged: (value) => setState(() => _rating = value),
              validator: _validateRating,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _noteCtrl,
              maxLines: 4,
              maxLength: 300,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Заметка',
                alignLabelWithHint: true,
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Добавить в избранное'),
              value: _favorite,
              onChanged: (value) => setState(() => _favorite = value),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving || _uploading ? null : _save,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Сохранить'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => context.pop(),
              child: const Text('Отмена'),
            ),
          ],
        ),
      ),
    );
  }
}

// миниатюра внешнего постера; нет его или не загрузился — значок
class _CatalogThumb extends StatelessWidget {
  final String? url;

  const _CatalogThumb({required this.url});

  @override
  Widget build(BuildContext context) {
    const icon = SizedBox(
      width: 40,
      height: 58,
      child: Icon(Icons.image_not_supported_outlined),
    );
    final url = this.url;
    if (url == null) return icon;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        url,
        width: 40,
        height: 58,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => icon,
      ),
    );
  }
}
