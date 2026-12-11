> **Состояние на 2026-12-11:** одобрен владельцем и сделан в `main`
> по плану `2026-12-11-invariant-stage-one-plan.md`, коммиты с `b797734e`
> по `dd5393db` и коммит CI; итог —
> `2026-12-11-invariant-stage-one-report.md`.
> **Что это:** как ступень 1 проверки инвариантов входит в дерево и в CI:
> перебор порядков событий на ядре и случайные цепочки на уровне тел
> на `solo`.
> **Связанные записи:** `2026-12-11-invariant-stage-one-report.md`,
> `2026-11-25-invariant-checking-plan.md` (план
> ступеней), `2026-11-26-core-exhaustive-explorer-report.md`,
> `2026-11-26-core-explorer-vocabulary-report.md`,
> `2026-11-26-core-explorer-domain-report.md` (три шага перебора ядра, код
> целиком), `2026-11-26-solo-invariant-spike-report.md` (прототип цепочек
> на `solo`, код целиком), `2026-12-08-abandonable-hand-finish-report.md`
> (дефект 1.1.2, найденный черновиком модели ядра).

# Ступень 1 проверки инвариантов: дизайн

## Зачем

Тесты ядра и `solo` — примеры: они проверяют порядки событий, о которых подумал
автор. Ступень 1 проверяет инварианты движка на порядках, которых никто
не выписывал, отдельным прогоном на настоящем коде. Обе формы уже собирались
прототипами вне дерева и прогонялись на мутантах; в дерево и в CI не вошла
ни одна. Работа — взять их в дерево, дотянуть словарь до того, что появилось
в коде с тех пор, и поставить сторожем: правка ядра или `solo`, которая ломает
инвариант, краснеет в CI, а не ждёт ревью.

## Решение владельца

2026-12-11: «бери ступень 1 проверки инвариантов», затем, после разбора
прототипов, — «на ядре перебор, на solo цепочки на уровне тел».

## Что уже есть

- **Перебор порядков на ядре** — три шага 2026-11-26…27, 1514 строк Dart
  и драйвер мутантов на Python в `2026-11-26-core-explorer-domain-report.md`.
  Перебор без сохранения состояния, как CHESS и Coyote: каждый выбор идёт через
  `Path.choose`, путь проигрывается заново, пути обходятся в глубину. Словарь:
  шаги тела `wait`, `hold`, `shield`, `run`, слова `aband`, `free`, `all`,
  `timeout`, `disc`, `loose`, `rule`, `answer`; события — открыть ворота,
  `cancel`, ручной `finish` между микрозадачами. Оракулы 1–17 первых двух шагов
  и 18–20 третьего. Своя задача движка `XJob` и контекст `XContext`; зависит
  только от `package:async_job/engine.dart`. На ядре 1.0.5 нарушений нет;
  поймал 4 из 20 мест, которые не ловили тесты, и все калибровки K1–K7.
  Расхождение M10 перебор не достиг — его нашёл зонд, ядро поправлено.
- **Перебор на ядре 1.1.2.** Ревью дизайна собрало его на нынешнем ядре:
  компилируется без правок, анализ строгими правилами чист, на 17 границах
  нарушений нет, а числа путей совпали с таблицами 1.0.5 до единого. Значит,
  до нового в 1.1 — `childRefusal` движка, `holdsOwnTimeout`, ребёнка, которого
  правило впускает после конца тела родителя (`a193fe28`) — он не доходит.
  Дефект, исправленный в 1.1.2 (`521964ef`: ожидание `abandonable` висит, когда
  движок кончает задачу руками изнутри каскада отмены), на ядре 1.1.1 он
  не ловит: ручной `finish` у него — событие между микрозадачами, а не вызов
  из колбэка отмены.
- **Цепочки на `solo`** — 830 строк
  в `2026-11-26-solo-invariant-spike-report.md`, на `Solo` 2.0, без линий
  и пулов; зависят только от `fake_async` и `solo`. На `solo` 2.2.1 собираются,
  20 000 сценариев идут 1,8 с без нарушений. На 241 мутанте не поймал ничего
  сверх тестов, но ловил 55 вместе с ними, а на 13 из них тесты зависали, где
  он печатал урезанную цепочку за секунды. Чаще всего ловил «`close` так
  и не вернулся» — 15 из 55.
