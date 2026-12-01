> **Состояние на 2026-12-02:** план написан, ждёт ревью и одобрения
> владельца. Кода нет.
> **Что это:** план правки насоса `solo` — четыре места, где строка
> `Solo.debug` стоит посреди вызова раньше, чем вызов доделал то, что
> вложенный из строки вызов читает.
> **Связанные записи:** `2026-12-01-solo-model-call-windows-design.md`
> (раздел «Сначала код», ревью дизайна, находки 1 и 9).

# Порядок строк `Solo.debug` внутри вызовов — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** вызов API, сделанный колбэком `Solo.debug` из строки посреди другого
вызова, застаёт контроллер в согласованном состоянии: `keepLatest` из строки
`enqueue` оставляет у ключа последнюю задачу, отменяющий `close()` из строк
`close: draining` и `close: the drain gives way` отменяет один раз, запись
состояния из строки `state:` слушатели слышат в том порядке, в каком её принял
контроллер.

**Architecture:** четыре перестановки в `packages/solo/lib/src/solo.dart`,
каждая — строка `_debug` или чтение состояния на другое место внутри одного
метода. Текст строк и их порядок без вложенных вызовов не меняются. Тесты —
новый файл `packages/solo/test/debug_reentry_test.dart`, по сценарию на место
у `Solo`, у линии и у пула.

**Tech Stack:** Dart, `package:test`, `fake_async`.

**Spec:** `docs/records/2026-12/2026-12-01-solo-model-call-windows-design.md`,
разделы «Две дыры, найденные чтением», «Сначала код» и «Ревью дизайна» (находки
1, 9 и 12). Решение владельца 2026-12-02: «бери 1 и 2, emit не трогай» —
находка 11 не правится, решение 177 `docs/settled.md`.

## Global Constraints

- Код по-английски, включая комментарии; правила `docs/conventions.md` и скилла
  `dart`.
- Текст строк `Solo.debug` не меняется, порядок строк без вложенных вызовов
  тоже: существующие тесты на строки остаются зелёными без правки.
- Перед каждым коммитом кода из `packages/solo`: `dart format lib test` без
  изменений, `dart analyze --fatal-infos` без замечаний, `dart test` зелёный.
- Коммиты — Conventional Commits по-английски, последняя строка
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Каждый коммит зелёный: тест и правка — одним коммитом.
- Модель (`model/solo/*.tla`) и генератор сверки в этом плане не меняются.

## Review Focus

1. Вложенный вызов, который кончает внешнюю задачу, — `keepLatest` с `outer`
   `cancellable: false`: у ключа остаются обе, `outer` и `inner`, и обе доходят
   до `Done`. Тест в задаче 1.
2. `restart` вместо `keepLatest` с обеих сторон: тот же исход. Тест в задаче 1.
3. Отменяющий `close()` из строки `close: draining` при задаче, которая уже
   идёт: идущая получает `Cancelled(closed)`, а не доходит до `Done`. Тест
   в задаче 2.
4. `close()` из строки `close: the drain gives way`: строка одна, `closed`
   один. Тест в задаче 2.
5. Внешняя запись — `emit` задачи, а не `externalSetState`: вложенная запись
   из её строки `state:` слышна в том же порядке. Тест в задаче 3.

---

### Task 1: `keepLatest` и `restart` из строки `enqueue`

**Files:**
- Create: `packages/solo/test/debug_reentry_test.dart`
- Modify: `packages/solo/lib/src/solo.dart` (`_enqueueIn`, ветка
  `if (policy == Policy.keepLatest || policy == Policy.restart)`)

