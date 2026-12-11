> **Состояние на 2026-12-12:** сделано в `main`, коммиты `b797734e`,
> `1f1116a1`, `1c5c435d`, `abdc7817`, `dd5393db`, `5de76e95`, `34bb1422`,
> `0eb82c83`; отправлено, `gate` по `31299fe2` зелёный. Ревью закрыто
> тремя кругами; вопрос владельцу об `isCancelled` открыт.
> **Что это:** отчёт об исполнении плана ступени 1 проверки инвариантов:
> перенос перебора ядра и цепочек `solo` в дерево, их словари, калибровка,
> задания CI.
> **Связанные записи:** `2026-12-11-invariant-stage-one-design.md`,
> `2026-12-11-invariant-stage-one-plan.md`.

# Ступень 1 проверки инвариантов: отчёт

## Что сделано

Перебор порядков событий ядра живёт в `packages/async_job/tool/explore.dart`
и `tool/explore/`, цепочки тел `solo` — в `packages/solo/tool/chains.dart`
и `tool/chains/`. Оба собираются `dart compile exe`, помечают нарушение
оракулом (`[Cn]`, `[Sn]`) и выходят 0, 1 или 2. Скрипт `tool/invariants.py`
гоняет ярусы `push` и `full` обоих и калибровку `mutations` по таблицам
`mutations.txt`; тесты скрипта — `tool/invariants_test.py`, 34 теста. Задание
`invariants` гейта гоняет тесты скрипта и `push`, задание `invariants`
в `model-full.yml` — `full` и `mutations` раз в неделю.

Коммиты по задачам плана:

- `b797734e` — перебор ядра в его `tool/`, вход и тест входа;
- `1f1116a1` — скрипт и таблица калибровки ядра;
- `1c5c435d` — слова ядра `cancelcb`, `handcascade`, `refuse`, `handtimeout`
  и оракулы `C21`–`C26`;
- `abdc7817` — цепочки `solo` в его `tool/`;
- `dd5393db` — словарь цепочек: `SoloLanes` с линией и пулом на два места, шаги
  `read` и `aband`, дедлайн задачи, ход времени, оракул `S15` и таблица
  калибровки `solo`;
- коммит CI и документов — задания, `AGENTS.md`, `docs/architecture.md`.

## Ярусы и время

Ядро, `push` — 16,1 с на этой машине, нарушений нет:

| Граница | Путей |
|---|---|
| A | 83946 |
| TOS | 5108 |
| ABS | 80686 |
| DIS | 87278 |
| LOS | 122118 |
| RUF | 61814 |
| RUA | 60602 |
| ANF | 35694 |
| FRP | 7486 |
| CB | 138546 |
| HC | 196974 |
| RF | 41974 |
| HT | 8468 |

Ядро, `full` — 746 с, все 36 границ без нарушений. Самые длинные: FR — 5680862
путей за 126 с, B — 5617192 за 92 с, AL — 4732746 за 104 с, MIX — 3345740
за 102 с. Новые границы задачи 3: CBP — 150994 пути, HCP — 681930, RFP — 46104,
HTP — 220336.

`solo`, `push` — 400000 сценариев, seed `0..399999`, за 16–18 с, нарушений нет.
Половина сценариев идёт на `Solo<int>`, половина — на `SoloLanes<int>`. Миллион
сценариев на чистом `solo` — 54 с, нарушений нет. `full` — двадцать минут seed
от даты прогона; итог — ниже, в «Прогоне `full` `solo`».

## Ложные тревоги

Каждая — нарушение на чистом коде, разобранное как ошибка оракула или словаря.
Дефекта кода среди них нет, `known.txt` обоих инструментов пуст.

**`C23` на границе HC.** Задача, которую кончили руками `Done` без метки,
законно оставляет ожидание `abandonable` своей работы: комментарий `finish`
будит гонки, только когда метка стоит. Метку ядро ставит позже, когда тело
перебрасывает отмену ребёнка. Оракул смотрит теперь метку на момент конца
задачи (`markedAtFinish`), а не нынешнюю.

