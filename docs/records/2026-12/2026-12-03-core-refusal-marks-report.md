> **Состояние на 2026-12-03:** план `2026-12-03-core-refusal-marks-plan.md`
> исполнен по слову владельца «одобряю план, исполняй сам; ревью - codex astra»
> в ветке `worktree-solo-pool`: коммиты `7c3aee15`, `68431adc`, `0539a472`,
> `18d1cba7` и записи коммитом «docs: record the refusal marks of the core».
> Финальное ревью ветки на Codex Astra прошло: 10 находок, все подтверждены,
> раздел «Ревью ветки на Codex Astra» ниже. По слову владельца 5, 7, набор
> из 8, 9 и 10 исправлены коммитом «fix: let go of the refusals a job was given
> once its body has ended»; 1, 2, 6 и отметка из 8 — дизайн
> `2026-12-03-core-refusal-attempts-design.md`; 3 — тот же дизайн, часть D',
> по слову владельца «дизайн одобряю, 3 правь тем же планом»; план —
> `2026-12-03-core-refusal-attempts-plan.md`, исполнен коммитами `1f2c412a`,
> `cfb7b362`, `ae387d6d` и `e1265094`, его финальное ревью прошло; 4 —
> отдельной работой, коммиты `a193fe28` и `be07e571`, отчёт
> `2026-12-03-core-rule-ends-parent-report.md`. В `main` не влито.
> **Что это:** отчёт об исполнении плана меток отказа: что сделано по задачам,
> отступления от плана, мутации, находки Review Focus и финальное ревью ветки
> на Codex Astra с вердиктами.
> **Связанные записи:** `2026-12-03-core-refusal-marks-design.md`,
> `2026-12-03-core-refusal-marks-plan.md`,
> `2026-12-02-solo-call-claims-report.md`,
> `2026-12-03-core-rule-ends-parent-report.md`.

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

## Ревью ветки на Codex Astra

Codex Astra (`gpt-6.2-astra:xhigh`, 1034 секунды) по `1033f503..49e103cb`,
отсоединённая копия на `49e103cb`; задание — находки 1–6 повторного ревью
охвата, Review Focus плана, его собственные мутации. Его прогон: `dart test`
в `solo` +3025, в `async_job` +1967, `dart analyze --fatal-infos` обоих пакетов
без замечаний, `trace push` зелёный. Исходные сценарии находок 1–6 он нашёл
закрытыми, отступления исполнителя — не ослабившими тестов. Его мутации M1–M4
гонялись на двух-трёх файлах тестов; не ловятся M1, M2 и M4 (находки 10, 9
и 5). Эти три я прогнал на полном наборе ядра: +1967, всё зелёное.

Мои зонды — доменом ядра без `solo`, на `49e103cb`, на базе `1033f503` и для
находки 3 — на ядре до хука `a1a8d743`; в вердиктах — их строки. Новое
поведение ветки — 1, 6, 7 и 8; 2 — новое в части набора; 3 — то же, что
до хука; 4 и 5 — то же на базе. По эффекту Important из пяти остаются 1 и 5, 2
и 3 — Minor, 4 — старый дефект. Ниже находки в его изложении, у каждой —
вердикт.

### 1. Important — повторный `start` той же ручки стирает отказ внешней группы

`JobContextBase.startChild` сбрасывает `_refusedWith` до `adoptedBy`. Когда
ядро пишет в `Job.debug` строку `cancel … before start`, отметка уже стоит,
а ручка ещё `created`. Обработчик строки повторяет `start` той же ручки.
В `solo` вложенный вызов очищает отметку и тут же получает `StateError`
из `adoptedBy`. Внешний `_RunAllGroup.run` теряет свой отказ. При `close`,
который ещё только собирается отменить корень, `pendingCancel` тоже пуст. Хвост
группы остаётся без исхода даже после закрытия. job_context.dart · run_all.dart

