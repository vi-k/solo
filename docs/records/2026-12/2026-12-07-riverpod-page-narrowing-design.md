> **Состояние на 2026-12-07:** пересмотрен. Ревью на Opus (раздел «Ревью
> на Opus») показало, что критерий состава не отделяет два раздела от строк
> таблицы; владелец выбрал «бери вариант 1: оставить мост и цену», и страница
> стала встраиванием по `2026-12-07-riverpod-page-bridge-design.md`.
> **Что это:** сужение страницы `packages/solo/doc/riverpod.md` до разделов,
> где контроллер `solo` под провайдером снимает обходной приём сильнейшего
> ответа одного riverpod, по образцу `packages/solo/doc/bloc.md`; зонды
> на riverpod 3.5, на которых стоит состав.
> **Связанные записи:** `2026-11-19-riverpod-second-phase-census-report.md`,
> `2026-11-03-bloc-pages-design.md`,
> `2026-11-04-bloc-pages-simplicity-report.md`,
> `2026-11-04-core-bloc-page-rework-design.md`,
> `2026-11-02-riverpod-page-design.md`, `2026-11-12-solo-project-review.md`.

# Сужение «solo under riverpod»: дизайн

## Зачем

Владелец 2026-12-06 взял вторую фазу страниц о bloc — сценарии `vs-bloc.md`
на нотифаере riverpod — словом «бери вторую фазу страниц о bloc» и пустил её
с зондов: «да, начинай с зондов». Зонды показали, что из четырёх сценариев
переписи `2026-11-19-riverpod-second-phase-census-report.md` выдерживает
сравнение с сильнейшим ответом одного riverpod один. Владелец спросил: «давай
оценим, нужен ли вообще riverpod.md». Оценка по разделам: ни один из пяти
разделов страницы не показывает, как контроллер снимает обходной приём, который
один riverpod не снял бы в те же строки; два из них — ловушки самого `solo`
(«Removing the listener», «Leaving after the camera opened»). Страница написана
2026-11-02, раньше ревью простоты `2026-11-04-bloc-pages-simplicity-report.md`,
и через ту процедуру не прошла. `bloc.md` прошла: её сузили до трёх разделов,
где контроллер снимает обходной приём одного bloc, остальное — в таблице «Where
bloc keeps its answer». Владелец выбрал из трёх вариантов «бери вариант 2:
сузить riverpod.md как bloc.md» 2026-12-07.

Рамка — решения 131, 133 и 144 `docs/settled.md`: `solo` не подаётся заменой
riverpod; читатель остаётся на riverpod; страница показывает путь, а не зовёт
переходить. И слово владельца, после которого сняли страницу ядра о bloc: «нам
не нужно пытаться навязать себя bloc?» — к riverpod относится так же.

## Цели, не-цели, анти-цели

Цели:

- на странице остаются только разделы, где сильнейший ответ одного riverpod
  держится на обходном приёме, а контроллер под провайдером его снимает;
- каждый такой раздел показывает этот ответ целиком и рабочим, с трассой,
  а не первую попытку, которую легко побить;
- остальные сценарии `vs-bloc.md` и прежние разделы страницы — строкой
  в таблице «Where riverpod keeps its answer»: что делает один riverpod;
- цена слоя названа, как сейчас: мост и «What you take on».

Не-цели:

- страница ядра `packages/async_job/doc/riverpod-and-bloc.md` не меняется;
- `vs-bloc.md` и `bloc.md` не меняются;
- новых страниц нет.

Анти-цели — что провалит работу, даже если всё соберётся:

- сравнение с ответом riverpod слабее того, что в зондах ниже;
- раздел, где контроллер выходит не проще, а лишь короче или «надёжнее
  на словах»;
- призыв переходить на `solo` или противопоставление riverpod.

## Подходы

Владельцу показаны три варианта 2026-12-06:

1. Убрать `riverpod.md`; читатель на riverpod приходит в ядро через
   `riverpod-and-bloc.md`, как после снятия страницы ядра о bloc. Дёшево,
   но теряет те случаи, где `solo` правда сильнее одного riverpod.
