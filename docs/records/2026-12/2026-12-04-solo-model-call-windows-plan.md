> **Состояние на 2026-12-05:** план написан по слову владельца «дизайн одобряю,
> пиши план»; ревью на Opus прошло, все 22 находки приняты и внесены в текст
> (раздел «Ревью на Opus»). Одобрен владельцем 2026-12-04: «одобряю план,
> исполняй сам». Исполняется по задачам в ветке: задачи 1–6 сделаны, в задаче
> 7 пункты `model-full.yml` и `trace full` прошли, идёт `livep`, дальше ревью
> ветки на Opus; отчёт — `2026-12-04-solo-model-call-windows-report.md`.
> **Что это:** план работ по дизайну окон чужого кода внутри вызовов API: рамка
> вызова в модели, замер, свойства и мутации, журнал с окнами вызова,
> генератор, CI и документы — семь задач.
> **Связанные записи:** `2026-12-03-solo-model-call-windows-design.md` (дизайн,
> вторая редакция модельной части),
> `2026-12-01-solo-model-call-windows-design.md` (первая редакция: цели,
> решения владельца), `2026-12-01-solo-model-trace-check-plan.md` (образец
> задач сверки), `2026-11-30-solo-model-in-tree-report.md` (прежние сроки
> модели).

# Окна чужого кода внутри вызовов API: план работ

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** модель `model/solo/SoloQueue.tla` делит вызовы, которые кончают
задачи, на ходы с окнами чужого кода между ними и пускает в окна неделимые
вызовы с правилами притязания; новые свойства ловят свои мутации; сверка
журнала пишет окна вызова и проходит журналы с вызовами, вложенными в них.

**Architecture:** вызов с окном посреди открывает рамку (`frk`, `todo`, `own`,
`dq`), её ходы делает `CallStep`, закрывает `CallEnd`; пока рамка открыта,
насос, тела, таймеры и `FinishClose` стоят, а любой вызов идёт прежним
неделимым действием с правилами взятого. Константа `FRAMES` выбирает виды
рамок, которые модель заводит: при `FRAMES = {}` модель прежняя. Окна, которые
дал шаг, модель кладёт в очередь `wq` только при `WINDOWS = TRUE` — в настройке
сверки; проверка модели их не держит. Журнал пишет вызов в начале, окна `line`,
`fin`, `heard` посреди и `ret` со снимком в конце; генератор вкладывает вызовы
в окна вызова.

**Tech Stack:** TLA+ и TLC v1.7.4 через `tool/model_check.py`; Python 3 только
со стандартной библиотекой, `unittest`; Dart `^3.10.0`, `fake_async`, пакет
`model/solo/trace/`; GitHub Actions.

**Spec:** `docs/records/2026-12/2026-12-03-solo-model-call-windows-design.md`,
одобрен владельцем 2026-12-04 («дизайн одобряю, пиши план»), вместе с разделами
«Зачем», «Решения владельца», «Подходы», «Цели», «Не цели» первой редакции.
Дизайн — источник правды; где план с ним расходится, прав дизайн, а расхождение
пишется решением исполнителя в отчёт.

## Global Constraints

- **Ветка.** Работа идёт в копии `solo-pool` на ветке `worktree-solo-pool`.
  Вливание в `main` и пуш — только по слову владельца.
- **Код `solo` не правится.** `packages/solo/lib/` и `packages/async_job/lib/`
  не трогаются. Модель или сверка разошлась с кодом — строка
  в `model/solo/trace/known.txt` у зерна и вопрос владельцу; отвергнутый
  нацеленный сценарий строки не получает и идёт владельцу вопросом.
- **TLC** — только через `tool/model_check.py` (TLC v1.7.4 с закреплённой
  суммой). Свои прогоны — фоновым режимом Bash, всегда с явными `--workers`
  и `--heap`, не больше шести потоков и 10 ГБ на всё сразу. Команды `timeout`
  на машине нет: обрыв по сроку — `subprocess.run` с `timeout` в Python.
- **Повторяемые числа.** С `SYMMETRY` число различных состояний зависит
  от порядка обхода и повторяется только на одном потоке
  (`2026-11-30-solo-model-in-tree-report.md`): всякое сравнение чисел —
  с `--workers 1`.
- **Мутации** — как сейчас: `MUT = "имя"` внутри действий модели, строка
  в `model/solo/mutations.txt` и в `model/solo/trace/mutations.txt`. Мутация
  прежнего неделимого действия живёт и в ходах рамки, которые его заменяют.
- **Прежняя модель цела.** При `FRAMES = {}` и `WINDOWS = FALSE` число
  различных состояний `small`, `queue`, `lane` и `two` на одном потоке равно
  числу до задачи 1.
- **Сроки CI** (раздел «Сроки CI» дизайна): часть задания `model` — до 5 минут,
  шаг сверки задания `trace` — до 8 минут (решение 176 `docs/settled.md`),
  пункт `model-full.yml` — до 5 часов, `livep` — руками, в CI не ставится.
- **Проверки модели и сверки** по `AGENTS.md`: после правки модели —
  `trace push` и `trace mutations` до коммита; эталон пишет только
  `trace update-reference`, его дифф смотрят глазами; смена состава эталона —
  `trace mutations --measure`. Каждый коммит гоняет и тесты раннеров
  (`python3 -m unittest tool/model_check_test.py tool/model_trace_test.py`)
  и генератора (`dart test` из `model/solo/trace/`), если трогал их таблицы или
  формат.
- **Пакет генератора:** `dart format`, `dart analyze --fatal-infos`,
  `dart test` из `model/solo/trace/`.
- **Язык и ширина.** Код, `.tla`, `.cfg`, `.json`, таблицы, `.yml` —
  по-английски; документы для владельца — по-русски.
  `python3 tool/reflow.py --check`, `python3 tool/check_line_width.py`,
  `python3 tool/check_links.py`; записи `docs/records/` заливаются по имени.
  На временное не ссылаться.
- **Коммиты** — Conventional Commits по-английски, последняя строка
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; документы — тем же
  коммитом, что работа.

