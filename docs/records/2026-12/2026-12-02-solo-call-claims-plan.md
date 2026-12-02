> **Состояние на 2026-12-02:** план написан по слову владельца «одобряю
> дизайн, пиши план», ждёт независимого ревью и одобрения. Кода нет.
> **Что это:** план замены флага `_SoloJob._claimed` притязанием вызова
> в `packages/solo/lib/src/` — семь задач, от объекта притязания до списка
> изменений и проверок.
> **Связанные записи:** `2026-12-02-solo-call-claims-design.md`,
> `2026-12-02-solo-debug-line-nested-claims-report.md`.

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
`_owner`, `_waiting` и `_heldFor`. Вызовы `clear`, `cancelAll`, `close`,
`keepLatest` и `restart` заводят притязание и отпускают его в `finally`. Насос,
очереди, модель и ядро не меняются.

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
- Перед каждым коммитом кода из `packages/solo`: `dart format lib test` без
  изменений, `dart analyze --fatal-infos` без замечаний, `dart test` зелёный.
- Каждый коммит зелёный: тест и правка — одним коммитом. Тест сначала гоняется
  красным на коде до правки, и причина красного — та, что названа в задаче.
- Коммиты — Conventional Commits по-английски, последняя строка
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Модель (`model/solo/*.tla`) и генератор сверки не меняются; `trace push`
  обязан остаться зелёным (задача 7).
- Доступ к `@protected` ядра (`pendingCancel`, `heldCancel`,
  `inUncancellableSection`, `cancellable`) — только изнутри методов `_SoloJob`;
  `_SoloClaim` читает их через обёртки на `_SoloJob`, как `_jobStatus`.

## Review Focus

1. Вложенный вызов из обработчика потомка, а не корня: `cancelAll`, который
   метит поддерево чужого дерева, не берёт ничего под чужим потомком
   и не оставляет меток после себя. Тест в задаче 2.
2. `clear(force: true)` из обработчика, когда задачу с `cancellable: false`
   держит вызов без `force`: передача проверяет правило взятия с `force`
   получателя, и задача снимается. Тест в задаче 2.
3. Ключ, который бросает на поиске держателя в пуле, посреди `cancelAll`
   с двумя корнями: ни одна задача не остаётся скрытой, наружу — первая ошибка.
   Тест в задаче 5.
4. Дерево глубиной 3000 под `close` (решение 11): переполнение каскада
   не оставляет скрытым корень второй линии. Тест в задаче 5.
5. Код без `Solo.debug` и без обработчиков конца: строки и исходы прежние —
   весь набор, без правки ожиданий, в каждой задаче.

---

### Task 1: притязание вместо флага

Структурная замена: семантика как сейчас, кроме того, что список потомков живёт
в притязании. Передачи, вида `order` и раннего отпускания корня ещё нет: взятие
чужой задачи, как сейчас, её не берёт.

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
- Test: `packages/solo/test/debug_reentry_test.dart`, новая группа
  `the claim of a call` в конце `main`

**Interfaces:**
- Produces:
  - `enum _ClaimKind { drop, cancel, below, order }` (`order` вводит задача 4).
  - `final class _SoloClaim<S extends Object>`:
    - `bool take(_SoloJob<S, S, Object?> job, _ClaimKind kind,
      {bool force = false})` — правила взятия дизайна («Взятие»); `force`
      снимает только запрет `cancellable: false` у ждущей задачи.
    - `bool takeTree(_SoloJob<S, S, Object?> root)` — корень видом `cancel`
      и потомки видом `below` циклом; под потомком, которого нельзя взять или
      который чужой, обход не идёт.
    - `bool owns(_SoloJob<S, S, Object?> job)`.
    - `R end<R>(_SoloJob<S, S, Object?> job, R Function() ask)` — снимает
      `_owner` и активность записи, зовёт `ask`, в `finally` разбирает
      `job._waiting`; первая ошибка (сначала `ask`) уходит наружу.
    - `void release()` — обходит записи в порядке взятия, корень раньше
      потомков, для своих: снимает `_owner`, разбирает очередь; бросок одной
      не останавливает обход; запоминает ошибки и бросает первую. После
      `release` притязание пустое.
    - `void _fail(Object error, StackTrace stackTrace)` — запоминает ошибку,
      если первой ещё нет; `release` бросает первую.
  - `sealed class _Request`
    с `final class _CancelRequest(Cancelled cancelled, bool rejectable)`
    (`_ClaimRequest` вводит задача 2).
  - На `_SoloJob`: `_SoloClaim<S>? _owner`, `List<_Request>? _waiting`,
    `_SoloClaim<S>? _heldFor`, геттер `bool get _hidden` (владелец есть и вид
    не `order`), `void _drainWaiting()` (делает отмены по порядку, пока задача
    не кончена и не отменена, бросает первую ошибку после остальных).
  - Запись притязания о задаче — `Map<_SoloJob, _ClaimEntry>.identity()`
    с `_ClaimEntry {_ClaimKind kind; bool active; _SoloJob? root}` и списком
    порядка взятия.

