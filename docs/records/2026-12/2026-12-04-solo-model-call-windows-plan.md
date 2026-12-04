> **Состояние на 2026-12-04:** план написан по слову владельца «дизайн одобряю,
> пиши план»; ждёт ревью и одобрения владельцем. Кода нет.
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
рамок, которые модель заводит: при `FRAMES = {}` модель прежняя. Журнал пишет
вызов в начале, окна `line`, `fin`, `heard` посреди и `ret` со снимком в конце;
генератор вкладывает вызовы в окна вызова.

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
  суммой). Свои прогоны — фоновым режимом Bash, не больше шести потоков и 10 ГБ
  на всё сразу.
- **Мутации** — как сейчас: `MUT = "имя"` внутри действий модели, строка
  в `model/solo/mutations.txt` и в `model/solo/trace/mutations.txt`.
- **Прежняя модель цела.** При `FRAMES = {}` число различных состояний `small`,
  `queue`, `lane` и `two` равно числу до задачи 1; таблица прежних мутаций
  меняется только там, где задача это называет.
- **Сроки CI** (раздел «Сроки CI» дизайна): часть задания `model` — до 5 минут,
  шаг сверки задания `trace` — до 8 минут (решение 176 `docs/settled.md`),
  пункт `model-full.yml` — до 5 часов, `livep` — руками, в CI не ставится.
- **Проверки модели и сверки** по `AGENTS.md`: после правки модели —
  `trace push` и `trace mutations` до коммита; эталон пишет только
  `trace update-reference`, его дифф смотрят глазами; смена состава эталона —
  `trace mutations --measure`.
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
  которую вызов вернул; у `add` — `got` (`"new"`, `"merge"`, `"closed"`)
  и `job` (новая или отвергнутая группа) либо `group` (при `"merge"`); `in` —
  то же значение, что у вызова, если оно там есть.
- **Окна вызова:** `line` — `kind`, `done`, `back`; `fin` — `job`, `done`,
  `back`; `heard` — `job`, `done`, `back`. `kind` — `enqueue`, `refused`,
  `remove`, `refusal`, `restart`, `close`, `move`.
- **`in`:** `"window"` и `"said"` — вызов первого уровня из окна прохода, как
  сейчас; `"line"`, `"fin"`, `"heard"` — неделимый вызов из окна вызова, за ним
  сразу его `ret` с тем же `in`.
- **Грамматика:** окна вызова — только между вызовом первого уровня и его
  `ret`; вложенная пара — только сразу за окном вызова или за другой вложенной
  парой того же окна; глубже двух уровней вложенности нет.
- **Модуль `TraceLog`:** раннер дописывает каждому вызову поле `upto` — номер
  его `ret` в журнале, считая с 1. Вход модели читает ответ вызова
  из `Log[e.upto]`.
- **Снимок:** стадия `"out"` в `STAGES`.
- **Имя группы `add`** генератор резервирует до вызова как `j<N+1>`; при
  `"merge"` имя не тратится, и в заголовке `jobs` его нет.

## Review Focus

1. Рамка, которая не может кончиться: ход в голове `todo` не включён, и модель
   стоит. TLC гоняется с `-deadlock`, поэтому застрявшая рамка прошла бы молча.
   Инвариант `FrameMoves` в задаче 1: при `frk # "none"` включён `CallStep` или
   `CallEnd`.
2. `FRAMES = {}` меняет прежнюю модель: новые переменные в `View` или правило
   взятого при пустом `own`. Равенство числа состояний четырёх настроек
   в задаче 1.
3. Новый текст строки `Solo.debug` молча выключает окна `line` и вложенные
   вызовы из них. Счёт `NESTED_MIN` по `line`, `fin` и `heard` в задаче 6
   краснеет.
4. Генератор пишет окно вызова изнутри вложенного вызова или вложенный вызов
   после `ret`: грамматика обязана отвергнуть такой журнал. Плохие журналы
   в `tool/model_trace_test.py`, задача 4; тест генератора на глубину, задача
   5.
5. Один сид дал два журнала: новые слушатели `whenCancelled` и `onFinish`
   меняют порядок. Тест генератора «сиды 1–20 дважды, журналы побайтно равны»
   гоняется в задаче 5 на новом формате.