## Журнал: решения плана

Имена полей новых событий дизайн оставил строителю; три задачи их делят,
поэтому они закреплены здесь.

- **Вызов** (`enqueue`, `add`, `cancel`, `cancelAll`, `close`, `keep`) пишется
  в начале, без `snap`. У `enqueue` нет поля `ret`; у `add` нет полей `job`,
  `got`, `group`. `end` прежний: без `ret`, без окон.
- **`ret`** закрывает вызов: `snap` обязателен; у `enqueue` — `job`, задача,
  которую вызов вернул; у `add` — `got` (`"new"`, `"merge"`, `"refused"`, как
  сейчас) и `job` (новая или отвергнутая группа) либо `group` (при `"merge"`);
  `in` — то же значение, что у вызова, если оно там есть.
- **Окна вызова:** `line` — `kind`, `done`, `back`; `fin` — `job`, `done`,
  `back`; `heard` — `job`, `done`, `back`. `kind` — `enqueue`, `refused`,
  `remove`, `refusal`, `restart`, `close`, `move`.
- **`in`:** `"window"` и `"said"` — вызов первого уровня из окна прохода, как
  сейчас; `"line"`, `"fin"`, `"heard"` — неделимый вызов из окна вызова: за ним
  сразу его `ret` с тем же `in`, а у `end` — ничего, у него `ret` нет.
- **Грамматика:** окна вызова — только между вызовом первого уровня и его
  `ret`; вложенный вызов — только сразу за окном вызова или за другим вложенным
  вызовом того же окна; глубже двух уровней вложенности нет. Журнал, чьё
  последнее событие `error`, может кончиться внутри открытого вызова.
- **Модуль `TraceLog`:** раннер дописывает каждому вызову поле `upto` — номер
  его `ret` в журнале, считая с 1. Вход модели читает ответ вызова
  из `Log[e.upto]`.
- **Снимок:** стадия `"out"` в `STAGES`.
- **Имя группы `add`** генератор резервирует до вызова как `j<N+1>`; при
  `"merge"` имя не тратится, и в заголовке `jobs` его нет.

## Окна в модели: решения плана

- **`wq`** — очередь окон, которые дал последний шаг: вход вызова, ход рамки
  или неделимый вызов первого уровня, в том порядке, в каком их даёт код.
  Окно — запись `[k |-> вид, j |-> задача или "none"]`, вид — `"enqueue"`,
  `"refused"`, `"remove"`, `"refusal"`, `"restart"`, `"close"`, `"move"`,
  `"fin"`, `"heard"`. Ход `restart(r)` даёт `heard` корня, если отменил его,
  и затем строку `restart` — строку и тогда, когда корень не отменяемый или уже
  отменён (`solo.dart:1424–1432`). Ход `out` задачи, которую вложенный `close`
  уже вынул, строки не даёт.
- **`WINDOWS`** — константа: при `FALSE` (все настройки модели) `wq` всегда
  `<<>>`, а действия, которые только говорят строку и состояния не меняют
  (отказ `cancel()` и `cancelAll` над задачами с `cancellable: false`),
  выключены. При `TRUE` (настройка сверки) неделимый вызов первого уровня
  кладёт свои окна в `wq` так же, как вход рамки, включая строки отказа
  (`job.dart:345–351`, `queue.dart:312–314`). `wq` и `WINDOWS` в `View`
  не входят.
- **Сверка** снимает голову `wq` событием окна; `CallStep`, `CallEnd` и любой
  `ret` требуют `wq = <<>>`: окно, которое модель предсказала, а код не сказал,
  отвергает журнал на `ret`. Неделимый вложенный вызов ставит `wq' = <<>>`: его
  окна генератор глушит.

## Review Focus

1. Рамка, которая не может кончиться или стоит без справедливости: ход в голове
   `todo` не включён, или `CallStep` не обязан случиться. TLC гоняется
   с `-deadlock`, поэтому застрявшая рамка прошла бы молча. Инвариант
   `FrameMoves` и `WF_vars` у `CallStep` и `CallEnd` в задаче 1; `livefix`
   и `livep` с рамками в задаче 7.
2. `FRAMES = {}` меняет прежнюю модель: новые переменные в `View`, правило
   взятого при пустом `own` или `wq`, который выбирает другого представителя
   симметрии. Равенство числа состояний четырёх настроек на одном потоке
   в задаче 1.
3. Новый текст строки `Solo.debug` молча выключает окно: генератор не пишет
   `line`, модель её ждёт. `ret` требует `wq = <<>>` (задача 4), а счёт окон
   по каждому виду в корпусе `push` — `WINDOW_MIN` (задача 6).
4. Генератор пишет окно вызова изнутри вложенного вызова или вложенный вызов
   после `ret`: грамматика обязана отвергнуть такой журнал. Плохие журналы
   в `tool/model_trace_test.py`, задача 4; тест генератора на глубину, задача
   6.
5. Окна одного хода в другом порядке или без пары: `heard` корня без строки
   `restart`, строка `restart` без `heard` у неотменяемого корня, `keep`, чья
   цель не отменена. Фикстуры `pass/` и `forged/` задачи 4 и тест генератора
   задачи 5.

---

### Задача 1. Рамка в модели

**Files:**
- Modify: `model/solo/SoloQueue.tla`
- Modify: `model/solo/*.cfg` — `FRAMES = {}`, `WINDOWS = FALSE`, инварианты
  `FrameMoves` и `CallsEnd` в списке
- Create: `model/solo/frames.cfg` — `small` со всеми видами рамок, для
  разработки и замера
- Modify: `tool/model_trace.py` — `FRAMES = {}` и `WINDOWS = FALSE`
  в `log_config`
- Test: `tool/model_check_test.py`, если раннер узнаёт новые константы

**Interfaces:**
- Produces (константы): `FRAMES` ⊆
  `{"keep", "all", "close", "remove", "refuse"}`; `WINDOWS` ∈ `BOOLEAN`.
