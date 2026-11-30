> **Состояние на 2026-11-30:** черновик; модель переехала в дерево и в CI
> 2026-11-30, `2026-11-30-solo-model-in-tree-report.md`. Источник правды
> о модели теперь `model/solo/SoloQueue.tla`; текст модели и настроек здесь —
> история, а `FIXLINE` в дереве стал мутацией `lineKeepsStepping`. Правка
> находки внесена по слову владельца 2026-11-29 так, как предложено здесь:
> `_fillPool` опускает `_stepping` перед строкой пустого шага. Зонд стал двумя
> тестами «a waiting group of a key … from the line of an empty step lets the
> next job start» в `pool_test.dart`; правка вышла в `solo` 2.1.1. Полная
> живость пула с правкой, `livep`, пройдена 2026-11-30: 14,3 миллиона
> различных состояний, нарушений нет.
> **Что это:** чужой код посреди прохода насоса в модели очереди `solo`
> на TLA+ — окно строки `Solo.debug`, найденная им дыра в пуле и её зонд,
> — и второй накопитель.
> **Связанные записи:** `2026-11-28-solo-queue-tla-accumulators-report.md`
> (модель с одним накопителем), `2026-11-28-solo-queue-tla-draft-report.md`
> (модель без накопителей), `2026-11-25-invariant-checking-plan.md` (три
> ступени), `2026-11-30-solo-model-in-tree-report.md` (переезд в дерево).

# Чужой код посреди прохода и второй накопитель

Владелец сказал: «добавь в модель второй накопитель / сверь по коду, где насос
зовёт чужой код, и добавь это в модель». Модель
`2026-11-28-solo-queue-tla-accumulators-report.md` гоняла один накопитель,
а насос в ней — атомарные шаги ядер, между которыми пускает вызовы API. Сверка
с кодом 2.1.0 нашла одно место, где код зовёт чужой код, а модель вызовов
не пускала, и это место оказалось дырой в пуле.

## Где насос зовёт чужой код

Проход насоса — `_pump` в `packages/solo/lib/src/solo.dart`: шаг каждого ядра
по порядку, шаг линии — `_step`, шаг пула — `_stepPool` и `_fillPool`. Весь
проход синхронный, и чужой код в нём идёт в пяти местах:

| Место | Чей код |
|---|---|
| окно правил, `_rejectStart` | `canStart` и `keepWhile` |
| конец задачи в окне, `_drop` | хуки конца задачи: `ifCancelled`, `onFinish` наблюдателя |
| запуск, `_launch` и `start` ядра | `onStart` наблюдателя, синхронная часть тела до первого `await` |
| строки `Solo.debug` | колбэк `Solo.debug` |
| ключ задачи пула | `==` и `hashCode` ключа в `_takeNext`, `_unlink` и `_release` |

Из любого из этих мест чужой код может позвать API контроллера: поставить
задачу, отменить её, `cancelAll`, `close`, событие накопителя, запись
состояния. Запись не пускает только `keepWhile`: она бросает `StateError`.
Модель пускает такие вызовы почти в любой момент прохода: `Enqueue`, `AddNew`,
`Merge`, `CancelJob`, `RuleCancel`, `CancelAll` и `Close` проходом
не ограничены. Ограничены им только конец тела, таймеры и конец закрытия:
в коде они приходят отдельным ходом цикла событий, и посреди прохода их
не бывает.

Поэтому первые три места модель уже покрывала. Вызов посреди окна встаёт между
`Step` и `Decide`, вызов из тела — между `Decide` и следующим `Step`. После
каждого из них шаг пула снова идёт к `_takeNext` и берёт то, что вызов сделал
готовым. В двух местах модель шире кода: между началом прохода и первым шагом
и между шагами двух ядер в коде чужого кода нет, а модель вызовы там пускает.
Ложной тревоги это не дало.

Не покрывала она строку `Solo.debug` в конце пустого шага. Шаг пула, которому
нечего взять, говорит «queue has no ready jobs» и возвращается. В модели это
был один ход: шаг нашёл пустой выбор и сразу кончился. В коде между этими двумя
событиями идёт колбэк `Solo.debug`, а `_stepping` пула ещё поднят. `_unlink`
при поднятом `_stepping` насос не будит, потому что «In the step of the pool
its loop takes the job anyway». Но этот шаг уже ничего брать не будет.

Строки `Solo.debug` в окне и после запуска такой дыры не дают: после них шаг
снова идёт к `_takeNext`. У линии та же строка в конце пустого шага безвредна:
линия перешагивает ждущие группы, и снятие или перенос задачи не делает готовой
ни одну другую. Ключ модель не видит вовсе: `==` и `hashCode` зовутся посреди
`_takeNext` и `_unlink`. Вызов API оттуда — случай ещё более искусственный, чем
вызов из `Solo.debug`, и в модель он не взят.

В модель добавлено окно строки: пустой шаг, который не кончает осушение,
сначала ставит `said`, затем идут любые вызовы, и только `LineSaid` кончает
шаг. Пока `said` поднят, пул считает себя в своём шаге, как `_stepping` в коде.
Константа `FIXLINE` включает правку: пул не считает себя в шаге, пока говорит
строку.

Код говорит строку не на каждом пустом шаге: только когда шаг снял задачи
в окне правил или когда ждёт группа, о которой ещё не сказано. Модель пускает
окно строки на каждом пустом шаге и от этого шире кода. Окно есть и у линии: её
пустой шаг — та же ветка `Step`.

## Что нашёл TLC

С окном строки и без правки (`FIXLINE = FALSE`) TLC на двух задачах пула за 7
состояний находит `NoIdleStall`:

1. `add` debounce-накопителя ключа `k1` с политикой `replace` ставит группу;
2. за ней встаёт обычная задача того же ключа;
3. насос начинает проход;
4. шагу пула нечего взять: группа ждёт паузы, задача — своего ключа, и шаг
   говорит строку;
5. из строки приходит событие накопителя, и `replace` переносит группу в хвост:
   задача становится головой свободного ключа, а насос не назначен, потому что
   пул в своём шаге;
6. шаг кончается.

Пул пуст, места есть, задача готова, насоса нет. Таймер debounce группы ещё
идёт и вернёт насос, так что задача стартует, только когда пауза кончится. Без
переноса, когда группу из строки снимают, таймер уходит вместе с ней, и задача
не стартует никогда. Это ловит живость: `livefound` — модель кода с одним
debounce-накопителем — падает трассой из восьми состояний. Первые пять те же,
на шестом группу отменяют, на седьмом шаг кончается, восьмое — повтор: больше
не происходит ничего, а задача ключа так и стоит в очереди.

