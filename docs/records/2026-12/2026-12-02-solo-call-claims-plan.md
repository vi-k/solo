> **Состояние на 2026-12-02:** план написан по слову владельца «одобряю
> дизайн, пиши план». Независимое ревью на Opus нашло 20 находок, вердикт
> «после правок»; план переписан по всем двадцати тем же коммитом, что
> и запись ревью. Одобрен владельцем 2026-12-02 («одобряю план, исполняй
> сам; ревью - codex astra») и исполнен в ветке `worktree-solo-pool`:
> коммиты `9c0b745`, `4dbb15e`, `7bbbf70`, `47480ee`, `8d1f40d`, `7d9ae71`,
> отчёт `2026-12-02-solo-call-claims-report.md`. Ревью кода на Codex Astra —
> следующий шаг; в `main` не влит.
> **Что это:** план замены флага `_SoloJob._claimed` притязанием вызова
> в `packages/solo/lib/src/` — семь задач, от объекта притязания до списка
> изменений и проверок.
> **Связанные записи:** `2026-12-02-solo-call-claims-design.md`,
> `2026-12-02-solo-debug-line-nested-claims-report.md`,
> `2026-12-02-solo-call-claims-report.md`.

# Притязание вызова — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** вызов контроллера `solo`, который кончает задачи, владеет ими через
объект притязания: вложенный вызов из строки `Solo.debug` или из обработчиков
конца встаёт в очередь за ним, а не перехватывает и не затирает его метки,
и каждый вызов отпускает всё, что взял, на любом пути.

**Architecture:** новая часть библиотеки `packages/solo/lib/src/claim.dart`
с `_SoloClaim` и `_Request`; на `_SoloJob` поля `_claimed`, `_deferred`,
`_claimedWithParent`, `_claimedBelow` и `_restartRoot` уходят, приходят
`_owner`, `_waiting`, `_heldFor` и `_askingFor`. Вызовы `clear`, `cancelAll`,
`close`, `keepLatest` и `restart` заводят притязание и отпускают его
в `finally`. Модель и ядро не меняются; насос меняется в одном: места, где
решается конец задачи, зовут `_decideEnd`.

**Tech Stack:** Dart, `package:test`, `fake_async`.

**Spec:** `docs/records/2026-12/2026-12-02-solo-call-claims-design.md`, одобрен
владельцем 2026-12-02, со всеми правками по его ревью.

## Global Constraints

- Код по-английски, включая комментарии; правила `docs/conventions.md` и скилла
  `dart`. Комментарии мест, которые сейчас ссылаются на `[_SoloJob._claimed]`,
  переписываются на `[_SoloClaim]`, а не остаются висеть.
- Ядро `async_job` не меняется: ни API, ни поведения.
- Текст и порядок строк `Solo.debug` не меняются, кроме одного исключения
  дизайна: отложенные отмены корня `restart` идут до строки `remove` его новой
  задачи (раздел «Что не трогать» дизайна).
- Существующие 94 теста группы `the claims a nested call leaves alone`
  и остальной набор зелёные без правки ожиданий. Исключения называются в своей
  задаче: тест `hashCode` поиска корня (задача 3) и тест двух отмен со строки
  `restart` (задача 2).
- Перед каждым коммитом кода из `packages/solo`:
  `dart format --output=none --set-exit-if-changed lib test`,
  `dart analyze --fatal-infos` без замечаний, `dart test` зелёный.
- Каждый коммит зелёный: тест и правка — одним коммитом. Каждый новый тест
  сначала гоняется на коде до правки задачи. Красный — по причине, названной
  в шаге 2; тест, который шаг 2 называет сторожем, зелёный и на коде до правки,
  и это записывается в отчёт.
- Коммиты — Conventional Commits по-английски, последняя строка
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Модель (`model/solo/*.tla`) и генератор сверки не меняются.
  `python3 tool/model_check.py trace push` гоняется до коммита каждой задачи,
  которая трогает насос (задача 3), и в задаче 7; красный — остановиться и идти
  к владельцу.
- Доступ к `@protected` ядра (`pendingCancel`, `heldCancel`,
  `inUncancellableSection`, `cancellable`) — только изнутри методов `_SoloJob`;
  `_SoloClaim` читает их через обёртки на `_SoloJob`, как `_jobStatus`.
- Тесты — в `packages/solo/test/debug_reentry_test.dart`, новая группа
  `the claim of a call` в конце `main`; циклы `for (final kind in _kinds)`
  (`_kinds` — `Solo`, `lane`, `pool`) там, где тест не назван «в пуле».

## Review Focus

1. Вложенный вызов, который метит дерево, где потомком владеет другой вызов:
   под чужим потомком обход не идёт, и после обоих вызовов ничего не скрыто.
   Тест в задаче 3 (такое дерево появляется только после раннего отпускания
   корня).
2. Вложенный вызов без `force` и неотменяемая задача, которой владеет вызов
   с `force`: вложенный записи не ставит, задача, отпущенная не снятой,
   остаётся видна. Тест в задаче 2.
3. Ключ, который бросает посреди вызова в пуле: ни одна задача не остаётся
   скрытой, наружу — первая ошибка, а не последняя. Тесты в задаче 5.
4. Дерево глубиной 3000 под `close` и под `cancelAll` (решение 11):
   переполнение каскада не мешает отменить и дождаться остальное. Тесты
   в задаче 5.
5. Код без `Solo.debug` и без обработчиков конца: строки и исходы прежние —
   весь набор, без правки ожиданий, в каждой задаче.

---

### Task 1: притязание вместо флага

Структурная замена: семантика как сейчас, кроме того, что список потомков живёт
в притязании, а каскад проверяется по `cause`. Записей других притязаний,
передачи, вида `order` и раннего отпускания корня ещё нет: чужую задачу вызов,
как сейчас, не берёт.

**Files:**
- Create: `packages/solo/lib/src/claim.dart` (`part of 'solo.dart'`)
- Modify: `packages/solo/lib/src/solo.dart` (`part 'claim.dart';`,
  `_claimForClose`, `_stopWork`, `cancelAll`, `_enqueueIn`, построители
  `pending` около строк 357–428, `_goingOn`)
- Modify: `packages/solo/lib/src/job.dart` (поля и методы меток, строки
  120–262; `cancelWith`, строки 344–362; `finished`, строки 460–495;
  `_restartAnswer`; `_releaseClaims`)