```text
Solo same-handle retried=true nested=Bad state: Job(second) has already been enqueued or run group=Cancelled(closed) root=Cancelled(closed) tail=null
```

Линия и пул дали те же значения. **На `1033f503`** во всех трёх очередях было
`tail=Cancelled(parent)`.

Есть и обратное направление. Переопределённый `startChild` запускает вложенную
группу **другого контекста** с той же ручкой. Внешняя группа принимает чужую
отметку за свою. На HEAD зонд ядра дал `foreign nested=[inner]
error=Cancelled(body: A) branch=Cancelled(parent) tail=Cancelled(parent)`,
на базе — `tail=null`.

**Правка.** Привязать отказ к конкретному вызову `startChild`, который
отслеживает группа. Вложенный вызов должен иметь отдельную запись даже при
совпадении ручки. Одного переноса сброса ниже `adoptedBy` для обоих сценариев
недостаточно.

Вердикт: подтверждено своим зондом ядра, оба направления. Та же ручка: движок
отказывает повторному `adoptedBy`, как `solo`, а обработчик строки
`cancel … before start` в `Job.debug` запускает отказанную ветвь снова.
На `49e103cb` `F1same nested=Bad state: Job() adopted twice
error=Cancelled(body: A) second=Cancelled(parent) tail=null`, на `1033f503`
`tail=Cancelled(parent)` — новое. Вложенный `startChild` сбросил отметку
до `adoptedBy`, группа не узнала свой отказ, `pendingCancel` пуст, и хвост
остался `created`: кто его ждёт, ждёт всегда. Чужой контекст: переопределённый
`startChild` отдаёт ветвь группе другой задачи, и та ей отказывает.
На `49e103cb` `F1 foreign nested=[inner] error=Cancelled(body: A)
branch=Cancelled(parent) tail=Cancelled(parent)`, на `1033f503` `tail=null` —
новое: отметка не говорит, чей это отказ, и группа отворачивает хвост задачи,
которой никто не отказывал. Зонд `solo` ревьюера я не повторял: механизм весь
в ядре. Рекомендую править: отметка стоит за попыткой старта и называет
отказавший контекст, а не лежит на ручке до следующего старта. Например, группа
сохраняет и восстанавливает свою запись вокруг вызова `startChild`, как ядро
делает с `_turningAway`, и `_refuseChild` пишет в запись своего контекста.
Устройство — за владельцем: это вторая редакция части A дизайна. Итог: по слову
владельца «1 и 6 — сначала дизайн второй редакции A» — дизайн
`2026-12-03-core-refusal-attempts-design.md`. Исполнено коммитом `1f2c412a`:
отказ пишется в попытку старта, которую группа ставит вокруг своего вызова
`startChild` и возвращает в `finally`, а `startChild` забирает её при входе,
до `adoptedBy`. Оба направления держат тесты 1 и 2 дизайна, подробности —
`2026-12-03-core-refusal-attempts-report.md`.

### 2. Important — тело получает `ArgumentError`, но ядро записывает ему отказ `A`

Под `cancelAll` тело передаёт в `runAll` свою ручку и ручку другого
контроллера. Своей ветви ядро отказывает через `_refuseChild` и заносит `A`
в набор владельца. Чужая ручка даёт `ArgumentError`, который и получает тело.
Если тело затем само бросит `A`, взятый из `ParentCancelReason.cause` первой
ветви, `ownCancellation` сохранит экземпляр и трассу `cancelAll`. Тело ни разу
не получало `A` из вызова. В зонде `whenFinished` первой ветви открывает секцию
корня, чтобы отделить этот эффект от принятой отмены. job_context.dart ·
job_base.dart

```text
Solo mixed groupError=ArgumentError same=true callTrace=true
lane mixed groupError=ArgumentError same=true callTrace=true
pool mixed groupError=ArgumentError same=true callTrace=true
```

