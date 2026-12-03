> **Состояние на 2026-12-03:** план написан по слову владельца «одобряю дизайн,
> пиши план». Независимое ревью на Opus с прототипом и черновиками всех тестов
> нашло 7 находок (4 Important), все приняты и внесены тем же коммитом, что
> и запись ревью; одна правка — в дизайн (где отпускается набор). Одобрен
> и исполнен по слову владельца «одобряю план, исполняй сам; ревью - codex
> astra»: коммиты `7c3aee15`, `68431adc`, `0539a472`, `18d1cba7`, отчёт
> `2026-12-03-core-refusal-marks-report.md`. Финальное ревью ветки на Codex
> Astra прошло: 10 находок, все подтверждены, ни одна не исправлена — ждут
> слова владельца; раздел «Ревью ветки на Codex Astra» отчёта. В `main`
> не влито.
> **Что это:** план правки ядра по дизайну отметок отказа — находки 1–6
> повторного ревью охвата на Codex Astra, четыре задачи.
> **Связанные записи:** `2026-12-03-core-refusal-marks-design.md`,
> `2026-12-02-solo-call-claims-report.md`,
> `2026-12-02-solo-call-claims-reach-plan.md`,
> `2026-12-03-core-refusal-marks-report.md`.

# Отметки отказа в ядре — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** ядро узнаёт отказ ребёнку по своей памяти о нём, а не по общей ячейке
и не по новому ответу `childRefusal`, и находки 1–6 повторного ревью охвата
больше не воспроизводятся.

**Architecture:** отказ отмечается на ребёнке (`JobBase._refusedWith`)
и в наборе отказов, выданных телу задачи (`JobBase._refusalsGiven`); группа
сверяется с отметкой ветви, конец тела — с набором. Отмену старого домена
группа узнаёт по `pendingCancel` контекста, как до хука. После ответа
`childRefusal` за правилом ядро смотрит и принятую отмену задачи.

**Tech Stack:** Dart, `package:test`, `fake_async`.

**Spec:** `docs/records/2026-12/2026-12-03-core-refusal-marks-design.md` —
разделы «Устройство» (A–D), «Что меняется для пользователя», «Тесты» (1–14),
«Мутации», «Границы» и «Ревью на Opus».

## Global Constraints

- Код по-английски, включая комментарии; правила `docs/conventions.md` и скилла
  `dart`.
- Публичный API ядра не меняется: новые поля и методы приватные, сигнатура
  `childRefusal` прежняя. Поведение домена, который ничего не переопределяет,
  не меняется — набор `async_job` зелёный без правки ожиданий, кроме сторожей
  `start_depth_test.dart`, которые задача 1 переводит на `pendingCancel`.
- Оверрайды уже ведут `solo`, его пример, генератор сверки и остальных на ядро
  из дерева; версии и границы не меняются.
- Перед каждым коммитом кода в `packages/async_job` и `packages/solo`:
  `dart format --output=none --set-exit-if-changed lib test`,
  `dart analyze --fatal-infos`, `dart test`; в `model/solo/trace` — то же,
  и `python3 tool/model_check.py trace push` из корня. Красный `trace push` —
  остановиться и идти к владельцу.
- Каждый новый тест сначала гоняется на коде до правки своей задачи. Шаг 2
  называет причину красного; тест, зелёный и до правки, назван в отчёте
  с мутацией, которую он держит.
- Тесты ядра — в `packages/async_job/test/extending_test.dart`, в группе
  `childRefusal`; тест `solo` — во всех трёх видах очереди (`_kinds`
  в `packages/solo/test/debug_reentry_test.dart`), в группе
  `the claim of a call and the code a refusal runs`, рядом с двойником без
  секции «a running job whose body lets out the refusal of its child ends with
  the cancellation of the call».
- dartdoc: абзац не длиннее 10 строк, член — 30 (`tool/check_dartdoc.py`);
  правка dartdoc — ещё `dart doc --dry-run` в `packages/async_job`.