**`S5`, ресурс, не убранный ни разу.** Ворота шага `aband` открылись, хотя сам
вызов `abandonable` до них не дошёл: отмена бросила раньше действия. Значения
такого ресурса никто не брал, и убирать нечего. Ресурсом считаются теперь
только ворота, чьё действие вызвано.

**`S13` и `cancelAll(force: true)`.** Задача `cancellable: false` в очереди
кончилась `Cancelled(manual)`. Так и обещано: `doc/reference.md` говорит, что
`force: true` снимает из очереди и такие. Оракул допускает теперь этот вызов
наряду с `close(cancel)` и `clear(force: true)`. Тем же коммитом `S10`
проверяет все корни, которые шли на момент `cancelAll`, а не только отменяемые:
dartdoc обещает возврат, когда кончилась каждая работающая корневая задача.

**`S15`, первая просьба.** Задача с дедлайном 1 с ждала в секции
`uncancellable`, `cancel()` пришёл раньше дедлайна, секция придержала обе
отмены, и задача кончилась `Cancelled(manual)`. Побеждает первая просьба,
а не только принятая. Оракул спрашивает теперь, просили ли отмену до дедлайна:
вызов, правило, политика задачи того же ключа, `close(cancel)`.

**`S15`, правило сквозь секцию.** Дедлайн истёк в секции и придержан, затем
`externalSetState` нарушил `keepWhile`, и задача кончилась
`Cancelled(rules: keepWhile)`. Так велит dartdoc `JobBase.cancelWith`: правила
домена идут с `rejectable: false` сквозь секцию. Оракул допускает отмену
правилами, если дедлайн придержала секция.

## Калибровка ядра

`packages/async_job/tool/explore/mutations.txt`, 18 строк, все зелёные:

| Строка | Прогон | Итог |
|---|---|---|
| K1 | A | `C2` |
| K2 | A | `C9` |
| K3 | TO, LOT | `C14` |
| K4 | FRP, RUF | `C16` |
| K5 | DI | `C18` |
| K6 | RU | `C19` |
| K7 | AN | `C20` |
| M08 | RUF | `C19` |
| M11 | AN | `C20` |
| M12 | AN | `C20` |
| M19 | DIAP | `C7` |
| M10 | AB, ABP | промах с причиной |
| R111 | CB | `C21` |
| R112 | HC | `C23` |
| R110 | RF | `C26` |
| HT1 | HT | `C25` |
| C24 | RF | `C24` |
| C22 | CB | `C22` |

До слов задачи 3 строки R111 (A, P), R112 (AB, FR), R110 (RU, RUF) и HT1 (TO,
TOS) не ловились, со словами каждая ловится своим оракулом. HT1 на TO и TOS
не ловится и с `C25`, включённым на всех границах с дедлайном: она отличается
от кода только на придержанной `TimeoutCancelReason`, сделанной руками.

M10 — откат условия `(fromFork || !_owner.bodyEnded)`: зонд его нашёл,
а перебор не доходит до вызова, от которого тело ушло. Строки C22 и C24
добавлены по ревью: C22 — `onCancel` вызова `join` не ставится, C24 — ответ
домена спрошен и отброшен в обоих местах, где ядро его спрашивает; одно место
без другого маскируется.

## Калибровка `solo`

`packages/solo/tool/chains/mutations.txt`, 21 строка на seed `0..99999`, все
зелёные. Копия скрипта разрешает `async_job` с pub.dev: оверрайдов у `solo`
нет, поэтому строки ломают только код `packages/solo`.

