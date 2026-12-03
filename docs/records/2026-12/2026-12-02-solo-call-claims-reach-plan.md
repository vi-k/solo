> **Состояние на 2026-12-03:** план написан по слову владельца «C2 и D через
> ядро, пиши план» (B2 выбран тем же днём). Независимое ревью на Opus нашло 12
> находок (3 Important), вердикт «после правок»; план и дизайн поправлены
> по всем двенадцати тем же коммитом, что и запись ревью. Исполнен по слову
> владельца «одобряю план, исполняй сам; ревью - codex astra» в ветке
> `worktree-solo-pool`: задачи 1–6 — коммиты `9e987da`, `82900cd`, `19fa1a0`,
> `0c1652c`, `079e725`, `d04f5a8`, задача 7 — тест `d42d461` и записи.
> Отступления и мутации — раздел «Охват притязания»
> `2026-12-02-solo-call-claims-report.md`. Финальное ревью на Codex Astra нашло
> 10 находок, все подтверждены — раздел «Ревью охвата на Codex Astra» того же
> отчёта; по слову владельца закрыты коммитами `cf5a1e5a`, `e4129d6e`
> и решениями 186 и 187 `docs/settled.md`. Повторное ревью на Codex Astra нашло
> 10 находок, все подтверждены и ждут владельца — раздел «Повторное ревью
> охвата на Codex Astra» того же отчёта. В `main` не влито.
> **Что это:** план охвата притязания вызова — два новых члена ядра `async_job`
> и правки A, B2, C2 и D в `packages/solo/lib/src/`, семь задач.
> **Связанные записи:** `2026-12-02-solo-call-claims-reach-design.md`,
> `2026-12-02-solo-call-claims-report.md`,
> `2026-12-02-solo-debug-line-nested-claims-report.md`.

# Охват притязания вызова — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** притязание вызова `solo` охватывает всё, что вызов кончит: корень,
вышедший из секции, потомков, которых вызов не застал при взятии, корень
за своим таймаутом и детей, которых обработчик запускает под обречённой
задачей.

**Architecture:** ядро `async_job` получает `JobBase.holdsOwnTimeout`
и `JobContextBase.childRefusal` — два члена, которые домен спрашивает
и переопределяет; ядро зовёт `childRefusal` везде, где сейчас отказывает
ребёнку по `_owner.pendingCancel`. В `solo` общий помощник подъёма по родителям
отвечает, дойдёт ли до задачи сразу каскад отмены, о которой просит живой
вызов; на нём стоят B2 (просьба к ничьей задаче ждёт каскада) и D
(`_SoloContext.childRefusal`). A и C2 — правки `hides` и `_kindOf`.

**Tech Stack:** Dart, `package:test`, `fake_async`.

**Spec:** `docs/records/2026-12/2026-12-02-solo-call-claims-reach-design.md` —
разделы A, B (вариант B2 с правками обоих ревью), C (запомненный экземпляр
придержанной отмены), D и «Выбор владельца: C2 и D через ядро».

## Global Constraints

- Код по-английски, включая комментарии; правила `docs/conventions.md` и скилла
  `dart`.
- Ядро: два новых члена, `holdsOwnTimeout` и `childRefusal`, ровно
  с сигнатурами раздела «Выбор владельца»; поведение ядра без переопределения
  не меняется — набор `async_job` зелёный без правки ожиданий.
- Оверрайды: правка ядра возвращает путевой `async_job` всем, кто его берёт
  (`AGENTS.md`, «Оверрайды разработки»), первой строкой — до какого выпуска он
  живёт. Ограничения версий и номера версий не меняются: это подготовка
  выпуска, отдельная работа.
- Текст и порядок строк `Solo.debug` не меняются, кроме строк отказа ребёнка
  в D: они те, что ядро пишет после вызова.
- Перед каждым коммитом кода в каждом затронутом пакете:
  `dart format --output=none --set-exit-if-changed lib test`,
  `dart analyze --fatal-infos`, `dart test`. После правки
  `packages/solo/lib/src/` — ещё `python3 tool/model_check.py trace push`
  из корня; красный — остановиться и идти к владельцу.
- Каждый новый тест сначала гоняется на коде до правки задачи; шаг 2 называет
  причину красного, а тест-сторож — зелёный и до правки, и это пишется в отчёт.