- Документы: ширина 79, `python3 tool/reflow.py`; перевод — в том же коммите,
  сверка `python3 tool/check_translations.py`, изменённые абзацы перевода —
  через линтер `humanizer--ru` (только `ERROR`).

## Review Focus

1. Второй проход оборванного старта: `ownCancellation` с `ctx == null`
   и непустым набором. Сейчас `_isRefusal` там отвечает «нет»; сверка с набором
   от `ctx` не зависит и может ответить «да». Ожидание: задача кончается
   тем же, что и сейчас; держит весь `start_depth_test.dart`, а исполнитель
   читает путь и пишет в отчёт, что нашёл.
2. Закреплённый отказ группы (`_turnAway`) идёт через `_refuseChild`, значит
   пишет отметку и пополняет набор. Пополнение здесь избыточно: отказ, который
   группа раздаёт остатку, уже выдан — отметкой ветви через `_refuseChild` или
   `_giveRefusal` перед `throw pending` в `runAll`. Тест его не держит, и это
   не дыра.
3. Домен, который ничего не переопределяет: отметка и набор не видны, исходы
   и строки прежние. Держит весь набор `async_job` без правки ожиданий.
4. `solo` во всех трёх очередях: весь набор `solo` без правки ожиданий, кроме
   нового теста находки 3.
5. Долгоживущая задача, чей домен меняет ответ много раз: набор растёт по числу
   разных отказов, пока идёт тело, и отпускается в конце тела (шаг 4 задачи 2).
   Ручка, которую держат после конца, отказов не держит. Теста нет: удержание
   снаружи не видно.

---

### Task 1: группа — отметка на ребёнке (A) и отмена старого домена (D)

**Files:**
- Modify: `packages/async_job/lib/src/job_base.dart` (поле `_refusedWith`),
  `packages/async_job/lib/src/job_context.dart` (`_lastRefusal`, `startChild`,
  `_refuseChild`), `packages/async_job/lib/src/run_all.dart` (`catch` в `run`,
  `_turnAwayTheRest`, новые `_isPendingOfContext` и `_startTheRest`)
- Modify: `packages/async_job/test/support/probe_job.dart`
  (`NoStackForGroupContext`)
- Test: `packages/async_job/test/extending_test.dart`

**Interfaces:**
- Produces: `Cancelled? _refusedWith` на `JobBase`; `startChild` ставит его
  в `null` сразу после `child as JobBase<T>;` (до приведения у `Job<T>` этого
  поля нет, а проверки перед ним бросают не `Cancelled`); `_refuseChild` пишет
  `child._refusedWith = pending` до `_owner._cancelChild`.
- Produces: в `_RunAllGroup` — `bool _isPendingOfContext(Object error)`
  и `void _startTheRest(int from)`.
- Produces для задач 2 и 3: тестовый домен в `extending_test.dart` —
  `HookedJob<T> extends JobBase<T> implements ChildJob<T>` (конструктор
  `HookedJob(body, {super.observer})`, `launch()`)
  и `HookedContext extends JobContextBase` с крючками
  `Cancelled? Function(Cancelled? Function() readSuper)? refusal`
  (переопределение `childRefusal`: без крючка — `super.childRefusal`,
  с крючком — его ответ; `super` читает только сам крючок через `readSuper`,
  потому что умолчание читает виртуальный `JobBase.pendingCancel`, а тест 13
  должен его не трогать), `void Function(JobBase<Object?> child)? rule`
  (зовётся первым в `beforeChildStart`), `Cancelled? Function()? legacyPending`
  (`pendingCancel => super.pendingCancel ?? legacyPending?.call()`)
  и `void fall(Cancelled c) => cancelOwnJob(c)`. Счётчик чтений `refusal` тест
  держит сам. Это отступление от дизайна («`DoomedJob` и `OldDomainJob`
  расширяются»): одна пара с крючками вместо двух расширенных, сценарии те же.

