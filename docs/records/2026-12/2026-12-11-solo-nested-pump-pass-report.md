> **Состояние на 2026-12-11:** сделано, не отправлено: `e0568bd9` и правка по ревью Opus (Codex стоял по лимиту), два Minor закрыты коммитом с разделом «Ревью». Правка
> находки 8 `2026-12-02-solo-debug-line-holes-report.md` по слову владельца;
> выйдет со следующим выпуском `solo`.
> **Что это:** отчёт о правке вложенного прохода насоса: два корня `Solo`
> или линии, пул сверх своих мест и дважды сказанная строка ожидания.
> **Связанные записи:** `2026-12-02-solo-debug-line-holes-report.md`
> (находка 8), `2026-12-10-solo-debug-line-close-and-overwrite-report.md`
> (правка того же рода).

# Вложенный проход насоса

## Что было

Насос запускает задачи проходом в микрозадаче (`_schedulePump`, `_pump`).
Проход по ходу дела зовёт код пользователя: правило `canStart` задачи, которую
берёт, строки `Solo.debug` — `drop`, `rule of … threw`,
`queue has no ready jobs`. Код, который там прокручивает микрозадачи, как умеет
тест под `fakeAsync`, запускал внутри прохода другой проход: тот, который насос
назначил на вызов из этого же кода. Шаг вложенного прохода не знал, что шаг
внешнего ещё не решил, какую задачу берёт.

`_step` линии проверяет `core.current` один раз, до цикла. Отвергнутая задача
оставляет цикл крутиться дальше, и после строки `drop` он брал следующую
задачу, хотя вложенный проход уже запустил свою. В окне `canStart` внешний шаг
и вовсе запускал взятую задачу поверх запущенной вложенным проходом. Пул
проверяет `isFull` на каждом круге и строку `drop` переживал, но окно
`canStart` и у него запускало задачу сверх мест.

Зонды на `19db8749`. Очередь — `a`, которую правила отвергают или ещё решают,
за ней `b` и `c`, тела которых ждут одного `Completer`:

| Где | Окно | Запущены | Работают разом |
|---|---|---|---|
| `Solo` | строка `drop` | `b`, `c` | `b`, `c` |
| `Solo` | `canStart` задачи `a` | `b`, `a`, `c` | `b`, `c` |
| линия | строка `drop` | `b`, `c` | `b`, `c` |
| линия | `canStart` задачи `a` | `b`, `a`, `c` | `b`, `c` |
| пул на одно место | строка `drop` | `b` | `b` |
| пул на одно место | `canStart` задачи `a` | `b`, `a` | два в пуле на одно место |

Строка `queue has no ready jobs` группы, ждущей окна в линии или пуле, звучала
дважды: `core.saidWaiting` ставится после строки, и вложенный проход из её
колбэка говорил её снова. Окно `canStart` ревью не называло; оно хуже строки
`drop`: хватает правила, `Solo.debug` не нужен.

Синхронного пути к `_pump` нет, только микрозадача: без кода, который сам
прокручивает микрозадачи, дыры нет. Была в 2.1.1 и всех выпусках после.

## Решение владельца

Находку 8 владелец отложил 2026-12-02. 2026-12-11 — «разбери два корня solo
из находки 8», после разбора с зондами и прототипом — «делай правку, потом
ревью».

## Что сделано

`_pump` не начинает прохода, пока идёт другой. Вызов из вложенной микрозадачи
только отмечает `_pumpAgain`; внешний проход, кончаясь, назначает новый через
`_schedulePump` — в `finally`, чтобы и брошенный проход не оставил разбуженные
задачи без прохода. Проход остался телом `_pump`, без отдельного метода: кадры
трассы стека задачи, которую насос отменяет на старте, те же, что в 2.2.1.

Модель это уже так и описывала: `PassStart` в `model/solo/SoloQueue.tla`
требует `pass = <<>>`, новый проход ждёт конца прежнего, а `due` остаётся
истиной до него. Код подтянут к модели; модель, её таблицы мутаций и эталонный
корпус не менялись.

Видимая перемена: задача другой линии, поставленная из такого окна, начнётся
после конца прохода, а не внутри окна.

Тесты — группа `a pass of the pump run from inside a pass`
в `packages/solo/test/debug_reentry_test.dart`, десять, и одиннадцатый
по ревью, находка 1:

- `a job behind one whose drop line/start rule flushes the microtasks starts
  alone in a Solo/lane/pool` — шесть. До правки красные пять: все, кроме пула
  со строкой `drop`, который и прежде был верен; тот закрепляет поведение.