- [ ] **Step 1: Write the failing test**

Группа `the claim of a call`, циклы `for (final kind in _kinds)`.

`a nested cancelAll from the cancellation of a child leaves no descendant of
the tree a close claimed hidden in a $kind` — сценарий находки 1 ревью
`07e8f8f` (раздел «Ревью правки `07e8f8f`»
`2026-12-02-solo-debug-line-nested-claims-report.md`): корень с двумя детьми,
`branch` (лист `leaf` на `gate`; ветка ждёт `resume.future`
на `Completer.sync`, затем `ctx.uncancellable`) и `first` (`ctx.onCancel` зовёт
`controller.cancelAll()` и `resume.complete()`); затем `close()`,
`flushMicrotasks`, `leaf.cancel()`.

```dart
expect(leaf.isCancelled, isTrue);
```

`a fake ParentCancelReason from a sibling waits behind the cascade in a $kind`
— находка 3 ревью `07e8f8f`: корень с детьми `c1` и `c2` на `gate`,
`cancelAll()`; `ctx.onCancel` ребёнка `c1` зовёт
`c2.cancel(reason: const ParentCancelReason())` — родитель к этому мигу уже
помечен отменённым:

```dart
// Подделка без cause ложится за каскадом: c2 кончается каскадом вызова.
expect(c2.outcome, _parent);
expect((c2.outcome! as Cancelled).reason,
    isA<ParentCancelReason>().having((r) => r.cause, 'cause', isNotNull));
```

`a descendant that cancels itself under a close cascades to its own children at
once in a $kind` — находка 4 ревью дизайна: потомок `c1` (ветка
на `Completer.sync`, возобновлённая из `whenCancelled` корня, отменяет себя
`ctx.cancel()`), его ребёнок `g` на `gate`; в `whenCancelled` корня после
самоотмены `c1`:

```dart
expect(g.isCancelled, isTrue);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — `leaf.isCancelled` `false`; `c2` кончается
подделкой, `cause` у его причины `null`. Тест самоотмены на HEAD зелёный (зонд
ревью дизайна): это сторож против условия «родитель не принадлежит никому», так
и записать в отчёт.

- [ ] **Step 3: Implement `_SoloClaim` и перевод вызовов**

- `claim.dart`: классы из Interfaces.
- `cancelWith` (`job.dart`): после `if (_ending || isFinished) return;` —
  владелец есть: вид `below`, `reason is ParentCancelReason`
  и `identical(reason.cause, _parentJob?.pendingCancel)` — запись становится
  неактивной, `_owner = null`, отмена идёт дальше; иначе
  `(_waiting ??= []).add(_CancelRequest(cancelled, rejectable))` и `return`.
- `finished()`: `_waiting = null`; `_heldFor` отпускает корень с потомками, как
  сейчас `_restartRoot` (раннее отпускание — задача 3).
- `queue.clear`: притязание на снимок (`drop`, `force`), `_clear` зовёт
  `claim.end(job, () => remove(...))` для своих и `remove` для остальных,
  `release` в `finally`. `_claimAll` и `_releaseClaims` уходят.
- `cancelAll`: одно притязание — очереди видом `drop` с `force`, работающие
  корни `takeTree`; отмена своего корня —
  `claim.end(current, () => current.cancel(reason: reason))`; `release`
  во внешнем `finally`.
- `close`: `_claimForClose` возвращает `(claim, foreign)`; `_stopWork`
  принимает притязание, просит свои задачи через `end`, `release` в `finally`.
- `_enqueueIn`: притязание замены — заменяемые видом `drop`, корень `takeTree`,
  `impl._heldFor = claim`; удаление —
  `claim.end(other, () => queue.remove(...))`, отмена корня — `claim.end`;
  `release` в `finally`.
- Чтения флага (`_goingOn`, `pending`, `lastJobWhere`, `replaced`,
  `_candidate`, `_isIdle`) — `_hidden`; `_restartAnswer` — «another call's» при
  `_owner != null`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`, число