- [ ] **Step 1: Write the failing tests.** Домен `HookedJob`/`HookedContext`
  по Interfaces, затем тесты; номер — номер теста дизайна. Каждый тест —
  `fakeAsync`, внутри `runZonedGuarded`, ошибки зоны в список; утверждения —
  после выхода из зоны (`assertions-outside-the-guarded-zone`).

  1. `a rule that throws a refusal from an earlier start fails its branch and
     leaves the rest` — домен отвечает `a`, `ctx.start(early)` бросает `a`,
     тело сохраняет его; домен отвечает `null`; правило бросает сохранённый `a`
     для `first`; `await ctx.runAll([first, tail])`:

     ```dart
     expect(error, same(a));
     expect((first.outcome! as Failed).error, same(a));
     expect(tailFinishedAtReturn, isFalse);
     expect(retryThrew, isFalse); // ctx.start(tail) after the group
     ```

  2. `a child the code of a refused branch starts does not hide the refusal of
     the branch` — правило `second` ставит ответ `a`; наблюдатель конца
     `second` (`JobObserver.onFinish`) ставит ответ `b` и зовёт
     `ctx.start(extra)`; `runAll([first, second, tail])`: `error` и причина
     `ParentCancelReason` у `second` и `tail` — `same(a)`, `nested` —
     `same(b)`, `tail.isFinished` — `true`.
  3. `a refusal that throws on the read after the rule ends the group and its
     branches` — правило `second` взводит `refusal`, который бросает
     `StateError('read N')`; тело ловит синхронный бросок, если он есть, и ждёт
     `first.done`; `async.elapse(const Duration(days: 1))`: `runAll` не бросил
     синхронно; future группы — `StateError('read 1')`; `second` —
     `Failed(read 1)`; `first` кончилась `Cancelled`; корень — `Done`; чтений
     `refusal` после взвода — одно.
  8. `an old domain gets the outcome of every branch back as before the hook` —
     `legacyPending` отвечает `const Cancelled('legacy')`, когда `stopped`;
     правило бросает её же, когда `stopped`; тело `first` ставит `stopped`;
     `await ctx.runAll([first, second, tail])`, `elapse` сутки: `first` —
     `Cancelled` с `SiblingCancelReason` (как до хука: тело кончилось, ветвь
     стоит у барьера группы), `second` и `tail` — `Failed` с ошибкой
     `same(legacy)`, группа бросает `same(legacy)`, корень — `Done`.
  11. `an old domain whose pendingCancel throws as the group asks leaves the
      group with its own error` — правило `second` бросает `RuleBroken`
      и взводит `legacyPending`, который бросает `StateError('legacy getter')`;
      наблюдатель корня — `EngineAnswer` (`extending_test.dart`): отвечает
      за всё, что не отвечено, и пишет в `answered`; тело ждёт `first.done`:
      группа бросает `RuleBroken`, `first` кончилась, корень — `Done`, зона
      пуста, `answered` — `[StateError('legacy getter')]`.
  12. `a handle whose earlier start failed to end is not taken for refused` —
      `HardToEndJob hard` (`test/support/probe_job.dart`); домен отвечает `a`,
      `ctx.start(hard)` бросает `StateError('engine failed to finish')`,
      `hard.isFinished` — `false`; домен отвечает `null`; правило бросает `a`
      для `hard`; `await ctx.runAll([hard, tail])`: группа бросает `same(a)`,
      `hard` — `Failed(a)`, `tail.isFinished` на возврате — `false`,
      `ctx.start(tail)` после группы не бросает.
  14. `a branch refused while its engine fails to end it leaves the group with
      the error of the engine` — правило `hard` ставит ответ `a`;
      `runAll([hard, tail])`: группа бросает `StateError` с текстом
      `engine failed to finish`, `tail.isFinished` — `false`, зона пуста.

- [ ] **Step 2: Run to verify it fails.** `cd packages/async_job && dart test
  test/extending_test.dart -n childRefusal`. Ожидание на HEAD (строки зондов
  дизайна): 1 — хвост `Cancelled(parent)`, повтор отказан; 2 — `tail`
  не кончен; 3 — синхронный бросок `read 2`, корень не кончен; 8 — `tail`
  не кончен; 11 — `answered` пуст: группа не спрашивает `pendingCancel`
  контекста; 12 — хвост отказан. 14 зелёный до правки: держит мутацию «группа
  узнаёт отказ по `!= null`». 11 после правки держит мутации
  «`_isPendingOfContext` выпускает ошибку» и «глотает её молча».