**На `1033f503`** во всех трёх было `same=false callTrace=false`. Тот же дефект
доступен в ядре без группы. Если `finish` ребёнка бросает раньше, чем
`_refuseChild` успевает вернуть отказ, зонд даёт
`phantom error=Bad state: finish same=true trace=false`. На базе —
`same=false trace=true`.

**Правка.** Записывать отказ владельцу в момент, когда операция действительно
выдаёт его вызывающему коду. Для одиночного старта это требует успешного
возврата из `_cancelChild`. Для группы нужно также дождаться выбора ошибки всей
группы. Этим случаем опровергается вывод Review Focus 2 о безвредности записи
из `_turnAway`.

Вердикт: подтверждено. Смешанная группа — чтением `runAll` под отказом: своей
ветви `_turnAway` отказывает через `_refuseChild` и пишет `A` в набор, чужая
ручка бросает `ArgumentError` из `startChild` `solo`, и наружу идёт он.
Сценарий ядра — своим зондом: движок, чей `finish` бросает, тело ловит
`Bad state: finish` и бросает `A`, взятый из `ParentCancelReason.cause`
ребёнка. На `49e103cb` `F2phantom error=Bad state: finish same=true trace=false
root=Cancelled(body: A)`. На моей базе то же: мой домен и в конце тела отвечает
`A`, и `_isRefusal` узнавал его; у ревьюера домен к концу тела отвечал иначе.
Тяжесть по эффекту — Minor: тело бросило экземпляр, который ядро сделало для
этой задачи, и задача кончается им с трассой вызова вместо трассы броска;
ничего не виснет и не теряется. Рекомендую писать в набор только отказ, который
вызов действительно выпустил в тело: в `_refuseChild` — после `_cancelChild`,
в группе — когда наружу идёт сам отказ. Итог: владелец велел править; правка
вошла в дизайн `2026-12-03-core-refusal-attempts-design.md`, а не в дешёвые
правки: какой отказ группа выпускает в тело, решает запись попытки старта
из находки 1. Исполнено коммитом `1f2c412a`, часть B': отказ старта группы
пишется в попытку и выдаётся телу, только когда группа выпускает его наружу;
всякий другой старт выдаёт отказ после `_cancelChild`. Подробности —
`2026-12-03-core-refusal-attempts-report.md`.

### 3. Important — `_startTheRest` запускает ветвь, которую группа затем не останавливает и не ждёт

Старое правило бросает `A`, а `pendingCancel` подтверждает `A` и по пути
снимает условие отказа. Следующая ветвь успешно стартует в `_startTheRest`. Она
попадает в список детей родителя, но пропускает регистрацию в `_branches`.
Первая ветвь получает `Cancelled(sibling)`, `runAll` отдаёт ошибку, а новая
ветвь продолжает работу. В зонде её тело ждёт через `abandonable`, поэтому
обычная остановка группы освободила бы его. run_all.dart

```text
legacy error=Cancelled(body: A) first=Cancelled(sibling) ran=true tail=null root=null
legacy released tail=Done(null) root=Done(null)
```

Первая строка снята через виртуальные сутки, вторая — после ручного
освобождения ветви. **На `1033f503`** хвост оставался доступной для старта
ручкой, работа не начиналась и корень заканчивался сам: `legacy
error=Cancelled(body: A) first=Cancelled(sibling) ran=false tail=null
root=Done(null)`.

**Правка.** Успешные старты из `_startTheRest` проводить через ту же
регистрацию, наблюдение и барьеры, что и ветви основного цикла. После ошибки
группа должна запросить остановку всех принятых ветвей и дождаться их.