2. Сузить, как `bloc.md`. Выбран владельцем.
3. Оставить как есть: страница сравнивает со слабыми ответами riverpod.

Внутри варианта 2 в сообщении владельцу назывались разделы «запись перед
перезапуском» и «отключение извне». Второй отпал при проверке: в `bloc.md`
сценарий «Reacting to an independent external state change» стоит в таблице как
ответ bloc (событие отзыва своей регистрацией и проверка состояния после
`await`), а нотифаер пишет `state` прямо, как `Cubit`, — ответ одного riverpod
ещё проще. Его место занял сценарий, который перепись не рассматривала, потому
что у нотифаера нет очереди: перемотка в общей очереди. Требование от этого
не пропадает, а одному riverpod к нему нужна ещё и блокировка.

## Зонды

Пакет на выброс вне дерева: riverpod 3.5.0, `synchronized` 3.6.1+1, `solo`
и `async_job` путём на дерево, `fake_async`. Каждый сценарий — первая попытка
на нотифаере, сильнейший ответ одного riverpod, задача ядра в поле нотифаера
там, где у ядра есть ответ, и контроллер `solo` из ответа Solo `vs-bloc.md` под
провайдером с мостом страницы. Блокировка — `Lock` из `synchronized`:
сильнейший ответ берёт готовый пакет, а не самописную цепочку `Future`.

### Запись перед перезапуском — раздел

Запись чанка 20 мс, загрузка — четыре чанка, вторая через 30 мс, третья через
35 мс или в те же 30. Один riverpod:

```dart
class LockedFirmware extends Notifier<FirmwareState> {
  final _wire = Lock();
  var _generation = 0;
  @override
  FirmwareState build() => const Idle();
  Future<void> flash(List<int> chunks) async {
    final generation = ++_generation;
    final b = ref.read(ble);
    var written = 0;
    for (final chunk in chunks) {
      await _wire.synchronized(() async {
        if (generation != _generation) return;
        await b.write(chunk);
      });
      if (generation != _generation || !ref.mounted) return;
      state = Flashing(++written, chunks.length);
    }
  }
}
```

```text
gen: uploads at 0, 30, 35 ms
  written [0, 1, 100, 200, 201, 202, 203], at most 3 at a time
locked: uploads at 0, 30, 35 ms
  written [0, 1, 200, 201, 202, 203], at most 1 at a time, states [Idle, 1/4, 2/4, 3/4, 4/4]
job: uploads at 0, 30, 30 ms
  written [0, 1, 200, 201, 202, 203], at most 2 at a time
solo: uploads at 0, 30, 30 ms
  written [0, 1, 200, 201, 202, 203], at most 1 at a time, states [Idle, 1/4, 2/4, 3/4, 4/4]
locked: uploads at 0, 30, 35 ms, dispose at 50
  written [0, 1, 200], at most 1 at a time, states [Idle, 1/4]
```

`gen` — первая попытка: поколение без блокировки останавливает старый цикл,
но не его запись, и на проводе до трёх записей разом. `locked`, задача ядра
и `solo` пишут одно и то же во всех сериях, кроме `job` на 30 и 30 мс. Задача
ядра в поле нотифаера ждёт `done` той, что заменила
(`if (before != null) await ctx.join(() => before.done)` в начале тела). Вторую
и третью загрузку, пришедшие в одну миллисекунду, это не держит: вторую
отменили до старта, а тело задачи, отменённой до старта, не выполняется (`Job`
отменена сразу после создания — `outcome Cancelled(manual)`, тело не вызвано),
так что она не ждёт первую, а третья ждёт только её. Простой
`await before?.done` вместо `ctx.join` даёт то же. Ядру здесь нужна очередь —
это ответ `solo`, и ядро на него ссылаться не обязано: решение 144 разрешает
ядру ссылку на `solo` там, где ответ требует очереди, но не требует её.

Обходной приём одного riverpod — блокировка на всех, кто пишет в устройство,
и поколение, проверенное в двух местах; контроллер снимает оба:
`Policy.restart` и `ctx.join` вокруг записи. Это тот же раздел, что
в `bloc.md`.

### Перемотка в общей очереди — раздел