- Produces (переменные, раздел «Рамка» дизайна): `frk`, `todo`, `own`, `dq`,
  `cond`; значение `"out"` у `st`; `wq` по разделу «Окна в модели».
- Produces (действия): `CallStep`, `CallEnd`; входы рамок — `EnqueueCall(j)`,
  `CancelAllCall`, `CloseCall`, `CancelCall(j)`, `RefuseCall(j)` для
  отвергнутых `enqueue` и `add` — либо один `Enter` с видом, на выбор
  строителя; `Next` и `TraceSoloQueue.tla` зовут их по этим именам или
  по одному имени с видом, и отчёт называет выбор. Действия отказа при
  `WINDOWS = TRUE` — `DenyCancel(j)`, `DenyAll`.
- Produces (инварианты): `CallsEnd`, `FrameMoves` — при `frk # "none"` включён
  `CallStep` или `CallEnd`.

- [ ] **Шаг 1. База до правки.** `small`, `queue`, `lane`, `two`:
  `python3 tool/model_check.py run NAME --workers 1 --heap 8000`, фоном,
  по одной; число различных состояний и время каждой. `lane` на одном потоке
  идёт часами. Это база шага 5.

- [ ] **Шаг 2. Переменные, константы, `"out"`, условия покоя.** Новые
  переменные в `Init`, `vars`, `View`, `JobView` (раздел «Находки первой
  редакции» дизайна, пункт 14: `frk`, `todo`, `own`, `dq`, `cond`, `"out"`);
  `wq` объявлена последней и в `View` не входит. `PassStart`, `Step`,
  `LineSaid`, `Decide`, `WindowEnded`, `BodyEnd`, `DebounceFires`,
  `ThrottleFires`, `FinishClose` требуют `frk = "none"`; `ClosedQuiet`,
  `NothingQueuedAfterStop`, `TimersDown`, `NoIdleStall`, `DrainNotStuck`,
  `DroppableAlone` получают условие `frk = "none"`; `OpenOnlyQueued` —
  по выбору строителя (раздел «Свойства» дизайна), выбор и причина в отчёт.
  `Fair` получает `WF_vars(CallStep)` и `WF_vars(CallEnd)` (раздел «Рамка»
  дизайна).

- [ ] **Шаг 3. Входы и ходы.** По разделам «Рамка», «Вынутая задача»
  и «Вложенный вызов» дизайна: пять входов, ходы `out`, `deny`, `fin`, `down`,
  `drain`, `drop`, `run`, `cancel`, `restart`; вид, которого нет в `FRAMES`,
  идёт прежним неделимым действием. `cancelAll` заходит и тогда, когда у него
  одни ходы `deny`. Окна каждого шага — в `wq` по разделу «Окна в модели».
  Взвод условной группы — первое действие `CallStep` и `CallEnd` по условию
  на `cond` и `own` (раздел «Вложенный вызов»). Каждая прежняя мутация внутри
  действия, которое рамка заменяет, повторяется в ходе, входе или `CallEnd`,
  где живёт её поведение, вместе с `due`, `WakeDrain` и `UnlinkWakes`:
  `keepSparesQueue`, `restartNoCancel` (`SoloQueue.tla:229`, `234`),
  `closeKeepsQueue`, `closeIgnoresRefusal`, `closeKeepsTimers` (`361–364`),
  `dropStopsInterval`, `noPumpOnDrainDrop`, `noPumpOnUnlink` (`137–154`).

- [ ] **Шаг 4. Правила взятого и отпускание корня.** Прежние `Enqueue`,
  `AddNew`, `Merge`, `CancelJob`, `RuleCancel`, `CancelAllWith`, `StopWork`
  получают правила взятого из списка раздела «Вложенный вызов», включая
  `adjacent` по хвосту всей очереди и `StopWork` над взятой задачей в окне
  правил. Неделимый вложенный `keep` — одно действие, которое отменяет все свои
  цели не из `back`: переменной `kept` у сверки больше нет. Отпускание корня
  и передача `_hand` — как в абзаце «Отпускание корня». При пустом `own`
  правила ничего не меняют.

- [ ] **Шаг 5. Прежняя модель цела.** Те же четыре настройки с `FRAMES = {}`,
  `WINDOWS = FALSE` и новыми инвариантами в списке, `--workers 1`. Expected:
  число различных состояний каждой равно базе шага 1, ни одного нарушения.

- [ ] **Шаг 6. Чистая модель с рамками.**
  `python3 tool/model_check.py run frames --workers 6 --heap 8000` (фоном).
  Expected: ни одного нарушения, включая `CallsEnd` и `FrameMoves`. Нарушение
  прежнего инварианта — ошибка модели, а не повод для нового условия, кроме
  названных в дизайне; каждое новое условие — с причиной в отчёт.

- [ ] **Шаг 7. Мутации прежние.** `python3 tool/model_check.py tier push`.
  Expected: зелёный, таблица `model/solo/mutations.txt` не меняется.

- [ ] **Шаг 8. Мутации в рамках.** Зонд: `small.cfg` временно с `FRAMES`, как
  у `frames.cfg` (откат копией файла, не `checkout`),
  и `python3 tool/model_check.py mutations --tier push`, затем `--tier full`
  для строк на `small`. Expected: каждая строка падает на своём инварианте;
  длина трассы может быть другой, её задача 2 переписывает. Строка, которая
  не падает, — мутация не перенесена в ход рамки, шаг 3 не кончен.

- [ ] **Шаг 9. Сверка цела.** `python3 tool/model_check.py trace push`
  и `trace mutations`. Expected: зелёные: при `FRAMES = {}` и `WINDOWS = FALSE`
  у сверки модель прежняя.

- [ ] **Шаг 10. Коммит**
  `feat: give the solo queue model frames for calls that run foreign code`.

### Задача 2. Замер и выбор `FRAMES`

**Files:**
- Modify: `model/solo/*.cfg` — `FRAMES` по замеру
- Modify: `model/solo/mutations.txt` — длины трасс строк, которые рамки сменили
- Modify или Delete: `model/solo/frames.cfg` — удаляется, если `small` получает
  все пять видов; иначе остаётся пунктом `model-full.yml` (`FULL_ITEMS`
  в `tool/model_check.py`)