- `a job queued in a lane/pool the pass has gone by,
  from a line that flushes the microtasks, starts after the pass` — два:
  из строки `drop` во второй линии задача ставится в первую, мимо которой
  проход уже прошёл. До правки красные: задача кончалась внутри строки. Ловят
  потерю повторного прохода.
- `a group waiting in a lane/pool whose line flushes the microtasks is said
  once` — два, до правки красные: строка дважды.
- `a pass that throws after code it calls asked for the pump leaves the pump
  working` — по ревью: пул, ключ которого бросает из `hashCode`, после
  вложенного запроса. Ловит потерю `finally` (мутации MB и MB2).

Оверрайды на `solo` возвращены пяти корням — `async_job_lints`, `solo_lints`,
`flutter_solo`, его примеру и `camera_example` — с первой строкой «Until solo
2.2.2 is published.»: правится нижний пакет.

Пункт в `### Fixed` раздела «Unreleased» `packages/solo/CHANGELOG.md` и перевод
в `docs/ru/solo/CHANGELOG.md`.

## Проверки

- `packages/solo`: формат — «0 changed», `dart analyze --fatal-infos` — «No
  issues found!», `dart test` — +3062, на десять больше прежних +3052; после
  правки по ревью — +3063. Прогоном раньше тот же набор упал на одном тесте,
  `controller_base_test.dart`, по таймауту 30 с: он сам зовёт `dart analyze`,
  а голый `dart analyze` пустого файла в пустом каталоге шёл тогда 150 с при 2
  с процессора — ждал сеть.
- `packages/solo/example`: формат, анализ, `dart test` — +112.
- С оверрайдами: `async_job_lints` +234, `solo_lints` +174, `flutter_solo`
  +344, его пример +6, `camera_example` +291, `flutter analyze`
  и `dart analyze --fatal-infos` везде чистые; генератор сверки — формат,
  анализ, +62; `tool/plugin_probe.py` — «ok solo_lints, async_job_lints».
- `python3 tool/check_translations.py` — «no differences»; линтер перевода — 0
  errors.
- `python3 tool/model_check.py trace push` на окончательном коде — «trace:
  green»: фикстуры 52 из 52, `push` 40 из 40, `fresh-targeted` 14 из 14, эталон
  74 из 74, нацеленные 14 из 14; эталонный корпус не изменился.

Мутации — каждая на копии `solo.dart`, откат копией:

| Мутация | Что | Итог |
|---|---|---|
| M1 | без защиты: вложенный проход идёт сразу | красные 7 тестов группы и 2 «starts after the pass» |
| M2 | без повторного прохода после окна | красные оба «starts after the pass» |
| M3 | повторный проход `scheduleMicrotask(_pump)` в обход `_schedulePump` | выжила |
| M4 | `_pumping` не сбрасывается | красные 759 |
| MB | сброс `_pumping` и повторный проход вне `finally` | выжила; после ревью красный тест брошенного прохода |
| MB2 | повторный проход вне `finally` | выжила; после ревью красный тот же тест |
| MC | `_pumpAgain` не сбрасывается | набор висит — ревьюер |
| MD | повторный проход после каждого прохода | набор висит — ревьюер |

M3 близка к равносильной: `_schedulePump` лишь не даёт назначить второй проход,
когда один уже назначен, а проход без работы у линии и пула молчит. Зонд
с `Solo`, где пустой проход говорит строку, дал на правке и под M3 один вывод.

## Ревью

Ревью — свежий агент Claude Opus без истории работы, на копии дерева
на `e0568bd9`: пул Codex стоит до 2026-12-14. Задание — правильность защиты
на каждом пути в `_pump` и из него, окна вне правки, перемены поведения,
CHANGELOG с переводом, тесты на старом коде и мутации, утверждения этой записи.
Отчёт ниже дословно; пути копии и каталога зондов заменены на `<копия>`
и `<каталог зондов>`. В задании я ошибся: написал, что на старом коде красные
«7 of the first 10» тестов, а их 9 из 10, как и сказано выше; ревьюер это
поправил.