---

### Задача 1. Рамка в модели

**Files:**
- Modify: `model/solo/SoloQueue.tla`
- Modify: `model/solo/*.cfg` — `FRAMES = {}`, инвариант `FrameMoves`
  и `CallsEnd` в списке
- Create: `model/solo/frames.cfg` — `small` со всеми видами рамок, для
  разработки и замера
- Modify: `tool/model_trace.py` — `FRAMES = {}` в `log_config`
- Test: `tool/model_check_test.py`, если раннер узнаёт новую константу

**Interfaces:**
- Produces (константа): `FRAMES` ⊆
  `{"keep", "all", "close", "remove", "refuse"}`.
- Produces (переменные, раздел «Рамка» дизайна): `frk`, `todo`, `own`, `dq`,
  `cond`; значение `"out"` у `st`; `wl` — окно, которое дал последний шаг рамки
  или вход: `"none"` или запись `[k |-> вид, j |-> задача или "none"]`, вид —
  `"enqueue"`, `"refused"`, `"remove"`, `"refusal"`, `"restart"`, `"close"`,
  `"move"`, `"fin"`, `"heard"`. `wl` в `View` не входит: на будущее модели он
  не влияет и нужен только сверке.
- Produces (действия): `CallStep`, `CallEnd`; входы рамок — `EnqueueCall(j)`,
  `CancelAllCall`, `CloseCall`, `CancelCall(j)`, `RefuseCall(j)` для
  отвергнутых `enqueue` и `add` — либо один `Enter` с видом, на выбор
  строителя, но `Next` и `TraceSoloQueue.tla` зовут их по этим именам или
  по одному имени с видом, и отчёт называет выбор.
- Produces (инварианты): `CallsEnd`, `FrameMoves`.

- [ ] **Шаг 1. База до правки.** Прогнать `small`, `queue`, `lane`, `two`
  (`python3 tool/model_check.py run NAME`, фоном) и записать число различных
  состояний и время каждой. Это база шага 5 и замера задачи 2.

- [ ] **Шаг 2. Переменные, `FRAMES`, `"out"`, условия покоя.** Новые переменные
  в `Init`, `vars`, `View`, `JobView` (раздел «Сноски по находке 14» дизайна:
  `frk`, `todo`, `own`, `dq`, `cond`, `"out"`); `PassStart`, `Step`,
  `LineSaid`, `Decide`, `WindowEnded`, `BodyEnd`, `DebounceFires`,
  `ThrottleFires`, `FinishClose` требуют `frk = "none"`; `ClosedQuiet`,
  `NothingQueuedAfterStop`, `TimersDown`, `NoIdleStall`, `DrainNotStuck`,
  `DroppableAlone` получают условие `frk = "none"`; `OpenOnlyQueued` —
  по выбору строителя (раздел «Свойства» дизайна), выбор и причина в отчёт.

- [ ] **Шаг 3. Входы и ходы.** По разделам «Рамка», «Вынутая задача»
  и «Вложенный вызов» дизайна: пять входов, ходы `out`, `deny`, `fin`, `down`,
  `drain`, `drop`, `run`, `cancel`, `restart`; вид, которого нет в `FRAMES`,
  идёт прежним неделимым действием. Каждый ход, дающий окно, ставит `wl`; ход
  без окна (`drain`, `run`, `down` без задачи в окне правил) и вход `cancelAll`
  ставят `"none"`. Взвод условной группы — первое действие `CallStep`
  и `CallEnd` по условию на `cond` и `own` (раздел «Вложенный вызов»).

- [ ] **Шаг 4. Правила взятого и отпускание корня.** Прежние `Enqueue`,
  `AddNew`, `Merge`, `CancelJob`, `RuleCancel`, `CancelAllWith`, `StopWork`
  получают правила взятого из списка раздела «Вложенный вызов», включая
  `adjacent` по хвосту всей очереди и `StopWork` над взятой задачей в окне
  правил. Отпускание корня и передача `_hand` — как в абзаце «Отпускание
  корня». При пустом `own` правила ничего не меняют.

- [ ] **Шаг 5. Прежняя модель цела.** Те же четыре настройки с `FRAMES = {}`
  и новыми инвариантами в списке. Expected: число различных состояний каждой
  равно базе шага 1, ни одного нарушения.

