> **Состояние на 2026-12-01:** черновик плана, ждёт ревью codex и одобрения
> владельца.
> **Что это:** план работ по дизайну сверки журнала кода моделью очереди
> `solo`: семь задач от спецификации проверки до задания CI.
> **Связанные записи:** `2026-11-30-solo-model-trace-check-design.md`
> (дизайн), `2026-11-30-solo-model-in-tree-plan.md` (план шага 1, образец
> раннера и CI).

# Сверка журнала кода моделью очереди solo: план работ

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** настоящий `SoloLanes` под `fake_async` гоняет случайные сценарии
и пишет журнал, TLC проверяет, что модель `model/solo/SoloQueue.tla` проходит
журнал ход в ход, а CI держит это на каждый пуш.

**Architecture:** генератор на Dart в `model/solo/trace/` пишет журнал в JSON.
Раннер `tool/model_check.py trace` превращает журнал в модуль TLA+ `TraceLog`
и гоняет TLC на `model/solo/TraceSoloQueue.tla`, которая расширяет модель
счётчиком хода. Журнал пройден, когда TLC нарушает инвариант `Unfinished`.
Корпусов два: свежий из зёрен и эталонный под гитом; на эталонном держатся
таблица мутаций и подделки.

**Tech Stack:** Dart `^3.10.0`, `fake_async`, путевая зависимость
на `packages/solo`; TLA+ и TLC v1.7.4; Python 3 только со стандартной
библиотекой, `unittest`; GitHub Actions.

**Spec:** `docs/records/2026-11/2026-11-30-solo-model-trace-check-design.md`,
одобрен владельцем 2026-12-01 («одобряю, пиши план»). Дизайн — источник правды.
Где план с ним расходится, прав дизайн, а расхождение пишется решением
исполнителя в отчёт.

## Global Constraints

- **Копия и ветка.** Работа идёт в копии `solo-pool` на ветке
  `worktree-solo-pool`, первой командой `git merge --ff-only main`. В `main` —
  `git merge --ff-only` после ревью всей работы. Пуш — только по слову
  владельца.
- **Код `solo` не правится.** `packages/solo/lib/` и `packages/async_job/lib/`
  не трогаются; расхождение в коде идёт владельцу.
- **TLC** — тот же файл, что у раннера: `JAR_SHA256` и `tlc_jar()`
  из `tool/model_check.py`, другой не запускается. Java 11 и новее местно, 21
  в CI. Флаги — как у `tlc_command`: `-deadlock`, `-XX:+UseParallelGC`, явный
  `-Xmx`, свой `-metadir` и `-Djava.io.tmpdir` во временном каталоге, который
  раннер удаляет.
- **Проверка журнала** — без `SYMMETRY` и `VIEW`, `MERGES = 0`,
  `NOKEY = "nokey"`, `POLS`, `ATIMES`, `APOLS` и `ACNS` — полные множества, как
  в `model/solo/queue.cfg`.
- **Все значения журнала — строки TLA+:** задачи `"j1"`, ключи `"k1"`,
  накопители `"a1"`, ядра `"L"` и `"P"`. Модельных значений в проверке журнала
  нет.
- **Пакет генератора:** `model/solo/trace/`, имя `solo_trace`,
  `publish_to: none`, `sdk: ^3.10.0`; зависимости — `solo` путём
  `../../../packages/solo` и `fake_async: ^1.3.3`; dev — `lints` и `test`
  тех же ограничений, что у `packages/solo`. В CI — `dart-lang/setup-dart@v1`
  с `sdk: stable`, как у заданий `dart` и `snippets`.
- **Ресурсы машины.** Свои прогоны TLC — фоновым режимом Bash, не больше шести
  потоков и 10 ГБ на всё сразу.
- **Язык.** Код, комментарии, `.tla`, `.cfg`, `.json`, таблицы, `.yml` —
  по-английски. Документы для владельца — по-русски. Скрипты `tool/` — только
  стандартная библиотека, шапка-докстринг с командой запуска.
- **Ширина и заливка.** `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`; записи в `docs/records/` заливаются
  по имени и проверяются `check_line_width.offenders`. На временное
  не ссылаться.