Зонд в коде показал оба исхода. Пул на два места, debounce-накопитель ключа `a`
на 300 мс, его группа и за ней задача ключа `a`; колбэк `Solo.debug` на первой
строке «queue has no ready jobs» снимает группу через `pool.queue.remove` или
добавляет событие с политикой `replace`. Текст зонда — в конце записи; его
вывод, строки раннера сокращены до имени теста:

```text
remove from the line
lines: p: queue has no ready jobs | p: remove Job(a): Cancelled(manual)
log at 100: []
log at 1100: []
move from the line
lines: p: queue has no ready jobs | p: move Job(a) to the tail
log at 100: []
log at 1100: [start a 300, start group 300]
```

Те же снятие и перенос не из строки, а снаружи прохода будят насос, и задача
стартует сразу: это тесты «removing a waiting group of a key lets the next job
start» и «a group of a key moved to the tail lets the next job start»
в `pool_test.dart`.

Насколько это важно. Чтобы попасть в дыру, колбэк `Solo.debug` должен сам
позвать API того же пула. Строка — диагностика, и обычно колбэк её печатает.
Но комментарий в `_unlink` обещает то, чего код не держит, и контроллер
застревает навсегда без единой ошибки.

Правка, которую проверила модель: пока пул говорит строку пустого шага, он
не считает себя в шаге. В коде это `queue._stepping = false` перед `_debug`
в пустой ветке `_fillPool` или строка, сказанная в `_stepPool` после `finally`.
В код правка не внесена.

## Второй накопитель

Накопители в модели — множество `ACCS`, и второй не потребовал правок модели:
настройка `two` ставит `ACCS = {a1, a2}`. TLC выбирает каждому ядро, ключ,
тайминг, политику и `cancellable` независимо, так что проверяются и два
накопителя одного ключа, чьи группы ждут друг друга в очереди, и два ключа,
и два накопителя без ключа, и любые пары таймингов. Симметрия `Sym`
переставляет и накопители: пара, где `a1` и `a2` поменялись настройками, — одно
состояние.

Полная настройка с двумя накопителями на двух задачах пула за 16 минут прошла
больше восьми миллионов различных состояний, и очередь TLC всё росла. Прогон
остановлен и сужен по тому, что второй накопитель не меняет. Политика обычных
задач — одна `seq`: `drop`, `keep` и `restart` с накопителем уже проверены
на одном. `cancellable` — только `TRUE`: `FALSE` отличается одним отказом
`cancel`, и он проверен там же. Тайминги и политики событий — все. В начальном
состоянии суженной `two` 378 различных выборов двух накопителей против 48
у одного. Все 22 инварианта на ней держатся, числа — в таблице прогонов.

## Прогоны

TLC 2.19, два ключа, два места в пуле. Машина в эти часы была занята чужими
прогонами TLC и тестами, и время здесь не сравнимо с временем прошлой записи:
`small` той же модели без окна строки шла 13 секунд, а здесь `small` идёт шесть
минут.

| Настройка | Модель | Ядра | Задачи | Накопители | Проверяет | Итог | Различных | Сгенерировано | Глубина | Время |
|---|---|---|---|---|---|---|---|---|---|---|
| `found` | кода | пул | 2 | один, все | 22 инварианта | `NoIdleStall`, трасса из 7 | 245 751 | 1 167 065 | 7 | 2 мин |
| `livefound` | кода | пул | 2 | один, `debounce`, `join` | `CloseEnds`, `NoStarve` | живость, трасса из 8 | 219 889 | 973 737 | — | 12 мин |
| `small` | с правкой | пул | 2 | один, все | 22 инварианта | чисто | 2 616 239 | 13 404 016 | 22 | 6 мин |
| `both` | с правкой | линия и пул | 2 | один, все | 22 инварианта | чисто | 20 844 656 | 105 663 572 | 27 | 39 мин |
| `two` | с правкой | пул | 2 | два, суженные | 22 инварианта | чисто | 7 834 584 | 35 915 975 | 23 | 25 мин |
| `livefix` | с правкой | пул | 2 | один, `debounce`, `join` и `replace` | `CloseEnds`, `NoStarve` | чисто | 2 276 892 | 11 161 340 | 23 | 36 мин |

`found` и мутации идут на одном потоке, чтобы трасса была кратчайшей,
остальные — на нескольких. Окно строки прибавило к `small` около 15 %
состояний, к `both` — около 25 %: в прошлой записи у них 2,27 миллиона и 16,6
миллиона.

Полная живость пула с правкой, `livep`, не пройдена. Одним прогоном на четырёх
потоках она за час прошла 3,5 миллиона различных состояний, и очередь TLC
держалась около 1,3 миллиона. Четырьмя частями по таймингу, как в прошлой
записи `livel`, она за 40 минут прошла по 1,4 миллиона в каждой части,
и в конце части шли по десять тысяч состояний в минуту, а их очереди росли.
Прогоны остановлены, и до полного прогона живость с правкой проверял `livefix`
на том тайминге, где модель кода её роняет, с политиками событий `join`
и `replace`: отменой группу из строки снимают при любой политике, а переносит
её `replace`.

Полный прогон `livep` прошёл 2026-11-30 по слову владельца «не жди машину, гони
живость сейчас», рядом с чужим прогоном TLC: шесть потоков, куча 14 ГБ
и живость, проверенная один раз в конце, `-lncheck final`. Промежуточные
проверки живости и тормозили прежние прогоны: каждая шла дольше предыдущей.
Итог — «No error has been found»: 69 766 138 состояний, 14 301 864 различных,
глубина 23, граф живости из 42 905 592 узлов разобран за 14 минут, весь
прогон — 2 часа 22 минуты. `CloseEnds` и `NoStarve` держатся на пуле с правкой
на всех четырёх политиках, четырёх таймингах и трёх политиках событий.

Все 27 мутаций прошлой записи перепрогнаны на модели с правкой, на тех же
настройках. Каждую ловит тот же инвариант, что и прежде. Трассы 22 мутаций
той же длины, пять стали на одно состояние длиннее: `noPumpOnEnd` — 9,
`noPumpOnUnlink` и `noPumpOnDrainDrop` — 7, `noPumpOnDebounce`
и `noPumpOnThrottle` — 6. Во всех пяти застрявшую очередь оставляет пустой шаг,
а он теперь два хода, `Step` и `LineSaid`.

## Чего модель не видит

- Вызовы из `==` и `hashCode` ключа: они идут посреди `_takeNext`, `_unlink`
  и `_release`, и модель их не делит.
- Вызовы API изнутри другого вызова API: строки `Solo.debug` звучат и посреди
  `enqueue`, `close` и записи состояния, а модель делает каждый вызов одним
  ходом. Сверка шла по проходу насоса, а не по вызовам API.
- Три задачи на модели с окном строки: `pool` и `lane` прошлой записи
  не перепрогонялись.