`play` и `pause` по 30 мс, перемотка — три шага по 10 мс, между ними смотрит
токен. Один riverpod:

```dart
class LockedPlayer extends Notifier<PlayerState> {
  final _lock = Lock();
  Object? _newestSeek;
  CancelToken? _seeking;

  @override
  PlayerState build() => const PlayerState();

  Future<void> play() => _lock.synchronized(() async {
    await ref.read(player).play();
    if (ref.mounted) state = state.copyWith(playing: true);
  });

  Future<void> pause() => _lock.synchronized(() async {
    await ref.read(player).pause();
    if (ref.mounted) state = state.copyWith(playing: false);
  });

  Future<void> seek(Duration position) {
    final seek = _newestSeek = Object();
    _seeking?.cancel();
    return _lock.synchronized(() async {
      if (!identical(seek, _newestSeek)) return;
      final token = _seeking = CancelToken();
      await ref.read(player).seek(position, cancelToken: token);
      if (token.cancelled || !ref.mounted) return;
      state = state.copyWith(position: position);
    });
  }
}
```

```text
locked: play, seeks 1, 2, 3, pause
  [play, seek 3, pause], PlayerState(3, playing: false)
locked: play, seeks 1, 2, 1, pause
  [play, seek 1, pause], PlayerState(1, playing: false)
locked: seek 1, seek 3 15 ms later
  [seek 1 start, seek 1 stopped, seek 3 start, seek 3 end], PlayerState(3, playing: false)
```

Контроллер `PlayerController` из раздела `bloc.md` (ответ Solo `vs-bloc.md`
с `onCancel` у `join`) под провайдером даёт те же три строки. Новейшая
перемотка сравнивается по тождеству объекта вызова, а не по позиции, поэтому
возврат к 1 перематывает один раз — у одного bloc в `bloc.md` сравнение
по значению перематывает дважды, у нотифаера каждый вызов свой, и тождество
даром. Обходной приём одного riverpod — блокировка ради порядка, два поля,
проверка токена после `await`; контроллер снимает их все. У bloc порядок даёт
`sequential()`, у нотифаера — только блокировка: здесь один riverpod платит
больше одного bloc.

### Сценарии, где riverpod держит свой ответ