| Строка | Поломка | Итог |
|---|---|---|
| S1 | насос `Solo` не видит идущую задачу | `S1` |
| S1L | насос линии не видит идущую задачу | `S1` |
| S1P | пул не считает места | `S1` |
| S1K | пул не держит ключ | `S1` |
| S1C | `canStart` не спрашивается | `S1` |
| S2 | правила не переоцениваются | `S2` |
| S4 | `onError` не зовётся | `S4` |
| S5 | `onFinish` зовётся дважды | `S5` |
| S6 | `emit` после конца проходит | `S6` |
| S7 | секция не держит отмену отменяемой задачи | `S7` |
| S8 | `onUnanswered` контроллера не зовётся | `S8` |
| S8Z | закрытие двумя путями завершается дважды | промах с причиной |
| S9 | `close` не снимает очередь | `S9` |
| S10 | `cancelAll` возвращается сразу | `S10` |
| S11 | повторная постановка не отказывает | `S11` |
| S12 | `externalSetState` после конца проходит | `S12` |
| S13 | очередь не отказывает за `cancellable: false` | `S13` |
| S14 | поправка состояния до входа в тело | `S14` |
| S15 | дедлайн не доходит до ядра | `S15` |
| S15E | дедлайн срабатывает через 1 мс | `S15` |
| R221 | откат `e0568bd9`, вложенный проход насоса | промах с причиной |

До словаря задачи 5 не ловились строки линии, места и ключа пула, `S10`, `S13`
и `S15`, а `S1` и `S7` ловились чужой меткой. Со словарём каждая ловится или
промахивается так, как говорит строка.

**Метка — у полного сценария.** Нарушение называется оракулом, который seed
сломал первым на полном сценарии, а урезание держит нарушение именно этого
оракула. Прежде урезание держало любое и могло съехать на чужое: строка S1
числилась пойманной `S9`, хотя seed 2 без урезания говорит
`[S1] j1 starts while j0 still runs`.

**`S7` уже, чем `rejectable: false`.** Такая поломка ломает заодно отказ
`cancellable: false`, и первым её видит `S13`. Строка пробивает секцию только
у задач, которые сами принимают отмену.

**`S8` — зона и `onUnanswered`.** Зона слышит только ошибку ворот, от вызова
которых тело ушло, — сверка по тождеству. Корень, кончившийся `Failed`, слышен
в `onUnanswered` ровно раз, и ни одна задача не слышит там одну ошибку дважды.
Строка S8 убирает вызов `onUnanswered` контроллера из наблюдателя `solo`. S8Z —
промах: закрытие кончается двумя путями, только когда осушение остановлено
простым `close` в тот момент, когда его насос нашёл очереди пустыми, а цепочки
туда не доходят.

**`R221` — промах.** Вложенный проход насоса случается, когда чужой код внутри
прохода прокручивает микрозадачи, как умеет тест на `fakeAsync`. Цепочки этого
не делают; поломку держит `test/debug_reentry_test.dart`.

**`S3` без строки.** Исход задачи, принявшей отмену, решает ядро, а копия берёт
ядро с pub.dev: строки `solo`, которая сломала бы это правило, нет.

## Прогон `full` `solo`

`python3 tool/invariants.py full --tool solo` 2026-12-11: seed-base
20261211000000, 3021843 сценария за 1200 с, нарушений нет, выход 0. Прогон шёл
рядом с другими, под `nice -n 20`.

## Наблюдение для владельца: `isCancelled` после ручного `Done`

Вне оракулов плана перебор показал: задача, которую движок кончил руками
`Done`, позже отвечает `isCancelled == true`, когда её тело перебрасывает
отмену ребёнка. Dartdoc `Job.isCancelled` говорит: «приняла отмену, даже если
тело ещё идёт, или кончилась ею». Эта задача кончилась `Done` и отмены
не принимала. Зонд на ядре `HEAD`, из `packages/async_job`:

```dart
import 'dart:async';

import 'package:async_job/engine.dart';

final class P extends JobBase<Object?> implements ChildJob<Object?> {
  P(this.body);
  final Future<Object?> Function(JobContext ctx) body;
  void go() => start();
  void drop(Outcome<Object?> o) => finish(o);
  @override
  JobContextBase createContext() => C(this);
  @override
  Future<Object?> execute(covariant JobContextBase ctx) => body(ctx);
}

final class C extends JobContextBase {
  C(super.owner);
}

Future<void> main() async {
  late P parent;
  final gate = Completer<void>();
  final child = P((ctx) async {
    await ctx.join(() => gate.future);
    return 'c';
  });
  child.whenCancelled((_) {
    parent.drop(const Done<Object?>('hand'));
    print(
      'hand: outcome ${parent.outcome}, '
      'isCancelled ${parent.isCancelled}',
    );
  });
  parent = P((ctx) async {
    await ctx.run(child);
    return 'p';
  });
  parent.go();
  await Future<void>.delayed(Duration.zero);
  unawaited(child.cancel());
  gate.complete();
  await Future<void>.delayed(const Duration(milliseconds: 10));
  print('later: outcome ${parent.outcome}, isCancelled ${parent.isCancelled}');
}
```