- [ ] **Step 3: Implement A.** Поле и запись по Interfaces; `_lastRefusal`
  с его dartdoc удаляется. В `catch` группы:

  ```dart
  if (child is JobBase<T> && identical(error, child._refusedWith)) {
    _turnAwayTheRest(index + 1, error as Cancelled);
  } else if (_isPendingOfContext(error)) {
    _startTheRest(index + 1);
  }
  ```

  Комментарий над ним — почему по отметке, а не по ответу домена: ответ — код
  домена, он бросает и меняется, а отметка — о той попытке, которой отказали.

- [ ] **Step 4: Implement D.** `_isPendingOfContext(error)`:
  `identical(error, _ctx.pendingCancel)` под `try`; `on Object catch (e, s)`,
  в нём `if (e is StackOverflowError) rethrow;` (`on StackOverflowError` роняет
  `avoid_catching_errors`), иное — `_ctx._owner.notifyError(e, s)` и `false`.
  `_startTheRest(from)` — тело `_turnAwayTheRest` до хука (`a1a8d743`):
  `pending` — ошибка группы, остаток по одному обычным `_ctx.startChild` под
  своим `try`, ошибка группы подменяется первой ошибкой, которая не `pending`.

- [ ] **Step 5: Сторожа.** `NoStackForGroupContext` переопределяет
  `pendingCancel` вместо `childRefusal` (`super.pendingCancel` при снятом
  флаге); dartdoc класса и поля говорит «the next read of [pendingCancel]»
  и больше не говорит, что группа спрашивает это перед каждым стартом.
  `dart test test/start_depth_test.dart` — зелёный; с временно убранным
  `else if` из шага 3 оба сторожа («a group cut short while it formed stops its
  branches with the body», «a branch at a barrier of a group cut short is let
  go with the body») краснеют — вернуть копией файла, не `git checkout`.

- [ ] **Step 6: Run** — `dart test` в `packages/async_job`, `packages/solo`,
  `model/solo/trace`; `dart analyze --fatal-infos`, `dart format`; из корня
  `python3 tool/model_check.py trace push`. Всё зелёное.

- [ ] **Step 7: Commit** —
  `fix: tell the refusal of a branch by a mark on the branch in the core`.

### Task 2: конец тела — отказы, выданные задаче (B)

**Files:**
- Modify: `packages/async_job/lib/src/job_base.dart` (`_refusalsGiven`,
  `ownCancellation`, `_isRefusal`),
  `packages/async_job/lib/src/job_context.dart` (`_refuseChild`, ветка `runAll`
  под отказом)
