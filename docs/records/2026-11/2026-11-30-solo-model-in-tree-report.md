> **Состояние на 2026-11-30:** модель, раннер и задания CI в дереве, последним
> коммитом «ci: run the solo queue model in the gate»; первый прогон на GitHub
> ждёт пуша по слову владельца.
> **Что это:** отчёт о переезде модели очереди `solo` на TLA+ в дерево и в CI:
> числа нынешней модели до переезда, сверка после него, время на раннере.
> **Связанные записи:** `2026-11-30-solo-model-in-tree-design.md` (дизайн),
> `2026-11-30-solo-model-in-tree-plan.md` (план),
> `2026-11-28-solo-queue-tla-pass-callbacks-report.md` (модель),
> `2026-11-28-solo-queue-tla-accumulators-report.md` (мутации).

# Модель очереди solo в дереве и в CI: отчёт

## Перепрогон на нынешней модели

Числа `old`, `pool`, `lane` и четырёх живых мутаций в прежних записях сняты
на модели до окна строки. Перед переездом всё это прогнано заново на модели
с окном и правкой `_fillPool` (`FIXLINE = TRUE`), на TLC v1.7.4 — том же файле,
который потом закрепил раннер. Флаги у всех прогонов — `-deadlock`
и `-XX:+UseParallelGC`; живые прогоны — без `-lncheck final`, как их будет
гонять раннер. Команда одного прогона:

```sh
java -Xmx1500m -XX:+UseParallelGC -cp tla2tools.jar tlc2.TLC \
  -workers 1 -deadlock -metadir <каталог> -config old.cfg SoloQueue.tla
```

Настройки и прогоны на одном потоке:

| Настройка | Вердикт | Сгенерировано | Различных | Глубина | Время |
|---|---|---|---|---|---|
| `old` (будущий `queue`) | нарушений нет | 606 015 | 117 398 | 17 | 30 с |
| `small` | нарушений нет | 13 404 430 | 2 616 726 | 21 | 7 мин 58 с |

У `small` на 14 потоках черновик насчитал 13 404 016 состояний, 2 616 239
различных и глубину 22. Расходится и число различных: TLC с симметрией хранит
отпечаток канонического представителя, а преемников считает от того состояния,
которое встретил первым, поэтому от порядка обхода зависит, сколько различных
он насчитает. На одном потоке порядок один, и числа проверки на инварианты
повторяются от прогона к прогону; сверка переезда поэтому идёт только на одном
потоке. Живые прогоны без `-lncheck final` так не повторяются: об этом ниже.

Живые мутации — `livep` с одной мутацией и одним свойством в `PROPERTIES`, один
поток. Длина трассы — без строки `Stuttering`:

| Мутация | Тайминг и политика | Свойство | Трасса | Время |
|---|---|---|---|---|
| `noPumpOnUnlink` | debounce, replace | `NoStarve` | 7 | 4 мин 25 с |
| `noPumpOnDrainDrop` | debounce, join | `CloseEnds` | 8 | 3 мин 12 с |
| `noPumpOnDebounce` | debounce, join | `CloseEnds` | 7 | 2 мин 08 с |
| `noPumpOnThrottle` | late, join | `CloseEnds` | 7 | 4 мин 23 с |
| старое поведение строки | debounce, join | `NoStarve` | 8 | 11 мин 24 с |

Старое поведение строки, `FIXLINE = FALSE` на `livep`, ловит только `NoStarve`:
задача ключа остаётся в очереди. С одним `CloseEnds` то же пространство
проходит целиком без нарушений — 5 580 886 состояний, 1 138 494 различных,
глубина 23, 30 минут 37 секунд. Поэтому у живой мутации `lineKeepsStepping`
в таблице свойство `NoStarve`.

Числа живых прогонов на одном потоке без `-lncheck final` от прогона к прогону
не повторяются: промежуточную проверку живости TLC запускает по времени,
поэтому длина трассы и число состояний гуляют. `noPumpOnDrainDrop` дал здесь
трассу 8, при переезде — 7; `lineKeepsStepping` — здесь 8, через раннер другие
числа. Сравнивать живые прогоны можно по вердикту и свойству, но не по числам.

Прогоны шли по пять и по три сразу, рядом с чужими прогонами на той же машине.
Первый из пяти, стартовавших одновременно, упал на разборе модели:
«Module-Table lookup failure for module name SoloQueue». Одновременные TLC
распаковывают стандартные модули в один общий временный каталог и мешают друг
другу. Прогон повторён в одиночку, а раннер с тех пор даёт каждому TLC свой
`-Djava.io.tmpdir`.