- Тесты `solo` — во всех трёх видах очереди (`_kinds`
  в `packages/solo/test/debug_reentry_test.dart`: `Solo`, `lane`, `pool`),
  в группе `the claim of a call`, кроме оговорённых.
- dartdoc и комментарии, перечисленные в дизайне («Что ещё меняется»), правятся
  в той задаче, что меняет их член.
- dartdoc: абзац не длиннее 10 строк, член — 30 (`tool/check_dartdoc.py`);
  правка dartdoc пакета — ещё `dart doc --dry-run` из его папки, как в гейте.
- Задачи 1 и 2 трогают ядро, на котором стоит генератор сверки: в них тоже
  `dart format`, `dart analyze --fatal-infos`, `dart test`
  из `model/solo/trace` и `python3 tool/model_check.py trace push`.
- Документы: ширина 79, `python3 tool/reflow.py`; перевод — в том же коммите,
  сверка `python3 tool/check_translations.py`, изменённые абзацы перевода —
  через линтер `humanizer--ru` (только `ERROR`).

## Review Focus

1. Домен, который не переопределяет `childRefusal`, — `run`, `start`, `runAll`
   и группа отвечают ровно как сейчас. Держит весь набор `async_job` и сторож
   в задаче 2.
2. Обречённая задача и группа `runAll`, в которой отказ приходит не первой
   ветке: ни одна ветка не остаётся `created`. Тест в задаче 2
   (переопределение, которое начинает отказывать посреди группы).
3. Два ребёнка подряд под одной обречённой задачей-потомком получают одну
   и ту же причину (`identical`), иначе группа не узнает отказ. Тест в задаче
   6.
4. Отказ D отменяемому ребёнку: ядро отменяет его через `_cancelChild`, и эта
   отмена не должна уйти в очередь ребёнка подъёмом B2 — ребёнок кончается
   `Cancelled(parent)` синхронно, без хозяина. Тест в задаче 6, правило «B2 —
   только у работающей задачи» в задаче 4.
5. Код без вложенных вызовов: строки и исходы прежние — весь набор, без правки
   ожиданий, в каждой задаче.

---

### Task 1: оверрайды и `JobBase.holdsOwnTimeout`

**Files:**
- Modify: `packages/async_job/lib/src/job_base.dart`
- Test: `packages/async_job/test/timeout_test.dart` (обёртка `Engine`, рядом
  с `Cancelled? get held => heldCancel;`)
- Create: `packages/solo/pubspec_overrides.yaml`,
  `packages/solo/example/pubspec_overrides.yaml`,
  `model/solo/trace/pubspec_overrides.yaml`
- Modify: `pubspec_overrides.yaml` у `packages/async_job_lints`,
  `packages/solo_lints`, `packages/flutter_solo`,
  `packages/flutter_solo/example`, `packages/flutter_solo/camera_example`
- Modify: `packages/async_job/CHANGELOG.md`, `docs/ru/async_job/CHANGELOG.md`

**Interfaces:**
- Produces: `@protected bool get holdsOwnTimeout` на `JobBase` — `true`, когда
  `heldCancel` не `null` и это отмена собственного таймаута задачи
  (`_isOwnTimeout`).

- [ ] **Step 1: Оверрайды.** В каждый перечисленный файл — `async_job: path:`
  на `packages/async_job` (относительный путь от файла). Первая строка:
  `# Until async_job 1.1.0 and solo 2.1.2 are published.` в файлах, где есть
  и `solo`; `# Until async_job 1.1.0 is published.` — у `packages/solo`, его
  примера и генератора. В `flutter_solo` и его приложениях — `flutter pub get`,
  в остальных — `dart pub get` (`flutter-pub-get-edits-analysis-options`);
  `pubspec.lock` смотри: `async_job` — `path`.

- [ ] **Step 2: Write the failing tests** — в `timeout_test.dart`; `Engine`
  получает `bool get holdsOwn => holdsOwnTimeout;`:

`holdsOwnTimeout answers for the request of the job's own deadline held by a
section` — задача с `timeout`, тело входит в секцию, таймаут истекает:

```dart
expect(job.heldCancel?.reason, isA<TimeoutCancelReason>());
expect(job.holdsOwnTimeout, isTrue);
```