- [ ] **Шаг 6. Чистая модель с рамками.**
  `python3 tool/model_check.py run frames` (фоном). Expected: ни одного
  нарушения, включая `CallsEnd` и `FrameMoves`. Нарушение прежнего инварианта —
  ошибка модели, а не повод для нового условия, кроме названных в дизайне;
  каждое новое условие — с причиной в отчёт.

- [ ] **Шаг 7. Мутации прежние.** `python3 tool/model_check.py tier push`.
  Expected: зелёный, таблица `model/solo/mutations.txt` не меняется.

- [ ] **Шаг 8. Сверка цела.** `python3 tool/model_check.py trace push`
  и `trace mutations`. Expected: зелёные: при `FRAMES = {}` у сверки (её
  настройка пишется раннером) модель прежняя. Раннер даёт `FRAMES = {}`
  в `log_config` этим же коммитом.

- [ ] **Шаг 9. Коммит**
  `feat: give the solo queue model frames for calls that run foreign code`.

### Задача 2. Замер и выбор `FRAMES`

**Files:**
- Modify: `model/solo/*.cfg` — `FRAMES` по замеру
- Create: `docs/records/2026-12/2026-12-04-solo-model-call-windows-report.md` —
  отчёт об исполнении, раздел «Замер»

Дизайн называет замер первой задачей плана; мерить нечего, пока в модели нет
рамок, поэтому замер идёт сразу за ними и до свойств: свойства и мутации задачи
3 гоняются уже на выбранных `FRAMES`.

**Interfaces:**
- Consumes: `FRAMES` и `frames.cfg` из задачи 1.
- Produces: значение `FRAMES` каждой настройки; таблица замера в отчёте.

- [ ] **Шаг 1. Малые настройки.** `small`, `lane`, `queue`, `two`: без рамок,
  с каждым видом по отдельности и со всеми — состояния и время.

- [ ] **Шаг 2. `pool` и `both`.** Те же прогоны, каждый под `timeout 5400`
  (полтора часа), фоном, не больше двух сразу. Не кончился за полтора часа —
  вид в `FRAMES` этой настройки не входит, и это строка отчёта с числом
  состояний на обрыве.

- [ ] **Шаг 3. Выбор.** `FRAMES` каждой настройки — все виды, с которыми она
  укладывается в свою границу: часть задания `model` (`queue` и мутации яруса
  `push`) — 5 минут на четырёх ядрах, пункт `model-full.yml` — 5 часов.
  Выключаются сначала `"remove"` и `"refuse"` (раздел «Сроки CI» дизайна);
  перекладка настройки между ярусами — только с причиной в отчёте. `livep`
  получает `FRAMES` настройки `pool`; после правки модели он гоняется руками
  по `AGENTS.md` — фоном до конца, число состояний и время в отчёт. Прогон
  дольше двух суток — вопрос владельцу, урезать ли `FRAMES` у `livep`.

- [ ] **Шаг 4. Проверка.** `python3 tool/model_check.py tier push --shard 1/3`,
  `2/3`, `3/3` по отдельности. Expected: каждая часть зелёная и не дольше 5
  минут на четырёх потоках.

- [ ] **Шаг 5. Коммит**
  `test: choose the frames of every solo queue model configuration by measure`.

### Задача 3. Свойства и мутации

**Files:**
- Modify: `model/solo/SoloQueue.tla` — свойства раздела «Свойства» дизайна
  и мутации раздела «Мутации»; `KeepLatest` и `RestartCancels` по новым
  формулам, призраки `klb` и `rcb` уходят
- Modify: `model/solo/*.cfg` — новые инварианты в списке
- Modify: `model/solo/mutations.txt`
- Test: `tool/model_check_test.py` — разбор новых строк таблицы, если формат
  строки меняется