- **Коммиты** — Conventional Commits по-английски,
  с `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Время.** Задание `trace` гейта укладывается в пять минут.

## Формат журнала

Общий для генератора (задачи 2 и 3), раннера (задачи 1 и 4) и подделок. Один
файл — один журнал:

```json
{
  "name": "seed-17",
  "cores": [{"id": "L", "kind": "lane"},
            {"id": "P", "kind": "pool", "cap": 2}],
  "jobs": ["j1", "j2"],
  "keys": ["k1"],
  "accs": {"a1": {"core": "P", "key": "nokey", "time": "debounce",
                  "pol": "join", "cn": true}},
  "events": [ ... ]
}
```

`cores` — не больше одной линии `L` и одного пула `P`, линия первой. `jobs` —
все задачи, которые журнал называет, в порядке создания. `time` — `none`,
`debounce`, `throttle` (`startAtOnce: true`), `late` (`startAtOnce: false`).
`pol` — `join`, `replace`, `adjacent`.

Событие — `{"do": ВИД, поля…}`; вложенный вызов несёт ещё `"in": "window"` или
`"in": "said"`; событие со снимком — `"snap"`.

| `do` | Поля | Снимок |
|---|---|---|
| `enqueue` | `job`, `core`, `key`, `pol` (`seq`, `drop`, `keep`, `restart`), `cn`, `first` | да |
| `add` | `job` (`null` при `merge`), `acc`, `got` (`new`, `merge`, `refused`), `group` (при `merge`) | да |
| `cancel` | `job` | да |
| `keep` | `jobs` — список | да |
| `end` | `job` | нет |
| `cancelAll` | `force` | да |
| `close` | `mode` (`cancel`, `drain`) | да |
| `flush` | — | нет |
| `elapse` | `ms` | нет |
| `quiet` | — | да |
| `window` | `job`, `core` | нет |
| `start` | `job` | нет |
| `said` | `core`, `checked` | нет |
| `error` | `message` | нет |

Снимок:

```json
{"cl": "open",
 "queues": {"L": ["j2"], "P": []},
 "jobs": {"j1": {"st": "running", "out": "none", "why": null,
                 "started": false, "taken": false}}}
```

`cl` — `open`, `draining` (`isDraining`), `cancelling` (`isClosed`,
не `isDraining` и не `isFinished`), `closed` (`isFinished`). `st` — `queued`,
`window`, `running`, `done`; задачи, которой нет в `jobs` снимка, ещё нет.
`out` — `none`, `done`, `cancelled`. `why` — класс причины при `cancelled`:
`rules`, `closed`, `dup`, `replaced`, `manual`. `started` — `started` причины,
`taken` — `isCancelled` идущей задачи.

Соответствие модели: `why` — `rules` для `rs` из `rules` и `keep`, `closed` для
`closed` и `closedEnq`, остальные по имени; `started` и `taken` — `mk # "no"`;
очередь ядра — `Queued(c)` по возрастанию `pos`.

## Review Focus

1. Один и тот же сид дал два разных журнала — порядок обхода `Map`, порядок
   таймеров, общий `Random`. Свежий корпус краснел бы и зеленел без правки.
   Тест в задаче 2: сиды 1–20 дважды, журналы побайтно равны.
2. TLC оборвался — память, ошибка разбора, нет модуля. Такой вывод читается как
   `error`, а не как «отвергнут на ходе 1» и не как «пройден». Тест в задаче 1
   на готовых выводах.
3. Пустой журнал или корпус, который генератор не написал, — раннер краснеет,
   а не говорит «0 из 0 пройдено». Тест в задаче 4.
4. Смена текста строки «queue has no ready jobs» молча выключает вложенные
   вызовы из неё. Счёт ниже `NESTED_MIN` краснеет. Тест в задаче 4.
5. Ошибка вложенного вызова, которую `Solo.debug` проглотил бы, доходит
   до журнала событием `error`, и раннер на нём краснеет видом `error`. Тест
   в задаче 2 (генератор пишет) и в задаче 4 (раннер краснеет).

---

### Задача 1. Спецификация проверки и журналы руками

**Files:**
- Create: `model/solo/TraceSoloQueue.tla`
- Create: `tool/model_trace.py`
- Modify: `tool/model_check.py` — `tlc_command` и `run_tlc` получают
  спецификацию и каталог запуска; подкоманды `trace check` и `trace forged`
- Create: `model/solo/trace/fixtures/pass/*.json`,
  `model/solo/trace/fixtures/forged/*.json`
- Test: `tool/model_trace_test.py`, готовые выводы TLC —
  `tool/model_trace_fixtures/*.txt`

**Interfaces:**
- Produces (`model/solo/TraceSoloQueue.tla`, `EXTENDS SoloQueue, TraceLog`):
  - переменные `i` (объяснённых событий), `ended` (задачи, чей `end` был),
    `phase` (`"call"`, `"flush"`, `"elapse"`), `kept` (задачи `keep`, уже
    прошедшие);
  - `TraceInit == Init /\ af = LogAccs /\ i = 0 /\ ended = {} /\ phase = "call"
    /\ kept = {}`;
  - `TraceNext`, инвариант `Unfinished == i < Len(Log)`, ограничение `Reach`.