Вердикт: подтверждено своим зондом ядра — домен без `childRefusal`, чей
`pendingCancel`, подтверждая отмену, снимает условие отказа. На `49e103cb` `F3
legacy error=Cancelled(body: A) first=Cancelled(sibling)
second=Failed(Cancelled(body: A)) ran=true tail=null root=null`, после ручного
отпускания `tail=Done(null) root=Done(null)`; на `1033f503`
`ran=false … root=Done(null)`. На ядре до хука, `a1a8d743`, — ровно как
на `49e103cb`: `_startTheRest` — тело прежнего `_turnAwayTheRest`, а находка 6
повторного ревью охвата требовала прежнего пути для старого домена. Так что это
не новое против ядра до хука, а его старый дефект: `cf5a1e5a` закрыла его
попутно, `7c3aee15` вернула вместе с прежним путём. Тяжесть — Minor: нужен
геттер, который по пути меняет правила домена. Рекомендую не править в этой
работе и записать решением; если править — ветви, которые запускает остаток,
идут через ту же регистрацию, что и ветви основного цикла. Итог: владелец: «3 -
пока не понимаю»; после объяснения — «дизайн одобряю, 3 правь тем же планом».
Правка — часть D' `2026-12-03-core-refusal-attempts-design.md`: ветви, которые
стартует остаток, проходят ту же регистрацию `_admit`, что и ветви основного
цикла, как рекомендовано; план — `2026-12-03-core-refusal-attempts-plan.md`,
задача 3. Исполнено коммитом `ae387d6d`, тест 22 дизайна; пункт CHANGELOG
ядра — коммитом `e1265094`. Подробности —
`2026-12-03-core-refusal-attempts-report.md`.

### 4. Important — `canStart` может закончить тело родителя и оставить работающего ребёнка за его пределами

`_startAdopted` после пользовательского правила проверяет отмену. Если правило
синхронно завершает тело родителя через `Completer.sync` и возвращает `true`,
родитель успевает проверить пустой список детей. Затем `_waitFor` добавляет
ребёнка и запускает его. Через виртуальные сутки корень уже завершён, ребёнок
продолжает работать. Для этого хватает публичного `canStart`. job_context.dart

```text
Solo end in rule root=Done(null) child=null running=true
lane end in rule root=Done(null) child=null running=true
pool end in rule root=Done(null) child=null running=true
```

**На `1033f503`** вывод совпал во всех трёх очередях. Это соседний дефект,
существовавший до правки.

**Правка.** Перед `_waitFor`, после последнего вызова кода домена, проверить
фактическое завершение тела и задачи. Для уже усыновлённой ручки провести отказ
до конечного исхода.

Вердикт: подтверждено своим зондом ядра; на базе то же — дефект старше этой
правки. Правило ребёнка завершает тело корня через `Completer.sync`
и пропускает ребёнка: `F4 error=null root=Done(null) child=null running=true`
на `49e103cb` и на `1033f503`. Второе чтение после правила этого не видит: тело
кончилось без отмены, отказывать нечем. Эффект серьёзный — ребёнок работает
за кончившимся корнем, — но путь редкий: правило домена синхронно кончает тело
родителя. Рекомендую отдельной работой: после правила ещё раз проверять
родителя, как `_checkCanRun`, и отказывать ребёнку его `StateError`. Итог:
по слову владельца — отдельной работой, после второй редакции части A. По слову
«возьми находку 4 прошлого ревью» исправлено коммитом `a193fe28`: после второго
чтения отказа `_startAdopted` проверяет поля `_finished` и `_bodyEnded`
родителя и отказывает ребёнку `StateError` старта в этот момент; ребёнок
кончается `Failed` с ним. Совпадает с предложенным. Ревью на Opus нашло пробел
тестов — правило, кончающее тело на втором чтении `childRefusal`, — и неточные
тексты; закрыто коммитом `be07e571`. Подробности —
`2026-12-03-core-rule-ends-parent-report.md`.

### 5. Important — dartdoc и оба CHANGELOG обещают экземпляр отказа даже после принятия другой отмены

**Повтор решения 187 с отдельным сценарием.** Корень ловит действительно
выданный `A`, до `rethrow` принимает `B` и выпускает исходный `A`.
`ownCancellation` сохраняет уже принятую `B`, как требует согласованность
с `whenCancelled`. Dartdoc и обе версии CHANGELOG без этого условия обещают
телу экземпляр `A`. Здесь участвует сам корень, без предсказанной отмены
потомка. job_context.dart · CHANGELOG.md · русский перевод