тестов на 3×4 больше прежнего.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/lib/src packages/solo/test/debug_reentry_test.dart
git commit -m "refactor: let a solo call own the jobs it claims"
```

### Task 2: очередь притязаний и передача

**Files:**
- Modify: `packages/solo/lib/src/claim.dart`, `job.dart` (`cancelWith`,
  `_drainWaiting`), `solo.dart` (`_claimForClose`, `_stopWork`)
- Test: `packages/solo/test/debug_reentry_test.dart`, группа
  `the claim of a call`

**Interfaces:**
- Consumes: задача 1 целиком.
- Produces:
  - `final class _ClaimRequest(_SoloClaim claim)` в `_Request`.
  - `take` чужой задачи кладёт `_ClaimRequest(this)` в её `_waiting`, запись
    притязания — вид, `force`, `active: true`, `waiting: true`; возвращает
    `false` (задача не его).
  - `_SoloClaim.releasing` — `true` с первой строки `release`.
  - `_SoloJob._askingFor` — притязание, чья просьба идёт сейчас через `end`
    чужой задачи: `cancelWith` кладёт её отмену на место `_ClaimRequest` этого
    притязания, а не в конец.
  - `_drainWaiting` на `_ClaimRequest`: получатель не `releasing`, его запись
    активна, задача проходит правила взятия с его `force` (не кончена,
    не `_ending`, не отменена, без `heldCancel`) — `_owner = получатель`,
    запись становится своей, вид — `order`, если корень в секции (с задачи 4),
    иначе записанный; разбор останавливается, остаток очереди ждёт. Иначе
    запись пропускается.

- [ ] **Step 1: Write the failing test**

`a running job let go of unended ends with the reason of the cancelAll that
waited for it, not of a handler nested in it, in a pool` — находка 3(c) ревью
дизайна. Пул на два места: `r` (ключ `k`) и `r2` (ключ `k2`) на `gate`;
в очереди `q` (ключ `k3`), его `whenFinished` зовёт `r.cancel()`, и `a` (ключ
`k`), его `whenFinished` зовёт `cancelAll(reason: const _AllReason())`
(`final class _AllReason extends CancelReason`, своя в тесте); `ctx.onCancel`
задачи `r2` зовёт `queue.remove(b, force: true)`. Затем
`enqueueJob(b, policy: Policy.restart)`, `b` — `cancellable: false`. `restart`
держит `r`; `cancelAll` встаёт в очередь `r`, снимает `q` (его обработчик
кладёт отмену `r` за записью `cancelAll`), доходит до `r` (своя отмена —
на место записи), отменяет `r2`, обработчик снимает `b`, и `restart` отпускает
`r` не отменив:

```dart
expect(r.outcome, isA<Cancelled>().having(
    (c) => c.reason, 'reason', isA<_AllReason>()));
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

Перепроверка правил взятия при передаче (находка 3(a) ревью дизайна) отдельного
теста не получает: кончившуюся задачу lookup не находит и так, а корень
в секции виден по правилу задачи 4. Она бережёт от записи, которая пережила бы
задачу, и держится чтением в ревью кода.

`clear with force takes over a job that is not cancellable from a call without
it in a $kind` — Review Focus 2: `clear()` метит, обработчик зовёт
`clear(force: true)`; задача `cancellable: false`:

```dart
expect(job.outcome, _manual);
```

`a cancelAll from a child's handler takes nothing below a descendant another
call claimed in a $kind` — Review Focus 1.

`a removal whose key throws after end keeps the cancellation a handler asked in
a pool` — находка 1 ревью дизайна, 4(a) ревью `3b3c66c`: удаление бросает
на `_HookKey`, отмена из обработчика, отложенная за ним, сделана:

```dart
expect(job.outcome, _manual);
```