- Test: `packages/async_job/test/extending_test.dart`,
  `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: `HookedJob`/`HookedContext` задачи 1.
- Produces: `Set<Cancelled>? _refusalsGiven` на `JobBase` (`Set.identity()`,
  заводится при первом отказе) и `void _giveRefusal(Cancelled refusal)` там же;
  его зовут `_refuseChild` и `runAll` под отказом перед `throw pending`.

- [ ] **Step 1: Write the failing tests.**

  4. `a cancellation the body throws on its own ends the job with its own trace
     even when the domain answers it` — домен всегда отвечает `a`, тело
     `throw a`, детей нет:

     ```dart
     expect(root.outcome, isA<Cancelled>());
     expect(root.outcome, isNot(same(a)));
     expect((root.outcome! as Cancelled).stackTrace, isNotNull);
     expect(refusalReads, 0);
     ```

  5. `the end of the body does not ask the domain,
     and whenCancelled hears the outcome` — домен отвечает `super ?? a`; после
     броска `start` тело взводит `refusal`, который на следующем чтении зовёт
     `ctx.fall(b)`, и выпускает `a`: `whenCancelled` слышит `same(a)`, исход —
     `same(a)`.
  6. `a job whose pendingCancel throws is not asked when its body throws` —
     `HookedJob` с переопределённым `JobBase.pendingCancel`, который считает
     чтения и бросает `StateError('legacy getter')`; тело
     `throw const Cancelled('own')`: чтений 0, зона пуста.
  9. `an empty group turned away gives the job its refusal` — домен отвечает
     `doom`; тело зовёт `ctx.runAll(<ChildJob<int>>[])` и выпускает брошенное,
     без `fall`: исход — `same(doom)`.
  10. `a body that lets out the first of two refusals ends with the first` —
      домен отвечает `a`, `ctx.start(c1)` бросает `a`; домен отвечает `b`,
      `ctx.start(c2)` бросает `b`; тело `throw a`: исход — `same(a)`.

  И в `debug_reentry_test.dart`, группа
  `the claim of a call and the code a refusal runs`, по виду очереди: `a body
  that lets out the refusal of a child whose end opens a section of the root
  ends with it` — сценарий находки 3 с секцией: `whenFinished` отказанного
  ребёнка зовёт `rootCtx.uncancellable(() => hold.future)`, корень после
  возврата из ожидания зовёт `ctx.start(child)` и выпускает отказ, вызов
  `cancelAll` берёт корень:

  ```dart
  expect(root.outcome, same(thrown));
  expect(
    (root.outcome! as Cancelled).stackTrace.toString().split('\n').first,
    contains('SoloController.cancelAll'),
  );
  ```

- [ ] **Step 2: Run to verify it fails.** На HEAD: 4 — исход `same(a)` без
  трассы броска; 5 — слышит `b`; 6 — чтение и ошибка в зоне; 10 — новый
  экземпляр; `solo` — `same=false`, трасса `JobContextBase.startChild`. 9
  зелёный до правки: держит мутацию «пустая группа не пополняет набор».

- [ ] **Step 3: Implement** `_giveRefusal` и его два вызова;
  в `ownCancellation` после `_pendingCancel`:

  ```dart
  if (_refusalsGiven?.contains(cancelled) ?? false) {
    return selfCancelled = cancelled;
  }
  ```

  `_isRefusal` удаляется, как и комментарий о том, что домен «обещал» отмену;
  новый — тело выпустило отказ, который ядро ему выдало, и задача кончается им,
  что бы домен ни отвечал теперь.

- [ ] **Step 4: Отпустить набор.** `_refusalsGiven = null` в `_execute` сразу
  после разбора исхода тела: единственный читатель — `ownCancellation`, а после
  `bodyEnded` отказ выдать нельзя (`_checkCanRun` бросает `StateError`).
  Не в `finish`: движок может кончить задачу руками раньше, чем кончится тело,
  и разбор тела остался бы без набора. Комментарий — почему здесь. Теста нет:
  удержание снаружи не видно; исполнитель читает путь и пишет в отчёт, что
  других читателей нет.

- [ ] **Step 5: Run** — как шаг 6 задачи 1.

- [ ] **Step 6: Commit** —
  `fix: end a body by the refusal the core gave it, not by asking the domain`.

### Task 3: принятая отмена после второго чтения (C)

**Files:**
- Modify: `packages/async_job/lib/src/job_context.dart` (`_startAdopted`)
- Test: `packages/async_job/test/extending_test.dart`

**Interfaces:**
- Consumes: `HookedJob`/`HookedContext` задачи 1; тест 6 задачи 2 даёт образец
  задачи с бросающим `JobBase.pendingCancel`.

- [ ] **Step 1: Write the failing tests.**

  7. `a cancellation the domain accepts while it answers after the rule turns
     the child away` — правило взводит `refusal`, который на следующем чтении
     зовёт `ctx.fall(b)` и отвечает `null`; тело ловит ошибку
     `ctx.start(child)`: ошибка — `same(b)`, тело ребёнка не начиналось,
     ребёнок — `Cancelled` с причиной `ParentCancelReason`, `cause` —
     `same(b)`.
  13. `the second read does not ask a pendingCancel the job overrides` —
      `refusal` всегда отвечает `null`, не зовя `readSuper`, задача —
      с бросающим `JobBase.pendingCancel` из теста 6; `ctx.start(child)`
      не бросает, чтений 0, зона пуста.

- [ ] **Step 2: Run to verify it fails.** На HEAD: 7 — тело ребёнка начиналось,
  корень ждёт его. 13 зелёный до правки: держит мутацию «C читает виртуальный
  `_owner.pendingCancel`».

- [ ] **Step 3: Implement** —
  `markedWhileAsking = childRefusal ?? _owner._pendingCancel;` и строка
  комментария: домен мог принять отмену, пока отвечал.

- [ ] **Step 4: Run** — как шаг 6 задачи 1.

- [ ] **Step 5: Commit** —
  `fix: turn a child away by a cancellation the job accepted while asked`.

### Task 4: dartdoc, список изменений, мутации, записи

**Files:**
- Modify: `packages/async_job/lib/src/job_context.dart` (dartdoc
  `childRefusal`), `packages/async_job/CHANGELOG.md`,
  `docs/ru/async_job/CHANGELOG.md`
- Create: `docs/records/2026-12/2026-12-03-core-refusal-marks-report.md`
- Modify: `docs/records/2026-12/2026-12-02-solo-call-claims-report.md`
  (вердикты находок 1–6 повторного ревью), шапки дизайна и плана,
  `docs/handoff.md`

- [ ] **Step 1: dartdoc `childRefusal`.** Первый абзац после резюме уже в 10
  строк, поэтому фраза «A body that throws the answer out ends the job with
  it.» из него уходит. Второй абзац после «a group asks it once for all its
  branches.» получает: «The core does not ask it again once a branch is
  refused, nor when the body ends: a body that throws out a refusal it was
  given ends the job with that very instance, whatever the answer is by then.»
  Последний абзац: домен, переопределивший `pendingCancel`, «starts its
  children, and its groups go on past such a cancellation, as they did».
  Сразу — `python3 tool/check_dartdoc.py`.

- [ ] **Step 2: CHANGELOG.** В пункте `childRefusal` раздела `## Unreleased`:
  «A body that throws the refusal out ends the job with that very instance.» →
  «A body that throws out a refusal it was given ends the job with that very
  instance, whatever the answer is by then: the core asks the member neither
  when the body ends nor once a branch of a group is refused.»; последняя
  фраза — «…starts its children and goes on past such a cancellation in a group
  as before…». Перевод — тем же коммитом.