- **Сверка журнала `solo` моделью** — `model/solo/trace/`: настоящий
  `SoloLanes` на случайных сценариях, модель TLA+ проверяет журнал ход в ход.
  Она закрывает форму очереди — политики, линии, пулы, накопление и его
  таймеры, снятие при закрытии, — но тела у неё абстрактны: модель не видит
  `emit`, детей, секций, ресурсов, `onError`, поправок состояния. Ещё она
  не ждёт будущих `close`, `cancel` и `cancelAll` (`driver.dart` бросает их
  `unawaited`) и не знает `timeout` задач.

## Подходы

Выбран владельцем: перебор на ядре, цепочки на уровне тел на `solo`.

Отклонены:

- случайные цепочки и на ядре, как в плане: прототип на 408 мутантах ядра
  не поймал ничего сверх тестов, перебор того же словаря поймал четыре места;
- перебор и на `solo`: порядок очереди `solo` уже перебирает модель, а тела
  в переборе с контроллером над ними раздувают число путей сверх минут;
- цепочки `solo` на форме очереди, как в прототипе: это работа сверки журнала,
  и там она сильнее.

## Устройство

### Где живёт код

Моё решение: в `tool/` каждого пакета, а не отдельными пакетами, как генератор
сверки. `tool/` не идёт в архив pub.dev, его видит `dart analyze` пакета
(`analysis_options.yaml` исключает только `build/**`), `dev_dependencies`
пакета (`fake_async`) ему доступны, оверрайды не нужны.

- Ядро: вход `packages/async_job/tool/explore.dart`, остальное —
  `packages/async_job/tool/explore/` (путь и зона, сценарий и словарь, домен,
  оракулы). `tool/` уже в `.pubignore` ядра.
- `solo`: вход `packages/solo/tool/chains.dart`, остальное —
  `packages/solo/tool/chains/`. В `.pubignore` `solo` добавляется `tool/`.
- Проверка того, что инструмент собирается и проходит самую малую границу, —
  тест `test/explore_test.dart` ядра и `test/chains_test.dart` `solo`, секунды.
  Он грузит код из `tool/`, которого в архиве нет, поэтому оба файла идут
  в `.pubignore` своих пакетов, как `test/mistakes_page_test.dart`
  у `solo_lints`: иначе задание `floor`, которое гоняет `dart test` в корне
  архива, не загрузит их. Тест ядра, гоняющий слово `answer`, возвращает
  `Job.isCancellationError` на место после границы.
- Шаг форматирования задания `dart` гейта берёт и `tool`:
  `lib test example tool` у обоих пакетов; режим проверок в `AGENTS.md` — тоже.

Запуск: `tool/invariants.py` в корне собирает вход `dart compile exe` один раз
на прогон и гоняет его — так меряли прототипы, и память так до 51 МБ против
около 250 МБ у `dart run`. Ярусы меряются в этом режиме и на CI.

### Перебор на ядре

Код третьего шага прототипа переносится как есть: он собирается на 1.1.2.
Словарь дотягивается до того, что появилось в ядре после 1.0.5, — моё решение
о составе, по находкам ревью:

- `refuse` — движок переопределяет `childRefusal`: отвечает отменой, которую
  задача вот-вот примет; оракул — ребёнок, впущенный после конца тела родителя
  или после принятой им отмены, кончается отказом, а не телом;
- `handtimeout` — движок отдаёт `TimeoutCancelReason` руками и переопределяет
  `holdsOwnTimeout`; оракул — секция `uncancellable` придерживает чужой дедлайн
  и не придерживает свой, как говорит dartdoc `holdsOwnTimeout`;
- `cancelcb` — `ctx.join(..., onCancel: ...)`, где действие отдаёт и будущее,
  и готовое значение, а `addCancelCallback` домена выдаёт снимающий, который
  второй вызов считает нарушением; оракулы — колбэк `onCancel` слышен не больше
  раза и только у задачи, принявшей отмену, пока её тело ждёт этот `join`;
  снимающий вызван не больше раза;
- `handcascade` — ручной `finish` изнутри колбэка отмены (`whenCancelled` или
  `onCancel`) задачи, а не только между микрозадачами; оракул — тело, ждущее
  `abandonable`, кончает ожидание, когда задача приняла отмену.

Все оракулы прототипа переносятся. Оракул, который на ядре кричит зря, правится
по разбору, как три ложные тревоги третьего шага, и разбор ложится в отчёт.