- Produces (модуль `TraceLog`, пишет раннер): `Log` — последовательность
  записей TLA+ из `events`, `LogAccs` — функция из `accs`.
- Produces (`tool/model_trace.py`):
  - `class LogError(ValueError)`;
  - `load_log(path: pathlib.Path) -> dict` — проверяет формат: вид события,
    поля, задачи из `jobs`, снимок там, где он нужен, хотя бы одно событие;
    иначе `LogError` с номером события;
  - `tla_value(v: object) -> str` — строка, `true`/`false` в `TRUE`/`FALSE`,
    число, список в `<<…>>`, объект в `[k |-> v]`, `null` в `"none"`;
  - `log_module(log: dict) -> str`;
  - `log_config(log: dict, mut: str = "none") -> str` — `JOBS`, `KEYS`, `ACCS`
    из журнала, `SETUP` — `lane`, `pool` или `both` по `cores`, `PCAP` — `cap`
    пула или 1;
  - `TraceVerdict` — `dataclass(frozen=True)`: `kind: str` — `passed`,
    `rejected`, `error`; `reached: int | None`; `total: int`;
    `output: pathlib.Path | None`; свойство `rejected_at` — `reached + 1` при
    `rejected`;
  - `parse_trace_output(text: str, total: int) -> TraceVerdict`;
  - `check_log(log: dict, *, name: str, mut: str = "none",
    heap_mb: int) -> TraceVerdict` — пишет во временный каталог
    `SoloQueue.tla`, `TraceSoloQueue.tla`, `TraceLog.tla` и настройку, гоняет
    TLC с `-workers 1` из этого каталога.
- Produces (CLI): `python3 tool/model_check.py trace check FILE... [--mut NAME]
  [--jobs N] [--heap MB]` — по строке на журнал: `NAME: passed`,
  `NAME: rejected at N (do)` и снимок кода на нём, `NAME: error`; код 0, только
  если все `passed`. `trace forged` — каждый журнал `fixtures/forged/` обязан
  быть `rejected` на своём `"expect": {"rejected_at": N}`.

Шаг журнала (`TraceNext`), `e == Log[i + 1]`. «Холостой» —
`IF ENABLED A THEN A ELSE UNCHANGED vars`: проверено на TLC v1.7.4, верный
снимок проходит, подделанный отвергается. Снимок `Snap(e.snap)` проверяется
на штрихованном состоянии.

| Событие | Шаг модели | Ещё |
|---|---|---|
| `enqueue` | `Enqueue(j)` с `co'`, `ky'`, `pl'`, `cn'` из события, `pos'[j]` — `lo - 1` при `first`, иначе `hi + 1`, кроме отказа | снимок |
| `add`, `new` | `AddNew(j, a)` | снимок |
| `add`, `merge` | `Merge(a)` и `CHOOSE y \in Candidates(a) : TRUE = e.group` | снимок |
| `add`, `refused` | `Enqueue(j)` с ядром, ключом и `cn` накопителя, `pl' = "seq"`, `st'[j] = "done"` | снимок |
| `cancel`, `cancelAll` | холостой `CancelJob(j)`, `CancelAll` | снимок |
| `close` | холостой `cl \in {"open", "draining"} /\ StopWork` или `Drain` по `mode` | снимок |
| `keep` | по шагу на задачу из `jobs \ kept`: холостой `RuleCancel(j)`, `kept' = kept \cup {j}`; `i` растёт и снимок проверяется на шаге, где `kept'` равно всем `jobs`, тогда `kept' = {}` | снимок на последнем |
| `end` | `UNCHANGED vars`, `ended' = ended \cup {j}` | — |
| `flush`, `elapse` | `phase = "call"`, `UNCHANGED vars`, `phase'` — вид события | — |
| `quiet` | `phase # "call" /\ pass = <<>> /\ ~due`, `UNCHANGED vars`, `phase' = "call"` | снимок |
| `window` | `Step /\ win' = e.job /\ Head(pass) = e.core` | — |
| `start` | `Decide /\ win = e.job /\ st'[e.job] = "running"` | — |
| `said`, `checked` | `said /\ Head(pass) = e.core`, `UNCHANGED vars` | — |
| `said`, не `checked` | `UNCHANGED vars` | — |

