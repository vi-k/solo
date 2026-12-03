> **Состояние на 2026-12-03:** план `2026-12-03-core-refusal-marks-plan.md`
> исполнен по слову владельца «одобряю план, исполняй сам; ревью - codex astra»
> в ветке `worktree-solo-pool`: коммиты `7c3aee15`, `68431adc`, `0539a472`,
> `18d1cba7` и записи коммитом «docs: record the refusal marks of the core».
> Финальное ревью ветки на Codex Astra ещё не прошло. В `main` не влито.
> **Что это:** отчёт об исполнении плана меток отказа: что сделано по задачам,
> отступления от плана, мутации и находки Review Focus.
> **Связанные записи:** `2026-12-03-core-refusal-marks-design.md`,
> `2026-12-03-core-refusal-marks-plan.md`,
> `2026-12-02-solo-call-claims-report.md`.

# Метки отказа в ядре — отчёт

План исполнен инлайн, задача за задачей, каждый тест сначала увиден красным
на коде до правки своей задачи. Перед каждым коммитом кода — формат, анализ
и полный набор `async_job`, `solo` и генератора сверки, затем `trace push`: всё
зелёное во всех трёх задачах.

## Задачи

**Задача 1 — группа (A и D), `7c3aee15`.** `JobBase._refusedWith`: `startChild`
сбрасывает отметку сразу после приведения ручки, `_refuseChild` пишет её
до `_cancelChild`. Ячейка `_lastRefusal` удалена. Группа в `catch` узнаёт отказ
по отметке своей ветви, а иначе спрашивает `_isPendingOfContext`:
`pendingCancel` контекста под `try`, обрыв стека — дальше, иная ошибка —
в `notifyError` и «нет». Тогда остаток запускает `_startTheRest` — тело
`_turnAwayTheRest` до хука с `a1a8d743`. Сторож `NoStackForGroupContext`
переопределяет `pendingCancel` вместо `childRefusal`.

Тесты в группе `childRefusal` `extending_test.dart` на базе `1033f503`: 1 —
хвост уже кончен на возврате, 2 — хвост не кончен, 3 — синхронный бросок
`read 2`, 8 — у хвоста нет исхода, 11 — `answered` пуст, 12 — хвост кончен
на возврате; 14 зелёный. После правки зелёные все, полный набор ядра `+1960`.
С временно убранным `else if (_isPendingOfContext…)` оба сторожа
`start_depth_test.dart` краснеют: «a group cut short while it formed stops its
branches with the body» и «a branch at a barrier of a group cut short is let go
with the body».

**Задача 2 — конец тела (B), `68431adc`.** `JobBase._refusalsGiven`
(`Set.identity()`) и `_giveRefusal`: его зовут `_refuseChild` и `runAll` под
отказом перед `throw pending`. `ownCancellation` после `_pendingCancel`
сверяется с набором; `_isRefusal` удалён. Набор отпускается в `_execute` сразу
после записи `_bodyOutcome`.

Тесты на базе `7c3aee15`: 4 — исход `same(a)`, 5 — `whenCancelled` слышит `b`,
6 — одно чтение геттера, 10 — новый экземпляр; 9 зелёный. Тест `solo` «a body
that lets out the refusal of a child whose end opens a section of the root ends
with it» в группе `the claim of a call and the code a refusal runs` красный
во всех трёх очередях: исход — не брошенный экземпляр. После правки ядро
`+1965`, `solo` `+3025`.

**Задача 3 — принятая отмена после второго чтения (C), `0539a472`.**
`markedWhileAsking = childRefusal ?? _owner._pendingCancel`. Тест 7 на базе
`68431adc` красный: ребёнок стартовал; 13 зелёный. После правки ядро `+1967`.