`lane` и `pool` — шесть потоков, куча 10 ГБ, по очереди:

| Настройка | Вердикт | Различных | Время |
|---|---|---|---|
| `lane` | идёт | | |
| `pool` | впереди | | |

## Переезд в дерево

**Что переехало.** `SoloQueue.tla` и восемь настроек легли в `model/solo/` байт
в байт, `old.cfg` — под именем `queue.cfg` (коммит «feat: move the solo queue
model into the tree»). Затем `FIXLINE` ушёл: `InStep` в `UnlinkWakes` читает
`MUT = "lineKeepsStepping" \/ ~said` — ровно то, что давал `FIXLINE = FALSE`, —
и строка `FIXLINE` ушла из всех восьми настроек. Таблица
`model/solo/mutations.txt` — 33 строки: 27 прежних мутаций инвариантов
с длинами трасс из `2026-11-28-solo-queue-tla-pass-callbacks-report.md`,
`lineKeepsStepping` на инвариантах и пять живых — четыре `noPumpOn*`
и `lineKeepsStepping` на `debounce` с `join`. Бывшая `found` — это `small`
с `FIXLINE = FALSE`, поэтому её строка — база `small`, пул, все накопители;
бывшая `livefound` — строка живых мутаций на `livep`. У каждой строки свой
ярус: `push` у 27 мутаций инвариантов, `full` у `dropStopsInterval` и пяти
живых (коммит «feat: check the mutations of the solo queue model»). Раннер
`tool/model_check.py` и его тест `tool/model_check_test.py` на сохранённых
выводах TLC, без Java; задание `model` гейта и `model-full.yml` — коммит «ci:
run the solo queue model in the gate».

**Сверка замены `FIXLINE`.** Всё на одном потоке, на инвариантах, где числа
от прогона не зависят, через раннер:

| Прогон | Вердикт | Сгенерировано | Различных | Глубина | Время |
|---|---|---|---|---|---|
| `lineKeepsStepping`, инварианты | `NoIdleStall`, трасса 7 | 1 167 065 | 245 751 | 7 | 74 с |
| `queue` | нарушений нет | 606 015 | 117 398 | 17 | 30 с |
| `small` | нарушений нет | 13 404 430 | 2 616 726 | 21 | 20 мин 50 с |

`lineKeepsStepping` повторяет бывшую `found` точно: тот же инвариант, та же
длина трассы, те же числа состояний. `queue` и `small` повторяют перепрогон
выше число в число. `small` шёл рядом с другими прогонами, отсюда время против
7 минут 58 секунд перепрогона.

**Ярус «пуш».** 27 из 27 пойманы, каждая своим инвариантом и трассой длины
из таблицы, так что ни одна строка записей с прогоном не разошлась. Прогон
`mutations --tier push --jobs 3 --heap 1400` рядом с прогоном `small`, время
каждой — на одном потоке:

| Мутация | Инвариант | Трасса | Время |
|---|---|---|---|
| `laneTwo` | `LaneSerial` | 7 | 71 с |
| `poolOverfill` | `PoolBound` | 10 | 128 с |
| `keyNotHeld` | `KeyAlone` | 7 | 84 с |
| `cancelledFreesKey` | `KeyAlone` | 7 | 143 с |
| `keyStack` | `KeyOrder` | 5 | 26 с |
| `pickLast` | `NoOvertake` | 5 | 23 с |
| `markIgnored` | `MarkDecides` | 8 | 218 с |
| `closeIgnoresRefusal` | `RefusalHolds` | 6 | 88 с |
| `dupQueueOnly` | `DroppableAlone` | 5 | 23 с |
| `keepSparesQueue` | `KeepLatest` | 3 | 4 с |
| `restartNoCancel` | `RestartCancels` | 6 | 69 с |
| `closeKeepsQueue` | `NothingQueuedAfterStop` | 3 | 5 с |
| `drainEndsEarly` | `ClosedQuiet` | 7 | 105 с |
| `drainDropsQueue` | `DrainKeeps` | 3 | 4 с |
| `noPumpOnEnd` | `NoIdleStall` | 9 | 228 с |
| `noPumpOnUnlink` | `NoIdleStall` | 7 | 87 с |
| `noPumpOnDrainDrop` | `DrainNotStuck` | 7 | 85 с |
| `noSealOnTake` | `OpenOnlyQueued` | 4 | 7 с |
| `joinSealed` | `SealedTakesNothing` | 4 | 9 с |
| `adjacentAsJoin` | `AdjacentTail` | 4 | 8 с |
| `throttleIgnored` | `ThrottleSpacing` | 8 | 190 с |
| `debounceIgnored` | `DebounceWaits` | 4 | 10 с |
| `noRestart` | `DebounceWaits` | 4 | 9 с |
| `closeKeepsTimers` | `TimersDown` | 3 | 7 с |
| `noPumpOnDebounce` | `NoIdleStall` | 6 | 62 с |
| `noPumpOnThrottle` | `NoIdleStall` | 6 | 82 с |
| `lineKeepsStepping` | `NoIdleStall` | 7 | 113 с |