Границы — именованные наборы аргументов из таблиц записей (`A`, `P`, `AB`,
`DI`, `LO` …) плюс новые для четырёх слов: `--bound A`. Ярус `push` — границы,
которые вместе идут не дольше 60 с исполняемым файлом на CI, и в нём хотя бы
по одной границе на каждое слово. Ярус `full` — все; по замеру ревью 8–10
минут.

### Цепочки на `solo`

Код прототипа, подтянутый к `solo` 2.2 и сдвинутый к телам:

- контроллеры — `Solo<int>` и `SoloLanes<int>` с одной линией и одним пулом
  на два места; тела задач те же везде;
- словарь тел: `wait`, `hold`, `shield`, `emit(N)`, `run` (ребёнок, один
  уровень) — из прототипа; новое — `read` (чтение `ctx.state` перед записью),
  `abandonable` на воротах и `timeout` задачи, который истекает ходом времени
  сценария;
- описания задач — из прототипа: ключ, политика, `cancellable`, `canStart`,
  `keepWhile`, `ifFailed`, `ifCancelled`; новое — `timeout`;
- события: постановка, повторная постановка той же задачи, открыть ворота,
  `cancel`, `cancelAll`, `externalSetState`, `close` обоих видов, в том числе
  второй, `emit` через контекст кончившейся задачи, ход времени;
- оракулы уровня тел и правил: один корень за раз у `Solo` и линии, пул
  не сверх мест (инвариант 1); `keepWhile` (2); принявшая отмену кончается
  `Cancelled` (3); `Failed` слышен в `onError` ровно раз (4); `onFinish` ровно
  раз, ресурс убран ровно раз, родитель после детей; поправка
  `ifFailed`/`ifCancelled` пишет только с правом на неё; `emit` после конца —
  `StateError` без перемены состояния (8); внутри `uncancellable` чужая отмена
  не принимается (9); `timeout` кончает задачу `Cancelled` с причиной дедлайна,
  если она не кончилась раньше и не держит секцию; в зону — только ошибки тел
  и отмены;
- оракулы контракта вызовов, которых не видит и сверка: `close` возвращается,
  когда кончилось всё и очереди пусты (7); `cancel()` — после конца задачи;
  `cancelAll` — после конца отменяемых работающих; повторная постановка бросает
  `StateError` и ничего не трогает; `externalSetState` отказывает `StateError`
  после конца закрытия и только тогда; `cancellable: false` принимает только
  отмену своими правилами, а в очереди — ещё `close(cancel)`
  и `clear(force: true)`;
- оракулы прототипа о форме очереди — что `droppable`, `keepLatest`, `restart`
  и `clear` оставляют в очереди — не переносятся: это работа сверки журнала;
- урезание и печать: seed, урезанная цепочка, журнал; seed воспроизводит.

Ярус `push` — закреплённый список seed, не дольше 30 с (сотни тысяч сценариев
по замеру ревью). Ярус `full` — по бюджету времени, 20 минут, с seed от даты
прогона, печатаемым первой строкой. Seed, на котором `full` нашёл нарушение,
после разбора входит в список `push`.

### Калибровка

Инвариант, который не ловит ни одной поломки, проверяет пустое. У каждого
инструмента таблица калибровки рядом с кодом — `mutations.txt`: строка
на поломку кода пакета, оракул, который обязан её поймать, и сама поломка —
замена одной строки текста или файл заплатки в `tool/<инструмент>/mutations/`
для поломки в несколько строк.

- Ядро: K1–K7 прототипа; откаты исправлений после 1.0.5 — `e501fe10` (M10),
  `a193fe28` (1.1.0), `4972e22f` (1.1.1), `521964ef` (1.1.2), — и поломка
  на каждое из четырёх новых слов.
- `solo`: поломка на каждый оракул — из 55 мутантов, пойманных прототипом,
  и новые для линий, пулов и `timeout`; откат `e0568bd9` (два корня при
  вложенном проходе насоса), если словарь до него доходит.
- Откат исправления, которого словарь не достигает, не выбрасывается молча: он
  ложится в таблицу строкой «не ловится» с причиной, и прогон требует, чтобы он
  и не ловился — как таблица сверки называет непойманные мутации.