```text
body rethrows=Cancelled(body: A) heard=Cancelled(body: B) outcome=Cancelled(body: B)
```

**На `1033f503`** вывод тот же, безусловное обещание тоже уже было. Английский
и русский тексты совпадают по смыслу. M4 показывает отдельный пробел тестов:
перестановка приоритетов прошла все 95 и 430 разрешённых тестов.

**Правка.** Оговорить в трёх текстах, что выданный отказ становится исходом,
пока задача не приняла другую отмену. Добавить тест, который после `rethrow`
сверяет и слушателя, и исход с `B`.

Вердикт: подтверждено своим зондом ядра. Тело ловит выданный `A`, задача
принимает `B`, тело бросает `A` дальше: `F5 rethrows=Cancelled(body: A)
same=true heard=Cancelled(body: B) outcome=Cancelled(body: B)`, на базе то же.
Код прав: принятая отмена стоит, так говорят решение 187 и комментарий
`ownCancellation`. Неточен текст, и неточность усилила эта работа: «whatever
the answer is by then» в dartdoc `childRefusal` и CHANGELOG ядра дописал
`18d1cba7`. M4 подтверждена на полном наборе ядра: +1967, всё зелёное.
Рекомендую править: в dartdoc, пункте CHANGELOG и переводе — «если задача
к тому времени не приняла другую отмену», и тест из находки: после `rethrow`
и слушатель, и исход — `B`. Итог: исправлено коммитом «fix: let go of the
refusals a job was given once its body has ended». Dartdoc `childRefusal`,
пункт CHANGELOG ядра и перевод говорят теперь «unless the job has accepted
another cancellation in the meantime, which stands». Тест «a refusal the body
lets out after the job accepted another cancellation ends the job with that
one» зелёный на коде и красный под M4.

### 6. Minor — ошибка из `notifyError` снова оставляет ветвь на барьере

Если `pendingCancel` бросает, `_isPendingOfContext` синхронно вызывает
виртуальный `notifyError` до `_beginFailing`. В зонде движок бросает
`StateError('report failed')` при доставке ошибки геттера. `runAll` выходит
синхронно. Тело ловит исключение и ждёт `first.done`, а первая ветвь ждёт
группу. Через виртуальные сутки положение сохраняется. Для воспроизведения
нужен бросающий `notifyError` движка. run_all.dart

```text
report returned=false error=Bad state: report failed first=null root=null
```

**На `1033f503`** тот же зонд дал `report returned=true error=Bad state:
admission first=Cancelled(sibling) root=Done(null)`.

**Правка.** Гарантировать запуск остановки и освобождение барьеров при сбое
доставки диагностики. Сохранить отдельную обработку настоящего обрыва стека.

Вердикт: подтверждено своим зондом ядра: движок, чей `notifyError` бросает,
и `pendingCancel`, который бросает после правила второй ветви. На `49e103cb`
`F6 returned=false error=Bad state: report failed first=null second=Failed(Bad
state: admission) root=null` — корень не кончился за виртуальные сутки;
на `1033f503` `returned=true first=Cancelled(sibling) root=Done(null)` — новое.
Бросок `notifyError` выходит из `catch` группы до `_beginFailing`. Тяжесть
Minor по пути, но исход — зависание. Рекомендую править вместе с 1: ответ «нет»
не должен зависеть от того, вернулся ли `notifyError`. Итог: по слову
владельца — в дизайне `2026-12-03-core-refusal-attempts-design.md`. Исполнено
коммитом `cfb7b362`, часть E: вызов `notifyError` в `_isPendingOfContext` стоит
под своим `try`, его ошибка уходит в зону, обрыв стека выходит из старта, как
прежде. Тесты 6 и 8 дизайна, подробности —
`2026-12-03-core-refusal-attempts-report.md`.