- Create: `docs/records/2026-12/2026-12-04-solo-model-call-windows-report.md` —
  отчёт об исполнении, раздел «Замер»

Дизайн называет замер первой задачей плана; мерить нечего, пока в модели нет
рамок, поэтому замер идёт сразу за ними и до свойств: свойства и мутации задачи
3 гоняются уже на выбранных `FRAMES`.

**Interfaces:**
- Consumes: `FRAMES` и `frames.cfg` из задачи 1.
- Produces: значение `FRAMES` каждой настройки; таблица замера в отчёте.

- [ ] **Шаг 1. Отношение машин.** Местное время части задания `model` и пункта
  `pool` без рамок против их времени на GitHub (последний прогон гейта
  и `2026-11-30-solo-model-in-tree-report.md`: `pool` — 1 ч 16 мин на GitHub,
  42 мин местно). Потолок местного прогона — граница CI, умноженная на это
  отношение.

- [ ] **Шаг 2. Малые настройки.** `small`, `lane`, `queue`, `two`: со всеми
  видами, `--workers 4` (как у части задания); не уложилась в потолок — каждый
  вид по отдельности. Состояния и время в отчёт.

- [ ] **Шаг 3. `pool` и `both`.** Сначала со всеми видами, по одной,
  `--workers 6 --heap 10000`, обрыв на потолке пункта `model-full.yml`.
  Не уложилась — каждый вид по отдельности, затем выбранный набор. Обрыв —
  строка отчёта с числом состояний на нём.

- [ ] **Шаг 4. Выбор.** `FRAMES` каждой настройки — набор, который уложился
  в свою границу и сам померен. Выключаются сначала `"remove"` и `"refuse"`
  (раздел «Сроки CI» дизайна); перекладка настройки между ярусами — только
  с причиной в отчёте. `livep` получает `FRAMES` настройки `pool`; его прогон —
  задача 7.

- [ ] **Шаг 5. Таблица мутаций.** `python3 tool/model_check.py mutations`
  по всем строкам на новых `FRAMES`; длина трассы, которая сменилась,
  переписывается в `model/solo/mutations.txt`, и отчёт называет строку и обе
  длины. Expected: каждая строка падает на своём инварианте.

- [ ] **Шаг 6. Проверка.** `python3 tool/model_check.py tier push --shard 1/3`,
  `2/3`, `3/3` по отдельности, `--workers 4`. Expected: каждая часть зелёная
  и укладывается в потолок шага 1;
  `python3 -m unittest tool/model_check_test.py` зелёный.

- [ ] **Шаг 7. Коммит**
  `test: choose the frames of every solo queue model configuration by measure`.

### Задача 3. Свойства и мутации

**Files:**
- Modify: `model/solo/SoloQueue.tla` — свойства раздела «Свойства» дизайна
  и мутации раздела «Мутации»; `KeepLatest` и `RestartCancels` по новым
  формулам, призраки `klb` и `rcb` уходят
- Modify: `model/solo/*.cfg` — новые инварианты в списке
- Modify: `model/solo/mutations.txt`, `model/solo/trace/mutations.txt`
- Test: `tool/model_check_test.py` — число строк таблицы (сейчас 33,
  `tool/model_check_test.py:362`); `model/solo/trace/test/targeted_test.dart` —
  число мутаций (сейчас 28, строка 96)

**Interfaces:**
- Consumes: рамка задачи 1, `FRAMES` задачи 2.
- Produces: инварианты `CloseDrainsFirst`, `NewOutlives`, `KeepLatest`,
  `RestartCancels`, `RestartForLive`, `CancelBeatsDrain`, `ClaimHolds`,
  `AskedTaken`; мутации `closeDropsAsItDrains`, `cancelAllLiveQueue`,
  `keepClearsAfterLine`, `restartForEnded`, `drainFlagAfterLine`,
  `claimVisible`, `claimDeferOff`, `letGoDropsRequests`; `cl = "closing"`, ход
  `collect`, вид рамки `"drain"` — только под своими мутациями.

- [ ] **Шаг 1. Свойства.** Формулы и призраки — по смыслу дизайна; призраки вне
  `View`, как `klb` и `rcb`. `RestartCancels` и `RestartForLive` — о шаге
  `restart` и входе неделимого `restart`, не об исполнении `dq`. Чистая модель
  на всех настройках задачи 2 (`small`, `lane`, `queue`, `two` — сейчас; `pool`
  и `both` — фоном до коммита). Expected: ни одного нарушения; число различных
  состояний `small` на одном потоке равно замеру задачи 2.

- [ ] **Шаг 2. Мутации.** Каждая — по определению из дизайна (разделы «Мутации»
  и «Только под мутацией», с итогами находок 4, 9 и 13 ревью на Opus), строка
  таблицы — со своим свойством.
  `python3 tool/model_check.py mutations --only NAME` (у `claimVisible`
  настройка `lane` или `pool`). Expected: падает на своём свойстве. Падает
  раньше на прежнем инварианте — мутация уточняется так, чтобы прежние её
  не ловили: свойство без своей мутации не принимается, и это строка отчёта.

- [ ] **Шаг 3. Таблица.** Длина трассы, настройка и ярус — по замеру: ярус
  `push`, если ловится на настройке, которая влезает в часть задания; иначе
  `full` с причиной. Прежние `keepSparesQueue` и `restartNoCancel` ловятся
  новыми формулами; их длины — по прогону. Тесты: число строк
  в `tool/model_check_test.py` и число мутаций в `targeted_test.dart`.
  Expected: `python3 tool/model_check.py tier push` зелёный, каждая часть
  в потолке задачи 2;
  `python3 -m unittest tool/model_check_test.py tool/model_trace_test.py`
  и `dart test` из `model/solo/trace/` зелёные.