- Три накопителя: проверены один и два.
- Всё, чего не видела модель с одним накопителем, кроме второго накопителя:
  время, значения событий, `seed`, `merge`, подмена `enqueueJob`, дети,
  `timeout`, ошибки тел, порядок микрозадач, больше одной линии и одного пула,
  третий ключ. Второй накопитель — только на суженной настройке.

## Вывод

Окно строки — одна переменная и одно действие, `said` и `LineSaid`. С ними
модель впервые нашла дыру в коде: пул, чей пустой шаг говорит строку
`Solo.debug`, не будит насос на снятие или перенос задачи из этой строки.
Модель с одним ходом на пустой шаг дыры не видела: в ней шаг кончался в тот же
ход, в котором ничего не нашёл. Трасса TLC — семь состояний, зонд в коде её
повторил, и в одном из двух исходов контроллер стоит навсегда.

Дыра узкая: нужен колбэк `Solo.debug`, который сам зовёт API того же пула.
Правка тоже узкая, на одну строку в `_fillPool`. Модель с ней на двух задачах
держит все 22 инварианта на пуле, на двух ядрах и с двумя накопителями, ловит
все 27 мутаций и держит живость на сценарии находки, а 2026-11-30 и полную
живость пула. Вносить правку в код — решение владельца.

Второй накопитель нового не нашёл: два накопителя на одном пуле держат все 22
инварианта.

## Как запустить

TLC 2.19 и Java — те же, что в черновике. Текст модели из последнего раздела
ложится в `SoloQueue.tla`, настройки — рядом в `<имя>.cfg`; команда та же, что
в `2026-11-28-solo-queue-tla-accumulators-report.md`.

Настройки — те же, что там, с одной новой строкой после `MUT = "none"`:
`FIXLINE = TRUE` — модель с правкой — или `FIXLINE = FALSE` — модель кода. Без
этой строки TLC не стартует. Настройки этой записи:

- `small`, `both`, мутации — как в прошлой записи, с `FIXLINE = TRUE`;
- `livep` — как в прошлой записи, с `FIXLINE = TRUE`; гоняется
  с `-lncheck final`;
- `found` — `small.cfg` с `FIXLINE = FALSE`, гоняется с `-workers 1`;
- `livefound` — `livep.cfg` с `FIXLINE = FALSE`, `ATIMES = {"debounce"}`
  и `APOLS = {"join"}`; `livefix` — она же с `FIXLINE = TRUE`
  и `APOLS = {"join", "replace"}`;
- `two` — `small.cfg` с `POLS = {"seq"}`, `ACCS = {a1, a2}` и `ACNS = {TRUE}`.

## Зонд

Зонд лежал в `packages/solo/test/` и гонялся из `packages/solo` командой
`dart test <файл>`. Под гитом его нет: он ждёт решения владельца о правке.

```dart
// Probe: caller's code that runs at the end of an empty step of a pool,
// through Solo.debug, removes or moves a waiting group of a key.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:solo/solo.dart';
import 'package:test/test.dart';

final class _Pools extends SoloLanes<int> {
  _Pools() : super(0) {
    pool('p', concurrency: 2);
  }

  SoloPool<int> get only => pools.single;
}

void main() {
  tearDown(() => Solo.debug = null);

  for (final move in [false, true]) {
    test(move ? 'move from the line' : 'remove from the line', () {
      fakeAsync((async) {
        final controller = _Pools();
        final pool = controller.only;
        final log = <String>[];
        final lines = <String>[];
        final likes = pool.collect<int, bool, void>(
          key: 'a',
          policy: move ? AccumulationPolicy.replace : AccumulationPolicy.join,
          timing: AccumulationTiming.debounce(
            const Duration(milliseconds: 300),
          ),
          (ctx, events) async => log.add(
            'start group ${async.elapsed.inMilliseconds}',
          ),
        );
        final group = likes.add(true);
        pool.enqueue<int, void>(
          key: 'a',
          (ctx) async => log.add('start a ${async.elapsed.inMilliseconds}'),
        );
        var done = false;
        Solo.debug = (line) {
          lines.add(line);
          if (done || !line.contains('queue has no ready jobs')) return;
          done = true;
          if (move) {
            likes.add(false);
          } else {
            pool.queue.remove(group);
          }
        };
        async.flushMicrotasks();
        Solo.debug = null;
        async.elapse(const Duration(milliseconds: 100));
        print('lines: ${lines.join(' | ')}');
        print('log at 100: $log');
        async.elapse(const Duration(seconds: 1));
        print('log at 1100: $log');
      });
    });
  }
}
```

## Текст модели