**Задача 4 — документы, `18d1cba7` и этот коммит.** Dartdoc `childRefusal`:
фраза о теле ушла из первого абзаца во второй, вместе с тем, что ядро
не спрашивает член после отказа ветви и в конце тела; последний абзац говорит,
что группы старого домена идут дальше такой отмены. `check_dartdoc.py`
и `dart doc --dry-run` чисты. Пункт `childRefusal` CHANGELOG ядра и его перевод
переписаны так же; изменённый абзац перевода прошёл линтер `humanizer--ru` без
`ERROR`.

## Отступления от плана

- `HookedContext.fall` появился в задаче 2, а не в задаче 1: в задаче 1 его
  никто не зовёт, и неиспользуемый член роняет `--fatal-infos`
  (`unreachable_from_main`).
- В каскаде крючков стрелочное звено стоит последним, иначе стрелка забирает
  следующий `..`, а блочное тело запрещает `prefer_expression_function_bodies`.
- Тест 6 переопределяет `JobBase.pendingCancel` крючком `ownPending`
  у `HookedJob`, а не подклассом: класс `final`, а без крючка геттер отвечает
  `super`.
- Крючок теста 5 после `fall(b)` отвечает константой `a`, как геттер находки 4
  («по пути принимает `B` и отвечает `A`»).

## Review Focus

**1. Второй проход оборванного старта.** Прочитан путь: при `ctx == null`
`_throwWhatEndedTheBody` бросает ошибку `Failed`, которую записал первый
проход. Набор отпускается сразу после этой записи, а тело, бросившее голую
`Cancelled`, никогда не кончается `Failed`: сверка с набором там отвечает
«нет», как отвечал `_isRefusal`. `start_depth_test.dart` зелёный целиком.

**5. Удержание набора.** Единственный читатель `_refusalsGiven` —
`ownCancellation` в `_execute`; после `_bodyEnded` `_checkCanRun` бросает,
и отказ выдать нельзя. Ручка, которую держат после конца, набора не держит.

## Мутации

Тринадцать мутаций дизайна прогнаны на полных наборах в отдельной отсоединённой
копии на `0539a472`, каждая откатывалась копией файла; после отката
`git status` копии пуст. Пойманы все. В столбце «Первый красный» — тесты группы
`childRefusal` `extending_test.dart`, если не сказано иное.

| Мутация | Что ломает | Первый красный |
|---|---|---|
| `no-mark` | `catch` группы не смотрит на отметку | 4 теста, в том числе «a child the code of a refused branch starts does not hide the refusal of the branch» |
| `mark-not-null` | отказом считается любая отметка, а не тот же экземпляр | «a branch refused while its engine fails to end it leaves the group with the error of the engine» |
| `no-reset` | `startChild` не сбрасывает отметку | «a handle whose earlier start failed to end is not taken for refused» |
| `empty-group-gives-none` | `runAll` под отказом не выдаёт его телу | «an empty group turned away gives the job its refusal»; `solo` зелёный |
| `set-keeps-last` | набор помнит только последний отказ | «a body that lets out the first of two refusals ends with the first»; `solo` зелёный |
| `end-ignores-set` | конец тела не сверяется с набором | ядро — 4 теста; `solo` — 6: двойник и новый тест `debug_reentry_test.dart` в трёх очередях |
| `c-none` | второе чтение не смотрит на `_pendingCancel` | «a cancellation the domain accepts while it answers after the rule turns the child away» |
| `c-virtual` | второе чтение спрашивает виртуальный `pendingCancel` | «the second read does not ask a pendingCancel the job overrides» |
| `d-none` | группа не спрашивает `pendingCancel` контекста | 2 теста старого домена и оба сторожа `start_depth_test.dart` |
| `d-turns-away` | старый домен отворачивает остаток вместо запуска | «an old domain gets the outcome of every branch back as before the hook» |
| `d-swallows-overflow` | обрыв стека в `_isPendingOfContext` глотается | оба сторожа `start_depth_test.dart` |
| `d-lets-out` | ошибка геттера выходит из группы | «an old domain whose pendingCancel throws as the group asks leaves the group with its own error» |
| `d-silent` | ошибка геттера не доходит до `notifyError` | тот же тест |
