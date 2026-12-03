> **Состояние на 2026-12-03:** план написан по слову владельца «дизайн одобряю,
> 3 правь тем же планом». Ревью на Opus прошло: семь находок, все приняты
> и внесены, раздел «Ревью плана на Opus». План исполнен по слову владельца
> «одобряю план, исполняй сам; ревью - codex astra»: коммиты `1f2c412a`,
> `cfb7b362`, `ae387d6d` и `e1265094`, отчёт —
> `2026-12-03-core-refusal-attempts-report.md`. Финальное ревью ветки на Codex
> Astra прошло: 8 находок, все подтверждены, раздел «Ревью ветки на Codex
> Astra» отчёта; правки по слову владельца «правь как рекомендуешь, одним
> проходом» — `06bd5f5e` и `45070ca4`, итоги — в вердиктах. В `main` не влито.
> **Что это:** план правки ядра по дизайну попыток старта — находки 1, 2, 3, 6
> и отметка из 8 финального ревью ветки меток на Codex Astra, четыре задачи.
> **Связанные записи:** `2026-12-03-core-refusal-attempts-design.md`,
> `2026-12-03-core-refusal-marks-report.md`,
> `2026-12-03-core-refusal-marks-plan.md`.

# Попытки старта в ядре — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** группа узнаёт свой отказ по попытке старта на контексте, телу выдан
только тот отказ, что ядро или группа выпустили, ошибка `notifyError`
не выбрасывает группу, а ветви, которые стартует остаток старого домена, группа
останавливает и ждёт.

**Architecture:** отметка `JobBase._refusedWith` уходит; на `JobContextBase`
две ячейки попытки, их ставит и возвращает одна процедура группы `_attempt`,
а `startChild` забирает при входе. `_refuseChild` для старта группы пишет отказ
в попытку и не выдаёт его; группа выдаёт отказ сама, когда выпускает его.
Регистрация ветви — общий метод `_admit`, его зовут основной цикл
и `_startTheRest`.

**Tech Stack:** Dart, `package:test`, `fake_async`.