| Сценарий | Сильнейший ответ одного riverpod | Что показал зонд |
| --- | --- | --- |
| Ordering updates to shared state | `Lock` на `upload` и `refresh`, `ref.mounted` после `await` и на входе в тело | первая попытка теряет заметку (`NotesState([n0])`); с блокировкой `[n0, n1]`. После `dispose` запрос из очереди блокировки бросает на `ref.read`, отсюда проверка на входе |
| Closing and cancelling in-flight work, прежний раздел о камере | флаг `disposed` до `await` из гайда riverpod о [cancelling](https://riverpod.dev/docs/how_to/cancel), как на нынешней странице | страница сама говорит «This works» |
| Leaving a loading state when the work is cancelled | поколение: `++_generation` в `refresh`, сброс в `finally` только своего поколения, `_generation++` и `Initial` в `cancelRefresh` | `[Loading, Initial, Loading, Initial]` на 70 мс, как задача ядра и `solo`; первая попытка сбрасывает новый `Loading` на 50 мс |
| Awaiting a particular request, прежний раздел о форме | метод нотифаера и так отдаёт свой `Future`; карта платежей в полёте `_inFlight[order.id] ??=` и `Lock` | три запроса A, A, B — два списания, ответы каждому; первая попытка списывает за A дважды. Форма — та же карта без блокировки, ревью `2026-11-12-solo-project-review.md`, T2: `same future: true` |
| Removing selected pending work | `Lock`, счётчик экранов `_screen`, который `disconnect` поднимает, а `readBattery` запоминает при вызове; проверка счётчика и `state is Connected` в блокировке | все три серии `bloc.md` как у контроллера. Двух дыр одного bloc нет: метка — сам вызов, общего `const`-события у нотифаера нет |
| Reacting to an independent external state change | метод, который пишет `SignedOut` в `state` сразу, и проверка `state is! SignedIn` после `await` | по `bloc.md`, где bloc держит тот же ответ; зонда не было |
| Releasing a resource returned after cancellation | `try`/`finally` вокруг буфера, как у bloc | по `bloc.md`; зонда не было |
| An observer fails during a state update | `ProviderObserver` — свой у riverpod | по переписи |
| Typed methods with queued execution | методы нотифаера и так свои и типизированы; очереди нет | по переписи |
| Прежний раздел о цене | `await` сохранения, потом `invalidate`; порядок двух сохранений — `Lock` | ловушка `invalidate` до конца сохранения — та же без контроллера |

## Состав страницы

Образец — `bloc.md`. Порядок:

1. **Вступление.** Абзац о riverpod и провайдере остаётся. Таблица ловушек
   («The trap in riverpod | What answers it | Where») переписывается: строки
   со ссылками на ядро и на `accumulation.md` остаются как есть; строка
   о состоянии контроллера на экране ведёт к мосту; строки о камере, форме
   и цене уходят; приходят две строки — перемотка и запись. За таблицей — абзац
   по образцу вступления `bloc.md`: три обходных приёма одного riverpod
   и честное «приложение с одной такой задачей лучше оставить на одном
   riverpod». Абзац о debounce гайда riverpod и `Cancelled` остаётся.
2. **«A controller under a provider».** Остаётся с первой попыткой и «Removing
   the listener» — это цена слоя. `Camera` в нём получает `onClose` из прежнего
   раздела о камере: без него «What you take on» не закроет устройство при
   `invalidate` (её трасса `camera invalidated` держится на `onClose`). Абзац
   об `onClose` переезжает сюда, коротко: устройство в `Ready` принадлежит
   контроллеру, и `onClose` закрывает его, когда все задачи кончились. Ссылка
   на `camera.md`, «Disposing of the camera», остаётся.
3. **«Restarting one operation within a shared queue».** Подразделы «With
   riverpod alone» (код `LockedPlayer` выше и три трассы) и «With a controller
   under the provider» (`PlayerController` — тот же, что в `bloc.md`, провайдер
   по мосту раздела 2, три трассы), абзац «What stays with riverpod» и ссылка
   на ответ Solo `vs-bloc.md`.
4. **«Finishing an in-flight write before restarting».** Так же:
   `LockedFirmware` и серии 0/30/35 и 0/30/30, затем `FirmwareController` (как
   в `bloc.md`, с `NotBroken`) под провайдером. Первой попытки с поколением
   нет — она в `vs-bloc.md`; ловушка задачи ядра — одна фраза в «What stays
   with riverpod»: задача, ждущая `done` прежней, не держит две загрузки в одну
   миллисекунду, потому что отменённая до старта не выполняет тела.
5. **«Where riverpod keeps its answer».** Таблица по строкам раздела «Сценарии,
   где riverpod держит свой ответ», по образцу таблицы `bloc.md`: сценарий
   со ссылкой на `vs-bloc.md` и что остаётся у riverpod. Строки камеры, формы
   и цены — как сценарии `vs-bloc.md` «Closing and cancelling in-flight work»
   и «Awaiting a particular request» плюс отдельная строка цены, без ссылки
   на раздел, которого больше нет.
6. **«What you take on».** Остаётся. Последний абзац («`solo` is not needed for
   one operation… Nor for a request riverpod keeps per argument…») остаётся.

Раздел о цене уходит целиком: связка «кеш у riverpod, сохранения у контроллера»
не снимает обходного приёма — один riverpod делает то же `await`
и `invalidate`. Решение исполнителя, владелец может пересмотреть.

## Что ещё меняется

- **Перевод** `docs/ru/solo/riverpod.md` — той же правкой, `check_translations`
  и линтер `humanizer--ru` по изменённым абзацам.
- **README `solo`** и `README.ru.md`: строка таблицы страниц (`README.md:337`)
  называет новые разделы; абзац под таблицей «Where another package fits
  better» о команде над сущностью семейства (`README.md:379-382`) ссылался
  на раздел о цене — уходит целиком, потому что его довод ответ одного riverpod
  не выдерживает. Сторожа README в тестах `solo`, если цитируют эти строки,
  правятся тем же коммитом.
- **Стенд** `tool/riverpod_snippets.py`: драйверы камеры (кроме `onClose`,
  который переезжает в мост), формы и цены уходят; приходят драйверы перемотки
  и записи — по одному на один riverpod и на контроллер, с `require` на трассы
  страницы. Пакет стенда получает зависимость `synchronized`. Сторожа
  в драйверах: блокировка — не больше одной записи разом; контроллер — то же;
  запись до блокировки — первая попытка не нужна. `check_traces.py` уже сверяет
  `riverpod.md` в задании `snippets` (`gate.yml:470`).
- **Сайт**: страница собирается из `doc/` сама; якоря ушедших разделов
  исчезают. Ссылки на них внутри репозитория — только README `solo` и решение
  157.
- **`docs/settled.md`**: решение 133 — что `riverpod.md` держит только разделы,
  где контроллер снимает обходной приём одного riverpod, со ссылкой на эту
  запись и словами владельца; решение 157 — связки на странице больше нет, кеш
  сервера у riverpod, а «рецепта фасада свежести нет» остаётся.
- **`CHANGELOG.md` `solo`** под «Unreleased», раздел «Documentation», и его
  перевод: одна фраза — страница сужена до двух разделов и таблицы.
- **Шапка переписи** `2026-11-19-riverpod-second-phase-census-report.md`:
  вторая фаза свелась к сужению `riverpod.md`, ссылка на эту запись.
- `docs/handoff.md` — по ходу работы.

## Что оставлено строителю

- Формулировки прозы и порядок абзацев внутри разделов — по образцу `bloc.md`.
- Устройство драйверов стенда и имена блоков — по `tool/doc_blocks.py`
  и образцу `tool/bloc_snippets.py`.
- Точные числа в трассах — какие напечатает код страницы; трассы выше из зондов
  и не обязаны совпасть по форме строки.
- Делить ли работу на коммиты: страница с переводом и стендом, README, решения.

## Ревью на Opus

Ревьюер — свежий агент Claude Opus без истории работы, дерево только читал,
зонды гонял в своей копии пакета зондов. Отчёт ниже — по находкам, с кодом
и трассами ревьюера; вердикт — отдельным абзацем после каждой. Главные находки
(1, 2, 3) исполнитель перепроверил своими прогонами.

### 1 (Important). У перемотки сильнейший ответ одного riverpod — одно поле

Токен новейшей перемотки сам служит меткой новейшей, поле `_newestSeek`
не нужно:

```dart
class TokenPlayer extends Notifier<PlayerState> {
  final _lock = Lock();
  CancelToken? _seek;
  @override
  PlayerState build() => const PlayerState();
  Future<void> play() => _lock.synchronized(() async {
    await ref.read(player).play();
    if (ref.mounted) state = state.copyWith(playing: true);
  });
  Future<void> pause() => _lock.synchronized(() async {
    await ref.read(player).pause();
    if (ref.mounted) state = state.copyWith(playing: false);
  });
  Future<void> seek(Duration position) {
    _seek?.cancel();
    final token = _seek = CancelToken();
    return _lock.synchronized(() async {
      if (token.cancelled) return;
      await ref.read(player).seek(position, cancelToken: token);
      if (token.cancelled || !ref.mounted) return;
      state = state.copyWith(position: position);
    });
  }
}
```

```text
--- token: play, seeks 1, 2, 3, pause
  [play, seek 3, pause], PlayerState(3, playing: false)
--- token: play, seeks 1, 2, 1, pause
  [play, seek 1, pause], PlayerState(1, playing: false)
--- token: seek 1, seek 3 15 ms later
  [seek 1 start, seek 1 stopped, seek 3 start, seek 3 end], PlayerState(3, playing: false)
```

Это анти-цель 1 дизайна: сравнение с ответом слабее возможного.

Вердикт: принято, трассы повторены исполнителем строка в строку. Ждёт решения
владельца о составе (находка 5): если раздел о перемотке останется, в нём
`TokenPlayer`.

### 2 (Important). Ответы одного riverpod не держат пересборку провайдера

После `ref.invalidate` riverpod 3 оставляет прежний экземпляр нотифаера с его
полями, и `ref.mounted` снова `true` (`riverpod-and-bloc.md:192-194`). Серии
дизайна проверяли только `dispose`:

```text
--- locked: uploads at 0, 30, 35 ms, invalidate at 50
  written [0, 1, 200, 201, 202, 203], at most 1 at a time, states [Idle, 1/4, Idle, 1/4, 2/4, 3/4, 4/4]
--- solo: uploads at 0, 30, 35 ms, invalidate at 50
  written [0, 1, 200], at most 1 at a time, states [Idle, 1/4, Idle]
```

Старая загрузка дописывает чанки и публикует в пересобранное состояние. Чинится
строкой `ref.onDispose(() => _generation++);` в `build`. `LockedPlayer` после
`dispose` бросает `Cannot use the Ref … after it has been disposed`
из `ref.read` в блокировке: нужна проверка на входе, которую строка «Ordering»
таблицы сама требует.

Вердикт: принято, трасса `locked … invalidate at 50` повторена исполнителем.
Пересборка бьёт каждый ответ одного riverpod на блокировке, не только эти два;
что показывает страница — ждёт решения владельца о составе.

### 3 (Important). У ядра есть ответ на запись перед перезапуском без очереди

Задача, ждущая `done` прежней, ломается на двух загрузках в одну миллисекунду —
верно (`job.dart:17-21`: отменённая до старта задача тела не вызывает).
Но хвост всех прежних задач держит:

```dart
class TailFirmware extends Notifier<FirmwareState> {
  Job<void>? _current;
  Future<void> _tail = Future.value();
  @override
  FirmwareState build() {
    ref.onDispose(() => unawaited(_current?.cancel()));
    return const Idle();
  }
  Job<void> flash(List<int> chunks) {
    final b = ref.read(ble);
    unawaited(_current?.cancel());
    final before = _tail;
    final job = _current = Job((ctx) async {
      await ctx.join(() => before);
      var written = 0;
      for (final chunk in chunks) {
        await ctx.join(() => b.write(chunk));
        state = Flashing(++written, chunks.length);
      }
    });
    _tail = before.then((_) => job.done);
    return job;
  }
}
```

```text
--- tail: uploads at 0, 30, 35 ms
  written [0, 1, 200, 201, 202, 203], at most 1 at a time, states [Idle, 1/4, 2/4, 3/4, 4/4]
--- tail: uploads at 0, 30, 30 ms
  written [0, 1, 200, 201, 202, 203], at most 1 at a time, states [Idle, 1/4, 2/4, 3/4, 4/4]
--- tail: uploads at 0, 30, 35 ms, invalidate at 50
  written [0, 1, 200], at most 1 at a time, states [Idle, 1/4, Idle]
```

Поколение ядру не нужно, пересборку хвост держит сам; хвост — самодельная
блокировка в строку. Фраза «ядру здесь нужна очередь» неверна и против решения
144.

Вердикт: принято, все три трассы повторены исполнителем. Вывод дизайна о ядре
снимается.

### 4 (Minor). Блокировка: пакет или своя

Без `synchronized` работает поле с записью в полёте
(`await _wire; … await (_wire = b.write(chunk));`), все серии как у `locked`.
`bloc.md:546-555` пишет класс `Lock` сама, дизайн берёт пакет — нужно выбрать
одно на обе страницы.

Вердикт: принято, решается вместе с составом.

### 5 (Critical). Критерий не отделяет два раздела от строк таблицы

Той же меркой, что держит перемотку («блокировка ради порядка»), под раздел
подходят «Ordering» (`Lock`, `ref.mounted` после `await` и на входе), «Removing
selected pending work» (`Lock`, поле `_screen`, его копия, проверка — та же
штамповка экраном, ради которой в `bloc.md` раздел есть), «Awaiting a
particular request» (карта, `Lock`, `try/finally`, `ref.mounted` — ответ
`Cubit`, который `vs-bloc.md` называет неполным; после `dispose` блокировка всё
равно списывает B, контроллер отбрасывает) и «Typed methods» (находка 6). Мост
riverpod дешевле мостов bloc (один `Provider`), а разделов меньше, чем
в `bloc.md`. Мерка `bloc.md` для таблицы — «bloc alone answers in a few lines
of its own, and a controller under the bloc takes off less than the bridges
add» (`bloc.md:650-652`); в дизайне она не названа. Применённая, она даёт
примерно одно и то же везде: блокировка, одно-два поля и две проверки — 5–7
строк против 5–6 строк моста.

Вердикт: принято. Исполнитель согласен с подсчётом: под провайдером разница
между ответом одного riverpod и контроллером с мостом везде в несколько строк,
и ни один сценарий не отделяется от прочих. Состав страницы возвращается
владельцу.

### 6 (Important). «Typed methods» — это сценарий перемотки

Требование `vs-bloc.md:978-985`: устаревший ход не держит карту, зум ход
не отменяет. На нотифаере только токен даёт до трёх ходов разом; с `Lock`
и токеном — код `TokenPlayer`. Довод «очереди нет» неверен.

Вердикт: принято; строка таблицы, если таблица останется, ссылается
на перемотку.

### 7 (Minor). У строки «Leaving a loading state» нет настоящего довода

Поколение в трёх местах — тоже обходной приём. Строку держит то же, что
в `bloc.md:659`: контроллер с `Policy.restart` показывает `Initial` между двумя
запусками (слушатель:
`solo [Initial, 0: Loading, 20: Initial, 20: Loading, 70: Initial]`,
`gen [0: Initial, 0: Loading, 70: Initial]`).

Вердикт: принято.

### 8 (Minor). Камера отнесена не к тому сценарию

«Closing and cancelling in-flight work» `vs-bloc.md:495-500` — о чате; камера
ближе к «Releasing a resource returned after cancellation».

Вердикт: принято.

### 9 (Important). Драйверы «What you take on» в стенде называются `price_*`

`tool/riverpod_snippets.py:403-461`: `price_read` и `price_invalidate` — трассы
«read without a listener» и «camera invalidated» раздела «What you take on»;
последняя держится на `onClose` (`require(alive.isEmpty, …)`, `:461`).
К удалению на деле `camera_naive`, `camera_flag`, `camera_late`,
`camera_on_close`, `form_*`, `saved_price_first/after`; из `camera_join`
и `closing_join` остаётся один.

Вердикт: принято, проверено по стенду.

### 10 (Important). Висячая ссылка в «What you take on»

`riverpod.md:532`: «`Policy.droppable` loses the arguments of a second call, as
the form shows» — формы больше не будет.

Вердикт: принято.

### 11 (Minor). Прочие факты

Сходятся README (`:337`, `:379-382`, RU `:347`, `:392`), `gate.yml:470`,
`check_translations.py:80-81`, решение 157; сторожей README в тестах `solo`
нет. Якоря цитирует ещё таблица ловушек самой страницы (`riverpod.md:19-21`).
Под «Unreleased» `CHANGELOG.md` нет раздела «Documentation». Вступление
`riverpod.md:28` («Each section opens with the version riverpod's own API leads
to») станет неправдой. Решение 142 перекрыто словом владельца — сослаться.

Вердикт: принято.

### Вопросы строителя

Ревьюер назвал десять: состав (5, 6); какой ответ одного riverpod на странице
и с какой защитой от пересборки; классы состояний (`PlayerController`
из `bloc.md` закрыт на `Ready` с `copyWith`, `FirmwareController` требует
`NotBroken` и `List<Chunk>`); `Provider` или `Provider.autoDispose` для новых
мостов и не совпадут ли имена объявлений в подразделах (`POISONED`
у `tool/doc_blocks.py`); откуда нотифаер берёт `Player` и `Ble`; источник
`Lock`; фраза о ядре; замена `:532` и строка о ресурсе во вступлении; формат
таблицы; какие драйверы остаются.

Вердикт: принято; отвечаются после решения владельца о составе.

### Вердикт ревьюера

Нет в нынешнем виде; да после правок, и первая правка — критерий состава —
требует решения автора с владельцем.