`tool/invariants.py mutations` ставит каждую поломку в копию репозитория —
`git worktree add --detach` на `HEAD` во временном каталоге, чтобы пути между
пакетами и `pubspec_overrides.yaml` работали как в дереве, — делает
`pub get --offline`, собирает и гоняет инструмент с потолком 300 с и 4 ГБ
памяти на группу процессов. Зависание и выход за память — «не поймано»,
а не поимка. Заменяемый текст строки обязан встречаться в файле ровно раз,
иначе прогон красный. `tool/invariants.py mutations --check` только проверяет,
что каждая строка и заплатка ложатся на нынешний код, и идёт в `push`:
рефакторинг, который сдвинул поломку, краснеет в гейте, а не через неделю.

### Известные нарушения

Как у сверки журнала: `known.txt` у каждого инструмента — граница или seed,
оракул, имя записи с вопросом владельцу. Прогон ждёт нарушений из списка
и краснеет, если такое нарушение пропало (снять строку) или появилось новое.
Так нарушение, найденное на чистом коде, не держит гейт красным, пока владелец
решает.

### CI

- `gate.yml`: новое восьмое задание `invariants` — `tool/invariants.py push`:
  ярус `push` обоих инструментов и `mutations --check`. Около двух минут.
  Формат и анализ кода инструментов — в задании `dart`, как у остального
  пакета.
- `model-full.yml`: отдельное задание `invariants` на одном Dart, без Java,
  с пунктами `full` и `mutations`; оно не входит в матрицу модели, которая
  ставит TLC каждому пункту.
- Упавший прогон печатает воспроизводимый вход: `--path` или seed.

### Когда гонять руками

- После правки `packages/async_job/lib/` или `packages/solo/lib/src/` —
  `tool/invariants.py push` до коммита, как `trace push` после правки насоса.
- После правки инструмента, его таблиц или `known.txt` — ещё
  и `tool/invariants.py mutations`.
- Намеренная перемена поведения ядра или `solo`, которую ловит оракул, правит
  оракул тем же коммитом, что и код, с причиной в отчёте; если она меняет
  поимку калибровки — и таблицу.

### Что делать при нарушении

Нарушение на чистом коде — сперва разбор, ошибка ли это оракула. Оракул
ошибся — правка оракула с разбором в отчёте. Нашёлся дефект кода — код без
слова владельца не правится: строка в `known.txt`, зонд и вопрос владельцу.

## Документы

- `AGENTS.md`, раздел «Проверки»: задание `invariants`, ярусы, команды, таблицы
  калибровки, `known.txt`, «Когда гонять руками», формат `tool`.
- `docs/architecture.md`, раздел «Инварианты»: у каждого инварианта — каким
  оракулом какого инструмента он проверяется.
- Отчёт о переносе — `docs/records/2026-12/`, с разбором каждой ложной тревоги
  и каждой непойманной строки калибровки.
- Публичные документы пакетов не меняются: это проверки разработки.

## Что не входит

- Ступени 2 и 3 на ядре: модель ядра на TLA+ остаётся черновиком
  `2026-11-26-core-tla-draft-report.md`.
- Перебор на `solo` и цепочки на форме очереди — см. «Подходы».
- Мутационный прогон всех мутантов против тестов, как в записях ноября: это
  было исследование, а не сторож.
- Накопление и строки `Solo.debug` в цепочках: накопление и его таймеры
  закрывает сверка, строки — тесты `debug_reentry_test.dart`.

## Оставлено исполнителю

Разбиение кода по файлам, имена границ и оракулов, точный состав ярусов `push`
по замеру на CI, выбор поломок калибровки `solo` из таблиц прототипа, точные
формулировки новых оракулов по dartdoc ядра.

## Ревью дизайна

Первый круг, полный: свежий агент Claude Opus без истории работы, на копии
дерева на `f07493de`, только чтение. Codex не звали: его пул исчерпан
до 2026-12-14. Ниже — отчёт дословно, под каждой находкой — вердикт.

### Что ревьюер проверил запуском

Перебор третьего шага собран в копии `packages/async_job/tool/` на ядре 1.1.2:
компилируется, `dart analyze --fatal-infos` чист, формат не меняется. 17 границ
без нарушений, числа путей совпали с таблицами 1.0.5:

| Граница | Путей | Граница | Путей |
| --- | --- | --- | --- |
| A | 83 946 | RU | 277 236 |
| P | 413 110 | RUA | 60 602 |
| AB | 170 094 | AN | 1 419 702 |
| ABP | 937 454 | LOT | 1 342 380 |
| DI | 181 614 | DIAP | 1 640 984 |
| LO | 351 718 | MIX | 3 345 740 |