Тест двух отмен со строки `restart` (`debug_reentry_test.dart`, «two cancels
the enqueue line of a restart makes…», находка 11 ревью `07e8f8f`): раскладка
меняется так, чтобы замена снималась после первой отмены; ожидания те же.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — передачи нет: корень кончается причиной
обработчика, корень остаётся скрытым после `release`. Тест
`removal whose key throws` на коде задачи 1 зелёный, если `end` уже разбирает
очередь, — сторож.

- [ ] **Step 3: Implement передачу**

По Interfaces. `close`: задача, которой он владеет к моменту, когда дошёл
до неё, снимается как своя; чужая — как сейчас, через `_closedUnderClaim`
и ожидание, его отмена — на месте его записи.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: hand a job a solo call lets go of to the call waiting for it"
```

### Task 3: `restart` — поиск корня и раннее отпускание

**Files:**
- Modify: `packages/solo/lib/src/solo.dart` (`_enqueueIn`, строки 1244–1462;
  насос, места `job._ending = true` около 1722, 1752, 1830, 1848)
- Modify: `packages/solo/lib/src/job.dart` (`cancelWith` около строки 381,
  `_drop`, `finished`), `claim.dart`
- Test: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: задачи 1 и 2.
- Produces:
  - `void _SoloJob._decideEnd()` — `_ending = true` и отпускание корня
    `_heldFor`; заменяет все присваивания `_ending = true` в `job.dart`
    и насосе. `_drop` зовёт отпускание первым. `finished` — последней
    страховкой.
  - `void _SoloClaim._letGoOfRoot()` — отпускает один корень (вид `cancel`)
    с разбором его очереди и передачей; потомки остаются; ошибка — `_fail`,
    наружу не идёт. Повторный вызов ничего не делает.
  - `_SoloClaim.rootLetGo` — `true` после `_letGoOfRoot`.

- [ ] **Step 1: Write the failing test**

`a restart whose key throws as it looks up the running job runs no body and
leaves the handle free in a pool` — находки 9 ревью `07e8f8f` и 6 ревью
дизайна, `_HookKey` бросает на поиске держателя:

```dart
expect(() => raw.enqueueJob(b, policy: Policy.restart), throwsA(isA<StateError>()));
expect(ran, isFalse);
expect(raw.queue.length, 1);            // только прежняя задача ключа
expect(raw.enqueueJob(b, policy: Policy.sequential), same(b)); // ручка свободна
```

Тест `a restart whose key throws as it looks up the running job leaves the jobs
of the key it was going to replace visible in a pool`
(`debug_reentry_test.dart` около строки 2447): раскладка хуков `_HookKey`
переносится так, чтобы бросал поиск корня до вставки; комментарий
переписывается; ожидания те же.

`the running job a removed restart lets go of goes to a nested cancelAll,
and a droppable from its handler runs in a $kind` — находка 2 ревью `07e8f8f`:
`R` на `gate`; `A` с `whenFinished` → `cancelAll()`;
`b = make(...) ..whenFinished((_) => d = enqueue(... extra++,
policy: Policy.droppable))`; `enqueueJob(b, policy: Policy.restart)`;
`gate.complete()`, прокрутка:

```dart
expect(identical(d, r), isFalse);
expect(d.outcome, isA<Done>());
expect(extra, 1);
expect(r.outcome, _manual);
```

`the line of the removal of a removed restart finds the running job in a $kind`
— находка 5 ревью `07e8f8f`: `queue.clear()` из `whenFinished` `A`;
`Solo.debug` на строке `remove Job(k: b)` зовёт `lastJobWhere`:

```dart
expect(found, same(r));
```

`a child cancelled from the removal line of the new job waits behind the
cascade of the nested cancelAll in a $kind` — находка 2(a) ревью дизайна:

```dart
expect(child.outcome, _parent);
```

- [ ] **Step 2: Run test to verify it fails**

Run:
`cd packages/solo && dart test test/debug_reentry_test.dart --name "restart"`
Expected: FAIL — тело задачи с бросающим ключом идёт, `d` — это `R`, на строке
`remove` корень скрыт.

- [ ] **Step 3: Implement**

- Поиск корня — до `impl._taken = true`, только для
  `policy == Policy.restart && !isClosed`.
- `_decideEnd` и `_letGoOfRoot` по Interfaces.
- Шаг отмены корня: `!impl.isFinished && !impl._ending`; три случая дизайна —
  корень свой: `end(root, cancel)`; чужой (запись в очереди): `end` кладёт
  отмену на место записи, строка `restart:` говорит «another call's»;
  `rootLetGo`: не отменять.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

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
- Produces: `take`/`takeTree` берут работающий корень в секции `uncancellable`
  (и `cancellable`) видом `order`; `_hidden` — `false` для `order` и для
  `cancel`, корень которого сейчас в секции. Потомок в секции по-прежнему
  не берётся.

- [ ] **Step 1: Write the failing test**

`a running job in an uncancellable section ends with the call's reason,
not the one its handler asked, and stays visible in a $kind` — находка 4 ревью
`07e8f8f`: корень в секции до вызова, `close()`; из `whenFinished` первой
снятой задачи `root.cancel()`; в обработчике `lastJobWhere` находит корень:

```dart
expect(found, same(root));
release.complete();             // секция закрывается
async.flushMicrotasks();
expect(root.outcome, _closed);
```

`a cancellation of the keep rule deferred behind a held one ends an ordered
running job, and the close ends in a $kind` — находка 1 ревью дизайна (тест
первого ревью меток «a cancel the keep rule … the close runs ends it» —
образец):

```dart
expect(root.outcome, _rejected);
expect(closed, isTrue);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — корень кончается `manual`.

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
  первую.

