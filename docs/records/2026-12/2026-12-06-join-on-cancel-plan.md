> **Состояние на 2026-12-06:** исполнено в сессии по слову владельца
> «план одобряю, делай сам»: коммиты `fc78c1ed`, `921eb841`, `05202d36`,
> `e7312ce4`, `0f832420` и исправления по ревью; в `main` локально,
> не отправлено. Ревью — `2026-12-06-join-on-cancel-review-report.md`.
> **Что это:** план работ по `onCancel` у `ctx.join` в `async_job` 1.1.0
> и переводу документации ядра, `solo` и `flutter_solo` на новую форму.
> **Связанные записи:** `2026-12-06-join-on-cancel-design.md`,
> `2026-12-06-join-on-cancel-review-report.md`.

# `onCancel` у `ctx.join`: план

> **Агентам-исполнителям:** обязательный скилл —
> superpowers:subagent-driven-development или superpowers:executing-plans,
> задача за задачей. Шаги — чекбоксы `- [ ]`.

**Цель:** `ctx.join(action, onCancel: stop)` вместо пары `ctx.onCancel(stop)` +
`ctx.join(action)`, и документация показывает её везде, где пара служит одному
`join`.

**Устройство:** параметр колбэка в `JobContext.join`, реализация
в `JobContextBase.join` через `addCancelCallback` с обёрткой, общей
с `ctx.onCancel`, и снятие в `finally` вокруг `action`. Потом страницы ядра,
`solo` и `flutter_solo` с переводами, кодом страниц и стендами.

**Стек:** Dart 3.10, `package:test`, `fake_async`; питоновские проверки
`tool/`.

**Дизайн:** `2026-12-06-join-on-cancel-design.md` — план спорит от него,
исполнитель читает оба. Перечень мест документации и правила «Поведения»
берутся оттуда, здесь не повторяются.

## Общие ограничения

- `sdk: ^3.10.0`, без новых зависимостей.
- Сигнатура в `JobContext` и `JobContextBase`:

  ```dart
  Future<T> join<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    void Function()? onCancel,
  });
  ```
- `Job.isCancellationError` и `ctx.onCancel` не меняются.
- dartdoc: блок члена — не больше 30 строк и один блок кода
  (`tool/check_dartdoc.py`, решение 103).
- Код и комментарии — по-английски; каждая правка английского документа —
  с правкой перевода тем же коммитом (`tool/check_translations.py`).
- Коммиты — Conventional Commits по-английски, в `main`; `dart format`,
  `dart analyze --fatal-infos`, `dart test` в каждом затронутом пакете
  до коммита; `python3 tool/reflow.py --check` и `tool/check_line_width.py`.
- Оверрайды на ядро из дерева уже стоят у `solo` и `flutter_solo`;
  `pubspec.yaml` пакетов в этой работе не меняется — границы поднимает
  подготовка выпусков.
- Публикаций и push нет.

## На что смотреть ревьюеру

Входы, которые дизайн подразумевает, но не называет; тест на каждый стоит
в задаче 1:

1. Две параллельные `join` с одним и тем же колбэком (`token.cancel` дважды):
   конец одной не снимает регистрацию другой, отмена зовёт колбэк один раз —
   от живой.
2. `action`, который бросает синхронно (не `async`-функция): колбэк снят,
   отмена после этого его не зовёт.
3. `onCancel` вместе с `discard` и отменой посреди `action`: колбэк позван,
   значение отдано `discard`, `join` бросает `Cancelled` — как без `onCancel`.
4. Тысячи `join` с `onCancel` в полёте: снятие без поиска, как у `abandonable`
   в `callback_removal_test.dart`.
5. Колбэк, который сам зовёт `job.cancel()` ещё раз: второй вызов ничего
   не ломает, колбэк не зовётся повторно.

---

### Задача 1: параметр в ядре

**Файлы:**