### 7. Minor — второй проход оборванного старта меняет экземпляр и трассу исхода

В Review Focus 1 достижимы одновременно `ctx == null` и непустой набор.
Синхронное тело получает отказ `A`, затем бросает `StateError`. Пока ядро
объявляет ошибку, переопределённый `isCancelled` однократно бросает `A`. Первый
проход обрывается до записи `_bodyOutcome` и очистки набора. `_concludeTorn`
создаёт `Failed(A, trace)` для второго прохода. Тот снова распознаёт `A`
по сохранившемуся набору и теряет трассу обрыва. job_base.dart

```text
torn start=Cancelled(body: A) victim=Cancelled(body: A) same=true trace=false parent=Done(null)
```

**На `1033f503`** при тех же исходах по имени было `same=false trace=true`.

**Правка.** При восстановительном `_execute(null)` пропускать распознавание
выданных телу отказов. Закрепить случай проверкой идентичности и трассы
во втором проходе.

Вердикт: зондом не проверял. Чтением путь есть: набор отпускается после записи
`_bodyOutcome`, и первый проход, оборванный раньше неё, оставляет набор
второму. Мой разбор Review Focus 1 выше этот путь пропустил. Сценарий требует
переопределённого `isCancelled`, который бросает однажды, — Minor. Правка
ревьюера дешёвая: второй проход оборванного старта набор не спрашивает. Итог:
исправлено коммитом «fix: let go of the refusals a job was given once its body
has ended», как предложил ревьюер: второй проход оборванного старта отпускает
набор, прежде чем бросить то, чем кончилось тело, и исход строит `_bodyCancel`.
Тест «the second pass of a start cut short does not take what cut it for a
refusal the body was given» воспроизводит сценарий находки: синхронное тело
получает отказ `A` и бросает `StateError`, переопределённый `isCancelled`
бросает `A`, пока ядро объявляет ошибку. До правки он красный (исход — тот же
экземпляр `A`), после — зелёный.

### 8. Minor — завершённая ручка может удерживать отказы

У `_checkCanRun` и `_giveRefusal` по разные стороны находится пользовательский
код. Геттер пустой группы может синхронно завершить тело, дождаться очистки
`_refusalsGiven` на том же стеке и вернуть отказ. `runAll` после этого создаст
набор заново. Зонд вложил 32 вызова до завершения тела и прочёл поле
удерживаемой ручки через Dart VM mirrors. Есть и отдельная сильная ссылка
на ребёнке: если из строки `Job.debug` ребёнка успели отменить вручную, его
конечный `Cancelled(manual)` уже не содержит `A`, а `_refusedWith` продолжает
держать `A`. job_base.dart · job_context.dart

```text
late nested calls=32 root=Done(null) retained=32
child mark=Cancelled(body: A) child=Cancelled(manual) root=Done(null)
```

**На `1033f503`** соответствующих полей не было, зонд дал `retained=null`
и `child mark=null`.

**Правка.** В `_giveRefusal` пропускать запись после фактического `_bodyEnded`.
Запись о попытке старта из находки 1 освобождать, когда группа разобрала
результат вызова.

Вердикт: подтверждено чтением, зонд не повторял. Пустая группа под отказом
читает `childRefusal` после `_checkCanRun`, и домен, синхронно кончающий тело,
успевает отпустить набор до `_giveRefusal`, который заводит его снова; отметка
`_refusedWith` живёт на ручке до следующего старта. Держится по одному
`Cancelled` — Minor. Мой разбор Review Focus 5 выше это пропустил. Правка
ревьюера дешёвая: `_giveRefusal` после `_bodyEnded` ничего не пишет; отметку
снимет правка находки 1. Итог: часть о наборе исправлена коммитом «fix: let go
of the refusals a job was given once its body has ended»: `_giveRefusal` после
`_bodyEnded` ничего не пишет. Тест «a refusal given once the body has ended is
not kept»: геттер пустой группы, запущенной таймером, кончает тело на своём
стеке и отвечает новым отказом; до правки отказ остаётся достижимым с ручки,
после — собран (`collected`). Отметка на ручке — в дизайне
`2026-12-03-core-refusal-attempts-design.md`, вместе с находкой 1. Отметка ушла
коммитом `1f2c412a`: `JobBase._refusedWith` удалён, отказ живёт в попытке
старта на контексте только пока идёт старт. Подробности —
`2026-12-03-core-refusal-attempts-report.md`.