> ## Review of e0568bd9 (one pass of the pump at a time)
>
> The copy at `<копия>` is back to its starting state: `git status` is clean,
> the probe is deleted and `lib/src/solo.dart` matches the commit byte for
> byte. Scratch files are in `<каталог зондов>`.
>
> ### What I ran
> - **Full suite at e0568bd9:** `dart test -j 6` gives `+3062: All tests
>   passed!`. `dart analyze --fatal-infos` reports `No issues found!`. `dart
>   format --set-exit-if-changed lib test` reports 0 changed.
> - **New group on the old code** (`lib/src/solo.dart` from `e0568bd9^`): 9 of
>   10 red. Only "drop line … starts alone in a pool" passes. This matches the
>   report exactly:
>   - 5 of the first 6 red;
>   - both "starts after the pass" red;
>   - both "said once" red.
>
>   The brief's "7 of the first 10" is a misreading. The report's M1 line ("7
>   тестов группы и 2") also adds up to 9.
> - **Doc checks:** `tool/reflow.py --check` passes on the tree and on both
>   changed records. `tool/check_line_width.py` and
>   `tool/check_translations.py` report no differences.
> - **My mutations, on the full suite:**
>   - **MB.** `_pumping = false` and the reschedule moved out of `finally`, so
>     they run on normal completion only. **Survives.** The only red is
>     `controller_base_test` "the base cannot be extended outside the
>     library", which is the network-bound analyze test.
>   - **MB2.** `_pumping` is still reset in `finally`, but `_pumpAgain` is
>     rescheduled only on normal completion. **Survives.** Reds: the same
>     analyze test, plus `queue_test` "the pump takes the head of a long queue
>     without a walk of it", which is timing-sensitive on a loaded machine.
>   - **MC.** `_pumpAgain` is never cleared. Caught: the suite hangs, killed
>     at 400 s.
>   - **MD.** The pass is rescheduled after every pass, unconditionally.
>     Caught the same way.
>
> ### Findings
>
> **1. Minor. The throwing-pass path that `finally` exists for is untested,
> and it is reachable.** Confirmed by a probe.
>
> The comment in `_pump` ("Asked for by a pass that throws as well…")
> promises behaviour that no test pins, so MB and MB2 both survive the suite.
> A pass can throw through user code. For example, a pool key whose
> `hashCode` throws when `_takeNext` runs `_holders[entry.by] = job`
> (`lib/src/queue.dart:489`), outside any guard.
>
> Probe `zz_probe_throw_test.dart` (now deleted, copy in scratch):
> - Setup: `SoloLanes` with pool `p` (2 places) declared before lane `other`.
> - `p` job `a`: its `canStart` enqueues `wake` in `other`, calls
>   `async.flushMicrotasks()`, then returns false. That makes a nested
>   request.
> - `p` job `k`: its key's `hashCode` throws once armed. The zone error
>   handler disarms it.
>
> Results:
> - At e0568bd9: `errors=[Bad state: armed] wakeDone=true kStarted=true
>   laterDone=true`.
> - Under MB: `wakeDone=false kStarted=false laterDone=false`. `_pumping`
>   stays true for good, so the controller never runs another job, including
>   ones enqueued later.
> - Under MB2: `wakeDone=false`. The job that woke the pump is stranded until
>   something else pumps.
>
> So the fix is correct here, but a later refactor could drop the
> `try/finally` without anything going red.
>
> Fix: add a test along the lines of the probe. A throwing key after a nested
> request; assert the woken job finishes and a later enqueue still runs.

Вердикт: подтверждено: в задании я сам назвал путь через ключ, а тест на него
не написал. Итог: тест `a pass that throws after code it calls asked for the
pump leaves the pump working` в группе
`a pass of the pump run from inside a pass`, по зонду ревьюера: пул `p` перед
линией `other`, правило первой задачи пула ставит задачу в `other`
и прокручивает микрозадачи, ключ второй задачи бросает из `hashCode`. Ошибка
одна, разбуженная задача и поставленная после кончаются. Под MB и MB2 тест
красный: `Expected: true Actual: <false>`. Набор `solo` — +3063. Коммит с этим
разделом.

> **2. Minor. The CHANGELOG wording is wrong for a pool and leaves out the
> visible behaviour change.** Read only.
>
> - `packages/solo/CHANGELOG.md`, Unreleased, says "A `Solo`, a lane and a
>   pool start one job at a time when…". A pool starts up to its
>   `concurrency` places, not one job at a time. The next sentence ("a pool
>   ran past its places") is the accurate claim. The Russian ("Solo, линия
>   и пул запускают по одной задаче за раз") is faithful, so it carries the
>   same error.
> - The report names a visible change: a job queued from such a window, in a
>   core the pass has already gone by, now starts after the pass, not inside
>   the window. The tests pin it (`endedInTheLine isFalse`). The CHANGELOG
>   does not mention it.
> - Suggested fix: say a `Solo` and a lane start one job at a time and a pool
>   stays within its places. Add a sentence that a pass the flushed
>   microtasks ask for now runs once the current pass ends. Change the
>   translation in the same commit.

Вердикт: подтверждено чтением. Итог: как предложено — «A `Solo` and a lane
start one job at a time, and a pool stays within its places», и последняя фраза
о проходе, который идёт после текущего, а задача из окна начинается после него.
Перевод тем же коммитом, `check_translations.py` — «no differences», линтер
перевода — 0 errors.

> ### Checked, nothing found (all read only, except where noted)
> - **Every path into `_pump`.** The only caller is the microtask in
>   `_schedulePump` (`solo.dart:1657-1666`). `_step`, `_stepPool` and
>   `_fillPool` are called only from `_pump`. No other way exists to run a
>   second step of a core while one is under way. A custom zone whose
>   `scheduleMicrotask` runs the callback synchronously is caught by the same
>   guard.
> - **Every way a pass ends.**
>   - Normal end, and `_StepEnd.stop`: the rescheduled pass on a closed,
>     non-draining controller returns at `isClosed && !_draining` in both
>     `_step` and `_fillPool`. It is silent.
>   - A drain ending in `_finishClose`: `_draining` is cleared before the
>     `closed` line and the hooks. A pump that `onClose` or an observer
>     flushes is deferred, and the pass after it is again silent on a closed
>     controller. `completer.isCompleted` guards a double finish.
>   - An exception: see finding 1.
> - **`_pumping` stuck true:** not possible. It is set immediately before
>   `try`, and only `finally` resets it.
> - **Lost pass:** none. A refusal happens only while `_pumping` is true,
>   which is always before the outer pass's `finally`.
> - **Extra pass with a visible effect:** none. `_pumpAgain` is set only
>   where the old code ran a nested pass, so the number of passes never
>   grows. Only their order changes. For a `Solo`, the line an empty pass
>   says moves after the pass; it is not added.
> - **Accumulator timers and pool `_stepping`:** both only call
>   `_schedulePump`, so they are deferred the same way. The fix also removes
>   an old hazard: a nested `_stepPool` of the same pool used to reset the
>   outer step's `_stepping` in its `finally`.
> - **Other windows** where the old code broke and the fix now covers by
>   construction: the `rule of … threw` line, the `start …: ended while the
>   rules were asked` line, and the finish handlers of a dropped job. The
>   CHANGELOG's dash list reads as examples, so this is fine.
> - **Flushing in the middle of a call outside a pass** (decisions 178 and
>   179 in `docs/settled.md`) is untouched and stays settled. I did not raise
>   it.
>
> **Note, not a finding:** the deferred pass is scheduled from the outer
> pass's `finally`, so it runs in the outer pass's zone, not the zone of the
> code that asked for it. Bodies still start in `creationZone`. Only the
> start rules and the debug-line error routing (`Zone.current.
> handleUncaughtError` in `_debug`) could see a different zone. I see no
> practical case.
>
> ### The report
> Its claims hold as far as I checked:
> - the test counts on the old code;
> - +3062;
> - "no synchronous path to `_pump`";
> - M2 and M4 are plausible from the code (I did not rerun them);
> - M3 is near-equivalent;
> - the pubspec overrides on `solo` for the five roots are right, since
>   `async_job` is unchanged.
>
> It misses the untested `finally` path (finding 1).
>
> ### Verdict
> The guard is correct and complete. One pass at a time, a refused pass is
> always rescheduled after the outer one, `_pumping` cannot get stuck, and no
> path loses a pass or adds a visible one. It matches the model's
> `PassStart`. I found nothing at P1 or P2. The new tests pin the bug: 9 of
> 10 are red on the old code. Two Minor findings remain:
> 1. The exception path, which is the reason for the `try/finally`, has no
>    test; two mutations of it survive, and the probe shows MB would leave a
>    controller dead after a throwing pass.
> 2. The CHANGELOG says a pool "starts one job at a time" and omits that a
>    pass asked for from such a window now runs after the pass.
>
> The commit is fine to keep once those two are fixed.

Итог ревью: P1 и P2 нет, оба Minor закрыты без нового круга — первый тестом,
который краснеет под мутациями MB и MB2, второй правкой текста. Замечание
о зоне отложенного прохода не находка: тела задач стартуют в своей
`creationZone`, как и прежде.