- [ ] **Step 3: Мутации** — в отдельной отсоединённой копии на HEAD, каждая
  на полном наборе ядра (и `solo` для B), откат копией файла, с таймаутом
  и потолком памяти (`mutation-runs-need-a-timeout`). Список — раздел «Мутации»
  дизайна; каждая обязана покраснеть хотя бы одним тестом. Выжившая — тест в ту
  задачу, чей код она меняет, отдельным коммитом `test:`.

- [ ] **Step 4: Запись** `2026-12-03-core-refusal-marks-report.md`: что сделано
  по задачам, коммиты, отступления от плана, таблица мутаций (мутация, первый
  красный тест), находки Review Focus 1 и 5. В отчёте охвата — «Итог:» в конец
  вердиктов находок 1–6 повторного ревью; шапки дизайна, плана и отчёта охвата;
  `docs/handoff.md`.

- [ ] **Step 5: Проверки** — `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `python3 tool/check_translations.py`,
  `python3 tool/check_dartdoc.py`, `dart doc --dry-run` в `packages/async_job`;
  полный прогон раздела «Проверки» `AGENTS.md` по `async_job`, его примеру,
  `solo`, его примеру, обоим пакетам линтов, `flutter_solo` и генератору
  сверки, и `trace push`.

- [ ] **Step 6: Commit** — `docs: record the refusal marks of the core`
  (dartdoc и CHANGELOG — отдельным `docs:` до записей, если шаги 1–2 идут
  раньше мутаций).

## Ревью плана на Opus

Независимое ревью плана на `a1431a1d`, Opus, своя отсоединённая копия дерева.
Ревьюер написал все 14 тестов плана черновиком по Interfaces и прогнал их
на HEAD: красные 1–8 и 10–13, зелёные 9 и 14, как обещают шаги 2; причины
красного совпадают с шагами 2, а 13 красный только из-за находки 2. Потом
собрал прототип по задачам: после задачи 1 зелёные 1, 2, 3, 11, 12 и 14, полный
набор ядра `+1960 -7` (красные — только черновики задач 2–3 и тест 8 по находке
1), сторожа `start_depth_test.dart` зелёные и краснеют оба, если убрать
`else if (_isPendingOfContext…)`; после задач 1–2 зелёные 4, 5, 6, 9 и 10,
`solo` `+3022`; тест `solo` на HEAD во всех трёх очередях
`same=false … top=#0 JobContextBase.startChild`, на прототипе
`same=true outcome=Cancelled(all) top=#0 SoloController.cancelAll`; после задач
1–3 зелёный 7, ядро `+1965 -2` (тесты 8 и 13 по находкам 1–2), `solo` `+3025`,
`model/solo/trace` `+45`. Мутации `c-virtual`, `mark-not-null`, пропуск сброса
отметки и `_isPendingOfContext`, глотающий `StackOverflowError`, ловятся
названными тестами. Review Focus 1 он проверил чтением: второй проход
оборванного старта бросает `Failed`, а не выданный отказ, и сверка с набором
там отвечает «нет», как сейчас. Не проверял: `trace push`,
`dart doc --dry-run`, полный прогон мутаций, перевод CHANGELOG. Копия
возвращена к `a1431a1d`, `git status` пуст.