```text
hand: outcome Done(hand), isCancelled false
later: outcome Done(hand), isCancelled true
```

`isCancelled` читает `_pendingCancel != null || _outcome is Cancelled`, и метку
ставит тело, бросившее отмену ребёнка уже после конца задачи. Код не тронут:
дефект ли это и чинить ли его, решает владелец.

## Решения исполнителя

Расхождения с планом, по задачам:

- задача 2: K1 помечена `C2`, а не `C4`, — нарушение K1 говорит строка оракула
  2; M08 — `C19`, M11 и M12 — `C20`, M19 — `C7` по прогону и смыслу поломки;
  `push` ядра собран из малых границ ABS, DIS, LOS с тремя событиями, потому
  что кандидаты плана шли 71 с;
- задача 3: четыре слова одним коммитом, у них общая процедура ручного
  `finish`; HC идёт с `--no-hand`, `--work-steps 1` и одним событием, иначе 4,4
  млн путей на одном событии; `C25` включён на всех границах с дедлайном;
  `refuse` отвечает по выбору только ребёнку шага `run`;
- задача 4: проверка, что `restart` отменяет идущую задачу своего ключа, ушла
  вместе с оракулами формы очереди; `S14` проверяет только направление «пишет
  лишь с правом»; цепочки получили `--list-tier`;
- задача 5: решения о строках `S7`, `R221` и `S3` — выше; `S15` шире плана
  (первая просьба, правило сквозь секцию); `S13` и `S10` по `doc/reference.md`
  и dartdoc `cancelAll`; `pushCount` оставлен 400000.

## Ревью работы, первый круг

Полный круг: свежий агент Claude Opus без истории работы, на копии дерева
на `5de76e95`, только чтение. Codex не звали: его пул исчерпан до 2026-12-14
08:48. Ревьюер прогнал анализ обоих инструментов, 34 теста скрипта, `push`
(ядро 16,8 с, `solo` 20,3 с), строки R111, M10 и S1 по одной и зонды поломок
в своей копии. P1 нет: задания CI, по его оценке, работают на чистом раннере
и укладываются в свои потолки.

### P2

**1. S15 only catches a deadline that comes late; one that comes early
passes.** S15 judges only jobs with `deadlineHit`; nothing checks that a job
which ended `Cancelled(TimeoutCancelReason)` had reached its deadline. Probe:
`timeout: timeout == null ? null : const Duration(milliseconds: 1)` in
`lib/src/solo.dart` gave 0 violations on seeds 0..99999, `timeout ~/ 2` too.
Related Minor: `askedBefore` is too broad — `asked` is set on a running job
when any job of its key is enqueued, under any policy, while only `restart`
cancels a running job.

Вердикт: принято. Мир получил часы `fakeAsync`: задача, кончившаяся
`TimeoutCancelReason`, должна прожить от старта тела не меньше своего дедлайна,
иначе `S15`. Строка `S15E` — ровно зонд ревьюера, ловится `S15`. `asked` ставит
только `restart` той же очереди. Миллион сценариев на чистом коде — без
нарушений.

**2. The shrinker drifts between oracles, so the label a row or a `known.txt`
line names is not the one the seed broke.** `shrink` keeps any violation and
the reported label is the first one of the shrunk scenario. Under the S1 row's
break, seeds 0..2999: 52 seeds whose unshrunk first violation was S1 were
reported as S9, 34 the other way. Seed 2 unshrunk says
`[S1] j1 starts while j0 still runs` and is reported as S9, so the row
`S1 … expect=S9` and its explanations are wrong. It also makes `known.txt` keys
unstable.

Вердикт: принято. Метка берётся у полного сценария, урезание держит нарушение
этой метки. Строка S1 теперь `expect=S1` и ловится `S1`; прежние объяснения
в таблице и в отчёте убраны.