Время близко к записям: MIX — 98 с, DIAP — 38 с, LOT — 29 с. На ядре
`521964ef^` (1.1.1) границы AB и ABP нарушений не дают: дефект 1.1.2 перебор
не ловит. `dart run` на границе A — 4,0 с и около 251 МБ; «до 51 МБ» записей —
это `dart compile exe`. Прототип `solo` собран в `packages/solo/tool/`
на 2.2.1: 11 замечаний `info` анализа, ошибок нет; 20 000 сценариев — 1,8 с,
нарушений нет, счёт исходов тот же, что в ноябре. Файл в `tool/x/`,
импортирующий `../../test/support/probe_job.dart`, анализируется чисто.

### Находки

**1. P1: the smoke tests in `test/` break the `floor` job and contradict the
design's own argument.** Design lines 93-96 put `test/explore_test.dart` (core)
and `test/chains_test.dart` (solo) into `test/`, and they must import
`../tool/...`. `tool/` is excluded from the archive (core `.pubignore`, and
solo's after the planned addition). `test/` is not excluded, and
`archive_floor.py run` runs `dart test` in each archive root (lines 337-340).
Both archives would carry a test that cannot load, and `floor` goes red. Lines
89-91 reject `test/` with a tag precisely because the explorer "would land in
the archive and in the floor run". Suggested change: (a) add both test files to
the packages' `.pubignore` (precedent: `solo_lints/.pubignore` lists
`test/mistakes_page_test.dart`), or (b) keep the smoke tests under `tool/` and
run them only in the `invariants` job.

Вердикт: принято, вариант (a) — оба файла в `.pubignore` своих пакетов; раздел
«Где живёт код».

**2. P2: the claim that the prototype is built on `ProbeJob` is wrong (lines
81-82, 102).** Only step 1 used `ProbeJob`. Step 2 dropped it (vocabulary
report lines 48-49). The step-3 code defines its own `XJob`/`XContext`. The
solo spike imports only `fake_async` and `solo`. Effect: "tool/ sees
test/support/" is no reason to choose `tool/`, and "домен (ProbeJob и движок…)"
would make the builder rewire code that does not need it. Suggested change: say
the explorer depends on `package:async_job/engine.dart` alone, and drop the
test/support argument.

Вердикт: принято; «Что уже есть» и «Где живёт код» переписаны.

**3. P2: the claim that the package's format check already covers `tool/` is
false (line 89).** gate.yml:126-127 format `lib test example` only. The
analysis half of the claim is true. Suggested change: add `tool` to the
existing Formatting step of the `dart` job, and to the regimen in AGENTS.md.
Remove the duplicated format and analyze from the new job.

Вердикт: принято как предложено.

**4. P2: the 1.1 adaptation is empty, so the new core code stays unexplored.**
The prototype runs unchanged on 1.1.2 with path counts identical to 1.0.5. Its
domain overrides only `check()`, so no path reaches an overridden
`childRefusal`, `holdsOwnTimeout` or a `TimeoutCancelReason` given by hand, the
1.1.0 fix for a child let in after its rule ended the parent's body (a193fe28).
Suggested change: decide explicitly — domain words with their oracles, or list
these as out of scope.

Вердикт: принято; новые слова `refuse` и `handtimeout` с оракулами, раздел
«Перебор на ядре».

**5. P2: the `cancelcb` calibration ("откат правки 1.1.1") cannot be caught by
the oracle the design names.** The 1.1.1 fix (4972e22f) makes `join` call the
remover of `onCancel` once, when the action returns a non-Future value. The bug
is visible only to an engine whose `addCancelCallback` hands out a remover that
refuses a second call. The explorer's gates are Completer futures, so the
synchronous branch is never taken. Suggested change: add a synchronous-value
action variant, a domain `addCancelCallback` with a strict remover, and an
oracle "a remover is called at most once".

Вердикт: принято как предложено; слово `cancelcb`.