Вложенное событие — тот же шаг и ещё `phase # "call"`; при `in = "window"` —
`win # "none" /\ st[win] = "window"`, при `in = "said"` — `said`. Шаги без
события разрешены только при `phase # "call"`, не трогают `i`: `PassStart`,
`Step /\ win' = "none"`, `LineSaid`, `WindowEnded`,
`Decide /\ st'[win] = "done"`, `BodyEnd(j)` при `j \in ended`, `FinishClose`;
при `phase = "elapse"` — ещё `DebounceFires(j)` и `ThrottleFires(a)`.
Дизъюнкции с побочными эффектами — через `IF … THEN … ELSE`.

`Reach`: если `i` больше регистра 1 этого потока, `TLCSet(1, i)`
и `PrintT(<<"reached", i>>)`; всегда `TRUE`. `reached` — наибольшее
из выведенных.

- [ ] **Шаг 1. Готовые выводы** в `tool/model_trace_fixtures/`: `passed.txt`
  (нарушен `Unfinished`, строки `<<"reached", 5>>` и `<<"reached", 11>>`),
  `rejected.txt` (`No error has been found`, наибольшее `reached` 7), `oom.txt`
  (`java.lang.OutOfMemoryError`), `parse.txt` (ошибка разбора модуля).
- [ ] **Шаг 2. Падающие тесты** в `tool/model_trace_test.py`:

```python
def test_passed(self):
    v = parse_trace_output(fixture("passed.txt"), total=12)
    self.assertEqual((v.kind, v.reached), ("passed", 12))

def test_rejected_names_first_unexplained(self):
    v = parse_trace_output(fixture("rejected.txt"), total=12)
    self.assertEqual((v.kind, v.rejected_at), ("rejected", 8))

def test_aborted_runs_are_errors(self):
    for name in ("oom.txt", "parse.txt"):
        self.assertEqual(parse_trace_output(fixture(name), 12).kind, "error")

def test_values(self):
    self.assertEqual(tla_value({"a": [1, True, None]}),
                     '[a |-> <<1, TRUE, "none">>]')

def test_config_from_log(self):
    cfg = log_config(load_log(PASS / "lane-basic.json"))
    self.assertIn('SETUP = "lane"', cfg)
    self.assertIn("MERGES = 0", cfg)
    self.assertNotIn("SYMMETRY", cfg)
    self.assertNotIn("VIEW", cfg)

def test_bad_logs(self):
    # unknown do, unknown job, enqueue without snap, empty events
    for bad in BAD_LOGS:
        with self.assertRaises(LogError):
            validate(bad)
```

  `passed.txt` с `total=12`: `reached` — `total`, а не наибольшее выведенное:
  последний шаг нарушает инвариант раньше, чем `Reach` его печатает. `rejected`
  без единой строки `reached` — `reached = 0`. Тесты с настоящим TLC —
  отдельный класс `TlcTraceTest`, пропускается, пока не задано
  `MODEL_TRACE_TLC=1`: каждый журнал `fixtures/pass/` — `passed`, каждый
  `fixtures/forged/` — `rejected` на своём `rejected_at`.
- [ ] **Шаг 3.** Тесты красные: `python3 -m unittest tool/model_trace_test.py`.
- [ ] **Шаг 4. Журналы руками.** `fixtures/pass/` — три журнала, которые модель
  проходит по построению: `lane-basic` (две задачи в линии, `end`, `close`
  с отменой идущей, `closed` после её конца), `pool-keep` (пул на две, `keep`
  обеих идущих), `close-from-rules` (`close` из `canStart`, строка без
  `checked`, `quiet` в `closed`). `fixtures/forged/` — шесть, каждый
  с `expect.rejected_at`: `pool-overtake` (`window` позже готовой задачи),
  `key-twins` (две задачи ключа идут разом в пуле), `survives-close` (очередь
  после `close` не пуста), `ignored-cancel` (`cancel` ждущей, а она ждёт),
  `end-without-end` (задача кончилась без `end`), `said-on-full`
  (`checked`-строка на полном ядре).
- [ ] **Шаг 5.** `TraceSoloQueue.tla` по таблице выше, `tool/model_trace.py`
  по интерфейсам, `tlc_command(..., spec: str = SPEC)`
  и `run_tlc(..., spec: str = SPEC, cwd: pathlib.Path = MODEL_DIR)`, подкоманды
  `trace check` и `trace forged`.
- [ ] **Шаг 6.** Зелёные:
  `python3 -m unittest tool/model_trace_test.py tool/model_check_test.py`
  и `MODEL_TRACE_TLC=1 python3 -m unittest tool/model_trace_test.py`;
  `python3 tool/model_check.py trace forged` — код 0.