Всего 1 888 секунд ЦП, около 31 минуты; самая долгая — `noPumpOnEnd`, 3 минуты
48 секунд. Части задания `model` берут строки по кругу, строка `i` яруса —
в часть `i mod 3 + 1`: на этих временах части выходят в 709, 499 и 680 секунд
ЦП.

Первая часть задания прогнана местно командой CI, но с флагами
`--jobs 4 --heap 2000` и своим `TLA2TOOLS` (четыре потока, как у раннера
GitHub), рядом с чужим прогоном TLC на шести потоках:
`tier push --shard 1/3 --jobs 4 --heap 2000`. Зелёная, 3 минуты 26 секунд
от начала до конца. `queue` — нарушений нет, 606 015 состояний, 117 398
различных, 8 секунд; он шёл ещё на всех 14 ядрах, и глубину TLC на многих
потоках назвал 18 против 17 на одном. С тех пор `--jobs` у `tier` ограничивает
и потоки настройки. Девять мутаций пойманы своими инвариантами с длинами
из таблицы: `laneTwo` 80 с, `cancelledFreesKey` 102 с, `markIgnored` 147 с,
`keepSparesQueue` 4 с, `drainEndsEarly` 82 с, `noPumpOnUnlink` 116 с,
`joinSealed` 13 с, `debounceIgnored` 11 с, `noPumpOnDebounce` 53 с.

**Ярус «полный».** `mutations --tier full --jobs 2 --heap 2000`; время —
из строки «Finished in» вывода TLC, потому что первый прогон был остановлен
на последней строке:

| Строка | Поймана | Трасса | Время |
|---|---|---|---|
| `dropStopsInterval`, инварианты | `ThrottleSpacing` | 10 | 18 мин 42 с |
| `noPumpOnUnlink`, живость | `NoStarve` | 7 | 9 мин 57 с |
| `noPumpOnDrainDrop`, живость | `CloseEnds` | 7 | 9 мин 30 с |
| `noPumpOnDebounce`, живость | `CloseEnds` | 7 | 6 мин 46 с |
| `noPumpOnThrottle`, живость | `CloseEnds` | 7 | 10 мин 01 с |
| `lineKeepsStepping`, живость | `NoStarve` | 7 | 10 мин 10 с |

Живая трасса — 8 строк `State` вывода TLC, последняя `Stuttering`; раннер её
не считает. Живые времена дольше перепрогона: здесь куча меньше и рядом шёл
второй поток чужого прогона. `lineKeepsStepping` на живости прогнан ещё раз
в одиночку, время в таблице — оттуда.

**`lineKeepsStepping` на живости ловит только `NoStarve`.** Задача ключа
остаётся в очереди навсегда, а закрытие при этом кончается. С одним `CloseEnds`
мутация не поймана: перепрогон выше прошёл с ним всё пространство без
нарушений, а через раннер прогон с ним был остановлен после 48 минут и миллиона
с лишним различных состояний. С одним `NoStarve` она поймана. Прямой прогон:
трасса 7, различных 260 522. Прогон через раннер поймал её за 610 секунд.
Поэтому в таблице у этой строки `NoStarve`.

**Задания CI.** `model` в `gate.yml` — три части по матрице `shard`,
`ubuntu-26.04`, потолок 20 минут, Temurin 21 через `actions/setup-java`, TLC
в `actions/cache` по закреплённой сумме; каждая часть —
`python3 tool/model_check.py tier push --shard K/3`, первая гоняет ещё
и `queue`. Полный вывод TLC при падении уходит артефактом. `model-full.yml` —
каждый понедельник в 02:00 UTC и вручную, по заданию на `small`, `lane`, `two`,
`pool`, `both`, `livefix` и `mutations` (строки яруса `full`), потолок 6 часов,
своя группа `concurrency` без отмены, чтобы ручной запуск не убил идущий
по расписанию. Тест раннера — шаг задания `docs`. Первый прогон на GitHub ждёт
пуша по слову владельца; по его времени правятся число частей и ярусы.

Для задачи 5: `DiskStateQueue` TLC пишет в `-metadir` под временным каталогом
раннера на корневом диске; места под `pool` и `both` на раннере GitHub никто
не оценивал.