- [ ] **Шаг 4. Сверка.** `trace push`, затем `trace mutations --measure`:
  восемь новых строк `model/solo/trace/mutations.txt` — по выводу замера,
  с причиной у каждой `missed`. Expected: `trace push` и `trace mutations`
  зелёные.

- [ ] **Шаг 5. Коммит** `test: check the claims of a call and the order of its
  foreign code in the model`.

### Задача 4. Журнал с окнами вызова: раннер и спецификация сверки

**Files:**
- Modify: `tool/model_trace.py` — `KINDS`, `STAGES`, грамматика раздела
  «Журнал: решения плана», `upto` в `log_module`, `FRAMES` и `WINDOWS = TRUE`
  в `log_config`
- Modify: `model/solo/TraceSoloQueue.tla`
- Modify: `model/solo/trace/fixtures/pass/*.json`,
  `model/solo/trace/fixtures/forged/*.json` — переписать в новый формат,
  ожидаемый ход подделок пересчитать
- Create: `model/solo/trace/fixtures/pass/` и `forged/` — новые, ниже
- Test: `tool/model_trace_test.py`

**Interfaces:**
- Consumes: `wq`, `WINDOWS`, `frk`, `CallStep`, `CallEnd`, входы рамок
  и действия отказа из задачи 1.
- Produces (`TraceSoloQueue.tla`): переменная `cw` — открытое окно вызова:
  `"none"`, `"line"`, `"fin"`, `"heard"`; `inCall` — номер открытого вызова
  первого уровня или 0; `kept` уходит. `DoCall` — вход вызова первого уровня
  по `e.do` и `Log[e.upto]`; `DoNested` — неделимый вызов с `in` окна вызова,
  `wq' = <<>>`; `DoRet`; `DoLine`, `DoFin`, `DoHeard`. `CallStep` и `CallEnd` —
  шаги `Inner` при `inCall # 0` в любой фазе, пока `wq = <<>>` и следующее
  событие — окно вызова или `ret` открытого вызова. Прежние ветви `Inner` —
  насос, `WindowEnded`, `Decide` и прочие — требуют `inCall = 0`.
- Produces (`tool/model_trace.py`): `log_module(log)` пишет `upto`;
  `log_config(log, mut)` пишет `FRAMES` — все пять видов — и `WINDOWS = TRUE`.

Окно объясняется (раздел «`TraceSoloQueue.tla`» дизайна): голова `wq` —
`[k |-> e.kind, ...]` у `line`, `[k |-> "fin", j |-> e.job]` у `fin` при
`st[e.job] = "done"`, `[k |-> "heard", j |-> e.job]` у `heard`; событие снимает
голову, `cw' = вид окна`. `ret` — при `wq = <<>>`, а у вызова, открывшего
рамку, ещё и при `frk = "none"`; `SnapAfter(e.snap)` и ответ сверяются в `ret`.
`ret` вызова `keep` первого уровня требует ещё
`\A j \in KeepJobs \ back : ~ENABLED RuleCancel(j)`: код, который не отменил
цель, не даёт `heard`, и без этого условия подделка прошла бы.

- [ ] **Шаг 1. Тесты грамматики, красные.** В `tool/model_trace_test.py`
  по плохому журналу на каждое правило: окно вызова вне вызова; окно вызова
  внутри вложенного вызова; вложенная пара с `in: "line"` при открытом окне
  `fin`; вызов без `ret`; `ret` без вызова; `ret` с чужим `in`; `end`
  с `in: "fin"` и `ret` за ним; `add` с `job` в вызове. И по хорошему: `upto`
  в модуле — номер `ret`; `end` с `in: "line"` без `ret`; журнал, который
  кончается `error` внутри открытого вызова; стадия `"out"` в снимке. Run:
  `python3 -m unittest tool/model_trace_test.py` Expected: новые тесты красные.

- [ ] **Шаг 2. Грамматика и модуль.** `KINDS`, `STAGES`, проверка `validate`,
  `upto`, `FRAMES` и `WINDOWS` в настройке. Expected: шаг 1 зелёный, прежние
  тесты зелёные.

- [ ] **Шаг 3. `TraceSoloQueue.tla`.** По Interfaces выше и разделу
  «`TraceSoloQueue.tla`» дизайна; `keep` — вход с `KeepEntry`, `heard` по шагу
  `RuleCancel`, `ret` — снимок и условие на цели.

- [ ] **Шаг 4. Фикстуры.** Прежние переписать в новый формат руками или
  скриптом, который затем удаляется; подделкам пересчитать ход отказа.
  `forged/keep-before-end.json` и `late-end` остаются: без `heard`, отвергнуты
  на `ret`. Новые `pass/`: замена с окнами `enqueue`, `remove`, `fin` и вызовом
  из каждого; замена `restart` с отменяемым корнем (`heard`, затем
  `line restart`) и с неотменяемым (только `line restart`); `cancelAll`
  с `remove` и `heard`; `cancel()` и `cancelAll` над задачей
  с `cancellable: false` (`line refusal`); `close` с `close`, `fin`, `heard`;
  отвергнутый `add` после закрытия. Новые `forged/`: окно `fin` до хода,
  `remove` у задачи в очереди, `refusal` у отменяемой, `heard` у задачи без
  отмены, `ret` замены при открытой рамке, `line restart` раньше `heard` корня,
  `ret` без строки, которую модель ждёт. Run:
  `python3 tool/model_check.py trace fixtures` Expected: каждый `pass/`
  пройден, каждый `forged/` отвергнут на своём ходе.

- [ ] **Шаг 5. Без коммита.** Свежий корпус и эталон ещё в старом формате,
  и `trace push` до конца задачи 5 красный; задачи 4 и 5 идут одним коммитом,
  чтобы каждая точка ветки была зелёной.

### Задача 5. Генератор: новый формат и окна вызова

**Files:**
- Modify: `model/solo/trace/lib/src/journal.dart`
- Modify: `model/solo/trace/lib/src/driver.dart`
- Modify: `model/solo/trace/reference/*.json` — только через
  `trace update-reference`