- [ ] **Шаг 7.** Коммит:
  `feat: check a log of the solo queue against its model`.

### Задача 2. Генератор: задачи линии и пула

**Files:**
- Create: `model/solo/trace/pubspec.yaml`,
  `model/solo/trace/analysis_options.yaml`
  (`include: package:lints/recommended.yaml`),
  `model/solo/trace/bin/generate.dart`, `model/solo/trace/lib/src/driver.dart`,
  `model/solo/trace/lib/src/journal.dart`,
  `model/solo/trace/lib/solo_trace.dart`
- Test: `model/solo/trace/test/driver_test.dart`

**Interfaces:**
- Consumes: формат журнала (раздел выше), `trace check` из задачи 1.
- Produces (Dart, `package:solo_trace/solo_trace.dart`):
  - `Map<String, Object?> runSeed(int seed,
    {ScenarioSize size = ScenarioSize.push})` — журнал одного сида;
  - `enum ScenarioSize { push, full }`; `push` — до 30 внешних ходов и 10
    задач, `full` — до 60 и 16; ключей до двух; пул на 2 или 3;
  - `Map<String, Object?> runTargeted(String name)`,
    `List<String> targetedNames` — пока пустой список, задача 6 его наполняет.
- Produces (CLI):
  `dart run bin/generate.dart --seeds A..B [--size push|full] --out DIR` пишет
  `DIR/seed-N.json`; `--targeted NAME|all --out DIR` пишет `DIR/NAME.json`. Код
  0, если все журналы записаны, в том числе с событием `error`.

Сценарий — `Random(seed)` на весь прогон, один на сценарий. Выбор хода смотрит
на код только как на вход: какие тела начаты и не кончены, какие задачи есть.
Состав: линия, пул или обе; ходы `enqueue` (все четыре политики, `cn`, `first`;
дубликат `drop` — через `job()` и `enqueueJob`), `cancel` любой созданной
задачи, `keep` одной идущей, `end` начатого тела, `cancelAll` с `force` или
без, `close` в обоих режимах, повторы `close` и `cancel` не исключаются,
`flush`. Тело ждёт свой `Completer`; `canStart` отвечает заранее выбранным
ответом и пишет `window`, тело первым делом пишет `start`. `keepWhile` читает
множество обречённых; `keep` — обречь, `externalSetState`, снять обречённость
после хода.

Вложенный вызов — с долей хода из `canStart` (вложенный `keep` только другой
задачи) и из строки «queue has no ready jobs» (только при
`!isClosed || isDraining`). Строку генератор узнаёт в `Solo.debug` по окончанию
`': queue has no ready jobs'` и имени ядра; `checked` — `false` при
`isClosed && !isDraining`. Ошибку любого вызова генератор ловит и пишет
событием `error`, журнал на нём кончается; ошибки зоны `fakeAsync` — так же.

- [ ] **Шаг 1. Падающие тесты** в `driver_test.dart`:

```dart
test('a seed gives the same log twice', () {
  for (var seed = 1; seed <= 20; seed++) {
    expect(jsonEncode(runSeed(seed)), jsonEncode(runSeed(seed)));
  }
});
test('every flush and elapse ends with quiet', ...);
test('every job a snapshot names is in jobs', ...);
test('nested calls come from the rules and from the line only', ...);
test('a throwing nested call ends the log with an error event', ...);
test('seeds 1..20 nest calls in the rules and in the line', () {
  // counted over all twenty logs: each kind at least once
});
```

  `error` проверяется сценарием на `runSeed` с подменой ответа: вложенный
  `externalSetState` из `keepWhile` бросает `StateError` (дизайн, «Журнал»).
  Хук подмены — `@visibleForTesting` параметр `driver.dart`.
- [ ] **Шаг 2.** `dart test` в `model/solo/trace` — красный.
- [ ] **Шаг 3.** Генератор по интерфейсам.
- [ ] **Шаг 4.** Зелёные: `dart format --output=none --set-exit-if-changed .`,
  `dart analyze --fatal-infos`, `dart test` из `model/solo/trace`.
- [ ] **Шаг 5. Пробный прогон:**
  `dart run bin/generate.dart --seeds 1..20 --out <временный каталог>`, затем
  `python3 tool/model_check.py trace check <каталог>/*.json --jobs 4`. Красные
  журналы здесь не чинятся: их разбирает задача 5. В отчёт задачи — сколько
  прошло и первые ходы отвергнутых.
- [ ] **Шаг 6.** Коммит: `feat: generate logs of the solo queue from its code`.

### Задача 3. Генератор: накопители