- [ ] **Step 1: Write the failing test**

`an overflow on the first running job still cancels the second after a
cancelAll in a pool` — находка 7 ревью `07e8f8f`: пул, `r1` с деревом глубиной
3000 (решение 11; не переполняется — глубже), `r2` на `gate`:

```dart
expect(() => raw.controller.cancelAll(), throwsA(isA<StackOverflowError>()));
expect(r2.isCancelled, isTrue);
expect(raw.lastJobWhere((_) => true), isNull);
```

`a key that throws as cancelAll clears the queue leaves both running jobs
visible in a pool` — Review Focus 3, X2: `r1`, `r2` работают, в очереди задача
с `_HookKey`, бросающим на удалении; очистка бросает до отмены корней, и корни
остаются работать:

```dart
expect(() => raw.controller.cancelAll(), throwsA(isA<StateError>()));
expect(raw.lastJobWhere((job) => identical(job, r1)), same(r1));
expect(raw.lastJobWhere((job) => identical(job, r2)), same(r2));
```

`the first error of a release comes out, not the last, in a pool` — X1: две
бросающие отложенные отмены, наружу — первая по порядку.

`a close whose cascade overflows on a deep tree still cancels and waits for the
job of the other lane` — Review Focus 4 и находка 7 ревью `07e8f8f`:
`_TwoLanes`, дерево глубиной 3000 в первой линии:

```dart
expect(() => lanes.close(), throwsA(isA<StackOverflowError>()));
expect(other.isCancelled, isTrue);
other.gate.complete();
async.flushMicrotasks();
expect(closed, isTrue);
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/solo && dart test test/debug_reentry_test.dart --name "the
claim of a call"` Expected: FAIL — после переполнения второй корень не отменён,
`close` не кончается. Тест X2 на HEAD зелёный (корни отпускает `finally`) —
сторож против мутации «`release` не в `finally`».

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
- Test: `packages/solo/test/debug_reentry_test.dart`, группа
  `throttle from the enqueue line` или `the claim of a call`

**Interfaces:**
- Consumes: задачи 1–5.
- Produces:
  - `_first` считается только для `throttle(startAtOnce: false)` с ненулевым
    интервалом; иначе `false` без обхода.
  - Накопитель: `_AccumulationGroup? _conditional` — группа, созданная, когда
    все его группы в очереди скрыты; `_first` у неё `false`.
  - `void _Accumulator._hiddenGroupLeft({required bool removed})` — зовут `end`
    и `release` притязания для задачи с группой этого накопителя после её
    разбора; передача другому притязанию не зовёт. `removed` и скрытых групп
    накопителя в очереди не осталось, а `_conditional` в очереди —
    `_armCooldown()`; не `removed` — `_conditional = null` без взвода.
  - Группа `_conditional`, ушедшая из очереди, гасит условие.

- [ ] **Step 1: Write the failing test**