- Test: `model/solo/trace/test/driver_test.dart`, `targeted_test.dart`,
  `accumulator_test.dart`, `body_gap_test.dart`

**Interfaces:**
- Consumes: формат раздела «Журнал: решения плана».
- Produces (`Journal`): `call(event, {from})` пишет вызов без снимка
  и открывает его; `ret(snap, {answer, from})` закрывает;
  `line(kind, {done, back})`, `fin(job, {done, back})`,
  `heard(job, {done, back})` — окна открытого вызова первого уровня;
  `callWindow` — вид открытого окна вызова или null. `_callback` становится
  стеком из двух уровней.
- Produces (драйвер): `_line` различает строки по разделу ниже;
  `_Lanes.onFinish` пишет `fin`; слушатель `whenCancelled` каждой задачи пишет
  `heard`, если задача идёт (у брошенной до старта `onFinish` приходит раньше
  слушателей отмены, `job_base.dart:1574–1590`); `_snap` знает задачу открытого
  `add` (раздел «`add`» дизайна).

Виды строк. Приставка ядра (`L: `, `P: `) снимается, если она есть: три строки
`close` идут без неё (`solo.dart:529`, `544`, `551`), а нынешний `_line` такие
пропускает (`driver.dart:842–844`). Строка задачи несёт её `toString`,
в котором тоже бывает `": "` (`Job(k: a)`), поэтому вид узнаётся по началу
и концу строки, а не по первому двоеточию:

- `enqueue …: closed` (`solo.dart:1297`) и `enqueue … duplicate of …`
  (`1316`) — `refused`; прочая `enqueue …` — `enqueue`;
- `remove …: not cancellable` (`job.dart:349`) — `refusal`; прочая `remove …`
  (`359`) — `remove`;
- `restart: …` (`solo.dart:1432`) — `restart`;
- `close`, `close: draining`, `close: the drain gives way` — `close`;
- `move … to the tail` (`accumulator.dart:230`) — `move`;
- `queue has no ready jobs` — `said`, как сейчас.

Окнами не становятся: `closed`, `drop …`, `rule of …`, `start …`, `state:`,
`externalSetState:`, `emit`, `… expected …: nobody is asked to answer`
(`solo.dart:2591`).

- [ ] **Шаг 1. Тесты, красные.** `driver_test.dart`: замена `keepLatest` при
  двух ждущих пишет `enqueue`, `line enqueue`, `line remove`, `fin`,
  `line remove`, `fin`, `ret`; замена `restart` отменяемого идущего корня пишет
  `heard`, затем `line restart`, неотменяемого — только `line restart`;
  `cancelAll` при идущей пишет `heard`; `cancel()` ждущей
  с `cancellable: false` пишет `line refusal`; `close` пишет `line close`;
  отвергнутый `add` после закрытия пишет `line refused`, `fin`
  с зарезервированным именем и `ret` с `got: "refused"`; снимок посреди
  открытого `add` называет группу зарезервированным именем; строка `closed`
  окна не даёт. Run: `dart test` из `model/solo/trace/` Expected: новые тесты
  красные; тест «a seed gives the same log twice» (`driver_test.dart:43`) и его
  пара в `accumulator_test.dart` остаются и гоняются на новом формате.

- [ ] **Шаг 2. `Journal` и драйвер.** По Interfaces; вложенные в окна вызова
  вызовы генератор пока не делает. Expected: шаг 1 зелёный,
  `dart analyze --fatal-infos` чистый.

- [ ] **Шаг 3. Корпус.** `python3 tool/model_check.py trace push`. Expected:
  свежий корпус и нацеленные сценарии пройдены; отвергнутый журнал — разбор:
  ошибка генератора или модели чинится, расхождение с кодом — `known.txt`
  и вопрос владельцу (Global Constraints).

- [ ] **Шаг 4. Эталон.** `python3 tool/model_check.py trace update-reference`,
  дифф глазами: меняется только формат, а не ходы; затем
  `trace mutations --measure` — прежние строки таблицы сверки те же или с новым
  ходом. Expected: `trace push` и `trace mutations` зелёные.

- [ ] **Шаг 5. Коммит задач 4 и 5** `feat: log and check the windows of a call
  and its return in the solo queue logs`.

### Задача 6. Вызовы в окнах вызова и нацеленные сценарии

**Files:**
- Modify: `model/solo/trace/lib/src/driver.dart` — вложение у зёрен и сценарии
- Modify: `tool/model_trace.py` — `NESTED_MIN` по `line`, `fin`, `heard`;
  `WINDOW_MIN` — счёт окон каждого вида в корпусе `push`
- Modify: `model/solo/trace/mutations.txt`, `model/solo/trace/reference/*.json`
- Test: `model/solo/trace/test/targeted_test.dart`,
  `model/solo/trace/test/driver_test.dart` (`from` сейчас `{'window', 'said'}`,
  строки 333–353), `tool/model_trace_test.py` (`NESTED_MIN` сейчас
  `{"window", "said"}`, строка 997)

**Interfaces:**
- Consumes: окна задачи 5, мутации задачи 3.
- Produces: `_Script.windows` — вызов, вложенный в окно вызова, по его номеру
  среди окон вызова журнала с 1; `targetedMutant` получает восемь сценариев
  раздела «Остальное» дизайна, по имени мутации; `WINDOW_MIN`
  в `tool/model_trace.py`.

- [ ] **Шаг 1. Тесты, красные.** `driver_test.dart`: вызов, вложенный в `line`,
  `fin` или `heard`, не пишет окон, в него ничего не вложено, и его `ret` идёт
  сразу за ним с тем же `in` (у `end` — ничего); `from` включает `line`, `fin`,
  `heard`. `tool/model_trace_test.py`: `NESTED_MIN` знает пять видов,
  `WINDOW_MIN` — семь видов `line`, `fin` и `heard`; счёт ниже порога краснеет.
  Run: `dart test`, `python3 -m unittest tool/model_trace_test.py` Expected:
  новые тесты красные.