**Files:**
- Modify: `model/solo/trace/lib/src/driver.dart`
- Test: `model/solo/trace/test/accumulator_test.dart`

**Interfaces:**
- Consumes: `runSeed`, `ScenarioSize` из задачи 2.
- Produces: журналы с `accs`, `add` и `elapse`; `runSeed` прежней сигнатуры.

Ноль или один накопитель на сценарий, `accumulate` с выбранными ядром, ключом
или без, `timing` (`none`; `debounce`, `throttle`
и `throttle(startAtOnce: false)` с длительностью 10–50 мс, кратной 10),
политикой и `cancellable`. Правила групп — одни на накопитель; `window` пишет
группу, которой нет в `queue.jobs` и нет среди идущих. Тело группы находит свой
`Completer` через `ctx.job`. `keep` накопителя обрекает его, журнал называет
все его идущие группы, обречённость снимается после хода. `add` после `close` —
`refused`. `elapse` — 10–60 мс, кратно 10.

- [ ] **Шаг 1. Падающие тесты:** `add after close is refused` (`got: refused`,
  снимок — `closed`, `started: false`); `a merge names the waiting group`;
  `keep of an accumulator names every running group`;
  `the window of a group names the group out of the queue`; детерминизм сидов
  1–20 с накопителем.
- [ ] **Шаг 2.** Красные: `dart test` в `model/solo/trace`.
- [ ] **Шаг 3.** Накопители в генераторе.
- [ ] **Шаг 4.** Зелёные: формат, анализ и тесты, как в задаче 2.
- [ ] **Шаг 5. Пробный прогон** сидов 1–40, как в задаче 2; в отчёт — число
  журналов с накопителем и прошедших.
- [ ] **Шаг 6.** Коммит:
  `feat: drive accumulators in the logs of the solo queue`.

### Задача 4. Раннер: корпуса, известные расхождения, таблица мутаций

**Files:**
- Modify: `tool/model_trace.py`, `tool/model_check.py`
- Create: `model/solo/trace/known.txt`, `model/solo/trace/mutations.txt` — пока
  с одной шапкой; `model/solo/trace/reference/.gitkeep`
- Test: `tool/model_trace_test.py`

**Interfaces:**
- Consumes: `check_log`, `TraceVerdict`, `load_log` из задачи 1; CLI генератора
  из задачи 2.
- Produces (`tool/model_trace.py`):
  - `TRACE_DIR = <корень>/model/solo/trace`; `PUSH_SEEDS`, `FULL_SEEDS`,
    `REFERENCE_SEEDS` — `range`, пока `range(1, 41)`, `range(1, 401)`,
    `range(1, 61)`; `NESTED_MIN = {"window": 1, "said": 1}` — числа задача 5
    ставит по первому прогону;
  - `generate(out: pathlib.Path, *, seeds: range | None = None,
    size: str = "push", targeted: bool = False) -> list[pathlib.Path]` — зовёт
    `dart run bin/generate.dart` в `TRACE_DIR`; ненулевой код или ни одного
    файла — `RuntimeError`;
  - `nested_counts(logs: list[dict]) -> dict[str, int]`;
  - `load_known(path: pathlib.Path) -> dict[str, tuple[int, str]]` — строки
    `NAME EVENT RECORD`, `#` — комментарий;
  - `judge(name: str, v: TraceVerdict, known: dict) -> tuple[bool, str]` —
    `error` и событие `error` в журнале — красное; известный журнал,
    отвергнутый на своём ходе, — зелёное «known»; известный, но пройденный, —
    красное «known discrepancy passes: remove NAME from known.txt»; отвергнутый
    на другом ходе — красное;
  - `load_trace_mutations(path: pathlib.Path, names: set[str]) -> dict[str,
    tuple[str, str]]` — строки `NAME caught|missed REASON`; `ValueError`, если
    имена не совпадают с именами `model/solo/mutations.txt`;
  - `mutation_outcome(clean: dict[str, TraceVerdict], mutated: dict[str,
    TraceVerdict]) -> bool` — пойман, если хоть один журнал, который чистая
    модель прошла, мутация отвергла.
- Produces (CLI `python3 tool/model_check.py trace …`):
  - `push [--jobs N] [--heap MB]` — свежий корпус `PUSH_SEEDS`, счёт вложенных
    против `NESTED_MIN`, эталонный корпус на `MUT = "none"`, `forged`; один
    итог в конце, код 0 только при всём зелёном;
  - `full [--jobs N] [--heap MB]` — свежий корпус `FULL_SEEDS` с `--size full`
    и `mutations`;
  - `mutations [--only NAME...] [--jobs N]` — эталонный корпус на чистой
    модели, затем по мутации: `caught` — останов на первом отвергнутом
    прошедшем журнале, `missed` — все журналы, и ни один не отвергнут;
  - `update-reference` — заново пишет `reference/` из `REFERENCE_SEEDS`
    и `--targeted all` и печатает `git diff --stat` каталога.