### 1. Important — в тесте 8 неверно ожидание «`first` — `Done`»

**Где:** задача 1, шаг 1, тест 8.

Ветвь `first` кончается `Cancelled(sibling)`, а не `Done`: ошибка правила
`second` роняет группу, и `_beginFailing` просит остановиться каждую ветвь,
которая ещё не кончилась. Тело `first` кончилось ещё в старте, но задача стоит
у барьера группы. Так же было и до хука. Тест в нынешнем виде красный и после
задач 1–3.

**Доказательство — прогон.** На HEAD: `T8 error=Cancelled(body: legacy)
first=Cancelled(sibling) second=Failed(Cancelled(body: legacy)) tail=null
root=Done(null)`; на прототипе A–D `T8 … first=Cancelled(sibling) …
tail=Failed(Cancelled(body: legacy)) root=Done(null)` и падение на `Expected:
<Instance of 'Done<Object?>'> Actual: Cancelled:<Cancelled(sibling)>`.

Вердикт: принято. Своим чтением: `_beginFailing` (`run_all.dart:374`)
пропускает только источник, остановленные и кончившиеся ветви, остальным
`cancelWith` с `SiblingCancelReason`. Итог: в тесте 8 `first` — `Cancelled`
с `SiblingCancelReason`.

### 2. Important — крючок `refusal(fromSuper)` в Interfaces не позволяет написать тест 13

**Где:** задача 1, Interfaces, `HookedContext.refusal`; задача 3, тест 13 и её
шаг 2.

Крючок получает готовое `fromSuper`, значит переопределение прочтёт
`super.childRefusal` до крючка, а умолчание читает виртуальный
`JobBase.pendingCancel` — тот самый бросающий геттер. Тест 13 с таким доменом
красный и до правки, и после C. Нужно ленивое чтение `super`, например
`Cancelled? Function(Cancelled? Function() readSuper)`.

**Доказательство — прогон.** Домен по Interfaces, HEAD и прототип:
`T13 thrown=Bad state: legacy getter reads=1`. С ленивым `super`: на HEAD
и на прототипе `T13 thrown=null reads=0 zone=[]`; с мутацией `c-virtual` —
`T13 thrown=Bad state: legacy getter reads=1`.

Вердикт: принято. Своим чтением Interfaces: аргумент `fromSuper` вычисляется
до вызова крючка. Итог: крючок
`Cancelled? Function(Cancelled? Function() readSuper)? refusal`, тест 13
не зовёт `readSuper`.

### 3. Important — текст dartdoc из задачи 4, шаг 1, не проходит `check_dartdoc.py`