- Правка: `packages/async_job/lib/src/job_context.dart` — интерфейс `join`
  (около строки 102) с dartdoc; реализация в `JobContextBase.join` (около 791);
  `onCancel` (около 1006) — обёртка выносится в закрытый помощник; dartdoc
  `JobContext.onCancel` и `JobContext.abandonable`.
- Создать: `packages/async_job/test/join_on_cancel_test.dart`.
- Правка: `packages/async_job/test/callback_removal_test.dart` (вход 4).
- Правка: `packages/async_job/CHANGELOG.md` и `docs/ru/async_job/CHANGELOG.md`,
  «Unreleased» → «Added».
- Правка: `docs/backlog.md` (удалить запись), `docs/settled.md` (решение 164
  переписать в исполненное: параметр есть в 1.1.0, `isCancellationError`
  остаётся).

**Интерфейсы:**

- Даёт: `JobContext.join(..., {void Function()? onCancel})`; закрытый помощник
  в `JobContextBase`, например
  `void Function() _guardCancelCallback(void Function() callback)`, — обёртка
  из нынешнего `onCancel`, её зовут и `onCancel`, и `join`.

- [ ] **Шаг 1: тесты.** В `join_on_cancel_test.dart` по тесту на каждое правило
  «Поведения» и «Тестов» дизайна и на входы 1–3 и 5 выше. Имена — фразой
  о поведении, утверждения — по журналу `List<String>` событий; под именем —
  что утверждает тест:

  ```text
  the callback hears a cancellation while the action runs, and join waits
    for the action
      журнал ['action started', 'stop', 'action ended'], join бросает
      Cancelled, исход задачи — Cancelled
  a job already cancelled throws and never calls the callback
  a cancellation the checkpoint of join takes never calls the callback
      движок с правилом в check(), как _RuleJob в cleanup_test.dart, но
      правило отменяет задачу через cancelWith(..., rejectable: false)
      и бросает; в журнале нет 'stop'
  a cancellation after the action came back never calls the callback
      две проверки: удачный action и action с ошибкой
  the callback hears a cancellation the action makes synchronously at its
    start
  an error of the callback goes to onError and the rest go on
      два колбэка ctx.onCancel вокруг; ошибка в onError наблюдателя, оба
      позваны, join ждёт action
  the callback keeps its place among the callbacks of onCancel
      ['before', 'join', 'after'] для регистраций до и после join
  inside uncancellable a held cancellation never calls the callback, a rule
    calls it at once
  an engine finishing the job by hand never calls the callback
  join from unattended work after the body ended keeps the same lifetime
  ```

  И входы 1, 2, 3, 5 из «На что смотреть ревьюеру», по тесту на каждый.

  В `callback_removal_test.dart` — случай
  `'thousands of calls of join with onCancel in flight in one job'` по образцу
  соседнего `abandonable`, с той же границей.

- [ ] **Шаг 2: прогон — красный.**
  `cd packages/async_job && dart test test/join_on_cancel_test.dart`: ошибка
  компиляции «No named parameter with the name 'onCancel'».

- [ ] **Шаг 3: реализация.** Порядок в `JobContextBase.join`:
  `throwIfFinished('join')`, `_oneCleanupOnly`, `check()`, регистрация
  `addCancelCallback(_guardCancelCallback(onCancel))` при `onCancel != null`,
  `try { result = await action(); } finally { remove?.call(); }`, дальше без
  изменений. `onCancel` переходит на тот же помощник.

- [ ] **Шаг 4: зелёный.** `dart test` всего пакета.

- [ ] **Шаг 5: мутации.** По одной, копией файла, не `git checkout` (память
  проекта), с таймаутом: не снимать колбэк; снимать до `action`; снимать только
  при удаче (без `finally`); регистрировать после `action`; регистрировать
  до `check()`; звать `callback` без обёртки; регистрировать вне порядка,
  первым в списке колбэков. Каждую ловит хотя бы один тест из шага 1 — записать
  в отчёт, какой.