**Interfaces:**
- Produces (в тестовом файле, для задач 2 и 3):
  - `final class _Solo extends Solo<int> with OpenSolo<int>` — `Solo`
    с открытыми `enqueue` и `externalSetState` (`OpenSolo`
    из `test/support/test_solo.dart`), начальное состояние `0`.
  - `final class _Lanes extends SoloLanes<int>` — объявляет в конструкторе
    линию `q` или пул `q` на два места.
  - `typedef _Enqueue = SoloJob<void> Function(String name, {Policy policy,
    bool cancellable, Future<void> Function()? body});` — ставит задачу ключа
    `k` с `describe: () => name`; `body` по умолчанию — `() async {}`.
  - `(SoloController<int>, _Enqueue) _target(String kind)` — `kind` один
    из `'Solo'`, `'lane'`, `'pool'`.
  - `List<String> _lines(void Function(FakeAsync async,
    List<String> lines) body)` — гоняет `body` в `fakeAsync`, сам ставит
    и снимает `Solo.debug`, если `body` его не поставил, и возвращает строки;
    `tearDown` файла снимает `Solo.debug` в любом случае.

- [ ] **Step 1: Write the failing tests**

В группе `'keepLatest from the enqueue line'`, для каждого `kind`
из `['Solo', 'lane', 'pool']` и каждой `policy`
из `[Policy.keepLatest, Policy.restart]`:

```dart
test('a $policy queued from the enqueue line of a $policy of its key '
    'stays in a $kind', () {
  fakeAsync((async) {
    final (controller, enqueue) = _target(kind);
    var nested = false;
    late SoloJob<void> inner;
    Solo.debug = (line) {
      if (nested || !line.contains('enqueue') || !line.contains('outer')) {
        return;
      }
      nested = true;
      inner = enqueue('inner', policy: policy);
    };
    final old = enqueue('old');
    final outer = enqueue('outer', policy: policy);
    Solo.debug = null;
    expect(old.outcome, _replaced);
    expect(outer.outcome, _replaced);
    expect(inner.isFinished, isFalse);
    async.flushMicrotasks();
    expect(inner.outcome, isA<Done<void>>());
  });
});
```

`_replaced` — исход `Cancelled` с `ReplacedCancelReason`, как
в `test/pool_test.dart`. Там же, для каждого `kind` и `policy`, второй тест
`'... does not take a not cancellable $policy of its key out in a $kind'`:
`outer` поставлен с `cancellable: false`; ожидания — `old.outcome` `_replaced`,
`outer.isFinished` и `inner.isFinished` ложь сразу после вызова, после
`async.flushMicrotasks()` (и `flushTimers`, если `outer` идёт) обе с исходом
`Done`.

- [ ] **Step 2: Run them to verify they fail**

Run: `dart test test/debug_reentry_test.dart` из `packages/solo`. Expected:
FAIL у всех тестов группы: `inner` снят (`Cancelled(replaced)`), у второго
теста — `inner.isFinished` правда.

- [ ] **Step 3: Collect the jobs of the key before the `enqueue` line**

В `_enqueueIn` список, который сейчас строится внутри вызова
`queue._clear([...])`, — держатель окна правил того же ключа и задачи
`queue._keyed(impl.key!)`, кроме `impl`, — собирается в локальную `replaced`
сразу после `queue._insert(impl, first: first)`, до блока `_debug`, и только
при `keepLatest` или `restart`; `_clear` берёт её. Комментарий «Only the jobs
of the key are asked… The held job first» переезжает к сбору, и рядом одна
фраза: список собирается до строки, чтобы задача, поставленная из строки,
осталась последней своего ключа. Остальное ветки — ответ `restart`, пул —
не трогать.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `dart test test/debug_reentry_test.dart`, затем весь `dart test`
из `packages/solo`. Expected: PASS; весь набор зелёный.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/lib/src/solo.dart packages/solo/test/debug_reentry_test.dart
git commit -m "fix: keep a job queued from the enqueue line of its key in solo"
```

### Task 2: `close()` из строк закрытия с осушением

**Files:**
- Modify: `packages/solo/lib/src/solo.dart` (`close`)
- Modify: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: `_target`, `_Enqueue`, `_lines` из задачи 1.

- [ ] **Step 1: Write the failing tests**

Группа `'close from the drain lines'`, для каждого `kind`:

1. `'a cancelling close from the line close: draining cancels the work of a
   $kind'`. Ставятся `a` с телом, которое ждёт `Completer`, и `b`;
   `async.flushMicrotasks()` (`a` идёт); колбэк на строке, равной
   `'close: draining'`, один раз зовёт `controller.close()`; затем
   `controller.close(mode: SoloCloseMode.drain)`, `async.flushTimers()`.
   Ожидания: `a.outcome` и `b.outcome` — `Cancelled` с `ClosedCancelReason`;
   `controller.isDraining` ложь; `lines.where((l) => l.startsWith('close'))`
   равно `['close: draining', 'close: the drain gives way', 'closed']`.