**Где:** задача 4, шаг 1; `job_context.dart:579–588`.

Первый абзац после резюме `childRefusal` уже в 10 строк; замена фразы на текст
плана даёт 11 при пределе 10.

**Доказательство — прогон.** `packages/async_job/lib/src/job_context.dart:576:
JobContextBase.childRefusal: a paragraph of 11 lines, over 10`.

Вердикт: принято. Своим чтением: абзац от «The core asks it in [startChild]»
до «A body that throws the answer out ends the job with it.» — десять строк.
Итог: фраза уходит из первого абзаца во второй, к «The core does not ask it
again…»; шаг зовёт `check_dartdoc.py` сразу.

### 4. Important — Review Focus 5: набор по коду плана не отпускается никогда

**Где:** Review Focus 5, задача 2.

Ни один шаг не обнуляет `_refusalsGiven`, а ручку ядро держит нарочно и при
`finish` отпускает граф (`job_base.dart:1579–1589`). В тесте 10 ручка корня
держала бы отказ `b`, хотя кончилась `a`; причина отмены может нести данные
пользователя. Обещание дизайна «Набор отпускается вместе с концом задачи»
ложно. Предложение: `_refusalsGiven = null` в `_execute` сразу после разбора
исхода тела — единственный читатель `ownCancellation`, а после `bodyEnded`
отказ выдать нельзя; не в `finish`, потому что движок может кончить задачу
руками раньше конца тела. `_refusedWith` не трогать: отметка и так достижима
из исхода ребёнка.

**Проверено чтением.**

Вердикт: принято. Своим чтением: `finish` отпускает `_parent`, `_hold`
и `_bodyOutcome` с комментарием «Let go of the graph», а `_checkCanRun` бросает
`StateError`, когда `bodyEnded`. Итог: шаг 4 задачи 2 отпускает набор
в `_execute` после разбора исхода тела; Review Focus 5 переписан; в дизайне
«отпускается в конце тела» вместо «вместе с концом задачи».

### 5. Minor — сброс отметки «первой строкой, до `_checkCanRun`» не компилируется

**Где:** задача 1, Interfaces.

До `child as JobBase<T>` у `child` тип `Job<T>`:
`The setter '_refusedWith' isn't defined for the type 'Job<T>'`. Сразу после
приведения сброс работает так же: проверки до него бросают не `Cancelled`.
И в шаге 4 `on StackOverflowError { rethrow; }` роняет `--fatal-infos`
на `avoid_catching_errors`; нужно `on Object catch (e, s)`
и `if (e is StackOverflowError) rethrow;`.

**Проверено прогоном** (`dart analyze`).

Вердикт: принято; совпадает с находкой 4 ревью дизайна о типе `child`. Итог:
сброс сразу после `child as JobBase<T>;`, в шаге 4 — `on Object catch`
с `rethrow` по типу.

### 6. Minor — Review Focus 2: названные тесты не проходят через `_turnAway`

**Где:** Review Focus 2.

Тест «a body that lets the refusal out ends with that very refusal» и тест 10
зовут `ctx.start`, без группы. Отказ, который группа раздаёт остатку, уже
выдан — отметкой ветви через `_refuseChild` или `_giveRefusal` перед
`throw pending`; пополнение из `_turnAway` избыточно, и ни один тест его
не держит.

**Проверено чтением.**

Вердикт: принято. Итог: Review Focus 2 говорит, что пополнение избыточно и тест
его не держит.

### 7. Minor — solo-тест встанет удобнее в соседнюю группу

**Где:** Global Constraints и задача 2, шаг 1.

Двойник без секции — «a running job whose body lets out the refusal of its
child ends with the cancellation of the call» (`debug_reentry_test.dart:4938`)
в группе `the claim of a call and the code a refusal runs` (строка 4801). Новый
сценарий — тоже код, который запускает отказ.

**Проверено чтением.**

Вердикт: принято. Своим чтением: группа на строке 4801, двойник на 4938. Итог:
тест `solo` — в этой группе, рядом с двойником.