- [ ] **Шаг 2. Вложение у зёрен.** Из окна вызова первого уровня генератор
  вкладывает вызов с вероятностью, которая даёт в корпусе `push` не меньше 20
  вложений в `line`, 10 в `fin` и 5 в `heard`; вложенный вызов неделим: его
  окна генератор глушит. `WINDOW_MIN` — не меньше одного окна каждого вида;
  вид, которого в корпусе нет, получает нацеленный сценарий. Run:
  `python3 tool/model_check.py trace push` Expected: зелёный, шаг 1 зелёный.

- [ ] **Шаг 3. Нацеленные сценарии.** Восемь сценариев дизайна и фикстура
  `pass/` с отменой условно первой группы из окна `fin` последней скрытой
  группы (итог находки 1 ревью дизайна на Opus). Каждый сценарий: чистая модель
  его проходит, своя мутация отвергает. Run:
  `python3 tool/model_check.py trace check FILE` с `--mut NAME` и без Expected:
  пройден без мутации, отвергнут с ней.

- [ ] **Шаг 4. Эталон и таблица.** `trace update-reference`, дифф глазами;
  `trace mutations --measure` — восемь строк задачи 3 становятся `caught`;
  строка, которая осталась `missed`, — с причиной, и это вопрос в отчёт.
  Expected: `trace push` и `trace mutations` зелёные; шаг сверки `trace push`
  не дольше 8 минут на машине CI — оценка по местному времени и отношению
  прошлого прогона (2 мин 36 с на GitHub).

- [ ] **Шаг 5. Коммит**
  `test: nest calls in the windows of a call in the solo queue logs`.

### Задача 7. CI и документы

**Files:**
- Modify: `.github/workflows/gate.yml`, `.github/workflows/model-full.yml` —
  только если задачи 2–6 сменили состав частей или пунктов
- Modify: `AGENTS.md` — раздел «Проверки»: рамки, `FRAMES`, `WINDOWS`, окна
  вызова в журнале, одной-двумя фразами
- Modify: `docs/architecture.md`, если он описывает модель или сверку
- Modify: `docs/handoff.md`
- Modify: `docs/records/2026-12/2026-12-04-solo-model-call-windows-report.md` —
  разделы о каждой задаче, решения исполнителя
- Modify: шапки дизайна обеих редакций и этого плана

- [ ] **Шаг 1. Полный местный прогон.** `tier push` по частям, `trace push`,
  `trace mutations`, `trace fixtures`,
  `python3 -m unittest tool/model_trace_test.py tool/model_check_test.py`,
  тесты генератора, проверки документов. Expected: всё зелёное, каждая часть
  `model` — в потолке задачи 2.

- [ ] **Шаг 2. Пункты `model-full.yml` и живость.** Каждый пункт, чья настройка
  получила рамки, включая `livefix`, — фоном местно, по одному; время в отчёт.
  Пункт дольше потолка задачи 2 — `FRAMES` урезается по правилу задачи 2 тем же
  коммитом. `livep` с рамками — руками по `AGENTS.md`, фоном до конца: число
  состояний и время в отчёт; дольше двух суток — вопрос владельцу, урезать ли
  `FRAMES` у `livep`.

- [ ] **Шаг 3. Документы.** `AGENTS.md`, `docs/handoff.md`, отчёт, шапки;
  `reflow.py`, `check_line_width.py`, `check_links.py`.

- [ ] **Шаг 4. Коммит**
  `docs: record the call windows of the solo queue model`.

- [ ] **Шаг 5. Ревью всей работы** на Opus по отдельной копии дерева; находки —
  в отчёт с вердиктами, правки — тем же порядком. Время первого гейта и пункта
  `model-full.yml` на GitHub — после пуша владельцем, строкой в отчёт.

## Ревью на Opus

Ревьюер — субагент на Opus по отдельной копии на `e85fcfe4`: план против обеих
редакций дизайна и кода. Он прогнал
`python3 -m unittest tool/model_trace_test.py tool/model_check_test.py` (174
теста зелёные) и справку подкоманд `tool/model_check.py`; TLC не запускал.
Команды плана все есть; хуки `onFinish` и `whenCancelled` есть и зовутся
синхронно внутри вызовов; тексты строк, которые план различает, есть в коде.
Итоги ниже внесены в текст этим же коммитом.

### C1. Critical — у хода `restart` два окна, а `wl` держит одно

Ход `restart(r)` даёт `heard` корня и затем строку `restart`
(`solo.dart:1424–1432`); после объяснения `heard` `wl` пуст, `todo` пуст,
и строку объяснить нечем. Строка говорится и без `heard`, когда корень
не отменяемый или уже отменён. Журналы замены `restart` отвергались бы все,
а у зёрен это 2 из 10 вставок с ключом (`driver.dart:609–614`).

Вердикт: принято по коду. Итог: `wl` стал очередью `wq` — раздел «Окна
в модели»; фикстуры и тест генератора на оба случая — задачи 4 и 5, пятый пункт
Review Focus.

### C2. Critical — шаг 4 задачи 2 не может быть зелёным

`caught()` требует ту же длину трассы (`model_check.py:436–444`),
а `mutation_config` `FRAMES` не трогает. С рамками в `small` строки
`closeKeepsQueue`, `closeKeepsTimers`, `restartNoCancel`,
`closeIgnoresRefusal`, `noPumpOnUnlink`, `noPumpOnDrainDrop` падают позже,
а задача 2 таблицу не правит.

Вердикт: принято по коду. Итог: шаг 5 задачи 2 переписывает длины по всем
строкам, `model/solo/mutations.txt` — в её файлах.

### I1. Important — прежние мутации не перенесены в ходы рамки

`keepSparesQueue`, `restartNoCancel`, `closeKeepsQueue`, `closeIgnoresRefusal`,
`closeKeepsTimers`, `dropStopsInterval`, `noPumpOnDrainDrop`, `noPumpOnUnlink`
живут в неделимых действиях, которые рамка заменяет; с рамками они остались бы
только во вложенных вызовах, и сверка с `FRAMES` всех видов перестала бы
отвергать их нацеленные журналы.