`holdsOwnTimeout is false for a TimeoutCancelReason given by hand` — та же
задача без `timeout`, в секции
`cancelWith(Cancelled.by(reason: TimeoutCancelReason(d)))`: `heldCancel`
не `null`, `holdsOwnTimeout` `false`.
`holdsOwnTimeout is false once a request behind the deadline takes its place` —
таймаут в секции, за ним `cancel()`, тело кончается, секция открыта
(`_liftTimeout`): `heldCancel` — ручная, `holdsOwnTimeout` `false`. Без
придержанной — `false`. `holdsOwnTimeout holds for a wrapped deadline` —
таймаут с `wrap: true` в секции: `true` (`_isOwnTimeout` узнаёт экземпляр,
а не тип причины).

- [ ] **Step 3: Run to verify it fails.**
  `cd packages/async_job && dart test test/timeout_test.dart` — FAIL: геттера
  нет (ошибка компиляции).

- [ ] **Step 4: Implement** геттер по Interfaces; dartdoc — одна фраза о смысле
  и одна о том, что пришедшая за таймаутом отмена, вставшая на его место, ответ
  гасит.

- [ ] **Step 5: CHANGELOG.** В `packages/async_job/CHANGELOG.md` — раздел
  `## Unreleased`, `### Added`, пункт о геттере (кому он: домену, который
  отличает свой срок от отмены с той же причиной). Перевод —
  в `docs/ru/async_job/CHANGELOG.md`.

- [ ] **Step 6: Run** — `dart test` в `packages/async_job` и в каждом пакете
  с новым оверрайдом (`packages/solo`, `packages/flutter_solo` —
  `flutter test`, остальные — `dart test`): `All tests passed!`.

- [ ] **Step 7: Commit** —
  `feat: tell a domain whether a section holds the job's own deadline`
  (оверрайды, геттер, тесты, CHANGELOG с переводом).

### Task 2: `JobContextBase.childRefusal`

**Files:**
- Modify: `packages/async_job/lib/src/job_context.dart` (`startChild`,
  `runAll`), `packages/async_job/lib/src/run_all.dart`
  (`identical(error, _ctx.pendingCancel)`, `_turnAwayTheRest`)
- Test: `packages/async_job/test/extending_test.dart`
- Modify: `packages/async_job/CHANGELOG.md`, `docs/ru/async_job/CHANGELOG.md`

**Interfaces:**
- Produces:
  `@visibleForOverriding Cancelled? get childRefusal => _owner.pendingCancel;`
  на `JobContextBase`. Контракт (dartdoc): переопределение отвечает
  `super.childRefusal` или своей отменой; пока ответ тот же, это тот же
  экземпляр; своя отмена значит, что задача вот-вот примет её или отмену, для
  которой она — причина каскада.
- Ядро читает `childRefusal` вместо `_owner.pendingCancel` в четырёх местах:
  `startChild` (отказ после адопции, `throw _refuseChild(child, c)`), проверка
  перед стартом в `runAll`, `identical(error, …)` группы и `_turnAwayTheRest`.
  `markedWhileAsking` в `_startAdopted` остаётся на `pendingCancel`.

- [ ] **Step 1: Write the failing tests** — в `extending_test.dart` домен
  `RefusingContext extends JobContextBase` с полем `Cancelled? doom`
  и `childRefusal => super.childRefusal ?? doom`:

`a domain that refuses children turns run away synchronously with its own
cancellation` — в теле родителя `doom = c`, затем `ctx.run(child)`:

```dart
expect(() => ctx.run(child), throwsA(same(c)));
expect(child.outcome, isA<Cancelled>());
final reason = (child.outcome! as Cancelled).reason as ParentCancelReason;
expect(reason.cause, same(c));
expect((child.outcome! as Cancelled).started, isFalse);
expect(childBodyRan, isFalse);
```

То же для `ctx.start(child)` (бросает `same(c)`) и для `ctx.runAll([a, b])`:
бросает `same(c)`, обе ветки `Cancelled` с причиной `c`, ни одна не `created`.
`a group a domain starts refusing halfway turns the rest away` — `doom` ставит
`canStart`/старт первой ветки (по образцу групп в `extending_test.dart`):
вторая и третья ветки кончаются отказом, группа бросает `same(c)`. По тесту
на каждое из четырёх мест чтения, чтобы мутация любого из них краснела:
`runAll` под отказом домена бросает `same(c)` синхронно, из самого вызова,
а не из его future (предпроверка); группа, у второй ветки которой `adoptedBy`
бросает `ArgumentError` под отказом домена, кончает остальные ветки отказом
`c` (`_turnAwayTheRest`). Сторож:
`a domain that does not override childRefusal refuses as before` — родитель
отменён, `run` бросает `pendingCancel`.