**Interfaces:**
- Consumes: рамка задачи 1, `FRAMES` задачи 2.
- Produces: инварианты `CloseDrainsFirst`, `NewOutlives`, `KeepLatest`,
  `RestartCancels`, `RestartForLive`, `CancelBeatsDrain`, `ClaimHolds`,
  `AskedTaken`; мутации `closeDropsAsItDrains`, `cancelAllLiveQueue`,
  `keepClearsAfterLine`, `restartForEnded`, `drainFlagAfterLine`,
  `claimVisible`, `claimDeferOff`, `letGoDropsRequests`; `cl = "closing"`, ход
  `collect`, вид рамки `"drain"` — только под своими мутациями.

- [ ] **Шаг 1. Мутации раньше свойств.** Каждую мутацию — по определению
  из дизайна (раздел «Мутации» и «Только под мутацией», с итогами находок 4, 9
  и 13 ревью на Opus). Прогнать каждую на `small` (у `claimVisible` — на `lane`
  или `pool`) без нового свойства в списке. Expected: ни одна не падает
  на прежних инвариантах; упала — запись в отчёт, какой инвариант её ловит,
  и строка таблицы с ним, а свойство дизайна остаётся.

- [ ] **Шаг 2. Свойства.** Формулы и призраки — по смыслу дизайна;
  `RestartCancels` и `RestartForLive` — о шаге `restart` и входе неделимого
  `restart`, не об исполнении `dq`. Чистая модель на всех настройках задачи 2
  (`small`, `lane`, `queue`, `two` — сейчас; `pool` и `both` — фоном
  до коммита). Expected: ни одного нарушения.

- [ ] **Шаг 3. Таблица.** Каждая мутация падает на своём свойстве:
  `python3 tool/model_check.py mutations --only NAME`; длина трассы, настройка
  и ярус — по замеру. Ярус `push`, если ловится на настройке, которая влезает
  в часть задания; иначе `full` с причиной. Прежние строки `keepSparesQueue`
  и `restartNoCancel` и прочие, чья длина трассы сменилась, правятся тем же
  коммитом. Expected: `python3 tool/model_check.py tier push` зелёный, каждая
  часть — до 5 минут.

- [ ] **Шаг 4. Сверка.** `trace push`, затем `trace mutations --measure`:
  восемь новых строк `model/solo/trace/mutations.txt`. Пока генератор
  не вкладывает вызовы в окна вызова, новые мутации сверка не ловит: строки —
  `missed` с причиной «no log nests a call in a call window yet»; задача 6 их
  меняет. Expected: `trace push` и `trace mutations` зелёные.

- [ ] **Шаг 5. Коммит** `test: check the claims of a call and the order of its
  foreign code in the model`.

### Задача 4. Журнал с окнами вызова: раннер и спецификация сверки

**Files:**
- Modify: `tool/model_trace.py` — `KINDS`, `STAGES`, грамматика раздела
  «Журнал: решения плана», `upto` в `log_module`, `FRAMES` в `log_config`
- Modify: `model/solo/TraceSoloQueue.tla`
- Modify: `model/solo/trace/fixtures/pass/*.json`,
  `model/solo/trace/fixtures/forged/*.json` — переписать в новый формат,
  ожидаемый ход подделок пересчитать
- Create: `model/solo/trace/fixtures/pass/` и `forged/` — новые, ниже
- Test: `tool/model_trace_test.py`

**Interfaces:**
- Consumes: `wl`, `frk`, `CallStep`, `CallEnd`, входы рамок из задачи 1.
- Produces (`TraceSoloQueue.tla`): переменная `cw` — открытое окно вызова:
  `"none"`, `"line"`, `"fin"`, `"heard"`; `inCall` — номер открытого вызова
  первого уровня или 0; `kept` уходит. `DoCall` — вход вызова первого уровня
  по `e.do` и `Log[e.upto]`; `DoNested` — неделимый вызов с `in` окна вызова;
  `DoRet`; `DoLine`, `DoFin`, `DoHeard`. `CallStep` и `CallEnd` — шаги `Inner`
  при `inCall # 0` в любой фазе, пока `wl = "none"` и следующее событие — окно
  вызова или `ret` открытого вызова.
- Produces (`tool/model_trace.py`): `log_module(log)` пишет `upto`;
  `log_config(log, mut)` пишет `FRAMES` — все пять видов.