**Spec:** `docs/records/2026-12/2026-12-03-core-refusal-attempts-design.md` —
разделы «Устройство» (A', B', D', E), «Что меняется для пользователя», «Тесты»
(1–25 и изменённый существующий), «Мутации» (M1–M26), «Границы».

## Global Constraints

- Код по-английски, включая комментарии; правила `docs/conventions.md` и скилла
  `dart`.
- Публичный API ядра не меняется: ячейки и методы приватные, сигнатуры
  `childRefusal`, `startChild` и `runAll` прежние. Набор `async_job` зелёный
  без правки ожиданий, кроме одного существующего теста, который задача 1
  меняет по дизайну.
- Набор `solo` зелёный без правки, +3025: `solo` не переопределяет
  `notifyError` и `pendingCancel` контекста, его `startChild` зовёт `super`.
- Оверрайды уже ведут `solo`, его пример, генератор сверки и остальных на ядро
  из дерева; версии и границы не меняются.
- Перед каждым коммитом кода в `packages/async_job` и `packages/solo`:
  `dart format --output=none --set-exit-if-changed lib test`,
  `dart analyze --fatal-infos`, `dart test`; в `model/solo/trace` — то же,
  и `python3 tool/model_check.py trace push` из корня. Красный `trace push` —
  остановиться и идти к владельцу.
- Каждый новый тест сначала гоняется на коде до правки своей задачи. Шаг 2
  называет причину красного; тест, зелёный до правки, назван с мутацией,
  которую он держит.
- Тесты — в `packages/async_job/test/extending_test.dart`, в конце группы
  `childRefusal`, на `HookedJob` и `HookedContext` этого файла; помощники
  `freshDoom()` и `expectTurnedAway(child, doom)` там уже есть. Каждый тест —
  `fakeAsync`, внутри `runZonedGuarded`, ошибки зоны в список, `async.elapse`
  сутки, а тесту без таймеров хватает `async.flushMicrotasks()`; утверждения —
  после выхода из зоны.
- Ни один тест не трогает `Job.debug` без
  `addTearDown(() => Job.debug = null)`.
- dartdoc: абзац не длиннее 10 строк, член — 30 (`tool/check_dartdoc.py`);
  правка dartdoc — ещё `dart doc --dry-run` в `packages/async_job`.
- Документы: ширина 79, `python3 tool/reflow.py`; перевод — в том же коммите,
  сверка `python3 tool/check_translations.py`, изменённые абзацы перевода —
  через линтер `humanizer--ru` (только `ERROR`).

## Review Focus

1. Обрыв стека внутри `_attempt`: `finally` возвращает ячейки и на дне стека,
   группа кончается через `_concludeTorn`. Держит весь `start_depth_test.dart`
   без правки.
2. Домен, который ничего не переопределяет, и `solo` во всех трёх очередях:
   исходы и строки прежние. Держат полные наборы обоих пакетов.
3. Остаток старого домена после D': `runAll`, который бросал синхронно, теперь
   отдаёт ошибку через future, если хоть одна ветвь остатка стартовала. Тело,
   которое не ждёт future, получит ошибку в зоне, если не погасит его. Держит
   тест 22 (`await`) и весь набор; исполнитель ищет в наборе `runAll` старого
   домена без `await` и пишет в отчёт, что нашёл.
4. Вложенные группы глубиной N: ячейки попытки сохраняются в кадре `_attempt`,
   а не в списке, память не растёт. Теста нет: глубину держит
   `start_depth_test.dart`.

---

### Task 1: попытка старта на контексте (A') и выданный отказ (B')

**Files:**
- Modify: `packages/async_job/lib/src/job_base.dart` (поле `_refusedWith` и его
  dartdoc уходят)
- Modify: `packages/async_job/lib/src/job_context.dart` (ячейки попытки,
  `_turnAway`, `startChild`, `_refuseChild`, `_startAdopted`, комментарий
  в ветке `runAll` под отказом)
- Modify: `packages/async_job/lib/src/run_all.dart` (`_ownRefusal`, `_attempt`,
  основной цикл `run`, `_startTheRest`, выдача в `run`)
- Test: `packages/async_job/test/extending_test.dart`

**Interfaces:**
- Produces на `JobContextBase`: `Job<Object?>? _attemptChild;`
  и `Cancelled? _attemptRefusal;` с одним dartdoc на обе (что это, кто
  забирает, зачем сохраняются вокруг старта).
- Produces: `Cancelled _refuseChild(JobBase<Object?> child, Cancelled pending,
  {required bool ofGroup})`
  и `void _startAdopted<T>(JobBase<T> child, {required bool ofGroup})`.
- Produces в `_RunAllGroup<T>`: `Cancelled? _ownRefusal;`
  и `(Object, StackTrace, Cancelled?)? _attempt(Job<T> child)` — `null`, если
  ветвь стартовала, иначе ошибка, трасса и `_ctx._attemptRefusal` этого старта.
- Produces для задач 2 и 3: крючки тестового домена — у `HookedJob`
  `bool adoptOnce = false` (второй `adoptedBy` бросает
  `StateError('$this adopted twice')`, как в `solo`), `Object? finishError`
  (`finish` бросает его после `super.finish`); у `HookedContext`
  `bool Function(Job<Object?> child)? startHook` (зовётся первым
  в переопределённом `startChild`; `true` — старт забран, `super` не зовётся);
  класс `SelfStartingJob extends HookedJob<void>` с полями `HookedContext? ctx`
  и `Object? nested` — его `adoptedBy` после `super` один раз стартует ту же
  ручку через `ctx.start(this)` и ловит ошибку в `nested`.

- [ ] **Step 1: Write the failing tests.** Крючки по Interfaces, затем тесты;
  номер — номер теста дизайна, сценарий — там же. `a` — `freshDoom()`.

  1. `a start of the refused branch from the code its refusal runs does not
     hide the refusal from the group` — `second` с `adoptOnce: true`,
     `Job.debug` на первой строке `cancel … before start` зовёт
     `rootCtx.start(second)` и ловит ошибку в `nested`:

     ```dart
     expect(nested, isA<StateError>());
     expect(error, same(a));
     expectTurnedAway(second, a);
     expectTurnedAway(tail, a);
     expect(root.outcome, isA<Done<void>>());
     expect(zone, isEmpty);
     ```

  2. `a refusal another context gives a branch is not the refusal of the group`
     — контекст `inner` другой задачи всегда отвечает `a`; тело той задачи ждёт
     `hold.future`, а `hold.complete()` стоит после утверждений, иначе
     `inner.runAll` бросит `StateError` о кончившемся теле; `startHook` для
     `first` зовёт `inner.runAll([first]).ignore()` и отвечает `true`, отказ
     `a` выходит из старта внешней группы: `error` — `same(a)`,
     `expectTurnedAway(first, a)`, `tail.isRunning || tail.isFinished` —
     `false`, корень `Done`, зона пуста.
  3. `a refusal whose child fails to end is not given to the body` — домен
     отвечает `a`, `child` с `finishError: StateError(…)`; тело ловит ошибку
     `ctx.start(child)` и бросает `ParentCancelReason.cause` ребёнка: `error` —
     `StateError`, `expectTurnedAway(child, a)`, исход корня `Cancelled`
     и `isNot(same(a))`, зона пуста.
  4. `a group turned away at once that throws another error does not give the
     body its refusal` — домен отвечает `a` до вызова, `startHook` бросает
     `ArgumentError` на второй ручке; тело бросает причину первой: `error` —
     `ArgumentError`, первая отвёрнута `a`, исход корня `Cancelled`
     и `isNot(same(a))`.
  5. `a group refused midway that throws another error does not give the body
     its refusal` — первая ветвь включает ответ `a`, вторая отвёрнута им,
     `startHook` бросает `ArgumentError` на третьей; утверждения как в 4.
  7. `a start of the refused branch from the code its refusal runs gives the
     body that refusal as a start does` — `Job.debug` о второй ветви стартует
     её `rootCtx.start` и ловит `a` в `nested`, `startHook` бросает
     `ArgumentError` на хвосте, тело бросает `nested`: `nested` — `same(a)`,
     `error` — `ArgumentError`, исход корня — `same(a)`.
  9. `a refusal the domain gives another child while it answers for a branch is
     not the refusal of the branch` — `refusal` для второй ветви стартует
     `other`, отвечая на вложенное чтение `b`, ловит его в `nested` и отвечает
     `a`; тело бросает `nested`: `nested` — `same(b)`, `error` — `same(a)`,
     `other` отвёрнут `b`, `tail` — `a`, исход корня — `same(b)`.
  10. `a body that lets out the refusal of a group refused midway ends the job
      with it` — `second` отвёрнута `a`, исход корня — `same(a)`.
  11. `a body that lets out a refusal of the rest an old domain started ends
      the job with it` — правило старого домена (`rule` + `legacyPending`
      отвечают одной отменой контекста) отказывает второй ветви, ядро
      отказывает третьей `a`: третья отвёрнута `a`, исход корня — `same(a)`.
  12. `another cancellation out of a refused start is not the refusal of the
      group, and the rest is turned away by the refusal` — второй ветви
      с `finishError: c` (`c` — другая `freshDoom()`) отказано `a`: `error` —
      `same(c)`, `second` и `tail` отвёрнуты `a`, корень `Done`.
  13. `a group the code of a refused branch runs puts back the attempt of the
      outer group` — `Job.debug` о второй ветви зовёт
      `rootCtx.runAll([other])`, которой ядро тоже отказывает `a` — на старте
      `other`, а не в момент вызова: флаг `skipOnce`, взведённый строкой, гасит
      первое чтение `refusal` ответом `null`. `nested` — `same(a)`, `other`,
      `second`, `tail` отвёрнуты `a`, корень `Done`.
  14. и 15. — цикл `for (final atOnce in [false, true])`:
      `a start of a handle the group turns away,
      from the code its refusal runs, gives the body that refusal as a start
      does (${atOnce ? 'at once' : 'midway'})` — `Job.debug` о ручке, которую
      группа отворачивает, стартует её снова и ловит `a`, `startHook` бросает
      `ArgumentError` на следующей: `nested` — `same(a)`, `error` —
      `ArgumentError`, ручка отвёрнута `a`, исход корня — `same(a)`.
  16. `a start of the handle of the attempt from the answer of the domain is a
      start of its own` — `refusal` для второй ветви стартует её саму, ловит
      `b` и отвечает `a`: `nested` — `same(b)`, `error` — `same(a)`, `tail`
      отвёрнут `a`, исход корня — `same(b)`.
  17. `a group the code of a refused branch runs and that starts its branch
      puts back the refusal of the outer attempt` — тест 13, но вложенная
      группа стартует `other`: `other` — `Done`, `error` — `same(a)`, `tail`
      отвёрнут `a`, корень `Done`.
  18. `a body that lets out the refusal of a group refused at its only branch
      after the rule ends the job with it` — `only` отвёрнута `a`, исход
      корня — `same(a)`.
  19. `a refusal of the rest an old domain started that is the very
      cancellation of the context is given` — тест 11, но ядро отказывает
      третьей той же `d`, что бросило правило: третья отвёрнута `d`, исход
      корня — `same(d)`.
  20. `a start of another handle the context makes before the start of a group
      is a start of its own` — `startHook` перед `super` для второй ветви
      стартует `other` того же контекста; пока стоит флаг `hooking`, `refusal`
      отвечает `null`, иначе `other` отказали бы `a`: `other` — `Done`,
      `error` — `same(a)`, `second` и `tail` отвёрнуты `a`, исход корня —
      `same(a)`.
  21. `a group the code of a refused branch runs that turns its rest away by
      another refusal puts back the attempt of the outer group` — тест 13,
      но вложенную группу ядро отказывает `b` — тоже на старте её ветви, через
      `skipOnce`, — и отворачивает им `more`: `nested` — `same(b)`, `other`
      и `more` — `b`, `error` — `same(a)`, `second` и `tail` — `a`, исход
      корня — `same(a)`.
  23. `a group the code of a refused branch runs whose first start throws
      another error does not take the refusal of the outer attempt` — тест 13
      со `skipOnce`, но вложенная группа — `rootCtx.runAll([other, more])`,
      и `startHook` бросает `ArgumentError` на `other`: `nested` —
      `ArgumentError`, `more.isRunning || more.isFinished` — `false`, `error` —
      `same(a)`, `second` и `tail` отвёрнуты `a`, корень `Done`.
  24. `a body that lets out the first of two refusals the rest of an old domain
      gets ends the job with the first` — тест 11 с четвёртой ветвью;
      `refusal`, когда у ядра своего ответа нет, а правило уже сработало,
      на каждое чтение отдаёт новый `freshDoom()` и копит их в `refusals`:
      `refusals` — два, третья ветвь отвёрнута первым, четвёртая — последним,
      исход корня — `same(refusals.first)`.
  25. `a start of the handle of the attempt from the adoption by its engine is
      a start of its own` — вторая ветвь — `SelfStartingJob`, `refusal` после
      первой ветви на каждое чтение отдаёт новый `freshDoom()`; тело ловит
      ошибку группы и бросает `self.nested! as Cancelled`: `refusals` — два,
      `self.nested` — `same(refusals.first)`, `error` — `same(refusals.last)`,
      хвост отвёрнут последним, исход корня — `same(refusals.first)`.

  И существующий тест `a branch refused while its engine fails to end it leaves
  the group with the error of the engine` переименовать
  в `… engine and the rest turned away` и заменить
  `expect(tail.isFinished, isFalse)` на `expectTurnedAway(tail, a)`.

- [ ] **Step 2: Run to verify it fails.** `cd packages/async_job && dart test
  test/extending_test.dart -n childRefusal`. На HEAD красные 1, 2, 3, 4, 5, 12
  и изменённый существующий: 1 — хвост без исхода; 2 — хвост отвёрнут; 3, 4,
  5 — исход корня `same(a)`; 12 и существующий — хвост без исхода. Зелёные
  до правки и что держат: 7 и 14–16 — M8, 9 — M26, 10 и 18 — M10, 11 и 19 — M11
  и M15, 13 — M1, 17 — M1 и M2, 20 — M9, 21 — M1 и M16, 23 — M23, 24 — M24,
  25 — M25 и M26.

- [ ] **Step 3: Implement A'.**
  - `_refusedWith`, его dartdoc и сброс в `startChild` уходят.
  - `startChild` сразу после `child as JobBase<T>;`:
    `final ofGroup = identical(child, _attemptChild);`
    `if (ofGroup) { _attemptChild = null; }` с комментарием: забирается при
    входе, до всякого кода домена, — старт из этого кода не старт группы.
    `ofGroup` идёт в оба вызова `_refuseChild` и в `_startAdopted`.
  - `_turnAway` сохраняет `(_attemptChild, _attemptRefusal)` рядом с парой
    `_turningAway`, ставит `_attemptChild = child` и возвращает обе
    в `finally`; в dartdoc — строка: это старт группы, свой отказ группа выдаёт
    сама.
  - `_attempt` читает ячейки в два `final`, ставит `child` и `null`, зовёт
    `_ctx.startChild` под `try`, на `catch` возвращает
    `(error, stackTrace, _ctx._attemptRefusal)`, в `finally` возвращает ячейки.
  - Основной цикл: `try`/`catch` вокруг `startChild` заменяет
    `if (_attempt(child) case (final error, final stackTrace, final refused))`.
    Внутри после `_refusal = …`: при `refused != null` —
    `_ownRefusal = refused`, если `identical(error, refused)`,
    и `_turnAwayTheRest(index + 1, refused)` всегда; иначе, как было,
    `_isPendingOfContext(error)` → `_startTheRest(index + 1)`. Комментарий над
    этим — по попытке, а не по ответу домена, и почему остаток отворачивается
    при любой ошибке.
  - `_startTheRest` идёт через `_attempt`; после подмены `_refusal`:
    `_ownRefusal = refused`, если `refused != null && identical(error,
    refused) && identical(error, _refusal?.$1)`, с комментарием: и сама отмена
    контекста.

- [ ] **Step 4: Implement B'.**
  - `_refuseChild`: `if (ofGroup) _attemptRefusal = pending;`, затем
    `_owner._cancelChild(child, pending)`, затем
    `if (!ofGroup) _owner._giveRefusal(pending)`; dartdoc — оба случая и почему
    после `_cancelChild`.
  - В `run()` первым делом внутри `if (_refusal case final refusal?)`:
    `if (_ownRefusal case final own? when identical(refusal.$1,
    own)) _ctx._owner._giveRefusal(own);` с комментарием: выдаётся отсюда,
    броском или падением.
  - В ветке `runAll` под отказом комментарий над `_giveRefusal(pending)`:
    выдаёт здесь, потому что отворачивание ветвей не выдаёт.

- [ ] **Step 5: Run** — `dart test` в `packages/async_job` (+1994),
  `packages/solo` (+3025), `model/solo/trace`; `dart analyze --fatal-infos`,
  `dart format`; из корня `python3 tool/model_check.py trace push`. Всё
  зелёное.

- [ ] **Step 6: Commit** —
  `fix: tell the refusal of a group by the attempt of its start in the core`.

### Task 2: ответ «нет» не зависит от `notifyError` (E)

**Files:**
- Modify: `packages/async_job/lib/src/run_all.dart` (`_isPendingOfContext`)
- Test: `packages/async_job/test/extending_test.dart`

**Interfaces:**
- Consumes: `HookedJob`/`HookedContext` задачи 1.
- Produces: у `HookedJob` поле `Object? reportError` (не `final`: тест взводит
  его по ходу) и переопределённый `notifyError`, который бросает его, если оно
  есть, и иначе зовёт `super`.

- [ ] **Step 1: Write the failing tests.**

  6. `an engine whose notifyError throws does not leave a branch at the
     barrier` — `legacyPending` бросает `StateError('legacy getter')`, когда
     `stopped`; правило для `second` ставит `stopped`,
     `root.reportError = StateError('report failed')` и бросает
     `StateError('admission')`; тело зовёт
     `ctx.runAll([first, second]).ignore()` под `try`, ставит `returned`, ждёт
     `first.done`:

     ```dart
     expect(returned, isTrue);
     expect(error, isNull);
     expect((first.outcome! as Cancelled).reason, isA<SiblingCancelReason>());
     expect((second.outcome! as Failed).error, isA<StateError>());
     expect(root.outcome, isA<Done<void>>());
     expect(zone, [
       isA<StateError>().having((e) => e.message, 'message', 'report failed'),
     ]);
     ```

  8. `a stack that runs out in the report of the engine throws the group out of
     its start` — то же, но `reportError` — `StackOverflowError()`, тело ловит
     синхронный бросок в `error`: `error` — `StackOverflowError`, `first` —
     `Cancelled`, корень `Done`, зона пуста.

- [ ] **Step 2: Run to verify it fails.** На коде задачи 1: 6 красный —
  `returned` `false`, первая ветвь без исхода у барьера. 8 зелёный до правки:
  держит M7.

- [ ] **Step 3: Implement.** В `_isPendingOfContext` вызов
  `_ctx._owner.notifyError(thrown, stackTrace)` — под своим `try`;
  `on Object catch (error, trace)`, в нём
  `if (error is StackOverflowError) rethrow;`
  и `_ctx._owner._toZone(error, trace)`. Комментарий: ответ «нет» при любом
  исходе отчёта, иначе бросающий движок выбросил бы группу из старта раньше,
  чем она остановит ветви.

- [ ] **Step 4: Run** — как шаг 5 задачи 1; `async_job` +1996.

- [ ] **Step 5: Commit** —
  `fix: answer no for an old domain whatever its report of the error does`.

### Task 3: остаток старого домена — ветви группы (D')

**Files:**
- Modify: `packages/async_job/lib/src/run_all.dart` (`_admit`, основной цикл,
  `_startTheRest` и его dartdoc)
- Test: `packages/async_job/test/extending_test.dart`

**Interfaces:**
- Consumes: `_attempt` задачи 1.
- Produces в `_RunAllGroup<T>`: `void _admit(Job<T> child)` — приведение
  к `JobBase<T>`, `_GroupBranch` в `_branches`, `_hold` для ветви, которая
  не кончилась, и `_hear`; dartdoc одной фразой: ручка, только что стартовавшая
  через контекст, становится ветвью — в списке, у барьеров, услышана.

- [ ] **Step 1: Write the failing test.**

  22. `a handle an old domain lets in after its rule refused a branch is a
      branch the group stops and waits for` — `d = freshDoom()`; тело `first`
      ставит `stopped = d` и ждёт
      `c.abandonable(() => Completer<void>().future)`; `second` пуста; тело
      `tail` ставит `ran` и ждёт так же; `rule` бросает `stopped`, если он
      есть; `legacyPending` отдаёт `stopped` и гасит его; тело ловит
      `await ctx.runAll([first, second, tail])`:

      ```dart
      expect(error, same(d));
      expect(first.outcome, isA<Cancelled>());
      expect(ran, isTrue);
      expect(tail.outcome, isA<Cancelled>());
      expect(root.outcome, isA<Done<void>>());
      expect(zone, isEmpty);
      ```

- [ ] **Step 2: Run to verify it fails.** На коде задачи 2: `tail.outcome` —
  `null`, корень без исхода.

- [ ] **Step 3: Implement.** Блок регистрации основного цикла — от комментария
  `// Always so: \`startChild\` refuses a handle …` до `_hear(branch);` —
  переносится в `_admit` с теми же комментариями, кроме двух слов о месте:
  «wherever this loop is cut short» → «wherever the start of the group is cut
  short», «The early word is not, and it is read off the branch below.» → «The
  early word is not, and it is read off the branch by `run`, once every start
  is over.» Цикл зовёт `_admit(child);`. В `_startTheRest`
  к `if (_attempt(child) case …)` добавляется `else { _admit(child); }`.
  Dartdoc `_startTheRest` получает абзац: ручка, которую домен впустил — его
  ответ мог снять то самое условие, по которому правило отказывало, — ветвь как
  любая другая: группа, уже падая, просит её остановиться и ждёт её, прежде чем
  бросить.

- [ ] **Step 4: Run** — как шаг 5 задачи 1; `async_job` +1997.

- [ ] **Step 5: Commit** — `fix: make the handles the rest of an old domain
  starts branches of the group`.

### Task 4: список изменений, мутации, записи

**Files:**
- Modify: `packages/async_job/CHANGELOG.md`, `docs/ru/async_job/CHANGELOG.md`
- Create: `docs/records/2026-12/2026-12-03-core-refusal-attempts-report.md`
- Modify: `docs/records/2026-12/2026-12-03-core-refusal-marks-report.md`
  (вердикты находок 1, 2, 3, 6 и 8 раздела «Ревью ветки на Codex Astra»), шапки
  дизайна и плана, `docs/handoff.md`

- [ ] **Step 1: CHANGELOG.** В пункте `JobContextBase.childRefusal` раздела
  `## Unreleased`: «whatever the code of a branch turned away does to the
  answer» → «whatever the code of a branch turned away does to the answer or to
  its handle»; после последней фразы — «A group stops a branch it starts that
  way and waits for it, as for any other, before it throws.» Перевод: «что бы
  ни сделал с ответом код отказанной ветки» → «что бы ни сделал с ответом или
  с её ручкой код отказанной ветки»; в конец — «Ветку, запущенную так, группа
  останавливает и ждёт, как любую другую, прежде чем бросить.» dartdoc
  `childRefusal` не меняется: этих фраз в нём нет.

- [ ] **Step 2: Мутации** — в отдельной отсоединённой копии на коммите задачи
  3, каждая на полном наборе ядра, откат копией файла, с таймаутом и потолком
  памяти (`mutation-runs-need-a-timeout`). Список и ожидаемые ловцы — раздел
  «Мутации» дизайна: M1–M18 и M20–M26 обязаны покраснеть своими тестами, M19 —
  пройти (эквивалентна). Выжившая — тест в задачу, чей код она меняет,
  отдельным коммитом `test:`.

- [ ] **Step 3: Запись** `2026-12-03-core-refusal-attempts-report.md`: что
  сделано по задачам, коммиты, отступления от плана, таблица мутаций (мутация,
  первый красный тест), находку пункта 3 Review Focus. В отчёте меток — «Итог:»
  в конец вердиктов находок 1, 2, 3, 6 и 8 раздела «Ревью ветки на Codex
  Astra»; шапки дизайна, плана и отчёта меток; `docs/handoff.md`.

- [ ] **Step 4: Проверки** — `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `python3 tool/check_links.py`,
  `python3 tool/check_translations.py`, `python3 tool/check_dartdoc.py`,
  `dart doc --dry-run` в `packages/async_job`; полный прогон раздела «Проверки»
  `AGENTS.md` по `async_job`, его примеру, `solo`, его примеру, обоим пакетам
  линтов, `flutter_solo` и генератору сверки, и `trace push`.

- [ ] **Step 5: Commit** — `docs: record the attempts of a start in the core`
  (CHANGELOG — отдельным `docs:` до записей, если шаг 1 идёт раньше мутаций).

## Ревью плана на Opus

Независимое ревью на Opus 2026-12-03 по плану и прототипу. Ревьюер гонял полный
набор ядра на HEAD, на HEAD с тестами прототипа, на коде задач 1 и 2
и на прототипе, набор `solo` на библиотеке прототипа, мутации M1, M8, M19
и свои, и три зонда. Ожидания плана по красным тестам и счётчикам он подтвердил
своими прогонами. Находки ниже — по его отчёту, строки прогонов — его.

### 1. Important (тесты) — три мутации правки не ловит ни один тест плана

`_attempt` пишет `_attemptChild = child`, но не гасит `_attemptRefusal`: тогда
группа, которую запустил код отказанной ветви и чей первый старт бросил чужую
ошибку, видит отказ внешней попытки как свой и отворачивает им свой остаток
(M23). В `_startTheRest` из условия выпало `identical(error, _refusal?.$1)`:
если ядро отказывает двум ручкам остатка разными экземплярами, `_ownRefusal`
перезаписывается вторым, и первый, который группа бросает, не выдан (M24).
Забор попытки в `startChild` стоит после `adoptedBy`: старт той же ручки
из `adoptedBy` движка забирает попытку группы, и выданным оказывается не тот
экземпляр (M25) — это путь пункта 1 Review Focus, для которого план теста
не писал.

```text
M23 exit 0 ['00:16 +1994: All tests passed!'] red 0
M24 exit 0 ['00:16 +1994: All tests passed!'] red 0
M25 exit 0 ['00:16 +1994: All tests passed!'] red 0
прототип: PROBE M23 nested=Invalid argument(s): foreign more=false/false null
M23:      PROBE M23 nested=Invalid argument(s): foreign more=false/true Cancelled(parent)
прототип: PROBE M24 refusals=2 sameFirst=true  sameLast=false
M24:      PROBE M24 refusals=2 sameFirst=false sameLast=false
прототип: PROBE M25 ... sameNested=true
M25:      PROBE M25 ... sameNested=false
```

Предложение: три теста по зондам в задачу 1, M23–M25 — в таблицу мутаций.

Вердикт: принято, подтверждено своим прогоном: под каждой из M23–M25 полный
набор прототипа `+1994: All tests passed!`, зонды на прототипе зелёные. Итог:
тесты 23–25 добавлены в задачу 1, класс `SelfStartingJob` — в её Interfaces,
мутации M23–M25 — в дизайн; пункт Review Focus о старте из `adoptedBy` снят,
его держит тест 25. В прототипе набор +1997, каждая из M23–M25 ловится ровно
своим тестом.

### 2. Minor — тесты 13 и 21 не говорят, где вложенной группе отказано

В прототипе первое чтение `refusal` после строки `Job.debug` отвечает `null`
(`skipOnce`), и вложенная группа идёт через `_attempt`. Текст плана читается
как отказ в момент вызова; такой тест тоже проходит, но идёт через `_turnAway`
и M1 не ловит. В таблице у M1 не хватает теста 21.

```text
NONE exit 0 ['00:08 +1994: All tests passed!']
M1   exit 1 ['00:08 +1992 -2']  -> красные только 17 и 21, тест 13 зелёный
```

Вердикт: принято. Итог: тесты 13 и 21 называют `skipOnce` и отказ на старте
ветви; строка M1 в дизайне — «13, 17, 21».

### 3. Minor — в тестах 2 и 20 не записаны нужные решения

Тест 2: задача, которой принадлежит `inner`, должна быть жива на момент
старта — в прототипе её тело ждёт `hold.future`, `hold.complete()` стоит после
утверждений; иначе `inner.runAll` бросит «has ended its body». Тест 20:
`refusal` должен отвечать `null`, пока `startHook` стартует `other` (флаг
`hooking`), иначе `other` будет отказан `a`.

Вердикт: принято. Итог: оба решения дописаны в описания тестов 2 и 20.

### 4. Minor — после переноса в `_admit` два комментария врут

В `_admit` остаются «wherever this loop is cut short» и «The early word is not,
and it is read off the branch below.»: метод зовут два цикла, а ранняя весть
читается в `run()`.

Вердикт: принято. Итог: задача 3, шаг 3, называет обе новые фразы.

### 5. Minor — тест 9 назван без мутации

План требует называть мутацию, которую держит тест, зелёный до правки, а тест 9
держит «выдачу отказа старту из ответа домена»; в таблице дизайна его нет.

Вердикт: принято. Итог: названа M26 — `_refuseChild` не выдаёт отказ старту
не группы. Своим прогоном она ловится девятью тестами: 7, 9, 14, 15, 16, 25
и тремя существующими. M26 — в дизайне, шаг 2 задачи 1 называет её у теста 9.

### 6. Minor — в CHANGELOG два места стоит уточнить

«does to the answer or to the handle» можно прочесть как любую ручку группы,
а обещание держится только для ручки отказанной ветви: точнее «or to its
handle». Фраза о ветвях остатка не говорит, что ошибка приходит, только когда
ветвь кончилась.

Вердикт: принято. Итог: задача 4, шаг 1: «or to its handle» и «…waits for it,
as for any other, before it throws», в переводе — «с её ручкой» и «…прежде чем
бросить». dartdoc `childRefusal` не меняется, как и предлагал ревьюер.

### 7. Minor — косметика

Тест 6: лишний пробел в «`ctx.runAll([first, second]) .ignore()`». Тесты 3 и 4
в прототипе кончаются `flushMicrotasks`, а Global Constraints требуют `elapse`
сутки.

Вердикт: принято. Итог: пробел убран; Global Constraints разрешают
`flushMicrotasks` тесту без таймеров.