Вердикт: принято по `SoloQueue.tla`. Итог: шаг 3 задачи 1 переносит каждую, шаг
8 — зонд, правило в Global Constraints.

### I2. Important — равенство чисел состояний не повторяется

`run` идёт на всех потоках, а с `SYMMETRY` число различных повторяется только
на одном (`2026-11-30-solo-model-in-tree-report.md`). Не проверено ревьюером:
переменная вне `View` с именами задач может менять выбор представителя
симметрии.

Вердикт: принято по отчёту о переезде. Итог: сравнение — с `--workers 1`
(Global Constraints, задачи 1 и 3); `wq` при `WINDOWS = FALSE` всегда `<<>>`
и выбор представителя не трогает.

### I3. Important — у `CallStep` и `CallEnd` нет справедливости

Дизайн ставит их под слабую справедливость, план о `Fair` молчал; `livep`
гонялся в задаче 2, до правок задачи 3, а `livefix` не назван.

Вердикт: принято. Итог: `WF_vars` — шаг 2 задачи 1; `livefix` и `livep` — шаг 2
задачи 7.

### I4. Important — `keep` по `heard` теряет проверку подделок

Сейчас `DoKeep` отменяет каждую цель не из `back`
(`TraceSoloQueue.tla:146–160`); на этом стоят `forged/keep-before-end.json`
и `late-end`. Если отмена идёт только по событию `heard`, код, который
не отменил, `heard` не даст, и подделка пройдёт. Вложенному `keep` без `kept`
нужен составной шаг.

Вердикт: принято по коду сверки. Итог: условие на цели в `ret` `keep` (задача
4), подделки остаются; вложенный `keep` — одно действие (шаг 4 задачи 1).

### I5. Important — неделимые вызовы и строки отказа

`cancel()` ждущей с `cancellable: false` говорит `remove …: not cancellable`
(`job.dart:345–351`), а `DoCancel` идёт веткой `UNCHANGED`; то же у `cancelAll`
над такими задачами (`queue.dart:312–314`, `SoloQueue.tla:344`). Вложенный
вызов, оставивший `wl`, запер бы рамку. `ret`, который не требует пустого `wl`,
пропустил бы окно, которое код перестал говорить.

Вердикт: принято по коду. Итог: раздел «Окна в модели» — окна неделимых
вызовов, действия отказа под `WINDOWS`, `wq' = <<>>` у вложенного, `ret` при
`wq = <<>>`; `cancelAll` заходит и с одними `deny`.

### I6. Important — задачи 3 и 6 краснят тесты, которых не гоняют

Восемь строк ломают счёт 33 в `tool/model_check_test.py:362` и 28
в `targeted_test.dart:96`; задача 6 ломает `from` в `driver_test.dart:333–353`
и `NESTED_MIN` в `tool/model_trace_test.py:997`.

Вердикт: принято, строки прочитаны. Итог: файлы и прогоны — в задачах 3 и 6,
правило — в Global Constraints.

### I7. Important — замер задачи 2 противоречив и не идёт на этой машине

Потолок полтора часа против границы пять часов; `timeout` на машине нет; два
прогона с потоками по умолчанию ломают предел потоков и памяти; выбранный набор
не мерится.

Вердикт: принято, `which timeout gtimeout` пусто. Итог: задача 2 переписана —
отношение машин, один потолок, Python для обрыва, явные `--workers` и `--heap`,
замер выбранного набора.

### I8. Important — грамматике некуда деть `end` и `error` в окне вызова

`end` вкладывается (`driver.dart:502`) и `ret` у него нет; `error` может
оборвать журнал внутри открытого вызова, а `validate` разрешает это только
внутри прохода (`model_trace.py:375–377`).

Вердикт: принято по коду. Итог: раздел «Журнал: решения плана», тесты — шаг 1
задачи 4.

### I9. Important — тест генератора на глубину не там

Review Focus ссылался на тест задачи 5, которого в шагах нет и который
до задачи 6 нечем проверять.

Вердикт: принято. Итог: тест — шаг 1 задачи 6.

### M1. Minor — строки без приставки и двоеточия в `toString`

Строки `close` без приставки ядра, а `_line` такие пропускает;
в `enqueue … : closed` лишний пробел; `toString` задачи несёт `": "`;
не названа строка `… nobody is asked to answer`.

Вердикт: принято по коду. Итог: раздел видов строк задачи 5.

### M2. Minor — нет раздела «Сноски по находке 14»

Вердикт: принято. Итог: ссылка — «Находки первой редакции», пункт 14.

### M3. Minor — тест «сид дважды» уже есть

Вердикт: принято, `driver_test.dart:43`. Итог: из красных убран, гоняется
на новом формате.

### M4. Minor — мутацию без свойства не прогнать

`mutations --only` не берёт имя без строки таблицы; запасной путь оставлял
свойство без своей мутации.

Вердикт: принято. Итог: в задаче 3 свойства раньше мутаций; мутация, которую
ловит прежний инвариант, уточняется.

### M5. Minor — строки сверки задачи 3 не обязательно `missed`

Вердикт: принято. Итог: строки — по выводу `--measure`.

### M6. Minor — `got: "closed"` переименовывал `"refused"`

Вердикт: принято. Итог: `"refused"` остаётся.

### M7. Minor — судьба `frames.cfg` не сказана

Вердикт: принято. Итог: Files задачи 2.

### M8. Minor — призраки задачи 3 могут сменить числа замера

Вердикт: принято. Итог: призраки вне `View`, проверка на одном потоке — шаг 1
задачи 3.

### M9. Minor — прежние ветви `Inner` не заперты внутри неделимого вызова

Вердикт: принято. Итог: `inCall = 0` — Interfaces задачи 4.

### M10. Minor — ход `out` без строки не назван

Вердикт: принято, дизайн, раздел «Рамка». Итог: раздел «Окна в модели».

### M11. Minor — красная точка ветки между задачами 4 и 5

Вердикт: принято. Итог: задачи 4 и 5 — один коммит.