**6. P2: real defects fixed since 1.0.5 are not used to calibrate, and one of
them is provably missed.** On core 1.1.1, AB and ABP do not catch the 1.1.2
defect (an `abandonable` wait that hangs when an engine calls `finish` by hand
from inside the cascade of an accepted cancellation). The explorer's hand
`finish` is only an event between microtasks, never a call from inside a
cancellation callback. Suggested change: make reverts of real fixes rows of the
calibration table (core: M10/1.0.6, a193fe28, 4972e22f, 521964ef; solo:
e0568bd9 and the 2.2.1 fixes, where the vocabulary can reach them). Decide
whether to add a word "finish by hand from an onCancel/whenCancelled callback
of the cascade", or record the miss explicitly.

Вердикт: принято; слово `handcascade`, откаты в таблице калибровки, откат,
которого словарь не достигает, — строкой «не ловится» с причиной.

**7. P2: solo oracles are dropped without a decision, and the trace check does
not cover them.** Neither oracle list covers: `close` returns once everything
has ended and the queue is empty (invariant 7, the prototype's top catch, 15 of
55); `cancel()`/`cancelAll` return checks; repeated enqueue throws and changes
nothing; `externalSetState` refuses after closing ends, and only then;
`cancellable: false` accepts only cancellation by its own rules. The trace
driver drops the futures of `close`, `cancel` and `cancelAll` (`driver.dart`
`unawaited` at 753, 764, 774). So "закрывает … закрытие" overstates what the
trace covers. Suggested change: keep invariant 7 and the cancel/cancelAll
return checks, and decide explicitly about the rest.

Вердикт: принято шире предложенного: все пять оракулов контракта вызовов
переносятся; «Что уже есть» говорит, чего не видит сверка.

**8. P2: "timeout of solo jobs is covered by the trace check" is false.**
`timeout` appears nowhere in `model/solo/trace/lib`, `model/solo/*.tla` or
`tool/model_trace.py`. Accumulation timers are covered; job deadlines are
covered by neither tool. Suggested change: add `timeout` to the chains
vocabulary, or list it as uncovered.

Вердикт: принято; `timeout` в словаре цепочек со своим оракулом.

**9. P2: the solo "full" tier is no larger than "push".** 20 000 scenarios run
in about 2 s, but push is "≤30 s fixed seeds" and full is "20 000 scenarios".
Suggested change: define full by a time budget or a count at least 100 times
push. Say whether a seed found by a weekly run joins the pinned push seeds.

Вердикт: принято; `full` — 20 минут, найденный seed после разбора входит
в `push`.

**10. P2: there is no mechanism for holding a violation while it waits for the
owner.** "ярус … ждёт его решения" leaves the gate red on `main`. The trace
check has `known.txt`. Suggested change: add a known list, or state that the
bound leaves push in the same commit that records the question.

Вердикт: принято; раздел «Известные нарушения».

**11. P2: the calibration runner is under-specified on the points that broke
earlier runs.** (a) A lone package copy breaks `pubspec_overrides.yaml`;
specify a sibling layout or a worktree, and `pub get --offline`. (b) Each row
needs a timeout and a memory ceiling; a hang or OOM counts as "not caught". (c)
A row's old text must occur exactly once; a cheap "every row still applies"
check belongs in push. (d) AGENTS.md must say when to run calibration locally.

Вердикт: принято по всем четырём пунктам; «Калибровка» и «Когда гонять руками».

**12. Minor: placement in model-full.yml is undecided.** Decide between a
separate job (Dart only) and matrix items with conditional steps.

Вердикт: принято; отдельное задание без Java.

**13. Minor: numbers and wording.** "Оракулы 1–17 и ещё четыре третьего шага":
the third step adds three (18-20). "нашёл M10": a probe found it, not the
explorer. Bound times and 51 MB are from `dart compile exe`; JIT peaks about
250 MB. "full — все" is roughly 8-10 minutes locally, not "about 3 minutes".

Вердикт: принято; числа поправлены, инструменты собираются `dart compile exe`.

**14. Minor: entry-point naming is inconsistent.** `tool/explore/` vs
`dart run tool/explore.dart`.

Вердикт: принято; вход `tool/explore.dart`, остальное — `tool/explore/`.

**15. Minor: oracle maintenance on a legitimate behaviour change is not
stated.** Also `answer` sets the static `Job.isCancellationError`, and the
in-process smoke test must reset it between bounds.

Вердикт: принято; «Когда гонять руками» и «Где живёт код».

### Итог круга

P1 и все P2 закрыты правкой дизайна, Minor — тоже. Нового круга по дельте
дизайн не просит: находки закрыты решениями в тексте, а их проверка — в плане
и исполнении, где ревью будет своё.