**3. The rule "a row on a run with a known violation is red" never fires for
solo.** `check_rows` compares strings, so a row's `seeds=0..99999` never equals
a known run such as `500`.

Вердикт: принято. Строка разбирает свои прогоны как `TierRuns`, и известный
seed внутри её диапазона делает её красной. Тест
`test_row_on_a_range_holding_a_known_seed_is_red` падает на прежнем скрипте.

**4. S8 is uncalibrated and its exemptions are wider than clean code needs;
`docs/architecture.md` lists it as a guard of invariant 4.** On clean code
dropping the `Cancelled` exemption gives 0 violations, dropping `' failed'`
gives 0; only `' broke'` is needed. The hooks override `onUnanswered` with an
empty body, and nothing records what it receives. With its only row
`expect=miss`, S8 proves nothing.

Вердикт: принято. Зона сверяется по тождеству с ошибками ворот сценария,
исключений для `Cancelled` и текста больше нет. `onUnanswered` записывает
услышанное: корень, кончившийся `Failed`, слышен там ровно раз, одна ошибка
дважды не слышна. Строка S8 убирает вызов `onUnanswered` контроллера и ловится
`S8`; прежний промах остался строкой S8Z. Строгий S8 первым поймал поломку
строки S6: под ней `emit` бросает `Cancelled`, а событие `Leak` ловило только
`StateError`. Теперь `S6` сам требует `StateError` и ловит свою строку.

### Minor

**1. C22 and C24 have no calibration rows, though both fire.**

Вердикт: принято; строки C22 и C24 в таблице ядра, обе ловятся своими
оракулами.

**2. S14 checks only one direction.** A `_correctState` that never writes gives
0 violations on 100000 seeds.

Вердикт: оставлено, как записано в решении задачи 4: направление «обязана
записать» остаётся тестам `solo`, а цепочки стерегут «пишет лишь с правом».

**3. `invariants.py` silently drops a tool whose entry file is missing.**

Вердикт: принято; пропавший вход — красное, тест `test_missing_entry_is_red`.

**4. `run_tier` ignores the exit code of `--list-tier`, has no time or memory
ceiling and captures all output until exit.**

Вердикт: принято; код `--list-tier` проверяется, ярус идёт под потолком времени
(`push` — 600 с, `full` — 3000 с) и печатает строки по мере вывода. Тесты
`test_list_tier_failure_is_red` и `test_hung_tier_is_killed_and_red`. Потолка
памяти у яруса нет: память ест мутант, а ярус идёт на чистом коде.

**5. `run_row` restores only `lib/`, while the parser accepts a text row on any
path.**

Вердикт: принято; строка вне `lib/` красная, тест
`test_row_outside_lib_is_red`.

**6. `run_mutations` can leak a temp copy, and Ctrl-C does not stop a run.**

Вердикт: принято; копии делаются внутри `try`, пул снимает невзятые строки при
выходе. Тест `test_failed_copy_leaves_no_copy_behind`.

**7. Text and doc errors:** the docstring example says `expect=C4` for K1;
`oracles.dart` of the explorer imports itself; the test named «pinned seeds
pass» runs seeds 0..1999; the gate.yml comment on Dependencies speaks of
copies; `R221.patch` has reversed `--- b/` and `+++ a/` headers.

Вердикт: принято, всё поправлено.

**8. `architecture.md` maps oracles unevenly.**

Вердикт: принято частично: `S15` записан под инвариантом 9. Остальные оракулы
ядра — `C14`, `C21`–`C24`, `C26` — стерегут свойства, которых нет в списке
инвариантов, и в нём не названы.

### Отложено ревьюером

Прогон `full` ядра, время на раннере CI, достижимость M10 и R221, вопрос
об `isCancelled` и двойной вопрос `childRefusal` в ядре ревьюер не судил.
`full` ядра прогнан в задаче 3, 36 границ чисты; остальное — к владельцу или
вне этой работы.

### Итог круга

Четыре P2 исправлены, с ними и Minor. Правка P2 меняет оракулы, поэтому
по правилу кругов нужен круг по дельте.