### 9. Minor — тесты пропускают смену ошибки группы с первой на последнюю

При двух разных ошибках в хвосте `_startTheRest` обязан сохранить первую. Тест
старого домена даёт остаточным ветвям одну и ту же отмену. Мутация M2 прошла
оба разрешённых набора. run_all.dart · extending_test.dart

```text
legacy errors group=Bad state: first e1=Failed(Bad state: first) e2=Failed(Bad state: last)
```

Это вывод зонда на чистом HEAD. **На `1033f503`** этот путь для старого домена
не исполнялся: `legacy errors group=Cancelled(body: A) e1=null e2=null`.

**Правка.** После подтверждённой `pendingCancel` дать двум следующим правилам
бросить разные ошибки и проверить экземпляр первой ошибки группы и исходы обеих
ручек.

Вердикт: подтверждено мутацией M2 на полном наборе ядра: +1967, всё зелёное.
Рекомендую тест из находки. Итог: тест «an old domain whose rules throw two
errors for the rest fails the group with the first» коммитом «fix: let go of
the refusals a job was given once its body has ended»; под M2 он красный.

### 10. Minor — тесты второго чтения не различают два ненулевых ответа

Тест на отмену внутри второго чтения возвращает `null` после принятия `B`. Если
геттер принимает `B` и возвращает `A`, дизайн отдаёт приоритет `A` при отказе
ребёнку. M1 меняет ровно этот выбор и проходит оба набора. job_context.dart ·
extending_test.dart

```text
priority thrown=Cancelled(body: A) cause=Cancelled(body: A) heard=Cancelled(body: B) root=Cancelled(body: B)
```

**На `1033f503`** вывод совпал. **Правка.** Добавить этот вариант к тесту
второго чтения. Проверять идентичность `A` в броске
и в `ParentCancelReason.cause`, а `B` — у слушателя и в исходе корня.

Вердикт: подтверждено мутацией M1 на полном наборе ядра: +1967, всё зелёное.
Рекомендую вариант из находки в тесте второго чтения. Итог: тест «a refusal the
domain answers after the rule while it accepts another cancellation turns the
child away with the refusal» коммитом «fix: let go of the refusals a job was
given once its body has ended»; под M1 он красный.

## Ждёт владельца

Слово владельца: «правь как рекомендуешь: 1 и 6 — сначала дизайн второй
редакции A, 5, 2, 7, 8 и тесты 9–10; 4 — отдельной работой; 3 - пока
не понимаю». 5, 7, набор из 8, 9 и 10 исправлены коммитом «fix: let go of the
refusals a job was given once its body has ended»; 1, 6, 2 и отметка из 8 —
дизайн `2026-12-03-core-refusal-attempts-design.md`; 4 — отдельной работой; 3 —
той же работой по слову «дизайн одобряю, 3 правь тем же планом». 1, 2, 3, 6
и отметка из 8 исполнены коммитами `1f2c412a`, `cfb7b362` и `ae387d6d`; 4 —
коммитами `a193fe28` и `be07e571`, отчёт
`2026-12-03-core-rule-ends-parent-report.md`. Не ждёт ничего. Рекомендация
до слова: 1 и 6 — второй редакцией части A дизайна (отметка за попыткой старта
и отказавшим контекстом), 5 — правкой текста и тестом, 2, 7 и 8 — дешёвыми
правками ядра, 9 и 10 — тестами. 3 — решением в `docs/settled.md` или отдельной
правкой, 4 — отдельной работой: дефект старше ветки.