Выводы TLC — в `MODEL_LOG_DIR`, как у `model`, с журналом рядом.

- [ ] **Шаг 1. Падающие тесты** (без TLC: `check_log` подменяется заглушкой):
  - `test_empty_corpus_is_red` — `generate` вернул пустой список;
  - `test_nested_below_min_is_red` — сообщение называет вид, счёт и минимум;
  - `test_known_rejected_at_its_event_is_green`, `test_known_passing_is_red`,
    `test_known_at_other_event_is_red`;
  - `test_error_event_is_red`;
  - `test_mutation_table_names_match` — лишнее и недостающее имя —
    `ValueError`;
  - `test_catch_counts_only_clean_logs` — журнал, который чистая модель
    не прошла, мутацию не ловит;
  - `test_missed_row_caught_is_red`.
- [ ] **Шаг 2.** Красные: `python3 -m unittest tool/model_trace_test.py`.
- [ ] **Шаг 3.** Раннер по интерфейсам.
- [ ] **Шаг 4.** Зелёные: оба набора тестов раннера;
  `python3 tool/model_check.py trace push --jobs 4` доходит до итога (красный
  итог здесь ожидаем — его чинит задача 5).
- [ ] **Шаг 5.** Коммит:
  `feat: run corpora of solo queue logs against the model`.

### Задача 5. Первый прогон и разбор расхождений

**Files:**
- Create: `docs/records/2026-12/2026-12-01-solo-model-trace-check-report.md`
- Modify по находкам: `model/solo/SoloQueue.tla`, `model/solo/mutations.txt`,
  `model/solo/trace/known.txt`, генератор, `tool/model_trace.py` (`NESTED_MIN`,
  размеры корпусов)

**Interfaces:**
- Consumes: `trace push`, `trace check`, `trace full` из задачи 4.
- Produces: свежий корпус обоих размеров зелёный, кроме журналов
  из `known.txt`; `NESTED_MIN` и размеры корпусов по времени.

- [ ] **Шаг 1.** `trace push` и `trace full` фоновым режимом; по каждому
  отвергнутому журналу — `rejected_at`, событие и снимок кода.
- [ ] **Шаг 2. Разбор по одному.** Отвергнутые с одним первым необъяснённым
  ходом группируются. На группу — зонд на коде из `packages/solo` (программа
  или тест в `model/solo/trace/test/`, не в `packages/`) и вердикт: врёт
  модель, врёт код или журнал пишет не то.
  - **Генератор пишет не то** — правка генератора, тест на неё
    в `model/solo/trace/test/`.
  - **Модель** — правка `SoloQueue.tla`; затем
    `python3 tool/model_check.py tier push`, и если трасса мутации сменилась —
    правка `model/solo/mutations.txt` тем же коммитом. Долгий ярус — после
    пуша, ручным запуском `model-full.yml`; в отчёт.
  - **Код** — строка в `known.txt` (журнал, ход, имя отчёта) и находка в отчёте
    владельцу; код не правится.
- [ ] **Шаг 3.** Коммит на каждую находку: `fix: …` для модели и генератора,
  `docs: …` для известного расхождения; в отчёте — раздел на находку: журнал,
  ход, что сделал код, чего ждала модель, зонд с выводом, вердикт, что сделано.
- [ ] **Шаг 4. Числа.** Время `trace push` на этой машине при `--jobs 4`;
  размеры `PUSH_SEEDS` и `FULL_SEEDS` подобрать так, чтобы push укладывался
  в три минуты здесь (пять в CI с запасом), а full — в час. `NESTED_MIN` —
  половина счёта первого зелёного прогона `push` по каждому виду, не меньше 5.
- [ ] **Шаг 5.** Отчёт: шапка, первый прогон, находки, числа. Коммит:
  `docs: record the first run of the solo queue log check`.

### Задача 6. Эталонный корпус, нацеленные сценарии, таблица мутаций

**Files:**
- Modify: `model/solo/trace/lib/src/driver.dart` (`targetedNames`,
  `runTargeted`)
- Create: `model/solo/trace/reference/*.json`
- Modify: `model/solo/trace/mutations.txt`
- Test: `model/solo/trace/test/targeted_test.dart`