2. `'a cancelling close from the line the drain gives way says it once in a
   $kind'`. Так же, но колбэк один раз зовёт `controller.close()` на строке
   `'close: the drain gives way'`, а сама отмена — `controller.close()` после
   `close(mode: SoloCloseMode.drain)`. Ожидания: те же строки, что в тесте 1,
   ровно по одной.

Строки `close…` у линии и пула идут без префикса ядра: их говорит контроллер,
а не ядро.

- [ ] **Step 2: Run them to verify they fail**

Run: `dart test test/debug_reentry_test.dart -N 'close from the drain lines'`.
Expected: FAIL. Тест 1: `a` и `b` с исходом `Done`, строки
`['close: draining', 'closed']`. Тест 2: строка `close: the drain gives way`
дважды.

- [ ] **Step 3: Set the flag before its line**

В `close`: в ветке `SoloCloseMode.drain` строка `_draining = true;` встаёт
до `_debug(() => 'close: draining');`, в ветке «drain gives way»
`_draining = false;` — до `_debug(() => 'close: the drain gives way');`.
К каждой — комментарий одной фразой: флаг ставится до строки, потому что колбэк
строки может позвать `close` снова и должен застать новое состояние.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `dart test test/debug_reentry_test.dart`, затем весь `dart test`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/lib/src/solo.dart packages/solo/test/debug_reentry_test.dart
git commit -m "fix: let a cancelling close from the drain lines of solo cancel once"
```

### Task 3: запись состояния из строки `state:`

**Files:**
- Modify: `packages/solo/lib/src/solo.dart` (`_setState`)
- Modify: `packages/solo/test/debug_reentry_test.dart`

**Interfaces:**
- Consumes: `_Solo`, `_lines` из задачи 1.

- [ ] **Step 1: Write the failing tests**

Группа `'state from the state line'`; запись идёт через контроллер, поэтому
тесты только у `_Solo`.

1. `'a state set from the state line of another change is heard first'`:
   `controller.addChangeListener((p, c) => heard.add('$p->$c'))`; колбэк
   на строке `'state: 1'` один раз зовёт `controller.externalSetState(2)`;
   затем `controller.externalSetState(1)`. Ожидания: `heard` равно
   `['0->2', '2->1']`, `controller.currentState` равно `1`.
2. `'a state set from the line of a state a job emitted is heard first'`:
   то же, но внешняя запись — `ctx.emit(1)` в теле задачи, поставленной
   `controller.enqueue`, после `async.flushMicrotasks()`; вложенная —
   `controller.externalSetState(2)` из строки `state: 1`. Ожидания те же.

- [ ] **Step 2: Run them to verify they fail**

Run: `dart test test/debug_reentry_test.dart -N 'state from the state line'`.
Expected: FAIL: `heard` равно `['1->2', '0->1']`.

- [ ] **Step 3: Say the line before the state moves**

В `_setState` `_debug(() => 'state: $next');` встаёт после `assert`
и до `final previous = _state;`. Комментарий одной фразой: строка идёт
до записи, чтобы запись из её колбэка прошла целиком раньше этой и слушатели
слышали изменения в порядке, в каком их принял контроллер.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `dart test test/debug_reentry_test.dart`, затем весь `dart test`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/lib/src/solo.dart packages/solo/test/debug_reentry_test.dart
git commit -m "fix: publish a state set from the state line of solo in order"
```