Окно объясняется (раздел «`TraceSoloQueue.tla`» дизайна): `line` —
`wl.k = e.kind`; `fin` — `wl = [k |-> "fin", j |-> e.job]`
и `st[e.job] = "done"`; `heard` — `wl = [k |-> "heard", j |-> e.job]`,
у `keep` — шаг `RuleCancel(e.job)` при `e.job \notin back`; затем
`wl' = "none"` и `cw' = вид окна`. `ret` вызова, открывшего рамку, — при
`frk = "none"` и `wl = "none"`; `ret` неделимого — сразу; `SnapAfter(e.snap)`
и ответ сверяются в `ret`.

- [ ] **Шаг 1. Тесты грамматики, красные.** В `tool/model_trace_test.py`
  по плохому журналу на каждое правило: окно вызова вне вызова; окно вызова
  внутри вложенного вызова; вложенная пара с `in: "line"` при открытом окне
  `fin`; вызов без `ret`; `ret` без вызова; `ret` с чужим `in`; `upto`
  в модуле — номер `ret`; `add` с `job` в вызове; стадия `"out"` в снимке
  принимается. Run: `python3 -m unittest tool/model_trace_test.py` Expected:
  новые тесты красные.

- [ ] **Шаг 2. Грамматика и модуль.** `KINDS`, `STAGES`, проверка `validate`,
  `upto`, `FRAMES` в настройке. Expected: шаг 1 зелёный, прежние тесты зелёные.

- [ ] **Шаг 3. `TraceSoloQueue.tla`.** По Interfaces выше и разделу
  «`TraceSoloQueue.tla`» дизайна; `keep` — вход с `KeepEntry`, `heard` по шагу
  `RuleCancel`, `ret` — снимок.

- [ ] **Шаг 4. Фикстуры.** Прежние переписать в новый формат руками или
  скриптом, который затем удаляется; подделкам пересчитать ход отказа. Новые
  `pass/`: замена с окнами `enqueue`, `remove`, `fin` и вызовом из каждого;
  `cancelAll` с `remove` и `heard`; `close` с `close`, `fin`, `heard`;
  отвергнутый `add` после закрытия. Новые `forged/`: окно `fin` до хода,
  `remove` у задачи в очереди, `refusal` у отменяемой, `heard` у задачи без
  отмены, `ret` замены при открытой рамке. Run:
  `python3 tool/model_check.py trace fixtures` Expected: каждый `pass/`
  пройден, каждый `forged/` отвергнут на своём ходе.

- [ ] **Шаг 5. Коммит**
  `feat: check call windows and call returns in logs of the solo queue`. Свежий
  корпус и эталон до задачи 5 в старом формате: `trace push` до неё красный,
  это допустимо только внутри ветки и называется в сообщении коммита.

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
  `heard`, если задача идёт; `_snap` знает задачу открытого `add` (раздел
  «`add`» дизайна).

Виды строк после снятия приставки ядра (`L: `, `P: `): `enqueue … : closed`
и `enqueue … duplicate of …` — `refused`; прочая `enqueue …` — `enqueue`;
`remove …: not cancellable` — `refusal`; прочая `remove …` — `remove`;
`restart: …` — `restart`; `close`, `close: draining`,
`close: the drain gives way` — `close`; `move … to the tail` — `move`;
`queue has no ready jobs` — `said`, как сейчас. Прочие строки — `closed`,
`drop …`, `rule of …`, `start …`, `state:`, `externalSetState:`, `emit` —
окнами не становятся.

- [ ] **Шаг 1. Тесты, красные.** `driver_test.dart`: замена `keepLatest` при
  двух ждущих пишет `enqueue`, `line enqueue`, `line remove`, `fin`,
  `line remove`, `fin`, `ret`; `cancelAll` при идущей пишет `heard`; `close`
  пишет `line close`; отвергнутый `add` после закрытия пишет `line refused`,
  `fin` с зарезервированным именем и `ret` с `got: "closed"`; снимок посреди
  открытого `add` называет группу зарезервированным именем; строка `closed`
  окна не даёт; сиды 1–20 дважды — журналы побайтно равны. Run: `dart test`
  из `model/solo/trace/` Expected: новые тесты красные.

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

- [ ] **Шаг 5. Коммит**
  `feat: log the windows of a call and its return in the solo queue logs`.

### Задача 6. Вызовы в окнах вызова и нацеленные сценарии