- [ ] **Шаг 6: dartdoc.** `join`: абзац об `onCancel` по разделу «dartdoc»
  дизайна; пример заменяет `await ctx.join(() => device.write(chunk));`; ссылка
  на член — `[JobContext.onCancel]`. `onCancel`: пример — `join` с `onCancel:`,
  плюс фраза, что `ctx.onCancel` нужен, где регистрация переживает один вызов.
  `abandonable`: «hand the cancellation to it through [onCancel] and wait for
  it to finish with [join]» — на `join` с его `onCancel`. Ссылки на раздел
  `cancellation.md` пока прежние — якорь меняет задача 2. Проверка:
  `python3 tool/check_dartdoc.py` → `every public dartdoc is a hint`.

- [ ] **Шаг 7: проверки и коммит.** `dart format`,
  `dart analyze --fatal-infos`, `dart test` в `packages/async_job`, `solo`,
  `async_job_lints`, `solo_lints` (их тесты идут против ядра из дерева);
  `python3 tool/check_translations.py`, `tool/reflow.py --check`. Коммит
  `feat: let ctx.join call back on a cancellation while its action runs`.

### Задача 2: страница отмены ядра

**Файлы:**

- Правка: `packages/async_job/doc/cancellation.md`,
  `docs/ru/async_job/cancellation.md`.
- Правка: `packages/async_job/test/support/cancellation_page.dart`
  (`askTheJob`, `rethrowOnACancelledJob` и прочие места связки),
  `packages/async_job/test/cancellation_rakes_test.dart` — где сверяет код или
  цитирует прозу.
- Правка: все ссылки на якорь раздела, если он меняется: страницы и README
  ядра, `solo`, `flutter_solo`, переводы, dartdoc ядра
  (`rtk proxy grep -rn "a-token-through-oncancel"`).

**Интерфейсы:** потребляет параметр задачи 1. Даёт новый якорь раздела — задачи
3–5 ссылаются на него.

- [ ] **Шаг 1:** переписать места из перечня дизайна: вход страницы, раздел «A
  token through `onCancel`» (имя и якорь — по тексту раздела; например «A token
  through `join`», якорь `#a-token-through-join`), первую попытку «Catching
  errors of the operation», оба блока «Asking the job», ответ «A stop that
  takes time» с прозой об обеих переменах, изолят с `resume` в начале `action`.
  Код страницы в `test/support/cancellation_page.dart` — так же.
- [ ] **Шаг 2:** перевод тех же абзацев в `docs/ru/`; `humanizer--ru`
  по изменённым абзацам, только `ERROR` линтера.
- [ ] **Шаг 3:** `dart test` в `packages/async_job` — зелёный, трассы страницы
  прежние; `python3 tool/check_traces.py` и `python3 tool/check_links.py` →
  `every document link resolves`.
- [ ] **Шаг 4:** коммит `docs: show onCancel of join on the cancellation page`.

### Задача 3: остальные страницы ядра

**Файлы:** из перечня дизайна — `doc/children.md`, `doc/errors.md`,
`doc/time.md`, `doc/why.md`, `example/example.dart`,
`doc/riverpod-and-bloc.md`, `doc/reference.md`, `doc/groups.md`, `README.md`
и `README.ru.md`, `doc/error-rules.md`; их переводы в `docs/ru/async_job/`; код
страниц в `test/support/` (`children_page.dart`, `time_page.dart`),
`test/errors_rakes_test.dart`, `test/readme_recipe_test.dart` (блоки около
строк 996 и 1236 и сверка `example.dart` с `why.md`); стенд
`tool/adapter_snippets.py`, если фрагменты `riverpod-and-bloc.md` берут что-то,
кроме самой страницы. `async_job_lints/README.md:185` — прочитать; переводится,
только если говорит о паре вокруг одного вызова.