### Task 4: список изменений, проверки, сверка, записи

**Files:**
- Modify: `packages/solo/CHANGELOG.md` (`## Unreleased`, `### Fixed`)
- Modify: `docs/ru/solo/CHANGELOG.md` (`## Не выпущено`, `### Исправлено`)
- Create: `docs/records/2026-12/2026-12-02-solo-debug-line-order-report.md`
- Modify: `docs/handoff.md`,
  `docs/records/2026-12/2026-12-01-solo-model-call-windows-design.md` (шапка;
  вердикты находок 1, 9 и 12 получают итог)

- [ ] **Step 1: Write the changelog entries**

Три пункта в `### Fixed` после существующего, ровно этот текст:

```markdown
- A job queued with `Policy.keepLatest` or `Policy.restart` by a
  `Solo.debug` callback on the `enqueue` line of an earlier job of its key
  stays queued: the earlier call no longer cancels it.
- A cancelling `close()` made by a `Solo.debug` callback on the line
  `close: draining` cancels the work instead of letting the drain run, and
  one made on the line `close: the drain gives way` no longer repeats that
  line.
- A state set by a `Solo.debug` callback on the `state:` line of another
  change reaches `onChange`, the observers and the listeners before that
  change, so the last change they hear is the state the controller holds.
```

Перевод в `### Исправлено`:

```markdown
- Задача, которую колбэк `Solo.debug` ставит с `Policy.keepLatest` или
  `Policy.restart` на строке `enqueue` прежней задачи того же ключа,
  остаётся в очереди: прежний вызов её больше не отменяет.
- Отменяющее `close()`, позванное колбэком `Solo.debug` на строке
  `close: draining`, отменяет работу, а не даёт осушению идти, а позванное
  на строке `close: the drain gives way` больше не повторяет эту строку.
- Состояние, которое колбэк `Solo.debug` записал на строке `state:` другого
  изменения, доходит до `onChange`, наблюдателей и слушателей раньше этого
  изменения, и последнее изменение, которое они слышат, — то состояние,
  которое держит контроллер.
```

Run: `python3 /Users/user/.claude/skills/humanizer--ru/scripts/lint.py` на трёх
русских абзацах. Expected: ни одного `ERROR`. Run:
`python3 tool/check_translations.py` из корня. Expected: без расхождений.

- [ ] **Step 2: Run the package checks**

Из `packages/solo`: `dart format lib test` (0 changed),
`dart analyze --fatal-infos` (No issues found), `dart test` (All tests passed).
Из `packages/solo/example`: то же. Expected: всё зелёное.

- [ ] **Step 3: Run the trace check**

Run: `python3 tool/model_check.py trace push` из корня. Expected: все фикстуры,
свежий и эталонный корпус проходят, нацеленные сценарии ловятся своими
мутациями. Ревью дизайна показало, что эталон на правленом коде не меняется;
если сверка красная — остановиться и идти к владельцу, по правилу `AGENTS.md`
код по находке сверки без его слова не правят.

- [ ] **Step 4: Write the report and update the records**

Отчёт `2026-12-02-solo-debug-line-order-report.md` по шаблону шапки
`AGENTS.md`: что правлено, где, цифры наборов и сверки. Вердикты находок 1, 9
и 12 в «Ревью дизайна» получают итог: коммит и имя отчёта. Шапка дизайна:
правка кода сделана, дальше часть о модели. Шапка этого плана: сделан.
`docs/handoff.md`: шаг 3 — правка кода сделана, не отправлена; следующее —
дописать дизайн модели по находкам 2–8. Заливка: `python3 tool/reflow.py`
с названными записями, затем `python3 tool/reflow.py --check`
и `python3 tool/check_line_width.py`.

- [ ] **Step 5: Commit**

```bash
git add packages/solo/CHANGELOG.md docs/ru/solo/CHANGELOG.md docs/handoff.md docs/records/2026-12/
git commit -m "docs: record the order of the debug lines inside solo calls"
```