**Interfaces:**
- Consumes: `update-reference`, `mutations` из задачи 4.
- Produces: `targetedNames` — не меньше `lineKeepsStepping`, `noPumpOnUnlink`,
  `noPumpOnDrainDrop`, `dropStopsInterval`; таблица на все 29 имён
  `model/solo/mutations.txt`.

- [ ] **Шаг 1.** Падающий тест: `runTargeted(name)` для каждого имени даёт
  журнал без события `error`, и в нём есть событие формы, которую мутация
  трогает (по строке на сценарий: например, у `noPumpOnDrainDrop` — `cancel`
  ждущей задачи при `cl = draining` и после него `window`).
- [ ] **Шаг 2.** Сценарии; `dart test` зелёный; `trace check`
  на `--targeted all` — все `passed` (иначе — разбор по задаче 5).
- [ ] **Шаг 3.** `python3 tool/model_check.py trace update-reference`; дифф —
  только новые файлы; все проходят чистую модель.
- [ ] **Шаг 4. Таблица.** `trace mutations --jobs 4` без таблицы печатает, что
  ловится; в таблицу — `caught` или `missed` с причиной. Ожидаемые `missed` —
  `noRestart`, `closeKeepsTimers`, `noSealOnTake` (дизайн, «Самопроверка
  сверки»); любое другое `missed` — сначала нацеленный сценарий, и только если
  форма недостижима генератором, `missed` с причиной.
- [ ] **Шаг 5.** `trace mutations` по таблице — код 0; время прогона — в отчёт.
- [ ] **Шаг 6.** Коммит:
  `test: pin the solo queue log check with a reference corpus`.

### Задача 7. Задания CI и документы

**Files:**
- Modify: `.github/workflows/gate.yml` — новое задание `trace`; в `docs` — шаг
  `python3 -m unittest tool/model_trace_test.py`
- Modify: `.github/workflows/model-full.yml` — `trace` в матрице, `FULL_ITEMS`
  раннера
- Modify: `AGENTS.md`, `docs/handoff.md`, шапки дизайна, плана и отчёта

**Interfaces:**
- Consumes: `trace push`, `trace full` из задачи 4.

- [ ] **Шаг 1. Задание `trace`** в `gate.yml`: `runs-on: ubuntu-26.04`,
  `timeout-minutes: 10`; `actions/checkout@v7`, `dart-lang/setup-dart@v1`
  (`sdk: stable`), `actions/setup-java@v6` (temurin 21), кэш TLC тем же ключом,
  что у `model`; шаги — в `model/solo/trace` `dart pub get`,
  `dart format --output=none --set-exit-if-changed .`,
  `dart analyze --fatal-infos`, `dart test`; затем
  `MODEL_TRACE_TLC=1 python3 -m unittest tool/model_trace_test.py`
  и `MODEL_LOG_DIR="$RUNNER_TEMP/trace-logs" python3 tool/model_check.py trace
  push` с `timeout-minutes: 8`; выкладка `trace-logs` при `failure()`, «Nothing
  drifted».
- [ ] **Шаг 2. `model-full.yml`:** пункт `trace` —
  `python3 tool/model_check.py tier full --item trace`, который зовёт
  `trace full`; Dart ставится только для него.
- [ ] **Шаг 3. `AGENTS.md`, «Проверки»:** семь заданий вместо шести, абзац
  о `trace` — что доказывает и чего нет, команда
  `python3 tool/model_check.py trace push`; правка насоса
  в `packages/solo/lib/src/` и правка `model/solo/` гоняют `trace push`
  до коммита; красная сверка — правка модели тем же коммитом вместе
  с `model/solo/mutations.txt`, `model/solo/trace/mutations.txt` и эталонным
  корпусом, либо строка в `known.txt` и владельцу; упавший журнал — артефакт
  CI. «Оверрайды разработки»: `model/solo/trace` получает свой
  `pubspec_overrides.yaml`, пока они живут у `packages/solo`. Правило —
  с причиной одной фразой, без истории.
- [ ] **Шаг 4.** `docs/handoff.md` — состояние: сверка в CI, известные
  расхождения и что ждёт владельца; шапки дизайна, плана и отчёта — «сделано».
- [ ] **Шаг 5. Проверки:** `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `offenders` записей,
  `python3 -m unittest tool/model_check_test.py tool/model_trace_test.py`,
  `trace push` — зелёный.
- [ ] **Шаг 6.** Коммит:
  `ci: check logs of the solo queue against its model in the gate`.
- [ ] **Шаг 7.** Первый прогон на GitHub — после пуша по слову владельца: время
  задания `trace` и пункта `trace` в `model-full.yml` — в отчёт отдельным
  коммитом.