- [ ] **Шаг 1:** правка страниц, примера и кода страниц.
- [ ] **Шаг 2:** переводы; `humanizer--ru` по изменённым абзацам.
- [ ] **Шаг 3:** `dart test` в `packages/async_job`;
  `dart run example/example.dart` — вывод тот же, что до правки (сохранить
  до правки в файл и сравнить `diff`); стенд `python3 tool/adapter_snippets.py`
  по его справке; `check_traces.py`, `check_links.py`, `check_translations.py`.
- [ ] **Шаг 4:** коммит `docs: show onCancel of join across the core pages`.

### Задача 4: страницы `solo`

**Файлы:** из перечня дизайна — `packages/solo/doc/cancellation.md` (с фразой
строки 119), `jobs.md`, `testing.md`, `bloc.md`, `vs-bloc.md`, `errors.md`
и переводы в `docs/ru/solo/`; код страниц `packages/solo/test/support/`
(`cancellation_page.dart`, `jobs_page.dart`, `testing_page.dart`,
`vs_bloc_5_player.dart`, `vs_bloc_6_map.dart`) и тесты с `_says`, цитирующими
прозу (`test/vs_bloc_rakes_test.dart` около строки 1163 и прочие, найденные
`rtk proxy grep -rn "onCancel" packages/solo/test`); стенды
`tool/doc_snippets.py` (с его списками `QUOTED` и `SAID`)
и `tool/bloc_snippets.py`.

- [ ] **Шаг 1:** правка страниц и кода страниц; `jobs.md` `pause`
  и `state.md:713` не трогать.
- [ ] **Шаг 2:** переводы; `humanizer--ru` по изменённым абзацам.
- [ ] **Шаг 3:** `dart format`, `dart analyze --fatal-infos`, `dart test`
  в `packages/solo` и `packages/solo/example`; стенды
  `python3 tool/doc_snippets.py` и `python3 tool/bloc_snippets.py` — драйверы
  до конца, трассы — `check_traces.py`; `check_links.py`,
  `check_translations.py`.
- [ ] **Шаг 4:** коммит `docs: show onCancel of join on the solo pages`.

### Задача 5: README `flutter_solo`

**Файлы:** `packages/flutter_solo/README.md` около строки 633 (код и проза)
и `README.ru.md`; `packages/flutter_solo/test/readme_rakes_test.dart` (код
около 2144, цитата `_says` около 2166).

- [ ] **Шаг 1:** правка README, перевода и теста.
- [ ] **Шаг 2:** `flutter test` в `packages/flutter_solo`, `flutter analyze`
  (сперва `flutter pub get` в `camera_example`), `check_links.py`,
  `check_translations.py`.
- [ ] **Шаг 3:** в `docs/handoff.md` к выпуску `flutter_solo` — пункт: README
  учит `join(onCancel:)`, выпуск поднимает нижнюю границу `solo` до выпуска
  на `async_job` 1.1.0.
- [ ] **Шаг 4:** коммит
  `docs: show onCancel of join in the flutter_solo readme`.

### Задача 6: гейт, ревью, записи

- [ ] **Шаг 1:** полный набор задания `docs` и `snippets` локально:
  `reflow.py --check`, `check_line_width.py`, `check_links.py`,
  `check_dartdoc.py`, `check_translations.py`, все пять стендов,
  `check_traces.py`, `python3 tool/build_site.py` по `site/README.md`.
- [ ] **Шаг 2:** ревью всей работы свежим агентом Opus в копии дерева
  на последнем коммите; отчёт — `2026-12-06-join-on-cancel-review-report.md`
  (или датой дня ревью), вердикт на каждую находку отдельным абзацем.
- [ ] **Шаг 3:** правки по ревью, шапки дизайна и плана — «сделано»,
  `docs/handoff.md` — текущее состояние; коммит записей вместе с последней
  правкой.