- Modify: `packages/solo/lib/src/queue.dart` (`clear`, `_claimAll`, `_clear`)
- Modify: `packages/solo/lib/src/accumulator.dart` (`_candidate`, `_isIdle`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Produces:
  - `enum _ClaimKind { drop, cancel, below, order }` (`order` вводит задача 4).
  - `final class _ClaimEntry { _ClaimKind kind; bool active; _SoloJob? root; }`
    — запись притязания о задаче; притязание держит
    `Map<_SoloJob, _ClaimEntry>.identity()` и список порядка взятия.
  - `final class _SoloClaim<S extends Object>`:
    - `bool take(_SoloJob<S, S, Object?> job, _ClaimKind kind,
      {bool force = false})` — правила взятия дизайна по порядку: кончена,
      `_ending`, отменена, `heldCancel != null` — `false`; ждущая
      с `cancellable: false` без `force` или работающая
      с `cancellable: false` — `false`; работающая в секции — `false`
      (до задачи 4); чужая — `false` (запись — с задачи 2); иначе
      `_owner = this`, `true`.
    - `bool takeTree(_SoloJob<S, S, Object?> root)` — корень видом `cancel`,
      потомки видом `below` циклом; под потомком, которого `take` не взял,
      обход не идёт.
    - `bool owns(_SoloJob<S, S, Object?> job)`.
    - `R end<R>(_SoloJob<S, S, Object?> job, R Function() ask)` — своя задача:
      снимает `_owner`, запись неактивна, зовёт `ask`, в `finally`
      `job._drainWaiting()`; первая ошибка (сначала `ask`) уходит наружу. Чужая
      задача: просто `ask()` (просьба ложится в конец её очереди; запись
      на месте — задача 2).
    - `void _letGoOfRootTree(_SoloJob<S, S, Object?> root)` — отпускает корень
      и его `below`, как сейчас `_releaseTree`, первая ошибка наружу. Зовёт
      `finished()` новой задачи `restart` через `_heldFor`; задача 3 сужает её
      до `_letGoOfRoot`.
    - `void release()` — обходит записи в порядке взятия, корень раньше
      потомков, для своих: снимает `_owner`, разбирает очередь; бросок одной
      не останавливает обход; первая из ошибок `_fail` и обхода — наружу. После
      `release` притязание пустое.
    - `void _fail(Object error, StackTrace stackTrace)` — запоминает ошибку,
      если первой ещё нет.
  - `sealed class _Request`; `final class _CancelRequest extends _Request
    {Cancelled cancelled; bool rejectable;}` (`_ClaimRequest` — задача 2).
  - На `_SoloJob`: `_SoloClaim<S>? _owner`, `List<_Request>? _waiting`,
    `_SoloClaim<S>? _heldFor`, `bool get _hidden` (владелец есть и вид
    не `order`; задача 4 уточняет), `void _drainWaiting()` (делает отмены
    по порядку, пока задача не кончена и не отменена; первая ошибка — после
    остальных).

- [ ] **Step 1: Write the failing test**

`a nested cancelAll from the cancellation of a child leaves no descendant of
the tree a close claimed hidden in a $kind` — находка 1 ревью `07e8f8f` (раздел
«Ревью правки `07e8f8f`» `2026-12-02-solo-debug-line-nested-claims-report.md`):
корень с детьми `branch` (лист `leaf` на `gate`; ветка ждёт `resume.future`
на `Completer.sync`, затем `ctx.uncancellable`) и `first` (`ctx.onCancel` зовёт
`controller.cancelAll()` и `resume.complete()`); `close()`, `flushMicrotasks`,
`leaf.cancel()`:

```dart
expect(leaf.isCancelled, isTrue);
```

`a fake ParentCancelReason from a sibling waits behind the cascade in a $kind`
— находка 3 ревью `07e8f8f`: корень с детьми на `gate`; `c2` запущен раньше
`c1`, чтобы каскад дошёл до `c1` первым (так комментирует
`debug_reentry_test.dart` около строки 2179); `ctx.onCancel` ребёнка `c1` зовёт
`c2.cancel(reason: const ParentCancelReason())`; `cancelAll()`,
`gate.complete()`, `flushMicrotasks()`:

```dart
expect(c2.outcome, _parent);
expect((c2.outcome! as Cancelled).reason,
    isA<ParentCancelReason>().having((r) => r.cause, 'cause', isNotNull));
```

`a descendant that cancels itself under a close cascades to its own children at
once in a $kind` — находка 4 ревью дизайна, зонд P3b ревью плана: тело `c1` —
`await resume.future; throw Cancelled.by(reason: const ManualCancelReason(),
stackTrace: StackTrace.current)`, его ребёнок `g` на `gate`; в очереди задача
`q`, её `whenFinished` —
`resume.complete(); async.flushMicrotasks(); seen = g.isCancelled` (прокрутка
из обработчика, решение 178); `close()`:

```dart
expect(seen, isTrue);
expect(c1.outcome, _manual);
expect(g.outcome, _parent);
```

Тест 11 дизайна (удаление бросает после `end`, а отмена, отложенная
обработчиком, сделана) держит существующий тест около строки 1943 («a cancel
from the finish handler of the first job a $call removes is made when the
removal of the next throws in a pool»): на коде задачи 1 он обязан остаться
зелёным, и он же ловит мутацию «`end` не разбирает очередь».

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — `leaf.isCancelled` `false` (на HEAD:
`outcome=null`); `c2` кончается подделкой, `cause` `null`. Тест самоотмены
зелёный на HEAD — сторож: только он ловит условие «родитель не принадлежит
никому».

- [ ] **Step 3: Implement `_SoloClaim` и перевод вызовов**

- `claim.dart`: классы из Interfaces.
- `cancelWith` (`job.dart`): после `if (_ending || isFinished) return;` —
  владелец есть: вид `below`, `reason is ParentCancelReason`
  и `identical(reason.cause, _parentJob?.pendingCancel)` — запись неактивна,
  `_owner = null`, отмена идёт дальше; иначе
  `(_waiting ??= []).add(_CancelRequest(cancelled, rejectable))` и `return`.
- `finished()`: `_waiting = null`; `_heldFor?._letGoOfRootTree(root)` (корень
  притязание помнит само), `_heldFor = null`.
- `queue.clear`: притязание на снимок (`drop`, `force` вызова), `_clear` зовёт
  `claim.end(job, () => remove(...))`; `release` в `finally`. `_claimAll`
  и `_releaseClaims` уходят.
- `cancelAll`: одно притязание — очереди видом `drop` с `force` вызова,
  работающие корни `takeTree`; отмена корня —
  `claim.end(current, () => current.cancel(reason: reason))`; `release`
  во внешнем `finally`.
- `close`: `_claimForClose` возвращает `(claim, foreign)`; `_stopWork`
  принимает притязание, просит задачи через `end`, `release` в `finally`.
- `_enqueueIn`: притязание замены — заменяемые видом `drop`, корень `takeTree`,
  `impl._heldFor = claim`; удаление —
  `claim.end(other, () => queue.remove(...))`, отмена корня — `claim.end`;
  `release` в `finally`.
- Чтения флага (`_goingOn`, `pending`, `lastJobWhere`, `replaced`,
  `_candidate`, `_isIdle`) — `_hidden`; `_restartAnswer` — «another call's» при
  `_owner != null`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`, тестов на 9
больше прежнего.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/lib/src packages/solo/test/debug_reentry_test.dart
git commit -m "refactor: let a solo call own the jobs it claims"
```

### Task 2: записи притязаний и передача

**Files:**
- Modify: `packages/solo/lib/src/claim.dart`, `job.dart` (`cancelWith`,
  `_drainWaiting`), `solo.dart` (`_claimForClose`, `_stopWork`, `cancelAll`,
  `_enqueueIn`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задача 1 целиком.
- Produces:
  - `final class _ClaimRequest extends _Request {_SoloClaim claim;}`.
  - `_ClaimEntry` получает `bool force` и `bool recorded` (запись стоит
    в очереди чужой задачи).
  - `take` чужой задачи, которую это притязание взяло бы, будь она свободна
    (те же правила, с его `force`), кладёт `_ClaimRequest(this)` в её
    `_waiting` и заводит запись `recorded: true, active: true`; возвращает
    `false`. Чужую неотменяемую задачу без `force` не записывает вовсе.
  - `_SoloClaim.releasing` — `true` с первой строки `release`.
  - `_SoloJob._askingFor` — притязание, чья просьба идёт сейчас через `end`
    чужой задачи.
  - `end` ветвится: своя — как в задаче 1; чужая с записью этого притязания —
    `job._askingFor = this` вокруг `ask`, сброс в `finally`, `_owner` и очередь
    не трогает, запись становится неактивной; чужая без записи — `ask()`.
  - `cancelWith` у чужой задачи: `_askingFor` не `null` — отмена встаёт
    на место `_ClaimRequest` этого притязания; иначе в конец.
  - `_drainWaiting` на `_ClaimRequest`: получатель не `releasing`, его запись
    активна, задача проходит правила взятия с его `force` —
    `_owner = получатель`, `recorded: false`, вид — записанный (задача 4
    добавит `order`); разбор останавливается, остаток ждёт. Иначе запись
    пропускается.
  - Места вызова `end` на чужой задаче: `cancelAll` — отмена чужого корня
    (`solo.dart` около 765); `_stopWork` — чужие задачи перехода, очереди
    и работающие (около 604, 619–621, 645); `restart` — отмена корня (около
    1429 и 1447). `_stopWork` проверяет `owns` в миг, когда дошёл до задачи,
    а не по снимку `foreign`: задача, полученная по передаче, снимается как
    своя, чужая — как сейчас, через `_closedUnderClaim` и ожидание.

- [ ] **Step 1: Write the failing test**

`a running job let go of unended ends with the reason of the cancelAll that
waited for it, not of a handler nested in it, in a pool` — находка 3(c) ревью
дизайна, зонд P4 ревью плана. Пул на два места: `r` (ключ `k`) и `r2` (ключ
`k2`) на `gate`; в очереди `q` (ключ `k3`), его `whenFinished` зовёт
`r.cancel()`, и `a` (ключ `k`), его `whenFinished` зовёт
`cancelAll(reason: const _AllReason())`
(`final class _AllReason extends CancelReason`, своя в тесте); `ctx.onCancel`
задачи `r2` зовёт `queue.remove(b, force: true)`.
`enqueueJob(b, policy: Policy.restart)`, `b` — `cancellable: false`.
`cancelAll` записан в очередь `r`, снимает `q` (отмена `r` ложится
за записью), доходит до `r` (своя отмена — на место записи), отменяет `r2`,
обработчик снимает `b`, и `restart` отпускает `r` не отменив:

```dart
expect(r.outcome, isA<Cancelled>().having(
    (c) => c.reason, 'reason', isA<_AllReason>()));
```

`a running job handed over to a cancelAll before it got there ends with its
reason in a pool` — тест 13 дизайна, первая половина: тот же сценарий,
но обработчик `q` после `r.cancel()` сам зовёт `queue.remove(b, force: true)`,
и `r` переходит к `cancelAll` с остатком `[manual]` раньше, чем тот дошёл
до него:

```dart
expect(r.outcome, isA<Cancelled>().having(
    (c) => c.reason, 'reason', isA<_AllReason>()));
```

`the running job a removed restart lets go of goes to a nested cancelAll,
and a droppable from its handler runs in a $kind` — находка 2 ревью `07e8f8f`,
зонд P10: `R` на `gate`; `A` с `whenFinished` → `cancelAll()`;
`b = make(...)..whenFinished((_) => d = enqueue(... extra++,
policy: Policy.droppable))`; `enqueueJob(b, policy: Policy.restart)`;
`gate.complete()`, прокрутка:

```dart
expect(identical(d, r), isFalse);
expect(d.outcome, isA<Done>());
expect(extra, 1);
expect(r.outcome, _manual);
```

`a claim that has begun its release gets no job handed over in a pool` —
находка 3(b) ревью дизайна: пул, `cancelAll` из обработчика, очистка очереди
бросает ключом `_HookKey`, отложенная отмена в `release` снимает новую задачу
`restart`:

```dart
expect(raw.lastJobWhere((job) => identical(job, root)), same(root));
gate.complete();
async.flushMicrotasks();
expect(root.outcome, isA<Done>());
```

`a nested call without force leaves a job that is not cancellable to the call
that has force, and it stays visible, in a pool` — Review Focus 2:
`clear(force: true)` владеет `j` (`cancellable: false`, ключ `_HookKey`);
обработчик первой снятой задачи зовёт `clear()`; удаление `j` внешним бросает
на ключе, и `j` отпущен не снятым:

```dart
expect(j.outcome, isNull);
expect(raw.lastJobWhere((job) => identical(job, j)), same(j));
```

Тест двух отмен со строки `restart` (`debug_reentry_test.dart`, «two cancels
the enqueue line of a restart makes…», находка 11 ревью `07e8f8f`): раскладка
меняется так, чтобы замена снималась после первой отмены; ожидания те же.

Перепроверка правил взятия при передаче (находка 3(a) ревью дизайна) отдельного
теста не получает: кончившуюся задачу lookup не находит и так, а корень
в секции виден по правилу задачи 4. Она бережёт от записи, которая пережила бы
задачу, и держится чтением в ревью кода.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — `_AllReason`-тесты: `r` кончается
`ManualCancelReason` (своя отмена ложится в конец, передачи нет); находка 2:
`d` — это `R`, `extra` `0`. Сторожа, зелёные и до правки: `release` без
передачи (передачи ещё нет) и `force` (вложенный вызов чужую задачу не берёт).

- [ ] **Step 3: Implement** по Interfaces.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: hand a job a solo call lets go of to the call waiting for it"
```

### Task 3: `restart` — поиск корня и раннее отпускание

**Files:**
- Modify: `packages/solo/lib/src/solo.dart` (`_enqueueIn`, строки 1244–1462;
  насос, `job._ending = true` около 1722, 1752, 1830, 1848)
- Modify: `packages/solo/lib/src/job.dart` (`cancelWith` около строки 381,
  `_drop`, `finished`), `claim.dart`
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задачи 1 и 2.
- Produces:
  - `void _SoloJob._decideEnd()` — `_ending = true` и отпускание корня
    `_heldFor`. Заменяет присваивания `_ending = true`: `job.dart:381`,
    `solo.dart` 1268 и 1286 (у новой задачи `_heldFor` ещё нет — для
    единообразия), 1722, 1752, 1830, 1848. `_drop` зовёт отпускание первым: это
    покрывает `solo.dart` 610, 624, 1270, 1316, 1724, 1754, 1832, 1850. Путь
    без того и другого — новая задача в `inTransition`, отменённая через
    `cancelWith` (`job.dart` 370–387: `_ending` не ставится, ядро кончает
    `created`), — ловит `finished()` последней страховкой.
  - `void _SoloClaim._letGoOfRoot()` заменяет `_letGoOfRootTree`: один корень
    (вид `cancel`) с разбором его очереди и передачей; потомки остаются
    до `release`; ошибка — `_fail`, наружу не идёт; повторный вызов ничего
    не делает.
  - `bool _SoloClaim.rootLetGo` — `true` после `_letGoOfRoot`.

- [ ] **Step 1: Write the failing test**

`a restart whose key throws as it looks up the running job runs no body and
leaves the handle free in a pool` — находки 9 ревью `07e8f8f` и 6 ревью
дизайна, зонд P8. Строится на `_Lanes(pool: true)`:
`lanes.q.job(..., key: key)` и `lanes.q.enqueueJob` (у `_Raw` нет
`enqueueJob`). Работает `r` ключа `key` на `gate`; хук `_HookKey` бросает
`StateError('key')` на первом вызове `hashCode` у `restart` — после переноса
это поиск корня (поиска дубликата у `restart` нет, `solo.dart:1224`):

```dart
expect(() => lanes.q.enqueueJob(b, policy: Policy.restart),
    throwsA(isA<StateError>()));
expect(lanes.q.queue.length, 0);
gate.complete();
async.flushMicrotasks();
expect(ran, isFalse);
expect(lanes.q.enqueueJob(b), same(b));
async.flushMicrotasks();
expect(ran, isTrue);
```

Тест `a restart whose key throws as it looks up the running job leaves the jobs
of the key it was going to replace visible in a pool`
(`debug_reentry_test.dart` около строки 2447): хук переносится с четвёртого
вызова `hashCode` на тот, что теперь у поиска корня; комментарий
переписывается; ожидания те же.

`the line of the removal of a removed restart finds the running job in a $kind`
— находка 5 ревью `07e8f8f`: `queue.clear()` из `whenFinished` `A`;
`Solo.debug` на строке `remove Job(k: b)` зовёт `lastJobWhere`:

```dart
expect(found, same(r));
```

`a child cancelled from the removal line of the new job waits behind the
cascade of the nested cancelAll in a $kind` — находка 2(a) ревью дизайна: `R`
с ребёнком `child` на `gate`; `A.whenFinished` → `cancelAll()`; строка
`remove Job(k: b)` зовёт `child.cancel()`:

```dart
expect(child.outcome, _parent);
```

`a nested call takes nothing below a descendant another call holds,
and both leave nothing hidden, in a $kind` — Review Focus 1, находка 5 ревью
плана: `restart` держит `R` и `child`; снятие `b` отпускает `R`; `cancelAll()`
со строки `remove Job(k: b)` берёт `R`, на `child` ставит запись, вниз
не идёт:

```dart
expect(child.outcome, _parent);
expect(owner.lastJobWhere((_) => true), isNull);
expect(_jobsOf(owner.pending()), isEmpty);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — с хуком на первом вызове бросает `_insert`,
и повторная постановка — `has already been enqueued or run` (ручка занята;
с хуком на четвёртом вызове HEAD показывает и `ran == true` после ворот, зонд
P8); на строке `remove` корень скрыт; `child` кончается `manual`.

- [ ] **Step 3: Implement**

- Поиск корня — до `impl._taken = true`, только для
  `policy == Policy.restart && !isClosed`.
- `_decideEnd` и `_letGoOfRoot` по Interfaces; `finished()` зовёт
  `_letGoOfRoot`, а потомков отпускает `release`.
- Шаг отмены корня: `!impl.isFinished && !impl._ending`; три случая дизайна —
  корень свой: `end(root, cancel)`; чужой с записью: `end` кладёт отмену
  на место записи, строка `restart:` говорит «another call's»; `rootLetGo`:
  не отменять.

- [ ] **Step 4: Run tests and the trace**

Run: `cd packages/solo && dart test`; из корня
`python3 tool/model_check.py trace push` Expected: `All tests passed!`;
`trace: green` без правки модели.

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: let a restart free the running job the moment its new job ends"
```

### Task 4: вид `order` и видимость в миг вопроса

**Files:**
- Modify: `packages/solo/lib/src/claim.dart`, `job.dart` (`_hidden`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задачи 1–3.
- Produces:
  - `take`/`takeTree` берут работающий корень в секции `uncancellable`
    (и `cancellable`) видом `order`; потомков корня `order` не берут. Потомок
    в секции по-прежнему не берётся. Передача корня в секции даёт вид `order`.
  - `_hidden`: вид `order` — `false`; вид `cancel`, корень сейчас в секции, —
    `false`; вид `below` — скрыт, только пока скрыт его корень (`root` записи).

- [ ] **Step 1: Write the failing test**

`a running job in an uncancellable section ends with the call's reason,
not the one its handler asked, and stays visible in a $kind` — находка 4 ревью
`07e8f8f`: корень в секции до вызова, `close()`; из `whenFinished` первой
снятой задачи `root.cancel()`, следом `found = lastJobWhere(...)`:

```dart
expect(found, same(root));
release.complete();             // секция закрывается
async.flushMicrotasks();
expect(root.outcome, _closed);
```

`a cancellation of the keep rule deferred behind a held one ends an ordered
running job, and the close ends in a $kind` — находка 1 ревью дизайна,
по образцу теста около строки 1498:

```dart
expect(root.outcome, _rejected);
expect(closed, isTrue);
```

`a running job that entered its section during the call is visible,
and so are its children, in a $kind` — находки 7 ревью дизайна и 11 ревью
плана: `cancelAll` берёт корень видом `cancel` с ребёнком; обработчик первой
снятой задачи возобновляет корень через `Completer.sync`, тот входит в секцию;
следом обработчик зовёт `lastJobWhere` для корня и `pending` для ребёнка:

```dart
expect(foundRoot, same(root));
expect(childVisible, isTrue);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — первый тест: корень кончается `manual`;
третий: корень скрыт. Второй тест зелёный и до правки — сторож (корень в секции
сейчас не берётся вовсе).

- [ ] **Step 3: Implement** по Interfaces.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: let a solo call keep the order of a job in a section"
```

### Task 5: `close` и `cancelAll` — ошибка одного корня

**Files:**
- Modify: `packages/solo/lib/src/solo.dart` (`_stopWork`, `cancelAll`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задачи 1–4.
- Produces: отмена каждого корня — в своём `try`, ошибка — `claim._fail`;
  ожидание `close` ставится на все задачи; `release` в `finally` бросает
  первую. Ошибка очистки очередей в `cancelAll` по-прежнему останавливает вызов
  до отмены корней: корни отпускает `release`.

- [ ] **Step 1: Write the failing test**

`an overflow on the first running job still cancels the second after a
cancelAll in a pool` — находка 7 ревью `07e8f8f`, зонд P5: пул, `r1` с деревом
глубиной 3000 (порог переполнения — между 1500 и 2000), `r2` на `gate`:

```dart
expect(() => raw.controller.cancelAll(), throwsA(isA<StackOverflowError>()));
expect(r2.isCancelled, isTrue);
expect(raw.lastJobWhere((_) => true), isNull);
```

`a close whose cascade overflows on a deep tree still cancels and waits for the
job of the other lane` — Review Focus 4, зонд P6: `_TwoLanes`, дерево глубиной
3000 на своих воротах в первой линии, `other` на `gate` во второй. `close()`
бросает синхронно; будущее — повторным `close()`. Ниже точки переполнения
дерево работает (`packages/async_job/doc/children.md` около строки 322),
поэтому открываются ворота обоих:

```dart
expect(() => lanes.close(), throwsA(isA<StackOverflowError>()));
expect(other.isCancelled, isTrue);
lanes.close().then((_) => closed = true);
treeGate.complete();
gate.complete();
async.flushMicrotasks();
expect(closed, isTrue);
```

`a key that throws as cancelAll clears the queue leaves both running jobs
visible in a pool` — X2: `r1`, `r2` работают, в очереди задача с `_HookKey`,
бросающим на удалении:

```dart
expect(() => raw.controller.cancelAll(), throwsA(isA<StateError>()));
expect(raw.lastJobWhere((job) => identical(job, r1)), same(r1));
expect(raw.lastJobWhere((job) => identical(job, r2)), same(r2));
```

`the first error of a call comes out, not a later one, in a pool` — X1, Review
Focus 3: `clear()` владеет `j1` и `j2` (ключи `_HookKey`); обработчик первой
снятой задачи просит `j2.cancel()`; удаление `j1` бросает
`StateError('first')`, отложенная отмена `j2` в `release` —
`StateError('second')`:

```dart
expect(() => raw.queue.clear(), throwsA(isA<StateError>().having(
    (e) => e.message, 'message', 'first')));
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — после переполнения второй корень не отменён
(P5: `r2.isCancelled=false`), `close` не кончается (P6: `closed=false`). X1
и X2 зелёные и до правки — сторожа против мутаций «последняя ошибка»
и «`release` не в `finally`».

- [ ] **Step 3: Implement** по Interfaces.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: let a solo close and cancelAll reach every running job past a throw"
```

### Task 6: накопитель

**Files:**
- Modify: `packages/solo/lib/src/accumulator.dart` (`_isIdle`, создание группы
  около строки 198, `_AccumulationGroup._queued`, `_release`), `claim.dart`
  (`end`, `release`)
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задачи 1–5.
- Produces:
  - `_first` считается только для `throttle(startAtOnce: false)` с ненулевым
    интервалом; иначе `false` без обхода.
  - Накопитель: `_AccumulationGroup? _conditional` — группа, созданная, когда
    все его группы в очереди скрыты; `_first` у неё `false`.
  - `void _Accumulator._hiddenGroupLeft({required bool removed})` — зовут `end`
    и `release` притязания для задачи с группой этого накопителя после её
    разбора; передача другому притязанию не зовёт. `removed` — задача кончена,
    её конец решён или её нет в очереди после просьбы
    (`job.isFinished || job._ending || !queue._has(job)`). `removed`, скрытых
    групп накопителя в очереди не осталось, а `_conditional` в очереди —
    `_armCooldown()`; не `removed` — `_conditional = null` без взвода.
  - Группа `_conditional`, ушедшая из очереди, гасит условие.

- [ ] **Step 1: Write the failing test**

`a group a thrown key lets go of starts once its interval is over,
not one interval later, in a pool` — находка 6 ревью `07e8f8f`, зонд P7:
`throttle(100 мс, startAtOnce: false)`, `join`; группа `[1]` отбыла интервал
и ждёт места за работающей задачей; `clear` метит её, обработчик первой снятой
задачи добавляет `2` и ставит хук броска; удаление `[1]` бросает на `_HookKey`.
Место освобождается:

```dart
gate.complete();
async.flushMicrotasks();
expect(started, [[1]]);  // сразу, а не через 100 мс
```

`a group created while the only queued group is removed waits its interval from
the add in a $kind`: `[1]` ждёт места, `clear` снимает её, обработчик добавляет
`2`; место освобождается сразу (`gate.complete()` до первого `elapse`):

```dart
async.elapse(const Duration(milliseconds: 99));
expect(started, isEmpty);
async.elapse(const Duration(milliseconds: 1));
expect(started, [[2]]);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — `[1]` стартует на 250 мс, а не сразу (P7).
Второй тест зелёный и до правки — сторож против мутации «условная группа
не взводится никогда».

- [ ] **Step 3: Implement** по Interfaces.

- [ ] **Step 4: Run tests and the probe**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

Зонд производительности находки 13 ревью `07e8f8f`: 5000 пар `adjacent` при
2048 работающих корнях пула, медиана пяти прогонов на коде задачи
и на `3b3c66c` (копией дерева). Expected: не хуже `3b3c66c`. Числа — в отчёт.

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: arm the first throttle interval once the hidden groups are gone"
```

### Task 7: список изменений, мутации, проверки, записи

**Files:**
- Modify: `packages/solo/CHANGELOG.md`, `docs/ru/solo/CHANGELOG.md`
- Create: `docs/records/2026-12/2026-12-02-solo-call-claims-report.md`
- Modify:
  `docs/records/2026-12/2026-12-02-solo-debug-line-nested-claims-report.md`
  (вердикты находок 1–13 раздела «Ревью правки `07e8f8f`»)
- Modify: `docs/handoff.md`, шапки дизайна и этого плана; `docs/settled.md` —
  по ответу владельца

- [ ] **Step 1: CHANGELOG и перевод**

Раздел «Видимые перемены» дизайна — четыре пункта под ненапечатанной версией
`solo`; находка 10 ревью `07e8f8f`: обещания о `drain` с `droppable`, о первом
интервале при идущем таймере и о пополнении группы приводятся в согласие
с кодом. Перевод — тем же коммитом; изменённые абзацы перевода — через скилл
`humanizer--ru` (только `ERROR` линтера, шаг «Голос» пропустить).

Run: `python3 tool/check_translations.py` Expected: без расхождений.

- [ ] **Step 2: Мутации**

Каждая — копией файла, не `git checkout`; ловит хотя бы один тест:

| Мутация | Ловит |
|---|---|
| очередь `_waiting` снята: отмена делается сразу | задача 1, подделка `ParentCancelReason` |
| проверка `cause` снята | задача 1, подделка |
| условие «родитель не принадлежит никому» добавлено | задача 1, самоотмена |
| `end` не разбирает `_waiting` в `finally` | тест около строки 1942; задача 4, второй тест |
| передачи нет: `_ClaimRequest` пропускается | задача 2, находка 2 и `_AllReason` с передачей |
| своя отмена в конец очереди, а не на место записи | задача 2, `_AllReason` |
| `releasing` не ставится | задача 2, `release` без передачи |
| передача без проверки `force` получателя, запись без `force` | задача 2, `force` |
| корень отпускается с потомками | задача 3, `child` за каскадом |
| раннего отпускания нет, только в `finished` | задача 3, строка `remove` |
| поиск корня после вставки | задача 3, ключ бросает |
| вид `order` прячет задачу; видимость при взятии | задача 4, первый и третий |
| `try` вокруг отмены корня снят | задача 5, переполнение |
| `release` не в `finally` | задача 5, X2 |
| последняя ошибка вместо первой | задача 5, X1 |
| первый интервал безусловный (как HEAD) | задача 6, первый тест |
| условная группа не взводится никогда | задача 6, второй тест |

Держатся чтением, без ловца: `finished()` обнуляет `_waiting`, `cancelWith`
кончившейся задачи не пишет в очередь (находка 5 ревью `3b3c66c`, память);
перепроверка правил при передаче (задача 2); `enqueue` без замены не заводит
притязания; память находки 12 ревью `07e8f8f` (поля на корне больше нет).

Run: `cd packages/solo && dart test test/debug_reentry_test.dart` на каждой
мутации. Expected: красный тест из таблицы.

- [ ] **Step 3: Проверки**

Run из `packages/solo` и из `packages/solo/example`:
`dart format --output=none --set-exit-if-changed lib test`,
`dart analyze --fatal-infos`, `dart test`. Из корня:
`python3 tool/model_check.py trace push`, `python3 tool/reflow.py --check`,
`python3 tool/check_line_width.py`, `python3 tool/check_dartdoc.py`,
`python3 tool/check_translations.py`. Expected: всё зелёное; `trace push` — без
правки модели.

- [ ] **Step 4: Записи**

- Отчёт: что сделано по задачам, мутации с итогами, сторожа, числа зонда,
  отступления от плана.
- Вердикты находок 1–13 раздела «Ревью правки `07e8f8f`» — итог в конец
  каждого: коммит, где правка разошлась с предложенным, имя отчёта.
- `docs/settled.md`: остаток находки 3 и находка 8 ревью `07e8f8f` — только
  по ответу владельца, который ждёт с ревью дизайна; текст решения 11 о метках
  `solo` сверить с новым устройством и поправить тем же коммитом.
- Шапки дизайна и плана — «исполнен, коммиты …»; handoff — текущее состояние.
  Новые записи — `python3 tool/reflow.py <файл>`.

- [ ] **Step 5: Commit**

```bash
git commit -m "docs: record the claim of a solo call"
```

- [ ] **Step 6: Ревью кода**

Ревью всей правки на Codex Astra (`gpt-6.2-astra`, `xhigh`), как у прошлых
правок меток; находки — в отчёт с вердиктами, исправление — по слову владельца.

## Ревью плана

Независимое ревью на Opus 2026-12-02 по копии на `3fb1359`. Ревьюер читал план
против дизайна и кода, гонял зонды по тестам плана на HEAD
в `packages/solo/test/probe_claims_test.dart` своей копии во всех трёх видах
контроллера и удалил их. Вердикт: «исполнять после правок» — без находок 1–11
исполнитель получит тесты, которые не красны или красны не по своей причине,
и будет додумывать `end` на чужой задаче и отпускание корня в задаче 1. Ниже
находки в его изложении, у каждой — вердикт. Все правки — в тексте плана выше,
тем же коммитом, что эта запись.

### 1. Important — тест самоотмены потомка не даёт самоотмены

`ctx.cancel()` нет:
`The method 'cancel' isn't defined for the type 'SoloContext<int, int>'`. Ядро
каскадирует детям раньше, чем зовёт `whenCancelled` и колбэки родителя
(`job_base.dart:985-1000`), так что к `whenCancelled` корня `c1` уже отменён
каскадом; зонд по сценарию плана во всех трёх видах:
`c1=parent g cause=Cancelled(parent)` — обычный каскад, мутацию «родитель
не принадлежит никому» он не ловит. Самоотмена тела — только бросок `Cancelled`
из тела. Рабочий сценарий, зонд P3b, зелёный на HEAD: тело `c1` ждёт
`resume.future` и бросает
`Cancelled.by(reason: const ManualCancelReason(), ...)`; `whenFinished` задачи
очереди, которую снимает `close`, —
`resume.complete(); async.flushMicrotasks(); seen = g.isCancelled`. Вывод:
`c1=Cancelled(manual) g=Cancelled(parent) cause=Cancelled(manual)`.

Вердикт: принято. Отсутствие `cancel` у `SoloContext` проверено поиском,
порядок каскада — по цитате ревьюера из `job_base.dart`, зонд P3b своим
прогоном не повторён. Сценарий теста заменён на P3b, шаг 2 называет его
сторожем и единственным ловцом условия о владельце родителя.

### 2. Important — тест подделки `ParentCancelReason` зависит от порядка детей

Каскад доходит первым до ребёнка, запущенного позже: при `c1` раньше `c2` тест
зелёный, при `c2` раньше `c1` — красный (`has cause with value <null>`). Без
`gate.complete()` и прокрутки `c2.outcome` остаётся `null`.

Вердикт: принято; порядок совпадает с комментарием «Started after [leaf], so
the cascade reaches it first» в `debug_reentry_test.dart` около строки 2179.
В тесте `c2` запускается раньше `c1`, перед проверкой — `gate.complete()`
и `flushMicrotasks()`.

### 3. Important — в задаче 1 нечем отпустить один корень с деревом

`finished()` должен отпускать «корень с потомками, как сейчас `_restartRoot`»,
а в Interfaces задачи 1 только `release()` всего притязания. Отпусти
`finished()` всё притязание `restart` — снимутся и заменяемые задачи, которые
ещё ждут удаления, и `droppable` или `lastJobWhere` из обработчика первой
снятой найдут следующую. Сейчас отпускается только дерево корня
(`job.dart:489-493`, `root._releaseTree()`).

Вердикт: принято, `job.dart:486-494` прочитан. В задаче 1 заведена
`_letGoOfRootTree(root)`, задача 3 сужает её до `_letGoOfRoot`.

### 4. Important — `end` на чужой задаче и `_askingFor` не определены

Задача 1 описывает `end` только для своей задачи, а задачи 2 и 3 зовут его
и на чужой; буквальное исполнение отнимет владение у другого вызова и разберёт
его очередь. Предложено ветвиться по `owns(job)`: своя — как в задаче 1; чужая
с записью — `_askingFor` вокруг `ask`, `_owner` и очередь не трогать, запись
неактивна; чужая без записи — просьба в конец. Места вызова: `cancelAll`
(`solo.dart:765`), `_stopWork` (604, 619–621, 645), `restart` (1429, 1447).

Вердикт: принято, места по номерам строк ревьюера не сверены. Ветвление и места
вызова записаны в Interfaces задачи 2; в задаче 1 `end` на чужой задаче —
просто `ask()`.

### 5. Important — тест Review Focus 1 не построить до задачи 3

Свободный неотменённый корень с потомком, которым владеет другой вызов,
появляется только после раннего отпускания корня: до него корень дерева `close`
или `cancelAll` к обработчикам уже отменён, а корень в секции не берётся
до задачи 4. В задаче 2 тест стоит одним названием. Предложен сценарий:
`restart` держит `R` и `child`, снятие `b` отпускает `R`, `cancelAll()`
со строки `remove b` берёт `R`, на `child` ставит запись.

Вердикт: принято, проверено чтением плана. Тест перенесён в задачу 3
со сценарием и ожиданиями ревьюера.

### 6. Important — посылка Review Focus 2 невозможна

Ни один вызов без `force` не берёт ждущую задачу с `cancellable: false`
(`job.dart:175-178`, `solo.dart:1361`, `queue.dart:303`, дизайн), зонд P9
по тексту плана зелёный на HEAD (`j=Cancelled(manual)`) и передачу не трогает.
Предложена обратная раскладка: внешний `clear(force: true)` владеет `J`,
вложенный `clear()` без `force`; удаление `J` бросает, `J` отпущен не снятым,
передача вложенному отвергнута. И решить, ставит ли `take` без `force` запись
на чужую неотменяемую задачу.

Вердикт: принято, правило взятия проверено чтением дизайна. Review Focus 2
и тест задачи 2 переписаны по обратной раскладке; Interfaces задачи 2: `take`
без `force` на чужую неотменяемую задачу записи не ставит.

### 7. Important — тест `close` в `_TwoLanes` останется красным после правки

Ниже точки переполнения дерево продолжает работу
(`packages/async_job/doc/children.md:322-325`), так что `closed` станет `true`
только после ворот глубокого дерева; `other.gate` у `SoloJob` нет. `close()`
бросает синхронно (P6), будущее — вторым вызовом. Глубина 1500
не переполняется, 2000 и больше — да (P5). Красный на HEAD подтверждён: P5
`r2.isCancelled=false`, P6 `other.isCancelled=false`, `closed=false`.

Вердикт: принято, своим прогоном не проверено. Тест открывает ворота обоих
деревьев и берёт будущее повторным `close()`; пометка «не переполняется —
глубже» заменена порогом из зонда.

### 8. Important — тест находки 9 проверяет `ran` слишком рано

Сразу после броска `ran` ложно и на HEAD; тело идёт только после ворот (P8).
После переноса поиск корня — первый вызов `hashCode` у `restart` (поиска
дубликата у `restart` нет, `solo.dart:1224`); на HEAD та же раскладка бросает
из `_insert`, повторная постановка — `has already been enqueued or run`: тест
красный, но не по названной причине. У `_Raw` нет `enqueueJob`.

Вердикт: принято. `solo.dart:1220-1228` и поля `_Raw` проверены чтением. Тест
строится на `_Lanes`, проверяет очередь сразу, `ran` — после ворот, повторную
постановку — после броска; шаг 2 называет обе причины красного.

### 9. Important — ожидаемый красный в шагах 2 не совпадает с кодом

Тест находки 2 зелёный уже после задачи 2: `finished()` отпускает `R`, передача
отдаёт его записи `cancelAll` до `b.whenFinished` (на HEAD красный, P10). Тест
«claim that has begun its release» зелёный на коде задачи 1: передачи нет,
корень не залипает. В тесте `_AllReason` передачи нет вовсе — красный даёт
место своей отмены (P4: `r=ManualCancelReason r2=_AllReason`).

Вердикт: принято, проверено чтением плана против Interfaces. Тест находки 2
перенесён в задачу 2; тест `release` назван сторожем; причины в шагах 2
исправлены.

### 10. Important — таблица мутаций

«Передачи нет» привязана к тесту, который передачу не проходит. Не вошли: (a)
`end` не разбирает `_waiting` — ловят тест около строки 1942 и второй тест
задачи 4; (b) `order` прячет задачу или видимость при взятии — первый тест
задачи 4; (c) раннего отпускания нет — тест находки 5; (d) условие о владельце
родителя — тест из находки 1; (e) передача без `force` получателя — тест
из находки 6; (f) `finished()` не обнуляет `_waiting` — ловца нет. «Условный
первый интервал снят» двусмысленно.

Вердикт: принято. Таблица дополнена (a)–(e), привязка передачи исправлена,
мутация интервала разделена на две с разными ловцами; (f) записана в «Держатся
чтением» вместе с другими местами без ловца.

### 11. Important — не сказано, берёт ли `takeTree` потомков корня `order`

Каскад от корня в секции придержан до её конца, то есть до после вызова;
потомки, взятые видом `below`, были бы скрыты, хотя работают. Та же дыра
у корня `cancel`, вошедшего в секцию: он виден, его `below` скрыты. Предложено:
у корня `order` потомков не брать; `below` скрыт, только пока скрыт его корень.

Вердикт: принято, проверено чтением дизайна. Interfaces задачи 4 дополнены
обоими правилами, третий тест задачи 4 проверяет и ребёнка.

### 12. Important — процесс задачи 7 против `AGENTS.md`

(a) Нет шага дописать итоги в вердикты находок 1–13 ревью `07e8f8f`. (b)
`docs/settled.md`: дополнение решения 168 и остаток находки 3 ждут ответа
владельца, в плане нет ни вопроса, ни правки; текст решения 11 о метках
сверить. (c) `trace push` только в задаче 7, а задача 3 меняет насос. (d) Нет
ревью после кода. (e) Перевод `CHANGELOG` — через `humanizer--ru`.

Вердикт: принято по всем пяти. Задача 7 получила шаги вердиктов, `settled.md`
по ответу владельца и ревью Codex Astra; `trace push` стоит в задаче 3
и в Global Constraints; перевод — через `humanizer--ru`.

### 13. Minor — «на 3×4 больше»

`_kinds` — три вида, три теста дают +9.

Вердикт: принято, `_kinds` проверен (`debug_reentry_test.dart:214`).
Исправлено.

### 14. Minor — `cancelAll` и `force`

«Очереди видом `drop` с `force`» в задаче 1 скроет неотменяемые задачи
от поиска при `cancelAll()` без `force`; `cancelAll` передаёт свой `force`.

Вердикт: принято. Исправлено: «с `force` вызова», и у `queue.clear` тоже.

### 15. Minor — `_ClaimEntry` молча растёт в задаче 2

Вердикт: принято. Новые поля `force` и `recorded` названы в Interfaces задачи
2.

### 16. Minor — задача 6

Первый тест красный по названной причине (P7: `[1]` стартует на 250 мс). Второй
зелёный на HEAD — сторож; место надо освободить до 100 мс. Не задано, как `end`
и `release` вычисляют `removed`.

Вердикт: принято, своим прогоном не проверено. Второй тест освобождает место
до первого `elapse` и назван сторожем; `removed` определён в Interfaces задачи
6.

### 17. Minor — первая половина теста 13 дизайна не покрыта

Сценарий `_AllReason` передачи не содержит. Предложен вариант, где обработчик
`q` после `r.cancel()` сам снимает `b`, и `r` переходит к `cancelAll`
с остатком `[manual]`.

Вердикт: принято. Тест добавлен в задачу 2.

### 18. Minor — места `_decideEnd`

Присваивания `_ending = true`: `job.dart:381`, `solo.dart` 1268, 1286, 1722,
1752, 1830, 1848; `_drop` покрывает остальные; путь без того и другого — новая
задача в `inTransition`, отменённая через `cancelWith`, его ловит только
`finished()`.

Вердикт: принято, присваивания проверены поиском. Места и путь названы
в Interfaces задачи 3.

### 19. Minor — второй тест задачи 4 повторяет тест около строки 1498

До задачи 4 он зелёный: корень в секции не берётся.

Вердикт: принято. Шаг 2 задачи 4 называет его сторожем.

### 20. Minor — X1 не описан, `enqueue` без замены и находка 12 не проверены

Вердикт: принято. X1 описан в задаче 5 с проверкой сообщения первой ошибки;
`enqueue` без замены и память находки 12 ревью `07e8f8f` записаны в «Держатся
чтением».

### Что ревьюер нашёл верным

Красны на HEAD по названной причине: лист находки 1, `_AllReason`, переполнение
`cancelAll` и `close`, первый тест накопителя, находка 2. `_taken = true` стоит
в `solo.dart:1254`, поиска дубликата у `restart` нет, перенос поиска корня
чистый. Ядро отмечает родителя раньше детей, проверка
`identical(cause, parent.pendingCancel)` годится. Документы `packages/solo/doc`
и README трассы `restart:` не цитируют, кроме комментария
в `packages/solo/doc/jobs.md:256`. Подписи между задачами согласованы, кроме
находок 3, 4 и 15.