## Ревью работы, второй круг

Круг по дельте `5de76e95..34bb1422`: свежий агент Claude Opus без истории,
на копии дерева на `34bb1422`, только чтение; задание — дефекты правки и P1/P2
в тронутом коде. P1 нет. Ревьюер перепроверил зондами, что четыре P2 первого
круга закрыты: `timeout ~/ 2` ловится `S15`, урезание под поломкой S1 не теряет
метку ни на одном из 300 seed, на чистом коде 3,4 млн сценариев без нарушений,
в том числе без ложного `S15` от суженного `asked`.

### P2

**1. The chains leak memory across seeds, so the `full` tier grows without
bound in one process** (predates the delta, in touched code). `runner.dart:29`
builds the `World` outside `fakeAsync`; `SoloLanes` schedules its sealing
microtask in the root zone, which never runs in the synchronous loop, and that
microtask holds the controller, the world, every job and the journal. Measured
on clean code: 400000 seeds — 3.4 GB max RSS, 1200000 — 8.9 GB. The weekly
`full` tier on a CI runner will likely swap or be OOM-killed.

Вердикт: принято. Мир строится внутри `fakeAsync`, и микрозадача контроллера
идёт на первом `elapse`. Тест `a run leaves nothing in the zone around it`
считает микрозадачи, поставленные во внешнюю зону, и падает на прежнем коде (1
вместо 0). Замер: 400000 и 1200000 сценариев — 53 МБ, было 3,4 ГБ; 400000 идут
11,8 с вместо 15,8. Перебор ядра такой утечки не имеет: `push` — 51 МБ, граница
B — 53 МБ.

### Minor

**M1. Ctrl-C leaves the tier process running.** `run_streamed` starts the tier
in a session of its own, and its `finally` only cancels the timer: an exception
in the reading loop leaves the group running, out of reach of SIGINT.

Вердикт: принято; на исключении группа убивается и дожидается. Тест
`test_interrupted_tier_leaves_no_process` падает на прежнем коде.

**M2. The push ceiling sits above the gate step's limit, against its own
comment.** `TIER_CEILING_S["push"] = 600` per tool, while the step has six
minutes for both tools.

Вердикт: принято; потолок `push` — 150 с на инструмент. Тест
`test_push_ceiling_fits_the_gate_step` сверяет его с шагом `gate.yml` и падает
на прежнем значении.

### Итог круга

P2 исправлена, поэтому нужен третий круг — последний разрешённый, по дельте
этой правки.

## Ревью работы, третий круг

Последний разрешённый круг, по дельте `34bb1422..0eb82c83`: свежий агент Claude
Opus без истории, на копии дерева на `0eb82c83`, только чтение. P1, P2 и Minor,
внесённых правкой, нет.

Запуском ревьюер проверил, что мир внутри `fakeAsync` не меняет исхода прогона.
Зонд с хешем нарушений и журнала каждого seed на прежнем и новом раннере даёт
побайтно одно и то же на seed `0..399999`, на 100000 seed от `20261211000000`
и под строками S1L, S4, S5, S8, S9, S10 на seed `0..59999`. Память ровная:
1500000 сценариев — 53,2 МБ. Новые тесты падают на прежнем коде и проходят
на новом, полный набор тестов скрипта зелёный три раза из трёх. Микрозадача
запечатывания `SoloLanes` теперь идёт на первом `elapse` и ничего не меняет:
линию и пул контроллер цепочек объявляет в конструкторе.

Наблюдение без правки: потолок `push` сверяется с шагом гейта только по самим
прогонам, сборка обоих инструментов и `--list-tier` идут сверх него. Это
сказалось бы, только если бы зависли оба инструмента разом, а строки,
выведенные до того, лог всё равно сохранит.

Вердикт: принято как есть.

### Итог ревью

Три круга: P1 нет ни в одном; первый — 4 P2 и 8 Minor, второй — 1 P2 и 2 Minor,
третий — ни одной находки. Все P2 и Minor, кроме оставленных с причиной (S14,
часть Minor 8), исправлены тестами, которые падают на прежнем коде.