```tla
----------------------------- MODULE SoloQueue -----------------------------
(* The queue of solo 2.1 by its code: a lane and a pool of SoloLanes, the
   four policies, the window of the start rules, the pump, cancelAll, close
   and the drain, and the accumulators: their groups, the three policies of
   an event and the timing that keeps a group waiting for its window. The
   caller's code the pass runs may call the API between any two moves of
   the pass, the line of Solo.debug at the end of an empty step included.
   No bodies: a running job ends when TLC lets it, and a write of the state
   may cancel it by its keepWhile at any moment. No time: a timer fires
   when TLC lets it.                                                       *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS JOBS, KEYS, NOKEY, SETUP, PCAP, POLS, ACCS, ATIMES, APOLS, ACNS,
          MERGES, MUT, FIXLINE

\* The cores in the order of declaration, as the pump walks them.
Order == CASE SETUP = "pool" -> <<"P">>
           [] SETUP = "lane" -> <<"L">>
           [] OTHER -> <<"L", "P">>
Cores == {Order[i] : i \in 1..Len(Order)}
IsPool(c) == c = "P"
Cap(c) == IF IsPool(c) THEN PCAP ELSE 1

VARIABLES
  st,      \* "new", "queued", "window" (rules asked), "running", "done"
  co,      \* the core the job was enqueued in, "none" before
  ky,      \* its key, NOKEY for none
  pl,      \* its policy: "seq", "drop", "keep", "restart"
  cn,      \* cancellable
  pos,     \* its place in the queue of its core
  lo, hi,  \* the places last given to `first: true` and to the tail
  mk,      \* a cancellation the running job took: "no", "request", "rule"
  out,     \* outcome: "none", "done", "cancelled"
  rs,      \* reason of the cancellation
  ac,      \* the accumulator the job is a group of, "none" for a plain job
  af,      \* every accumulator: its core, key, timing, policy, cancellable
  open,    \* the group takes events
  deb,     \* its debounce timer: 0 none, 1 counting from its last event,
           \* 2 counting from an earlier one
  thr,     \* the interval timer of the accumulator runs
  ev,      \* the events joined to groups, counted only when MERGES > 0
  cl,      \* "open", "draining", "cancelling", "closed"
  due,     \* a pump is scheduled
  pass,    \* the cores the running pass has yet to step, the head in its step
  drained, \* cores this pass found drained
  lch,     \* the step of the head core launched a job
  win,     \* the job whose start rules are asked, or "none"
  said,    \* the step of the head core took nothing and says so to the
           \* caller's Solo.debug
  kob,     \* ghost: a job of a pool was taken while one of its key queued
           \* before it
  fob,     \* ghost: a job was taken while a ready one queued before it
  klb,     \* ghost: a keepLatest or restart job left an older one queued
  rcb,     \* ghost: a restart job left the running job of its key unasked
  stopped, \* ghost: a close that cancels came
  ths,     \* ghost: the interval the last start of a group began is not over
  seb,     \* ghost: an event joined a sealed group
  atb,     \* ghost: an event of `adjacent` joined a group off the tail
  tsb,     \* ghost: a throttle group started in the interval of the last one
  dwb      \* ghost: a debounce group went out before a pause after its last
           \* event

vars == <<st, co, ky, pl, cn, pos, lo, hi, mk, out, rs, ac, af, open, deb,
          thr, ev, cl, due, pass, drained, lch, win, said, kob, fob, klb, rcb,
          stopped, ths, seb, atb, tsb, dwb>>

\* What no job action touches.
pump == <<cl, pass, drained, lch, win, said, kob, fob, klb, rcb, stopped>>
jobFix == <<co, ky, pl, cn, pos, lo, hi>>
\* What only an event of an accumulator touches.
grpFix == <<ac, af, ev, seb, atb>>
\* The timers of the accumulators with the ghosts they feed.
tim == <<thr, ths, tsb, dwb>>

-----------------------------------------------------------------------------
Live(j) == st[j] \in {"queued", "window", "running"}
GoingOn(j) == Live(j) /\ mk[j] = "no"
Queued(c) == {j \in JOBS : st[j] = "queued" /\ co[j] = c}
Running(c) == {j \in JOBS : st[j] = "running" /\ co[j] = c}
Busy(c) == {j \in JOBS : st[j] \in {"window", "running"} /\ co[j] = c}
Draining == cl = "draining"
\* The pool knows it is in its step until the step returns, its last line
\* included; FIXLINE is the fix that makes it know no longer there.
InStep(c) == /\ pass # <<>> /\ Head(pass) = c
             /\ (FIXLINE => ~said)

\* A key is held by the job of the pool that runs with it or whose rules are
\* asked; a cancelled one that winds down holds it still.
Held(c, k) ==
  \E h \in JOBS : /\ co[h] = c /\ ky[h] = k /\ st[h] \in {"window", "running"}
                  /\ (MUT = "cancelledFreesKey" => mk[h] = "no")

Full(c) ==
  CASE MUT = "poolOverfill" /\ IsPool(c) -> Cardinality(Running(c)) > Cap(c)
    [] MUT = "laneTwo" /\ ~IsPool(c) -> FALSE
    [] OTHER -> Cardinality(Running(c)) >= Cap(c)

\* The head of its key: no job of the key is queued before it.
KeyHead(c, j) ==
  \A y \in Queued(c) : (y # j /\ ky[y] = ky[j]) =>
    IF MUT = "keyStack" THEN pos[y] < pos[j] ELSE pos[y] > pos[j]

\* A group is out of its window when its timing lets it go: at once without
\* one, after the pause of a debounce, outside the interval of a throttle.
GReady(j) ==
  \/ ac[j] = "none"
  \/ CASE af[ac[j]].time = "none" -> TRUE
       [] af[ac[j]].time = "debounce" ->
            deb[j] = 0 \/ MUT = "debounceIgnored"
       [] OTHER -> ~thr[ac[j]] \/ MUT = "throttleIgnored"

\* The candidates of a pool: the head of every free key and every job
\* without a key, a group waiting for its window among them.
Cand(c) ==
  {j \in Queued(c) :
     \/ ky[j] = NOKEY
     \/ KeyHead(c, j) /\ (MUT = "keyNotHeld" \/ ~Held(c, ky[j]))}

\* The jobs the pump may take next: in a lane the first job of the queue out
\* of its window, in a pool every candidate out of its window.
Ready(c) ==
  IF IsPool(c)
  THEN {j \in Cand(c) : GReady(j)}
  ELSE {j \in Queued(c) :
          GReady(j) /\ \A y \in Queued(c) : GReady(y) => pos[y] >= pos[j]}

\* The first of them in the queue.
Pick(c) ==
  IF MUT = "pickLast"
  THEN CHOOSE j \in Ready(c) : \A y \in Ready(c) : pos[j] >= pos[y]
  ELSE CHOOSE j \in Ready(c) : \A y \in Ready(c) : pos[j] <= pos[y]

\* A job that ends off the queue brings the pump back in a drain; so does the
\* removal or the move of a pool's candidate that has a job of its key behind
\* it, made outside the step of that pool.
WakeDrain(D) == D # {} /\ Draining /\ MUT # "noPumpOnDrainDrop"
UnlinkWakes(D) ==
  /\ MUT # "noPumpOnUnlink"
  /\ \E x \in D : /\ st[x] = "queued" /\ IsPool(co[x]) /\ ~InStep(co[x])
                  /\ x \in Cand(co[x]) /\ ky[x] # NOKEY
                  /\ \E y \in Queued(co[x]) : y # x /\ ky[y] = ky[x]

\* The groups of D let go of their events and of their debounce timers.
Released(D) ==
  /\ open' = [y \in JOBS |-> IF y \in D THEN FALSE ELSE open[y]]
  /\ deb' = [y \in JOBS |-> IF y \in D THEN 0 ELSE deb[y]]

\* Dropping a queued group leaves the interval of its accumulator running.
ThrAfterDrop(D) ==
  [a \in ACCS |->
     IF /\ MUT = "dropStopsInterval"
        /\ \E y \in D : ac[y] = a /\ st[y] = "queued"
     THEN FALSE ELSE thr[a]]

\* An accumulator is idle with no group of its own queued or running; one
\* in the window of its rules is neither.
Idle(a) == ~\E y \in JOBS : ac[y] = a /\ st[y] \in {"queued", "running"}

\* The group an event of `a` joins: for `adjacent` the job at the tail of the
\* queue if it is an open group of `a`, for the others the last open group of
\* `a` in the queue. With none the event makes a group of its own.
Joinable(a, y) == ac[y] = a /\ (open[y] \/ MUT = "joinSealed")
Candidates(a) ==
  LET c == af[a].core IN
  IF af[a].pol = "adjacent" /\ MUT # "adjacentAsJoin"
  THEN {y \in Queued(c) :
          Joinable(a, y) /\ \A z \in Queued(c) : pos[z] <= pos[y]}
  ELSE {y \in Queued(c) :
          Joinable(a, y) /\ \A z \in Queued(c) : Joinable(a, z) =>
                                                   pos[z] <= pos[y]}

-----------------------------------------------------------------------------
Init ==
  /\ st = [j \in JOBS |-> "new"]
  /\ co = [j \in JOBS |-> "none"]
  /\ ky = [j \in JOBS |-> NOKEY]
  /\ pl = [j \in JOBS |-> "seq"]
  /\ cn = [j \in JOBS |-> TRUE]
  /\ pos = [j \in JOBS |-> 0]
  /\ lo = 0 /\ hi = 0
  /\ mk = [j \in JOBS |-> "no"]
  /\ out = [j \in JOBS |-> "none"]
  /\ rs = [j \in JOBS |-> "none"]
  /\ ac = [j \in JOBS |-> "none"]
  /\ af \in [ACCS -> [core : Cores, key : KEYS \cup {NOKEY}, time : ATIMES,
                      pol : APOLS, cn : ACNS]]
  /\ open = [j \in JOBS |-> FALSE]
  /\ deb = [j \in JOBS |-> 0]
  /\ thr = [a \in ACCS |-> FALSE]
  /\ ev = 0
  /\ cl = "open" /\ due = FALSE /\ pass = <<>> /\ drained = 0 /\ lch = FALSE
  /\ win = "none" /\ said = FALSE
  /\ kob = FALSE /\ fob = FALSE /\ klb = FALSE /\ rcb = FALSE
  /\ stopped = FALSE
  /\ ths = [a \in ACCS |-> FALSE]
  /\ seb = FALSE /\ atb = FALSE /\ tsb = FALSE /\ dwb = FALSE

\* enqueueJob: refused when closed, a duplicate for `droppable`, otherwise
\* queued; `keepLatest` and `restart` remove the queued jobs of the key, the
\* one in the window included, but not a `cancellable: false` one; `restart`
\* asks the running job of the key to cancel. An event of an accumulator
\* after a close is such a refused job as well.
Enqueue(j) ==
  /\ st[j] = "new"
  /\ \E c \in Cores, k \in KEYS \cup {NOKEY}, p \in POLS, b \in BOOLEAN,
        f \in BOOLEAN :
       /\ p # "seq" => k # NOKEY
       /\ co' = [co EXCEPT ![j] = c]
       /\ ky' = [ky EXCEPT ![j] = k]
       /\ pl' = [pl EXCEPT ![j] = p]
       /\ cn' = [cn EXCEPT ![j] = b]
       /\ LET closed == cl # "open"
              twin(o) == /\ co[o] = c /\ ky[o] = k /\ GoingOn(o)
                         /\ (MUT = "dupQueueOnly" => st[o] = "queued")
              dup == /\ ~closed \/ Draining
                     /\ p = "drop"
                     /\ \E o \in JOBS : twin(o)
          IN IF closed \/ dup
             THEN /\ st' = [st EXCEPT ![j] = "done"]
                  /\ out' = [out EXCEPT ![j] = "cancelled"]
                  /\ rs' = [rs EXCEPT ![j] =
                              IF dup THEN "dup" ELSE "closedEnq"]
                  /\ due' = (due \/ WakeDrain({j}))
                  /\ UNCHANGED <<pos, lo, hi, mk, klb, rcb, open, deb, thr>>
             ELSE
               LET np == IF f THEN lo - 1 ELSE hi + 1
                   Rm == IF /\ p \in {"keep", "restart"}
                            /\ MUT # "keepSparesQueue"
                         THEN {y \in JOBS \ {j} :
                                 /\ co[y] = c /\ ky[y] = k /\ cn[y]
                                 /\ st[y] \in {"queued", "window"}}
                         ELSE {}
                   Tg == IF p = "restart" /\ MUT # "restartNoCancel"
                         THEN {h \in Running(c) :
                                 ky[h] = k /\ cn[h] /\ mk[h] = "no"}
                         ELSE {}
               IN /\ st' = [y \in JOBS |->
                              IF y = j THEN "queued"
                              ELSE IF y \in Rm THEN "done" ELSE st[y]]
                  /\ pos' = [pos EXCEPT ![j] = np]
                  /\ lo' = IF f THEN np ELSE lo
                  /\ hi' = IF f THEN hi ELSE np
                  /\ out' = [y \in JOBS |->
                               IF y \in Rm THEN "cancelled" ELSE out[y]]
                  /\ rs' = [y \in JOBS |->
                              IF y \in Rm \cup Tg THEN "replaced" ELSE rs[y]]
                  /\ mk' = [y \in JOBS |->
                              IF y \in Tg THEN "request" ELSE mk[y]]
                  /\ due' = TRUE
                  /\ Released(Rm)
                  /\ thr' = ThrAfterDrop(Rm)
                  \* Checked here: a job queued later comes after this one.
                  /\ klb' = (klb \/ /\ p \in {"keep", "restart"}
                                    /\ \E y \in JOBS \ {j} :
                                         /\ st'[y] \in {"queued", "window"}
                                         /\ co[y] = c /\ ky[y] = k /\ cn[y])
                  /\ rcb' = (rcb \/ /\ p = "restart"
                                    /\ \E h \in Running(c) :
                                         ky[h] = k /\ cn[h] /\ mk'[h] = "no")
  /\ UNCHANGED <<grpFix, cl, pass, drained, lch, win, said, kob, fob, stopped,
                 ths, tsb, dwb>>

\* add() of an accumulator with no group to join: a new group goes to the
\* tail as a sequential job of the accumulator's key; a debounce starts its
\* timer, and a throttle with `startAtOnce: false` starts the interval when
\* the accumulator is idle and none runs.
AddNew(j, a) ==
  /\ st[j] = "new" /\ cl = "open"
  /\ Candidates(a) = {}
  /\ LET f == af[a] IN
       /\ st' = [st EXCEPT ![j] = "queued"]
       /\ co' = [co EXCEPT ![j] = f.core]
       /\ ky' = [ky EXCEPT ![j] = f.key]
       /\ cn' = [cn EXCEPT ![j] = f.cn]
       /\ pos' = [pos EXCEPT ![j] = hi + 1]
       /\ hi' = hi + 1
       /\ ac' = [ac EXCEPT ![j] = a]
       /\ open' = [open EXCEPT ![j] = TRUE]
       /\ deb' = [deb EXCEPT ![j] = IF f.time = "debounce" THEN 1 ELSE 0]
       /\ thr' = IF f.time = "late" /\ Idle(a)
                 THEN [thr EXCEPT ![a] = TRUE] ELSE thr
  /\ due' = TRUE
  /\ UNCHANGED <<pl, lo, mk, out, rs, af, ev, seb, atb, pump, ths, tsb, dwb>>

\* add() that joins a group: the group keeps its job, `replace` moves it to
\* the tail, and a debounce counts its pause again from this event.
Merge(a) ==
  /\ cl = "open"
  /\ (MERGES = 0 \/ ev < MERGES)
  /\ Candidates(a) # {}
  /\ LET x == CHOOSE y \in Candidates(a) : TRUE
         f == af[a]
     IN /\ seb' = (seb \/ ~open[x])
        /\ atb' = (atb \/ /\ f.pol = "adjacent"
                          /\ \E z \in Queued(f.core) : pos[z] > pos[x])
        /\ IF f.pol = "replace"
           THEN /\ pos' = [pos EXCEPT ![x] = hi + 1]
                /\ hi' = hi + 1
                /\ due' = (due \/ UnlinkWakes({x}))
           ELSE UNCHANGED <<pos, hi, due>>
        /\ deb' = IF f.time = "debounce" /\ open[x]
                  THEN [deb EXCEPT ![x] =
                          IF MUT = "noRestart" /\ deb[x] # 0 THEN 2 ELSE 1]
                  ELSE deb
  /\ ev' = IF MERGES = 0 THEN ev ELSE ev + 1
  /\ UNCHANGED <<st, co, ky, pl, cn, lo, mk, out, rs, ac, af, open, thr,
                 pump, ths, tsb, dwb>>

\* cancel() of one job: a queued one, or the one in the window, ends; a
\* running one takes it; `cancellable: false` refuses either way.
CancelJob(j) ==
  /\ cn[j]
  /\ \/ /\ st[j] \in {"queued", "window"}
        /\ st' = [st EXCEPT ![j] = "done"]
        /\ out' = [out EXCEPT ![j] = "cancelled"]
        /\ rs' = [rs EXCEPT ![j] = "manual"]
        /\ due' = (due \/ WakeDrain({j}) \/ UnlinkWakes({j}))
        /\ Released({j})
        /\ thr' = ThrAfterDrop({j})
        /\ UNCHANGED mk
     \/ /\ st[j] = "running" /\ mk[j] = "no"
        /\ mk' = [mk EXCEPT ![j] = "request"]
        /\ rs' = [rs EXCEPT ![j] = "manual"]
        /\ UNCHANGED <<st, out, due, open, deb, thr>>
  /\ UNCHANGED <<jobFix, grpFix, pump, ths, tsb, dwb>>

\* A write of the state, by another job or by externalSetState, whose
\* keepWhile this running job refuses: the rules go past `cancellable: false`.
RuleCancel(j) ==
  /\ st[j] = "running" /\ mk[j] = "no"
  /\ mk' = [mk EXCEPT ![j] = "rule"]
  /\ rs' = [rs EXCEPT ![j] = "keep"]
  /\ UNCHANGED <<st, out, due, jobFix, grpFix, open, deb, tim, pump>>

\* cancelAll: every queue with the window, then every running job.
CancelAll ==
  \E force \in BOOLEAN :
    LET D == {y \in JOBS : st[y] \in {"queued", "window"} /\ (force \/ cn[y])}
        R == {y \in JOBS : st[y] = "running" /\ cn[y] /\ mk[y] = "no"}
    IN /\ D \cup R # {}
       /\ st' = [y \in JOBS |-> IF y \in D THEN "done" ELSE st[y]]
       /\ out' = [y \in JOBS |-> IF y \in D THEN "cancelled" ELSE out[y]]
       /\ rs' = [y \in JOBS |-> IF y \in D \cup R THEN "manual" ELSE rs[y]]
       /\ mk' = [y \in JOBS |-> IF y \in R THEN "request" ELSE mk[y]]
       /\ due' = (due \/ WakeDrain(D) \/ UnlinkWakes(D))
       /\ Released(D)
       /\ thr' = ThrAfterDrop(D)
       /\ UNCHANGED <<jobFix, grpFix, pump, ths, tsb, dwb>>

\* close() and close() over a drain: every timer goes down, the window and
\* every queue are dropped without asking, every running job is asked; a
\* refusing one is waited for.
StopWork ==
  LET D == {y \in JOBS : st[y] \in {"queued", "window"}
                         /\ (MUT = "closeKeepsQueue" => st[y] = "window")}
      R == {y \in JOBS : st[y] = "running" /\ mk[y] = "no"
                         /\ (cn[y] \/ MUT = "closeIgnoresRefusal")}
      keep == MUT = "closeKeepsTimers"
  IN /\ st' = [y \in JOBS |-> IF y \in D THEN "done" ELSE st[y]]
     /\ out' = [y \in JOBS |-> IF y \in D THEN "cancelled" ELSE out[y]]
     /\ rs' = [y \in JOBS |-> IF y \in D \cup R THEN "closed" ELSE rs[y]]
     /\ mk' = [y \in JOBS |-> IF y \in R THEN "request" ELSE mk[y]]
     /\ open' = [y \in JOBS |-> IF y \in D THEN FALSE ELSE open[y]]
     /\ deb' = [y \in JOBS |-> IF keep /\ y \notin D THEN deb[y] ELSE 0]
     /\ thr' = IF keep THEN thr ELSE [a \in ACCS |-> FALSE]
     /\ ths' = IF keep THEN ths ELSE [a \in ACCS |-> FALSE]
     /\ cl' = "cancelling"
     /\ stopped' = TRUE
     /\ UNCHANGED <<jobFix, grpFix, due, pass, drained, lch, win, said, kob,
                    fob, klb, rcb, tsb, dwb>>

\* close(mode: drain): no new root job, the queues run, the pump is due.
Drain ==
  /\ cl = "open"
  /\ cl' = "draining"
  /\ due' = TRUE
  /\ IF MUT = "drainDropsQueue"
     THEN LET D == {y \in JOBS : st[y] = "queued"}
          IN /\ st' = [y \in JOBS |-> IF y \in D THEN "done" ELSE st[y]]
             /\ out' = [y \in JOBS |-> IF y \in D THEN "cancelled" ELSE out[y]]
             /\ rs' = [y \in JOBS |-> IF y \in D THEN "closed" ELSE rs[y]]
             /\ Released(D)
     ELSE UNCHANGED <<st, out, rs, open, deb>>
  /\ UNCHANGED <<jobFix, grpFix, mk, tim, pass, drained, lch, win, said, kob,
                 fob, klb, rcb, stopped>>

Close == Drain \/ (cl \in {"open", "draining"} /\ StopWork)

-----------------------------------------------------------------------------
\* The timers fire in their own turn of the event loop, never in a pass.
\* The debounce timer seals its group and brings the pump back.
DebounceFires(j) ==
  /\ deb[j] # 0 /\ pass = <<>>
  /\ deb' = [deb EXCEPT ![j] = 0]
  /\ open' = [open EXCEPT ![j] = FALSE]
  /\ dwb' = (dwb \/ deb[j] = 2)
  /\ due' = IF MUT = "noPumpOnDebounce" THEN due ELSE TRUE
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, thr, ths, tsb, pump>>

\* The interval ends; the pump comes back if the core has a free place and
\* a group of the accumulator waits in its queue.
ThrottleFires(a) ==
  /\ thr[a] /\ pass = <<>>
  /\ thr' = [thr EXCEPT ![a] = FALSE]
  /\ ths' = [ths EXCEPT ![a] = FALSE]
  /\ due' = (due \/ /\ MUT # "noPumpOnThrottle"
                    /\ ~Full(af[a].core)
                    /\ \E y \in JOBS : ac[y] = a /\ st[y] = "queued")
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tsb, dwb, pump>>

-----------------------------------------------------------------------------
\* The pump: a microtask, one pass over the cores in their order.
PassStart ==
  /\ due /\ pass = <<>>
  /\ due' = FALSE /\ pass' = Order /\ drained' = 0 /\ lch' = FALSE
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, cl, win,
                 said, kob, fob, klb, rcb, stopped>>

\* The step of the head core is over: on to the next core; the pass that found
\* every core drained ends the drain and takes the timers left down.
Advance(d) ==
  LET ends == Tail(pass) = <<>> /\ Draining /\ drained + d = Len(Order)
  IN /\ pass' = Tail(pass)
     /\ drained' = drained + d
     /\ lch' = FALSE
     /\ cl' = IF ends THEN "closed" ELSE cl
     /\ thr' = IF ends THEN [a \in ACCS |-> FALSE] ELSE thr
     /\ ths' = IF ends THEN [a \in ACCS |-> FALSE] ELSE ths

\* One move of the step of the head core: stop on a close that cancels, end
\* the step on a full core, or on an empty choice once it is drained, say an
\* empty choice otherwise, or take the next job into the window of its rules,
\* sealing it if it is a group.
Step ==
  /\ pass # <<>> /\ win = "none" /\ ~said
  /\ LET c == Head(pass) IN
     CASE cl \in {"cancelling", "closed"} ->
            /\ pass' = <<>>
            /\ UNCHANGED <<st, drained, lch, cl, win, said, kob, fob, open,
                           deb, tim>>
       [] Full(c) ->
            /\ Advance(IF MUT = "drainEndsEarly" /\ ~IsPool(c) /\ Draining
                          /\ Queued(c) = {} THEN 1 ELSE 0)
            /\ UNCHANGED <<st, win, said, kob, fob, open, deb, tsb, dwb>>
       [] Ready(c) # {} ->
            LET x == Pick(c)
                seal == MUT # "noSealOnTake"
            IN
              /\ st' = [st EXCEPT ![x] = "window"]
              /\ win' = x
              /\ open' = [open EXCEPT ![x] = IF seal THEN FALSE ELSE open[x]]
              /\ deb' = [deb EXCEPT ![x] = IF seal THEN 0 ELSE deb[x]]
              /\ dwb' = (dwb \/ deb[x] # 0)
              /\ kob' = (kob \/ \E y \in Queued(c) :
                           /\ IsPool(c) /\ y # x /\ ky[x] # NOKEY
                           /\ ky[y] = ky[x] /\ pos[y] < pos[x])
              /\ fob' = (fob \/ \E y \in Ready(c) : pos[y] < pos[x])
              /\ UNCHANGED <<pass, drained, lch, cl, said, thr, ths, tsb>>
       [] /\ Draining /\ Queued(c) = {}
          /\ (IsPool(c) => ~lch /\ Running(c) = {}) ->
            /\ Advance(1)
            /\ UNCHANGED <<st, win, said, kob, fob, open, deb, tsb, dwb>>
       [] OTHER ->
            /\ said' = TRUE
            /\ UNCHANGED <<st, pass, drained, lch, cl, win, kob, fob, open,
                           deb, tim>>
  /\ UNCHANGED <<jobFix, mk, out, rs, grpFix, due, klb, rcb, stopped>>

\* The empty step has said its line, and the caller's code in Solo.debug has
\* done whatever it did: the step returns.
LineSaid ==
  /\ said
  /\ said' = FALSE
  /\ Advance(0)
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, due, win, kob,
                 fob, klb, rcb, stopped, tsb, dwb>>

\* The rules of the job in the window answer: it starts, or it is turned down.
\* The start of a throttle group begins the interval of its accumulator
\* again; a refusal begins none.
Decide ==
  /\ win # "none" /\ st[win] = "window"
  /\ LET a == ac[win] IN
     \/ /\ st' = [st EXCEPT ![win] = "running"]
        /\ lch' = TRUE
        /\ IF a # "none" /\ af[a].time \in {"throttle", "late"}
           THEN /\ thr' = [thr EXCEPT ![a] = TRUE]
                /\ ths' = [ths EXCEPT ![a] = TRUE]
                /\ tsb' = (tsb \/ ths[a])
           ELSE UNCHANGED <<thr, ths, tsb>>
        /\ UNCHANGED <<out, rs, due, open, deb>>
     \/ /\ st' = [st EXCEPT ![win] = "done"]
        /\ out' = [out EXCEPT ![win] = "cancelled"]
        /\ rs' = [rs EXCEPT ![win] = "rules"]
        /\ due' = (due \/ WakeDrain({win}))
        /\ Released({win})
        /\ UNCHANGED <<lch, thr, ths, tsb>>
  /\ win' = "none"
  /\ UNCHANGED <<jobFix, mk, grpFix, cl, pass, drained, said, kob, fob, klb,
                 rcb, stopped, dwb>>

\* The rules ended their own job, by a cancel, cancelAll or close made from
\* in there: the step goes on without launching it.
WindowEnded ==
  /\ win # "none" /\ st[win] = "done"
  /\ win' = "none"
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, cl, due,
                 pass, drained, lch, said, kob, fob, klb, rcb, stopped>>

\* A running job ends, never in the synchronous code of a pass; a taken
\* cancellation decides its outcome. Its end brings the pump back.
BodyEnd(j) ==
  /\ st[j] = "running" /\ pass = <<>>
  /\ st' = [st EXCEPT ![j] = "done"]
  /\ out' = [out EXCEPT ![j] =
               IF mk[j] # "no" /\ MUT # "markIgnored"
               THEN "cancelled" ELSE "done"]
  /\ due' = IF MUT = "noPumpOnEnd" THEN due ELSE TRUE
  /\ Released({j})
  /\ UNCHANGED <<jobFix, mk, rs, grpFix, tim, pump>>

\* A close that cancels finishes once the last running job is over.
FinishClose ==
  /\ cl = "cancelling" /\ pass = <<>>
  /\ \A j \in JOBS : st[j] # "running"
  /\ cl' = "closed"
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due, pass,
                 drained, lch, win, said, kob, fob, klb, rcb, stopped>>

Next ==
  \/ \E j \in JOBS : Enqueue(j) \/ CancelJob(j) \/ RuleCancel(j) \/ BodyEnd(j)
                     \/ DebounceFires(j)
  \/ \E j \in JOBS, a \in ACCS : AddNew(j, a)
  \/ \E a \in ACCS : Merge(a) \/ ThrottleFires(a)
  \/ CancelAll \/ Close
  \/ PassStart \/ Step \/ LineSaid \/ Decide \/ WindowEnded \/ FinishClose

Fair ==
  /\ WF_vars(PassStart) /\ WF_vars(Step) /\ WF_vars(Decide)
  /\ WF_vars(LineSaid) /\ WF_vars(WindowEnded) /\ WF_vars(FinishClose)
  /\ \A j \in JOBS : WF_vars(BodyEnd(j)) /\ WF_vars(DebounceFires(j))
  /\ \A a \in ACCS : WF_vars(ThrottleFires(a))

Spec == Init /\ [][Next]_vars /\ Fair

-----------------------------------------------------------------------------
\* Every job has an outcome once it is over, and only then.
OneOutcome == \A j \in JOBS : (st[j] = "done") <=> (out[j] # "none")

\* Invariant 1: a lane runs one root job at a time, the window included.
LaneSerial ==
  \A c \in Cores : ~IsPool(c) => Cardinality(Busy(c)) <= 1

\* A pool runs no more than `concurrency` root jobs, the window included.
PoolBound ==
  \A c \in Cores : IsPool(c) => Cardinality(Busy(c)) <= Cap(c)

\* Two jobs of one key never run together in a pool.
KeyAlone ==
  \A c \in Cores, k \in KEYS :
    IsPool(c) => Cardinality({j \in Busy(c) : ky[j] = k}) <= 1

\* The order of a key in a pool is strict: no job starts while one of its
\* key queued before it waits, a group waiting for its window included.
KeyOrder == ~kob

\* Only a job that waits for its key or its window is overtaken: none starts
\* while a ready one queued before it.
NoOvertake == ~fob

\* Invariant 3: a job that took a cancellation ends Cancelled.
MarkDecides ==
  \A j \in JOBS : st[j] = "done" /\ mk[j] # "no" => out[j] = "cancelled"

\* `cancellable: false` refuses every cancellation but that of the rules.
RefusalHolds ==
  \A j \in JOBS : ~cn[j] => mk[j] \in {"no", "rule"}

\* `droppable` hands back the live job of the key, so two droppable jobs of
\* one key never go on in one core together.
DroppableAlone ==
  \A c \in Cores, k \in KEYS :
    Cardinality({j \in JOBS : co[j] = c /\ ky[j] = k /\ pl[j] = "drop"
                              /\ GoingOn(j)}) <= 1

\* After a `keepLatest` or `restart` job was queued, no cancellable job of its
\* key queued before it still waits.
KeepLatest == ~klb

\* A cancellable job of the key that ran when a `restart` job was queued has
\* been asked to cancel.
RestartCancels == ~rcb

\* After a close that cancels nothing waits in a queue or a window.
NothingQueuedAfterStop ==
  cl \in {"cancelling", "closed"} =>
    \A j \in JOBS : st[j] \notin {"queued", "window"}

\* Invariant 7: a closed controller has nothing left.
ClosedQuiet == cl = "closed" => \A j \in JOBS : st[j] \in {"new", "done"}

\* A drain drops nothing it accepted: only a close that cancels drops.
DrainKeeps == ~stopped => \A j \in JOBS : rs[j] # "closed"

\* Whenever nothing runs synchronously and no pump is due, no core has a free
\* place and a ready job: the queue does not stand still.
NoIdleStall ==
  (pass = <<>> /\ ~due /\ cl \in {"open", "draining"}) =>
    \A c \in Cores : Full(c) \/ Ready(c) = {}

\* A drain with nothing running, no pump due and no timer that brings the
\* pump back would never end.
DrainNotStuck ==
  (pass = <<>> /\ ~due /\ Draining) =>
    \/ \E j \in JOBS : st[j] = "running" \/ deb[j] # 0
    \/ \E a \in ACCS : thr[a] /\ \E j \in JOBS : ac[j] = a /\ st[j] = "queued"

\* A group takes events only in the queue, and only there its debounce timer
\* runs: the pump seals the group it takes.
OpenOnlyQueued ==
  \A j \in JOBS : /\ open[j] => st[j] = "queued"
                  /\ deb[j] # 0 => open[j]

\* No event joins a sealed group.
SealedTakesNothing == ~seb

\* An event of `adjacent` joins only the group at the tail of the queue.
AdjacentTail == ~atb

\* No group of a throttle starts within the interval of the last start.
ThrottleSpacing == ~tsb

\* A debounce group goes out only after a pause after its last event.
DebounceWaits == ~dwb

\* A close that cancels takes every timer down, and so does the end of a
\* drain.
TimersDown ==
  cl \in {"cancelling", "closed"} =>
    /\ \A j \in JOBS : deb[j] = 0
    /\ \A a \in ACCS : ~thr[a]

\* Liveness: a close ends, and no job waits in a queue for good.
CloseEnds == (cl # "open") ~> (cl = "closed")
NoStarve == \A j \in JOBS : (st[j] = "queued") ~> (st[j] # "queued")

Sym == Permutations(JOBS) \cup Permutations(KEYS) \cup Permutations(ACCS)

\* What TLC tells states apart by. A job that is over matters only by its
\* outcome, whether it took a cancellation and whether a close cancelled it;
\* the places of the live ones only by their order in their core, since a new
\* place is always before or after all of them.
Rank(j) ==
  Cardinality({y \in JOBS : Live(y) /\ co[y] = co[j] /\ pos[y] < pos[j]})
JobView(j) ==
  CASE st[j] = "new" -> <<"new">>
    [] st[j] = "done" -> <<"done", out[j], mk[j] # "no", rs[j] = "closed">>
    [] OTHER -> <<st[j], co[j], ky[j], pl[j], cn[j], Rank(j), mk[j],
                  rs[j] = "closed", ac[j], open[j], deb[j]>>
View == <<[j \in JOBS |-> JobView(j)], af, thr, ev, cl, due, pass, drained,
          lch, win, said, kob, fob, klb, rcb, stopped, ths, seb, atb, tsb,
          dwb>>
=============================================================================
```