`a group a thrown key lets go of starts once its interval is over,
not one interval later, in a pool` — находка 6 ревью `07e8f8f`:
`throttle(100 мс, startAtOnce: false)`, группа `[1]` отбыла интервал и ждёт
места за работающей задачей; `clear` метит её, обработчик первой снятой задачи
добавляет `2` в накопитель, удаление `[1]` бросает на `_HookKey`. Место
освобождается:

```dart
gate.complete();
async.flushMicrotasks();
expect(started, [[1]]);  // сразу, без лишних 100 мс
```

`a group created while the only queued group is removed waits its interval from
the add in a $kind`: `[1]` ждёт места, `clear` снимает её, обработчик добавляет
`2`:

```dart
async.elapse(const Duration(milliseconds: 99));
expect(started, isEmpty);
async.elapse(const Duration(milliseconds: 1));
expect(started, [[2]]);
```

- [ ] **Step 2: Run test to verify it fails**

Run:
`cd packages/solo && dart test test/debug_reentry_test.dart --name "interval"`
Expected: FAIL — `[1]` стартует на 100 мс позже.

- [ ] **Step 3: Implement** по Interfaces.

- [ ] **Step 4: Run tests and the probe**

Run: `cd packages/solo && dart test` Expected: `All tests passed!`

Зонд производительности находки 13 ревью `07e8f8f`: 5000 пар `adjacent` при
2048 работающих корнях пула, медиана пяти прогонов на HEAD этой задачи
и на `3b3c66c` (копией дерева). Expected: не хуже `3b3c66c`. Числа — в отчёт.

- [ ] **Step 5: Commit**

```bash
git commit -m "fix: arm the first throttle interval once the hidden groups are gone"
```

### Task 7: список изменений, мутации, проверки, записи

**Files:**
- Modify: `packages/solo/CHANGELOG.md`, `docs/ru/solo/CHANGELOG.md`
- Create: `docs/records/2026-12/2026-12-02-solo-call-claims-report.md`
- Modify: `docs/handoff.md`, шапки дизайна и этого плана

- [ ] **Step 1: CHANGELOG и перевод**

Раздел «Видимые перемены» дизайна — четыре пункта под ненапечатанной версией
`solo`; находка 10 ревью `07e8f8f`: обещания о `drain` с `droppable`, о первом
интервале при идущем таймере и о пополнении группы приводятся в согласие
с кодом. Перевод — тем же коммитом.

Run: `python3 tool/check_translations.py` Expected: без расхождений.

- [ ] **Step 2: Мутации**

Каждая — копией файла, не `git checkout`; ловит хотя бы один тест:

| Мутация | Ловит |
|---|---|
| очередь `_waiting` снята: отмена делается сразу | задача 1, подделка `ParentCancelReason` |
| передачи нет: `_ClaimRequest` пропускается | задача 2, корень к `cancelAll` |
| проверка `cause` снята | задача 1, подделка |
| своя отмена в конец очереди, а не на место записи | задача 2, порядок причин |
| `releasing` не ставится | задача 2, `release` без передачи |
| `try` вокруг отмены корня снят | задача 5, второй корень |
| `release` не в `finally` | задача 5, X2 |
| последняя ошибка вместо первой | задача 5, X1 |
| корень отпускается с потомками | задача 3, `child` за каскадом |
| поиск корня после вставки | задача 3, ключ бросает |
| условный первый интервал снят | задача 6 |

Run: `cd packages/solo && dart test test/debug_reentry_test.dart` на каждой
мутации. Expected: красный тест из таблицы.

- [ ] **Step 3: Проверки**

Run из `packages/solo`:
`dart format --output=none --set-exit-if-changed lib test`,
`dart analyze --fatal-infos`, `dart test`; из `packages/solo/example`: то же.
Из корня: `python3 tool/model_check.py trace push`,
`python3 tool/reflow.py --check`, `python3 tool/check_line_width.py`,
`python3 tool/check_dartdoc.py`. Expected: всё зелёное; `trace push` — без
правки модели.

- [ ] **Step 4: Записи**

Отчёт: что сделано по задачам, мутации с итогами, числа зонда, отступления
от плана. Шапки дизайна и плана — «исполнен, коммиты …». Handoff — текущее
состояние. Перезалить новые записи `python3 tool/reflow.py <файл>`.

- [ ] **Step 5: Commit**

```bash
git commit -m "docs: record the claim of a solo call"
```