- [ ] **Step 2: Run to verify it fails.**
  `dart test test/extending_test.dart` — FAIL: `childRefusal` не член
  `JobContextBase` (ошибка компиляции). Сторож зелёный после правки и до неё —
  после того, как тест собран без переопределения.

- [ ] **Step 3: Implement** по Interfaces. dartdoc члена — контракт в трёх
  фразах; комментарии мест, где читалась `pendingCancel`, переписываются
  на `childRefusal`.

- [ ] **Step 4: Документы.** Страницы `doc/` об отказе ребёнку у ядра нет,
  и новая потянула бы стенд: контракт живёт в dartdoc. CHANGELOG `### Added` —
  второй пункт, перевод.

- [ ] **Step 5: Run** — весь набор `async_job`, `solo`, оба пакета линтов,
  `flutter_solo`, пример ядра и генератор сверки: зелёные; `trace push`;
  `dart doc --dry-run` в `packages/async_job`; `python3 tool/check_dartdoc.py`,
  `python3 tool/check_translations.py`.

- [ ] **Step 6: Commit** — `feat: let a domain turn children away before the
  job accepts its cancellation`.

### Task 3: A — `order` прячет корень вне секции

**Files:**
- Modify: `packages/solo/lib/src/claim.dart` (`hides`, dartdoc
  `_ClaimKind.order`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Produces: `hides` —
  `_ClaimKind.cancel || _ClaimKind.order => !job._inSection`; `below` — как его
  корень.

- [ ] **Step 1: Write the failing tests** (дизайн, «Тесты», A):
  `a running job a call took in its section is not found once it leaves it,
  in a $kind` — `cancelAll` берёт корень в секции; обработчик первой снятой
  задачи кончает секцию и зовёт `droppable(k)` и `lastJobWhere`:

```dart
expect(found, isNull);
expect(newBodyRan, isTrue);
```

  `… is found again once it enters its section anew, in a $kind` — тот же
  обработчик выходит и входит обратно: `expect(found, same(root))`.

- [ ] **Step 2: Run to verify it fails** — первый тест: `found` — корень.
  Второй — сторож.

- [ ] **Step 3: Implement**; **Step 4: Run** весь набор `solo`, `trace push`.

- [ ] **Step 5: Commit** —
  `fix: hide a job a solo call holds once it leaves its section`.

### Task 4: B2 — подъём в миг просьбы

**Files:**
- Modify: `packages/solo/lib/src/claim.dart`, `packages/solo/lib/src/job.dart`
  (`cancelWith`, `_drainWaiting` — комментарий)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Produces:
  - `static int _live` на `_SoloClaim`: растёт в конструкторе, падает в начале
    первого `release`, до цикла по записям; `0` — подъёма нет. Счётчик общий
    на изолят — экономия, а не правило: подъём без хозяина ответа не даёт.
  - `({_SoloClaim<S> claim, _SoloJob<S, S, Object?> root})? _reach(_SoloJob<S,
    S, Object?> job)` — статический помощник в `claim.dart`. Подъём начинается
    с `job`. Звено проходит, если оно `_SoloJob` контроллера, не кончено,
    не `_ending`, не отменено, без придержанной отмены, отменяемо
    и не в секции. Первое звено с хозяином вида `cancel` или `order`, само
    не в секции, — ответ `(его притязание, root: звено)`. Звено с хозяином вида
    `below` — любого притязания — проверяется как обычное, и подъём идёт
    дальше: после `_letGoOfRoot` потомки остаются `below` у `restart`, а корень
    `_hand` отдаёт `close`, и каскад `close` до них дойдёт. Иное — `null`.
    Цикл, не рекурсия.
  - В `_SoloJob.cancelWith` после `if (_ending || isFinished) return;`
    и до ветки `_owner`: если `_owner == null`, задача работает (`isRunning`),
    `_SoloClaim._live > 0` и не `_isCascade(cancelled)` — `_reach(_parentJob)`;
    ответ есть — `claim.take(this, _ClaimKind.below, root: root)`, дальше
    обычная ветка `_owner`. Не начатую задачу B2 не берёт: отказ ядра ребёнку
    обречённой задачи (D, `_cancelChild`) и отмена из правила `canStart` в окне
    адопции идут к ней сразу, как сейчас.
  - Комментарий у `_drainWaiting`: почему B2 там не срабатывает (дизайн, B, «B2
    при разборе очереди задачи»).

- [ ] **Step 1: Write the failing tests** (дизайн, «Тесты», B): ребёнок корня
  `order`, вышедшего из секции, отменённый из обработчика `cancelAll`, —
  `Cancelled(parent)` с причиной корня; ребёнок, запущенный под корнем во время
  `cancelAll` (корень не в секции), — то же; сценарий находки 3 (корень передан
  `_hand` от `restart`) — `child=Cancelled(parent)`; внук под ребёнком,
  которого взял `takeTree`, — то же; внук под ребёнком, чей промежуточный
  родитель вошёл в секцию после взятия, — своей причиной сразу. Внук под
  потомком `below` у `restart`, чей корень `_hand` отдал `close`, —
  `Cancelled(parent)` с причиной `close`. Глубина: корень `order` в секции
  во время `cancelAll`, цепочка около 1500 `_SoloJob` запущена под ним после
  взятия (`takeTree` её не застал, глубина ниже потолка каскада, решение 11);
  обработчик закрывает секцию корня и зовёт `leaf.cancel()` — не бросает, лист
  кончается каскадом. Цикл вместо рекурсии тест не отличит: его держит ревью
  кода. Сторож: правило `canStart` ребёнка зовёт `child.cancel()` в окне
  адопции под корнем, которого держит вызов, — ребёнок отказан, как сейчас.

```dart
expect(child.outcome, isA<Cancelled>());
expect((child.outcome! as Cancelled).reason, isA<ParentCancelReason>());
```

- [ ] **Step 2: Run to verify it fails** — дети кончаются `manual`. Тест
  промежуточной секции, тест находки 8 (корень в секции) и тест `canStart` —
  сторожа.

- [ ] **Step 3: Implement**; **Step 4: Run** весь набор, `trace push`.

- [ ] **Step 5: Commit** — `fix: let a cancellation of a job a solo call is
  about to reach wait for its cascade`.

### Task 5: C2 — корень за своим таймаутом

**Files:**
- Modify: `packages/solo/lib/src/claim.dart` (`_kindOf`, `_ClaimEntry.held`,
  `take`, `_hand`), `packages/solo/lib/src/job.dart` (`cancelWith`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: `holdsOwnTimeout` (задача 1).
- Produces:
  - `bool get _holdsOwnTimeout => holdsOwnTimeout;` в `job.dart`, рядом
    с `_heldCancellation`: `claim.dart` — чужая библиотека, и прямое чтение
    `@protected` члена даёт `invalid_use_of_protected_member`.
  - `_kindOf`: при `job._heldCancellation != null` ответ `kind ==
    _ClaimKind.cancel && job._holdsOwnTimeout ? _ClaimKind.order : null`.
  - `Cancelled? held` на `_ClaimEntry` — `job._heldCancellation` при взятии
    и при `_hand`.
  - `_SoloJob.cancelWith`: задача с хозяином пропускает к `super` отмену,
    `identical` `entry.held` её записи.

- [ ] **Step 1: Write the failing tests** (дизайн, «Тесты», C): сценарий
  находки 4 — корень за своим таймаутом в секции, `close()`, из обработчика
  `root.cancel()`: `root=Cancelled(closed)` — и при отмене из обработчика,
  и после `close()`. Таймаут сработал в секции, обработчик `close` закрывает
  секцию: `root=Cancelled(timeout)`. Передача `_hand` корня с придержанным
  таймаутом: вид `order` (наблюдаемо — `lastJobWhere` находит его в секции).
  Сторож C2 против C1: под ручной `TimeoutCancelReason` в секции неотвергаемая
  отмена правил из обработчика ложится сразу (`isCancelled == true`) — корень
  вызов не взял.

- [ ] **Step 2: Run to verify it fails** — `root` кончается причиной
  обработчика; S6 — сторож до правки (`timeout`), красный при правке без
  `entry.held`.

- [ ] **Step 3: Implement**; **Step 4: Run** весь набор, `trace push`.

- [ ] **Step 5: Commit** —
  `fix: keep the order of a solo call behind a job's own held deadline`.

### Task 6: D — отказ ребёнку обречённой задачи

**Files:**
- Modify: `packages/solo/lib/src/claim.dart`, `packages/solo/lib/src/job.dart`,
  `packages/solo/lib/src/job_context.dart` (`childRefusal`, `createEachJob`),
  `packages/solo/lib/src/solo.dart` (`close`, `_claimForClose`, `_stopWork`,
  `cancelAll`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: `childRefusal` (задача 2), `_reach` (задача 4).
- Produces:
  - `_SoloClaim({CancelReason? reason, StackTrace? stackTrace})`: причина
    и трасса вызова. `close` — `ClosedCancelReason` и трасса `close`
    (передаётся в `_claimForClose`); `cancelAll` — свою `reason`
    и `StackTrace.current` в начале вызова; остальные — без причины.
  - `Cancelled? cancelled` на `_ClaimEntry`;
    `Cancelled? _refusalOf( _SoloJob<S, S, Object?> job)` на `_SoloClaim`:
    корень — `entry.cancelled ??= Cancelled.by(reason: reason, started: true,
    stackTrace: stackTrace)`; потомок — цепочка `ParentCancelReason` по звеньям
    от корня, трасса корня, `started: true`, сохранённая в `Map.identity()`
    притязания. Без причины — `null`.
  - `_SoloContext.childRefusal => super.childRefusal ?? (_SoloClaim._live > 0 ?
    <_reach(_job) → claim._refusalOf(_job)> : null)` — скобки обязательны: без
    них `??` и `?:` разбираются иначе.
  - `createEachJob`: проверка состояния при `childRefusal == null`.
  - `_stopWork`: `claim._jobs[current]?.cancelled ?? Cancelled.by(…)`.
  - `cancelAll`:
    `c = claim._jobs[current]?.cancelled ?? Cancelled.by(reason: reason,
    stackTrace: <трасса начала вызова>)`
    и `end(current, () => current._cancelAndWait(c))`, где `_cancelAndWait`
    на `_SoloJob` зовёт `cancelWith(c)` и отдаёт `untilFinished` — то, что
    сейчас отдаёт `cancel(reason:)`. Верхний кадр трассы отмен `cancelAll`
    меняется: был `JobBase.cancel`, станет начало `cancelAll`; это строка
    CHANGELOG.

- [ ] **Step 1: Write the failing tests** (дизайн, «Тесты», D): из обработчика
  снятой `close` задачи `run` неотменяемого ребёнка под корнем:

```dart
expect(() => rootCtx.run(child), throwsA(isA<Cancelled>()));
expect(child.outcome, isA<Cancelled>());
expect((child.outcome! as Cancelled).started, isFalse);
expect(childBodyRan, isFalse);
async.flushMicrotasks();
final cause = ((child.outcome! as Cancelled).reason as ParentCancelReason)
    .cause;
expect(cause, same(root.outcome)); // the very cancellation of the root
expect(closed, isTrue);
```

  То же без `await` (в зоне пусто), для `start`, `each`, `runAll` (обе ветки
  `Cancelled(parent)`); с `cancelAll`; под корнем `order`, вышедшим из секции;
  два ребёнка под одним потомком — `same` причина; внук — цепочка по звеньям;
  `canStart` ребёнка не зовётся; отменяемый ребёнок через `run`, `each` и ветки
  `runAll` — `Cancelled(parent)` синхронно, `_owner == null` (находка 1 ревью
  плана); передача `_hand` от `restart` к `close` — после неё причина `same`
  отмене `close`. Отрицательные: под корнем `restart`, под корнем в секции, под
  потомком в секции или неотменяемым — ребёнок стартует; после вызова — прежний
  отказ ядра; строки `Solo.debug` отказа — те, что после вызова.

- [ ] **Step 2: Run to verify it fails** — ребёнок стартует и идёт до конца.
  Отрицательные — сторожа.

- [ ] **Step 3: Implement**; **Step 4: Run** весь набор, `trace push`.

- [ ] **Step 5: Commit** —
  `fix: turn away a child of a job a solo call is about to cancel`.

### Task 7: список изменений, мутации, проверки, записи

**Files:**
- Modify: `packages/solo/CHANGELOG.md`, `docs/ru/solo/CHANGELOG.md`,
  `docs/settled.md`, `docs/handoff.md`,
  `docs/records/2026-12/2026-12-02-solo-call-claims-report.md` (раздел «Охват»
  с мутациями), вердикты находок 2, 3, 4 ревью Codex Astra в нём и находки 8
  ревью `3b3c66c` в `2026-12-02-solo-debug-line-nested-claims-report.md`, шапки
  дизайна и плана

- [ ] **Step 1: CHANGELOG `solo`** — пункт `Unreleased` о притязании
  по дизайну, «Что увидит пользователь» (фраза о `lastJobWhere` переписана, три
  дописанных случая, ребёнок обречённой задачи); перевод через линтер
  `humanizer--ru`.

- [ ] **Step 2: `docs/settled.md`** — границы раздела «Что ещё меняется»:
  потомок корня `cancel`, вошедшего в секцию, если `takeTree` его не застал;
  экземпляр причины у потомка; передача от `restart` к `close`; `cancelAll`,
  упавший на сломанном ключе; `join`, `abandonable`, `pause`, `uncancellable`,
  `check` и чтение `state` под обречённой задачей во время вызова идут дальше,
  `childRefusal` касается только детей. Номера — со 181.

- [ ] **Step 3: Мутации** — скриптом из файла, откат копией (`cp`), в копии
  дерева на HEAD, с таймаутом: каждая мутация дизайна («Тесты», мутации, и D:
  «D не требует причины», «D не проверяет правила звена-родителя», «причина
  потомка прямо от корня», «`end` собирает отмену корня заново») и ядра
  (по мутации на каждое из четырёх мест чтения `childRefusal`: `startChild`,
  предпроверка `runAll`, `identical` группы, `_turnAwayTheRest`;
  «`holdsOwnTimeout` — любая придержанная»), и «B2 берёт не начатую задачу».
  Каждая обязана покраснеть; выжившая — тест в той задаче и запись в отчёт.

- [ ] **Step 4: Проверки** — во всех пакетах по `AGENTS.md`, «Проверки»; пять
  стендов (`tool/doc_snippets.py` и прочие), `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `tool/check_links.py`,
  `tool/check_dartdoc.py`, `tool/check_translations.py`, `trace push`. Пол
  (`tool/archive_floor.py stage/run` на `~/fvm/versions/3.38.1`) — в копии
  на коммите.

- [ ] **Step 5: Commit** —
  `docs: record the reach of the claim of a solo call`; итоги в вердиктах,
  шапки, handoff. В handoff — порядок выпусков: ожидающий `solo` 2.1.2 теперь
  выходит только после `async_job` 1.1.0.

## Ревью плана на Opus

Независимое ревью плана и раздела дизайна «Выбор владельца: C2 и D через ядро»
на Opus, копия дерева на `f7ba0e2e`; два зонда, оба откачены. Вердикт ревьюера:
исполнять после правок 1–3, желательно и 4–5; правка 1 обязательна до задачи 4.

### 1. Important — подъём B2 перехватывает отказ D у отменяемого ребёнка

Отказ D ядро делает через `_refuseChild` → `_cancelChild(child, c)`, то есть
`child.cancelWith(Cancelled(ParentCancelReason(cause: c)))` попадает
в `_SoloJob.cancelWith`. `_isCascade` сравнивает причину
с `parent.pendingCancel`, а у обречённого родителя её ещё нет: подъём B2 найдёт
корень, `take(child, below)` возьмёт отменяемого ребёнка, отказ встанет
в `_waiting`, и ребёнок останется `created` до `release`. Неотменяемого ребёнка
главного теста D `_kindOf` не берёт, и дефекта тест не видит. Тот же перехват
ломает правило `canStart`, которое зовёт `child.cancel()` в окне адопции под
родителем вызова: сейчас ребёнок отказан, с B2 его отмена ждёт вызова. Абзац B
о том, что пропуск каскада — экономия, при D неверен. Правка: B2 только
у работающей задачи, тест D с отменяемым ребёнком через `run`, `each` и ветки
`runAll`, мутация «B2 берёт не начатую задачу», абзац дизайна.

Вердикт: принято, подтверждено чтением `_cancelChild` (`job_base.dart`)
и `_isCascade` (`job.dart`). Задача 4: условие `isRunning` и сторож `canStart`;
задача 6: тест с отменяемым ребёнком; задача 7: мутация; Review Focus 4;
дизайн, B: правило работающей задачи с причиной, абзац об экономии переписан.

### 2. Important — тесты задачи 1 в `cancel_test.dart` не соберутся

Файл импортирует только `package:async_job/async_job.dart`, а `heldCancel`
и `holdsOwnTimeout` — `@protected` члены `JobBase`. Правка: тесты
в `timeout_test.dart`, где `Engine` уже отдаёт `held`, рядом — обёртка геттера;
случай `wrap: true`.

Вердикт: принято, подтверждено: импорт `cancel_test.dart`
и `Cancelled? get held => heldCancel;` в `timeout_test.dart`. Задача 1
переписана, случай `wrap: true` добавлен.

### 3. Important — тест глубины не проверяет подъём, а исход в нём неверный

`takeTree` берёт цепочку под корнем `cancelAll` целиком, и B2 к листу
не приходит. На глубине 3000 сам каскад `cancelAll` переполняет стек: тест
около строки 3230 ждёт `StackOverflowError`. Цикл от рекурсии тест не отличит.
Правка: цепочка, которой `takeTree` не застал, глубина около 1500, «цикл» —
в ревью кода.

Вердикт: принято, подтверждено тестом `an overflow on the first running job
still cancels the second after a cancelAll in a pool`. Задача 4: корень `order`
в секции, цепочка около 1500 запущена после взятия, обработчик закрывает секцию
и зовёт `leaf.cancel()`; требование цикла держит ревью кода. Review Focus 4
заменён находкой 1.

### 4. Minor — `_kindOf` читает `@protected` член из чужой библиотеки

`invalid_use_of_protected_member` фатален при `--fatal-infos`; в `solo` для
этого есть обёртки в `job.dart`. Правка: `_holdsOwnTimeout` рядом
с `_heldCancellation`.

Вердикт: принято, подтверждено чтением обёрток `job.dart`. Задача 5 и раздел
выбора в дизайне.

### 5. Minor — двусмысленное правило звена `below` в `_reach`

После `_letGoOfRoot` потомки остаются `below` у `restart`, корень `_hand`
отдаёт `close`. «Корень той же записи» при строгом чтении даёт `null`, хотя
каскад `close` до внуков дойдёт. Правка: после звена `below` любое звено
с хозяином вида `cancel`/`order` вне секции отвечает своим притязанием.

Вердикт: принято. Задача 4: звено `below` любого притязания проверяется как
обычное, ответ — первое звено вида `cancel`/`order`; тест внука после передачи.
Дизайн, B, поправлен.

### 6. Minor — статический `_live` расходится с дизайном

Дизайн называет счётчик `_claims` на контроллере; статический общий на изолят.
На корректность не влияет. `release` гарантирован: все пять мест создания
притязания сразу зовут `claim.run`. Правка: записать расхождение или вернуть
поле, назвать место уменьшения.

Вердикт: принято первое — счётчик статический, дизайн и задача 4 называют это
и место уменьшения: начало первого `release`, до цикла.

### 7. Minor — мутации ядра покрывают не все четыре места чтения

Мутацию `_turnAwayTheRest` отличает только тест с `ArgumentError`
из `adoptedBy` у второй ветки; мутацию предпроверки `runAll` — только
синхронный бросок от самого `runAll`. Правка: по мутации и тесту на каждое
место.

Вердикт: принято. Задача 2: оба теста; задача 7: четыре мутации.

### 8. Minor — тест метки каскада в задаче 2 пустой

Отказанный ребёнок до `onUnanswered` не доходит никогда. Правка: убрать.

Вердикт: принято, тест убран.

### 9. Minor — неточности в Interfaces задачи 6

`super.childRefusal ?? _live > 0 ? … : null` разбирается иначе; не сказано, что
такое `c` у корня, которого `cancelAll` не взял; верхний кадр трассы отмен
`cancelAll` меняется.

Вердикт: принято, все три в задаче 6; кадр трассы — строка CHANGELOG.

### 10. Minor — у сторожа C2 против C1 нет наблюдаемого

Правка: под ручной `TimeoutCancelReason` в секции неотвергаемая отмена правил
из обработчика ложится сразу.

Вердикт: принято, задача 5.

### 11. Minor — неназванные границы D

`join`, `abandonable`, `pause`, `uncancellable`, `check` и чтение `state` под
обречённой задачей во время вызова идут дальше.

Вердикт: принято: раздел выбора в дизайне и задача 7, шаг 2.

### 12. Minor — проверки и документы

`dart doc --dry-run` в гейте; генератор и `trace push` уже в задачах 1 и 2;
`beforeChildStart` нет ни на одной странице `doc/`; в handoff — что `solo`
2.1.2 теперь выходит только после `async_job` 1.1.0.

Вердикт: принято. Global Constraints: `dart doc --dry-run` и генератор
со сверкой в задачах ядра; задача 2: страница не пишется, контракт в dartdoc
(новая страница потянула бы стенд); задача 7: порядок выпусков в handoff.