**Files:**
- Modify: `model/solo/trace/lib/src/driver.dart` — вложение у зёрен и сценарии
- Modify: `tool/model_trace.py` — `NESTED_MIN` по `line`, `fin`, `heard`
- Modify: `model/solo/trace/mutations.txt`, `model/solo/trace/reference/*.json`
- Test: `model/solo/trace/test/targeted_test.dart`, `tool/model_trace_test.py`

**Interfaces:**
- Consumes: окна задачи 5, мутации задачи 3.
- Produces: `_Script.windows` — вызов, вложенный в окно вызова, по его номеру
  среди окон вызова журнала с 1; `targetedMutant` получает восемь сценариев
  раздела «Остальное» дизайна, по имени мутации.

- [ ] **Шаг 1. Вложение у зёрен.** Из окна вызова первого уровня генератор
  вкладывает вызов с вероятностью, которая даёт в корпусе `push` не меньше 20
  вложений в `line`, 10 в `fin` и 5 в `heard`; вложенный вызов неделим: его
  окна генератор глушит. Счёт — `NESTED_MIN`. Run:
  `python3 tool/model_check.py trace push` Expected: зелёный; счёт ниже
  `NESTED_MIN` краснеет (тест в `tool/model_trace_test.py`).

- [ ] **Шаг 2. Нацеленные сценарии.** Восемь сценариев дизайна и фикстура
  `pass/` с отменой условно первой группы из окна `fin` последней скрытой
  группы (итог находки 1 ревью на Opus). Каждый сценарий: чистая модель его
  проходит, своя мутация отвергает. Run:
  `python3 tool/model_check.py trace check` на каждом с `--mut NAME` и без
  Expected: пройден без мутации, отвергнут с ней.

- [ ] **Шаг 3. Эталон и таблица.** `trace update-reference`, дифф глазами;
  `trace mutations --measure` — восемь строк задачи 3 становятся `caught`;
  строка, которая осталась `missed`, — с причиной, и это вопрос в отчёт.
  Expected: `trace push` и `trace mutations` зелёные; шаг сверки `trace push`
  не дольше 8 минут на машине CI — оценка по местному времени и отношению
  прошлого прогона (2 мин 36 с на GitHub).

- [ ] **Шаг 4. Коммит**
  `test: nest calls in the windows of a call in the solo queue logs`.

### Задача 7. CI и документы

**Files:**
- Modify: `.github/workflows/gate.yml`, `.github/workflows/model-full.yml` —
  только если задачи 2–6 сменили состав частей или пунктов
- Modify: `AGENTS.md` — раздел «Проверки»: рамки, `FRAMES`, окна вызова
  в журнале, одной-двумя фразами
- Modify: `docs/architecture.md`, если он описывает модель или сверку
- Modify: `docs/handoff.md`
- Modify: `docs/records/2026-12/2026-12-04-solo-model-call-windows-report.md` —
  разделы о каждой задаче, решения исполнителя
- Modify: шапки дизайна обеих редакций и этого плана

- [ ] **Шаг 1. Полный местный прогон.** `tier push` по частям, `trace push`,
  `trace mutations`, `trace fixtures`,
  `python3 -m unittest tool/model_trace_test.py tool/model_check_test.py`,
  тесты генератора, проверки документов. Expected: всё зелёное, каждая часть
  `model` — до 5 минут.

- [ ] **Шаг 2. Пункты `model-full.yml`.** Каждый пункт, чья настройка получила
  рамки, — фоном местно; время в отчёт. Пункт дольше 5 часов — `FRAMES`
  урезается по правилу задачи 2 тем же коммитом.

- [ ] **Шаг 3. Документы.** `AGENTS.md`, `docs/handoff.md`, отчёт, шапки;
  `reflow.py`, `check_line_width.py`, `check_links.py`.

- [ ] **Шаг 4. Коммит**
  `docs: record the call windows of the solo queue model`.

- [ ] **Шаг 5. Ревью всей работы** на Opus по отдельной копии дерева; находки —
  в отчёт с вердиктами, правки — тем же порядком. Время первого гейта и пункта
  `model-full.yml` на GitHub — после пуша владельцем, строкой в отчёт.
