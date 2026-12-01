> **Состояние на 2026-12-01:** прошёл ревью codex вместе с дизайном: здесь
> четыре критических находки, восемь важных и две мелких; второй круг codex
> по правкам — три критических, шесть важных и три мелких, третий — одна
> критическая, три важных и две мелких, четвёртый — одна важная и три
> мелких, по плану и дизайну вместе. Все внесены, разбор —
> `2026-12-01-solo-model-trace-check-review-report.md`. Одобрен владельцем
> 2026-12-01 и исполнен по задачам с ревью каждой: все семь задач сделаны,
> после итогового ревью ветки и волны правок влиты в `main` перемоткой
> и отправлены 2026-12-01. Шаг 8 задачи 7: первый гейт на GitHub зелёный,
> задание `trace` — 2 мин 36 с; пункт `trace` `model-full.yml` ждёт
> планового прогона. Где исполнение разошлось с планом —
> `2026-12-01-solo-model-trace-check-report.md`.
> **Что это:** план работ по дизайну сверки журнала кода моделью очереди
> `solo`: семь задач от спецификации проверки до задания CI.
> **Связанные записи:** `2026-11-30-solo-model-trace-check-design.md`
> (дизайн), `2026-11-30-solo-model-in-tree-plan.md` (план шага 1, образец
> раннера и CI), `2026-12-01-solo-model-trace-check-report.md` (отчёт
> об исполнении).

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
- **Время.** Цель — задание `trace` гейта в пять минут. Размеры корпусов
  подбираются в задаче 7 по готовому заданию, с эталонным корпусом, нацеленными
  сценариями и фикстурами; приёмка — время первого прогона на GitHub.
- **Модель.** Единственная правка `SoloQueue.tla` вне разбора расхождений —
  в задаче 1: тело `CancelAll` выносится в `CancelAllWith(force)`,
  а `CancelAll` становится `\E force \in BOOLEAN : CancelAllWith(force)`.
  Поведение модели то же; `python3 tool/model_check.py tier push` после неё
  зелёный, таблица `model/solo/mutations.txt` не меняется.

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
| `enqueue` | `job`, `core`, `key`, `pol` (`seq`, `drop`, `keep`, `restart`), `cn`, `first`, `ret` — задача, которую вернул вызов | да |
| `add` | `job` (`null` при `merge`), `acc`, `got` (`new`, `merge`, `refused`), `group` (при `merge`) | да |
| `cancel` | `job` | да |
| `keep` | `job` — обречённая обычная задача — или `acc` — обречённый накопитель, ровно одно из двух; `jobs` — адресаты, которых генератор назвал до записи: `[job]` или все идущие группы `acc`, список без повторов, может быть пустым | да |
| `end` | `job` | нет |
| `cancelAll` | `force` | да |
| `close` | `mode` (`cancel`, `drain`) | да |
| `flush` | — | нет |
| `elapse` | `ms` | нет |
| `quiet` | — | да |
| `window` | `job`, `core`, `answer` — что ответит `canStart`, `done` — задачи с `end`, у которых при входе в `canStart` уже `isFinished` | нет |
| `start` | `job` | нет |
| `said` | `core`, `checked`; при `checked` — ещё `done`, как у `window`, снятый при входе в строку | нет |
| `error` | `message` | нет |

Грамматика, которую проверяет `load_log`:

- вызов без `in` — только вне `flush` и `elapse`; каждый `flush` и `elapse`
  кончается своим `quiet` до следующего вызова без `in` и до конца журнала;
- `window`, `start`, `said` и вложенные — только внутри `flush` или `elapse`;
- вложенный `in: window` — после `window` и до его `start`, следующего
  `window`, `said` или `quiet`; `in: said` — так же после `said`
  с `checked: true`;
- `end` — задачи, чей `start` уже был, не больше одного раза;
- `keep` — ровно одно из `job` и `acc`; при `job` — `jobs` равен `[job]`. Что
  `job` — не группа, грамматика не проверяет: это условие модели, и фикстура
  `keep-acc-as-job` обязана дойти до TLC;
- `done` у `window` и у `said` с `checked` — только задачи, чей `end` уже был;
- `error` — последнее событие и единственное, после которого журнал вправе
  оборваться внутри `flush` или `elapse`.

Снимок:

```json
{"cl": "open",
 "queues": {"L": ["j2"], "P": []},
 "jobs": {"j1": {"st": "running", "out": "none", "why": null,
                 "started": null, "taken": false}}}
```

`cl` — `open`, `draining` (`isDraining`), `cancelling` (`isClosed`,
не `isDraining` и не `isFinished`), `closed` (`isFinished`). `st` — `queued`,
`window`, `running`, `done`; задачи, которой нет в `jobs` снимка, ещё нет.
Законченная задача — `done`, даже если её снимок сделан из её же `canStart`.
`out` — `none`, `done`, `cancelled`. `why` и `started` — класс причины
и `started` из исхода, только при `out = cancelled`, иначе `null`; `why` —
`rules`, `closed`, `dup`, `replaced`, `manual`. `taken` — `isCancelled`, только
при `st = running`, иначе `false`.

Соответствие модели: при `out' = "cancelled"` `why` — `rules` для `rs`
из `rules` и `keep`, `closed` для `closed` и `closedEnq`, остальные по имени,
и `started` — `mk' # "no"`; иначе оба `null`. При `st' = "running"` `taken` —
`mk' # "no"`, иначе `FALSE`. Очередь ядра — `Queued(c)` по возрастанию `pos'`.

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
- Modify: `model/solo/SoloQueue.tla` — `CancelAllWith(force)` (раздел «Global
  Constraints», «Модель»)
- Create: `model/solo/TraceSoloQueue.tla`
- Create: `tool/model_trace.py`
- Modify: `tool/model_check.py` — `tlc_command` и `run_tlc` получают
  спецификацию и каталог запуска; подкоманды `trace check` и `trace fixtures`
- Create: `model/solo/trace/fixtures/pass/*.json`,
  `model/solo/trace/fixtures/forged/*.json`
- Test: `tool/model_trace_test.py`, готовые выводы TLC —
  `tool/model_trace_fixtures/*.txt`

**Interfaces:**
- Produces (`model/solo/TraceSoloQueue.tla`, `EXTENDS SoloQueue, TraceLog`):
  - переменные проверки: `i` (объяснённых событий), `ended` (задачи, чей `end`
    был), `phase` (`"call"`, `"flush"`, `"elapse"`), `kept` (задачи текущего
    `keep`, уже прошедшие), `ans` (ответ правил окна: `"none"`, `TRUE`,
    `FALSE`), `cb` (колбэк, который сейчас идёт: `"none"`, `"window"`,
    `"said"`);
  - `TraceInit == Init /\ af = LogAccs /\ i = 0 /\ ended = {} /\ phase = "call"
    /\ kept = {} /\ ans = "none" /\ cb = "none" /\ TLCSet(1, 0)` — без
    начального значения регистра `Reach` падает на первом же состоянии
    со словами `TLCGet(1) was undefined`;
  - `TraceNext`, инвариант `Unfinished == i < Len(Log)`, ограничение `Reach`;
    настройка — `INIT TraceInit`, `NEXT TraceNext`, `INVARIANT Unfinished`,
    `CONSTRAINT Reach`.
- Produces (модуль `TraceLog`, пишет раннер): `Log` — последовательность
  записей TLA+ из `events`, `LogAccs` — функция из `accs`.
- Produces (`tool/model_trace.py`):
  - `class LogError(ValueError)`;
  - `load_log(path: pathlib.Path) -> dict` — проверяет формат и грамматику
    (раздел «Формат журнала»): вид события, поля, задачи из `jobs`, снимок там,
    где он нужен, `keep` без повторов, хотя бы одно событие; иначе `LogError`
    с номером события;
  - `tla_value(v: object) -> str` — строка, `true`/`false` в `TRUE`/`FALSE`,
    число, список в `<<…>>`, непустой объект в `[k |-> v]`, пустой
    в `[x \in {} |-> "none"]`, `null` в `"none"`;
  - `log_module(log: dict) -> str`;
  - `log_config(log: dict, mut: str = "none") -> str` — `JOBS`, `KEYS`, `ACCS`
    из журнала, `SETUP` — `lane`, `pool` или `both` по `cores`, `PCAP` — `cap`
    пула или 1, `NOKEY = "nokey"`;
  - `TraceVerdict` — `dataclass(frozen=True)`: `kind: str` — `passed`,
    `rejected`, `error`; `reached: int | None`; `total: int`;
    `output: pathlib.Path | None`; свойство `rejected_at` — `reached + 1` при
    `rejected`;
  - `parse_trace_output(text: str, total: int) -> TraceVerdict`;
  - `check_log(log: dict, *, name: str, mut: str = "none", heap_mb: int,
    out_dir: pathlib.Path | None = None) -> TraceVerdict` — пишет во временный
    каталог `SoloQueue.tla`, `TraceSoloQueue.tla`, `TraceLog.tla` и настройку,
    гоняет TLC с `-workers 1` из этого каталога; вывод TLC —
    в `out_dir/<name>.txt`, если каталог задан.
- Produces (CLI): `python3 tool/model_check.py trace check FILE... [--mut NAME]
  [--jobs N] [--heap MB]` — по строке на журнал: `NAME: passed`,
  `NAME: rejected at N (do)` и снимок кода на нём, `NAME: error`; код 0, только
  если все `passed`. `trace fixtures [--jobs N]` — каждый журнал
  `fixtures/pass/` обязан быть `passed`, каждый `fixtures/forged/` — `rejected`
  на своём `"expect": {"rejected_at": N}`.

Шаг журнала (`TraceNext`), `e == Log[i + 1]`. «Холостой» —
`IF ENABLED A THEN A ELSE UNCHANGED vars`: проверено на TLC v1.7.4, верный
снимок проходит, подделанный отвергается. Параметры, которые журнал знает,
передаются в `A`, а не выбираются внутри: у `cancelAll` — `force`.

Снимок сверяет `SnapAfter(s)` по соответствию из раздела «Формат журнала»:
штрих стоит только на переменных модели внутри `SnapAfter` (`cl' = s.cl`,
`Queued(c)'`), а аргумент — `e.snap` без штриха. `Snap(e.snap)'` штрихует
и `e`: при `i' = i + 1` он сравнил бы снимок следующего события.

`Settled` — пустая очередь микрозадач, `Finished` — кончившиеся тела с `end`:

```tla
Settled == pass = <<>> /\ ~due /\ (\A j \in ended : st[j] # "running")
             /\ ~ENABLED FinishClose
Elems(s) == {s[n] : n \in DOMAIN s}
Finished == {j \in ended : st[j] # "running"}
```

Скобки в `Settled` обязательны: тело квантора тянется до конца формулы, и без
них при пустом `ended` выпадает и `~ENABLED FinishClose` (проверено на TLC
v1.7.4: без скобок проходит `quiet` в `cancelling` после пустого `close()`).

Вызов без `in` требует `phase = "call" /\ cb = "none"`, вложенный —
`phase # "call" /\ cb = e.in`. Пока `kept # {}`, разрешены только шаги того же
`keep`.

| Событие | Шаг модели | Ещё |
|---|---|---|
| `enqueue` | `Enqueue(j)` с `co'`, `ky'`, `pl'`, `cn'` из события, `pos'[j]` — `lo - 1` при `first`, иначе `hi + 1`, кроме отказа; `ret = j`, а при `rs'[j] = "dup"` — `ret # j`, `co[ret] = core`, `ky[ret] = key`, `GoingOn(ret)` | снимок |
| `add`, `new` | `AddNew(j, a)` | снимок |
| `add`, `merge` | `Merge(a) /\ (CHOOSE y \in Candidates(a) : TRUE) = e.group` | снимок |
| `add`, `refused` | `Enqueue(j)` с ядром, ключом и `cn` накопителя, `pl' = "seq"`, `st'[j] = "done"` | снимок |
| `cancel` | холостой `CancelJob(j)` | снимок |
| `cancelAll` | холостой `CancelAllWith(e.force)` | снимок |
| `close` | холостой `cl \in {"open", "draining"} /\ StopWork` или `Drain` по `mode` | снимок |
| `keep`, вход | при `kept = {}`: `cl # "closed"` и `J = Elems(e.jobs)` равно предсостоянию — при `acc` это `{y \in JOBS : ac[y] = e.acc /\ st[y] = "running"}`, при `job` — `{e.job}`, `ac[e.job] = "none"` и `st[e.job] = "running"` | — |
| `keep`, пустой `jobs` | вход, `UNCHANGED vars`, `i' = i + 1` | снимок |
| `keep` | по шагу на `j \in J \ kept`: холостой `RuleCancel(j)`; `nk == kept \cup {j}`; `kept' = IF nk = J THEN {} ELSE nk`; `i' = IF nk = J THEN i + 1 ELSE i` | снимок, когда `nk = J` |
| `end` | `st[j] = "running" /\ j \notin ended`, `UNCHANGED vars`, `ended' = ended \cup {j}` | — |
| `flush`, `elapse` | `UNCHANGED vars`, `phase'` — вид события | — |
| `quiet` | `phase # "call" /\ cb = "none" /\ Settled`, `UNCHANGED vars`, `phase' = "call"` | снимок |
| `window` | `phase # "call" /\ cb = "none" /\ Finished = Elems(e.done)` до шага, `Step /\ win' = e.job /\ Head(pass) = e.core`, `ans' = e.answer`, `cb' = "window"` | — |
| `start` | `cb = "window" /\ ans = TRUE`, `Decide /\ win = e.job /\ st'[e.job] = "running"`, `ans' = "none"`, `cb' = "none"` | — |
| `said`, `checked` | `phase # "call" /\ cb = "none" /\ Finished = Elems(e.done)` до шага, `Step /\ said' /\ Head(pass) = e.core`, `cb' = "said"` | — |
| `said`, не `checked` | `phase # "call" /\ cb = "none" /\ cl \in {"cancelling", "closed"}`, `UNCHANGED vars` | — |

Шаги без события не трогают `i` и разрешены только при
`phase # "call" /\ kept = {}`:

- при `cb = "none"`: `PassStart`; `Step /\ win' = "none"` (в том числе вход
  в `said` без строки: строка синхронизирует в одну сторону); `LineSaid`;
  `BodyEnd(j)` при `j \in ended`; `FinishClose`; при `phase = "elapse"`
  и `Settled` — ещё `DebounceFires(j)` и `ThrottleFires(a)`;
- при `cb = "window"`: `Decide /\ st'[win] = "done"` только при `ans = FALSE`,
  и `WindowEnded`; оба ставят `ans' = "none"`, `cb' = "none"`;
- при `cb = "said"`: `LineSaid`, `cb' = "none"`.

Дизъюнкции с побочными эффектами — через `IF … THEN … ELSE`.

`Reach`: если `i` больше регистра 1 этого потока, `TLCSet(1, i)`
и `PrintT(<<"reached", i>>)`; всегда `TRUE`. `reached` — наибольшее
из выведенных; у `passed` — всегда `total`: последнюю печать TLC выводит
то до нарушения инварианта, то нет.

- [ ] **Шаг 1. Готовые выводы** в `tool/model_trace_fixtures/`: `passed.txt`
  (нарушен `Unfinished`, строки `<<"reached", 5>>` и `<<"reached", 11>>`),
  `passed-last.txt` (то же, но последней перед нарушением идёт
  `<<"reached", 12>>`), `rejected.txt` (`No error has been found`, наибольшее
  `reached` 7), `oom.txt` (`java.lang.OutOfMemoryError`), `parse.txt` (ошибка
  разбора модуля), `undefined.txt` (`TLCGet(1) was undefined`).
- [ ] **Шаг 2. Падающие тесты** в `tool/model_trace_test.py`:

```python
def test_passed(self):
    for name in ("passed.txt", "passed-last.txt"):
        v = parse_trace_output(fixture(name), total=12)
        self.assertEqual((v.kind, v.reached), ("passed", 12))

def test_rejected_names_first_unexplained(self):
    v = parse_trace_output(fixture("rejected.txt"), total=12)
    self.assertEqual((v.kind, v.rejected_at), ("rejected", 8))

def test_aborted_runs_are_errors(self):
    for name in ("oom.txt", "parse.txt", "undefined.txt"):
        self.assertEqual(parse_trace_output(fixture(name), 12).kind, "error")

def test_values(self):
    self.assertEqual(tla_value({"a": [1, True, None]}),
                     '[a |-> <<1, TRUE, "none">>]')
    self.assertEqual(tla_value({}), '[x \\in {} |-> "none"]')

def test_config_from_log(self):
    cfg = log_config(load_log(PASS / "lane-basic.json"))
    self.assertIn('SETUP = "lane"', cfg)
    self.assertIn('NOKEY = "nokey"', cfg)
    self.assertIn("MERGES = 0", cfg)
    self.assertIn("CONSTRAINT Reach", cfg)
    self.assertNotIn("SYMMETRY", cfg)
    self.assertNotIn("VIEW", cfg)

def test_bad_logs(self):
    # unknown do, unknown job, enqueue without snap, empty events,
    # a call inside an unclosed flush, a log ending inside a flush,
    # a nested call with no callback before it, a second end of a job,
    # an end before its start, a keep naming a job twice,
    # a keep with both job and acc, a window done naming a job never ended
    for bad in BAD_LOGS:
        with self.assertRaises(LogError):
            validate(bad)
```

  `passed.txt` и `passed-last.txt` с `total=12`: `reached` — `total` в обоих.
  `rejected` без единой строки `reached` — `reached = 0`.
- [ ] **Шаг 3.** Тесты красные: `python3 -m unittest tool/model_trace_test.py`.
- [ ] **Шаг 4. Журналы руками.** Каждый пишется по коду, а не по модели; ответы
  кода `solo` 2.1.1, которые дали зонды ревью, — в скобках. `fixtures/pass/` —
  журналы, которые модель обязана пройти:
  - `lane-basic` — две задачи в линии, `end`, `close` с отменой идущей,
    `closed` после её конца;
  - `pool-keep` — пул на две, `keep` обеих идущих;
  - `close-from-rules` — `close` из `canStart`, строка без `checked`, `quiet`
    в `closed`;
  - `drain-then-close` — `close(drain)`, затем `close()`: снимки `draining`
    и `cancelling` (штрих на `e` этот журнал отвергает);
  - `close-waits-body` — `close()` при идущем теле, `flush`, `quiet`
    в `cancelling`, `end`, `flush`, `quiet` в `closed`;
  - `cancel-all-protected` — одна ждущая задача с `cancellable: false`,
    `cancelAll(force: false)`: задача ждёт (код: `queued=true finished=false`);
  - `empty-close` — `close()` без задач, `flush`, `quiet` в `closed`: пустые
    `accs` и пустые `jobs` снимка;
  - `merge-group` — две склейки в ждущую группу;
  - `pool-both-end` — пул на две, A и B с ключами `k1` и `k2` идут, за ними
    ждут C с `k1` и D с `k2`; `end` A, `end` B, `flush`: окна C, затем D,
    у обоих `done` — A и B (код: `window C`, `start C`, `window D`, `start D`);
  - `keep-acc` — пул, две бесключевые группы накопителя идут, `keep` с `acc`:
    обе берут отмену (код: `first.taken=true second.taken=true`).

  `fixtures/forged/` — каждый с `expect.rejected_at`:
  - прежние: `pool-overtake` (`window` позже готовой задачи), `key-twins` (две
    задачи ключа идут разом в пуле), `survives-close` (очередь после `close`
    не пуста), `ignored-cancel` (`cancel` ждущей, а она ждёт), `said-on-full`
    (`checked`-строка на полном ядре);
  - `first-snap` — неверный снимок первого же события, `rejected_at: 1`;
  - `force-false-takes` — `cancel-all-protected`, где задача снята;
  - `force-true-keeps` — защищённая и обычная задачи, `force: true`, снята
    только обычная;
  - `quiet-skips-end` — `end`, `flush`, `quiet` с задачей `running` (код:
    `finished=true`);
  - `quiet-skips-finish` — `empty-close` с `quiet` в `cancelling` (код:
    `closed`);
  - `early-timer` — в линии debounce-группа A, затем готовая B, `elapse` 60 мс,
    первым `window` A (код: первой спрошена B);
  - `start-against-no` — `answer: false` и `start`;
  - `drop-against-yes` — `answer: true`, без `start`, `quiet`;
  - `double-said` — две `checked`-строки одного ядра на один пустой шаг;
  - `unchecked-open` — строка без `checked` при открытом контроллере;
  - `dup-returns-offered` — отказанный `drop` дубликат, `ret` — он сам (код:
    возвращает прежнюю);
  - `merge-wrong-group` — склейка, где `group` — не ждущая группа;
  - `end-order` — `pool-both-end`, где окна идут D, затем C (насос прошёл при
    ещё идущей A), отвергнут на `window` D;
  - `keep-half-acc` — `keep-acc`, где `jobs` укорочен до первой группы,
    а снимок называет обе: первая с `taken: true`, вторая `running`
    с `taken: false`;
  - `keep-acc-as-job` — одна группа накопителя уже отменена руками, `keep`
    накопителя записан как `job` второй группы; снимки — от кода (код: обе
    группы `taken=true`);
  - `keep-after-closed` — `empty-close`, но в `accs` накопитель `a1` без групп;
    после `quiet` в `closed` — `keep` с `acc: a1` и пустым `jobs` (код:
    `StateError: Controller has finished closing`);
  - `said-extra` — пул на два места, A на `k1` и B на `k2`, C ждёт `k1`, больше
    ждущих нет; `end(A), end(B), flush`, и перед окном C лишняя
    `checked`-строка ядра `P` с `done` — A и B (код этой строки не говорит),
    отвергнут на ней. Вторая ждущая на `k2`, как в `pool-both-end`, сделала бы
    фикстуру слепой к сверке `done`: при полном пуле у модели нет пустого
    прохода.

  Ещё в `fixtures/pass/`: `waiting-line` — в пуле A и B кончаются одним
  `flush`, `checked`-строка о ждущей debounce-группе с `done` — A и B, затем
  `elapse` и окно группы.
- [ ] **Шаг 5.** `CancelAllWith(force)` в `SoloQueue.tla`;
  `python3 tool/model_check.py tier push` — зелёный, трассы мутаций прежние.
  `TraceSoloQueue.tla` по таблице выше, `tool/model_trace.py` по интерфейсам,
  `tlc_command(..., spec: str = SPEC)`
  и `run_tlc(..., spec: str = SPEC, cwd: pathlib.Path = MODEL_DIR)`, подкоманды
  `trace check` и `trace fixtures`.
- [ ] **Шаг 6.** Зелёные:
  `python3 -m unittest tool/model_trace_test.py tool/model_check_test.py`;
  `python3 tool/model_check.py trace fixtures` — код 0, `first-snap` отвергнут
  на 1, остальные на своих ходах.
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
  `dart run bin/generate.dart --seeds LIST [--size push|full] --out DIR` пишет
  `DIR/seed-N.json`, `LIST` — через запятую числа и отрезки `A..B`, например
  `1001..1019,1021..1061`; `--targeted NAME|all --out DIR` пишет
  `DIR/NAME.json`. Код 0, если все журналы записаны, в том числе с событием
  `error`.

Сценарий — `Random(seed)` на весь прогон, один на сценарий. Выбор хода смотрит
на код только как на вход: какие тела начаты и не кончены, какие задачи есть.
Состав: линия, пул или обе; ходы `enqueue` (все четыре политики, `cn`, `first`;
дубликат `drop` — через `job()` и `enqueueJob`), `cancel` любой созданной
задачи, `keep` одной идущей, `end` начатого тела, `cancelAll` с `force` или
без, `close` в обоих режимах, повторы `close` и `cancel` не исключаются,
`flush`. Тело ждёт свой `Completer`; `canStart` отвечает заранее выбранным
ответом и первым делом пишет `window` с этим `answer` и с `done` — теми
из задач, чей `end` журнал уже записал, у которых `isFinished`; тело первым
делом пишет `start`. `enqueue` пишет в `ret` задачу, которую вернул вызов.
`keepWhile` читает множество обречённых; `keep` — назвать адресатов, обречь,
`externalSetState`, снять обречённость после хода. `keep` не выбирается после
того, как контроллер `isFinished`: там код бросает `StateError`, а у модели
такого хода нет. `end` — только начатого и не кончавшегося тела.

Снимок — по разделу «Формат журнала»: законченная задача — `done`, даже
в снимке из её же `canStart`; `why` и `started` — из исхода отменённой задачи,
`taken` — только у идущей.

Вложенный вызов — с долей хода из `canStart` (вложенный `keep` только другой
задачи) и из строки «queue has no ready jobs» (только при
`!isClosed || isDraining`). Строку генератор узнаёт в `Solo.debug` по окончанию
`': queue has no ready jobs'` и имени ядра; `checked` — `false` при
`isClosed && !isDraining`; при `checked` строка первым делом, до вложенного
вызова, пишет `done` так же, как окно. Ошибку любого вызова генератор ловит
и пишет событием `error`, журнал на нём кончается; ошибки зоны `fakeAsync` —
так же.

- [ ] **Шаг 1. Падающие тесты** в `driver_test.dart`:

```dart
test('a seed gives the same log twice', () {
  for (var seed = 1; seed <= 20; seed++) {
    expect(jsonEncode(runSeed(seed)), jsonEncode(runSeed(seed)));
  }
});
test('every flush and elapse ends with quiet', ...);
test('every job a snapshot names is in jobs', ...);
test('a window names the answer of canStart', ...);
test('a window and a checked line name the ended jobs that are finished',
    ...);
test('no keep after the controller is finished', ...);
test('a refused droppable duplicate returns the older job', ...);
test('why and started come only with a cancelled outcome', ...);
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
`Completer` через `ctx.job`. `keep` накопителя пишет `acc` и называет в `jobs`
все его идущие группы до записи состояния, затем обрекает накопитель;
обречённость снимается после хода. `add` после `close` — `refused`. `elapse` —
10–60 мс, кратно 10.

- [ ] **Шаг 1. Падающие тесты:** `add after close is refused` (`got: refused`,
  у задачи `why: closed`, `started: false`; `cl` — каким его показал код: при
  осушении `draining`, после `close()` — `cancelling` или `closed`);
  `a merge names the waiting group`;
  `keep of an accumulator names the accumulator and every running group`;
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
  - `TRACE_DIR = <корень>/model/solo/trace`; `PUSH_SEEDS`, `FULL_SEEDS` —
    `range`, пока `range(1, 41)` и `range(1, 401)`; `REFERENCE_SEEDS` — явный
    `tuple[int, ...]`, пока `tuple(range(1001, 1061))`: не пересекается
    с `PUSH_SEEDS`, иначе `push` гонял бы одни журналы дважды, а известное
    расхождение свежего корпуса не давало бы собрать эталон;
    `NESTED_MIN = {"window": 1, "said": 1}` — числа задача 5 ставит по первому
    прогону, размеры — задача 7;
  - `generate(out: pathlib.Path, *, seeds: Sequence[int] = (),
    size: str = "push", targeted: bool = False) -> list[pathlib.Path]` — зовёт
    `dart run bin/generate.dart` в `TRACE_DIR` одним вызовом на весь набор,
    `--seeds` собирает из `seeds` отрезками; `out` обязан быть пустым;
    `RuntimeError` при ненулевом коде и при наборе файлов, который не равен
    ожидаемому: ровно `seed-N.json` на каждое зерно, у каждого `name` совпадает
    с именем файла, при `targeted` — ровно `targetedNames`;
  - `nested_counts(logs: list[dict]) -> dict[str, int]`;
  - `load_reference(path: pathlib.Path) -> dict[str, dict]` — журналы эталона
    по имени; `RuntimeError`, если нет хоть одного `seed-N.json`
    из `REFERENCE_SEEDS`, если `name` журнала не совпадает с файлом или если
    обычных зёрен больше; остальные файлы — нацеленные, их имена сверяет задача
    6;
  - `load_known(path: pathlib.Path) -> dict[tuple[str, str], tuple[int, str]]`
    — строки `CORPUS NAME EVENT RECORD`, `CORPUS` — `push`, `full` или
    `pinned`, `#` — комментарий. `pinned` — зёрна, вынутые из эталона
    по известному расхождению: `NAME` — `seed-N`, корпус строится размером
    `push`;
  - `replacement_seed(reference: Sequence[int], pinned: set[int],
    fresh: set[int]) -> int` — первый номер выше `max(reference)`, которого нет
    ни в `reference`, ни в `pinned`, ни в `fresh`; `ValueError`, если `pinned`
    или `fresh` пересекают `reference`;
  - `judge(corpus: str, name: str, v: TraceVerdict, known: dict) -> tuple[bool,
    str]` — `error` и событие `error` в журнале — красное; известный журнал,
    отвергнутый на своём ходе, — зелёное «known»; известный, но пройденный, —
    красное «known discrepancy passes: remove NAME from known.txt»; отвергнутый
    на другом ходе — красное;
  - `load_trace_mutations(path: pathlib.Path, names: set[str]) -> dict[str,
    tuple[str, str]]` — строки `NAME caught|missed REASON`; `ValueError`, если
    множество имён не равно множеству различных имён `model/solo/mutations.txt`
    (их 28);
  - `mutation_outcome(expected: set[str], clean: dict[str, TraceVerdict],
    mutated: dict[str, TraceVerdict]) -> str` — по порядку: `error`, если
    `expected` пуст, если имена `clean` не равны `expected`, если в `clean`
    есть не `passed`, если в `mutated` есть имя вне `expected` или хоть один
    вердикт `error`; `caught`, если мутант отверг хоть один журнал — сколько бы
    журналов он ни успел пройти; `missed` — только если имена `mutated` равны
    `expected` и все `passed`; иначе — журнал потерян, `error`.
- Produces (CLI `python3 tool/model_check.py trace …`):
  - `fixtures` — из задачи 1;
  - `fresh [--size push|full] [--seeds LIST] [--jobs N] [--heap MB]` — свежий
    корпус и счёт вложенных против `NESTED_MIN`, без эталона и таблицы: им
    первый прогон задачи 5;
  - `push [--jobs N] [--heap MB]` — до первого запуска TLC: `load_reference`
    и `load_trace_mutations`, нет таблицы или строки — красное; затем
    `fixtures`, всё, что делает `fresh --size push` (и счёт против
    `NESTED_MIN`), корпус `pinned` — зёрна строк `pinned` из `known.txt`,
    каждое обязано быть отвергнуто на своём ходе, — и эталонный корпус
    на `MUT = "none"`; один итог в конце, код 0 только при всём зелёном;
  - `full [--jobs N] [--heap MB]` — всё, что делает `fresh --size full`, затем
    `mutations`;
  - `mutations [--only NAME...] [--measure] [--jobs N]` — `load_reference`,
    эталонный корпус на чистой модели, весь `passed`, иначе красное; затем
    по мутации исход `mutation_outcome` с `expected` — именами эталона. Прогон
    мутации останавливается на первом отвергнутом журнале: новых проверок
    не начинает, уже начатые дожидается, и их `error` делает исход `error`. Без
    `--measure` исходы сверяются с таблицей, и нет таблицы или строки —
    красное. С `--measure` таблица не читается, печатаются строки для неё в её
    формате, а код 0 только без `error`;
  - `update-reference` — пишет новый набор во временный каталог
    из `REFERENCE_SEEDS` (всегда размером `push`, как и корпус `pinned`)
    и `--targeted all` в два разных пустых подкаталога, проверяет его полноту
    и что чистая модель проходит каждый журнал — иначе красное с именами
    отвергнутых, и `reference/` не тронут; затем сравнивает с прежним
    `reference/`, печатает списки добавленных, изменённых и удалённых журналов
    и только потом заменяет каталог.

Выводы TLC — в `MODEL_LOG_DIR/<корпус>/<мутация>/<имя>.txt`, с журналом рядом:
у свежего и эталонного корпусов и у разных мутаций имена совпадают, и общий
каталог затирал бы ранний вывод поздним.

- [ ] **Шаг 1. Падающие тесты** (без TLC: `check_log` подменяется заглушкой):
  - `test_empty_corpus_is_red` — `generate` не написал ни одного файла;
  - `test_missing_seed_is_red` — из 40 зёрен записано 39;
  - `test_replacement_skips_pinned` — эталон 1001–1019, `pinned` — 1020: замена
    даёт 1021;
  - `test_seed_set_with_gap` — набор `1001..1019,1021..1061` генерируется одним
    вызовом, зерна 1020 среди файлов нет;
  - `test_foreign_name_is_red` — `name` журнала не совпадает с файлом;
  - `test_empty_reference_is_red` — `push` при пустом `reference/`;
  - `test_reference_missing_seed_is_red` — из непустого эталона удалён один
    `seed-N.json`: красные и `push`, и `mutations`;
  - `test_nested_below_min_is_red` — сообщение называет вид, счёт и минимум;
    корпус с вложенными вызовами ниже порога краснит и `fresh`, и `push`;
  - `test_push_needs_full_table` — из полной таблицы удалена одна строка:
    `push` красный до первого запуска TLC; `fresh` и `mutations --measure`
    таблицы не читают;
  - `test_known_rejected_at_its_event_is_green`, `test_known_passing_is_red`,
    `test_known_at_other_event_is_red`, `test_known_of_other_corpus_is_red`;
  - `test_pinned_seed_is_checked` — строка `pinned`: `push` генерирует её зерно
    размером `push`, тем же, что эталон, отказ на своём ходе — зелёное,
    прошедший журнал или отказ на другом ходе — красное;
  - `test_error_event_is_red`;
  - `test_outputs_do_not_overwrite` — два журнала `seed-1` свежего и эталонного
    корпусов дают два файла вывода;
  - `test_mutation_table_names_match` — лишнее и недостающее имя —
    `ValueError`;
  - `test_catch_counts_only_clean_logs` — журнал, который чистая модель
    не прошла, мутацию не ловит, а делает исход `error`;
  - `test_error_is_never_missed` — `clean` весь `passed`, у мутанта один
    `error`, в таблице `missed` — красное;
  - `test_missed_needs_every_log` — пропущенный журнал мутанта, остальные
    `passed` — `error`;
  - `test_early_caught_is_caught` — эталон A и B, мутант отверг A, B
    не запускался — `caught`;
  - `test_error_in_flight_is_error` — мутант отверг A, а начатая проверка B
    кончилась `error` — `error`;
  - `test_update_reference_lists_changes` — новый эталон с добавленным,
    изменённым и удалённым журналом: все три списка называют свои файлы; чистая
    модель отвергла журнал — `reference/` прежний;
  - `test_missed_row_caught_is_red`;
  - `test_measure_needs_no_table`.

  Тесты мутаций зовут `mutation_outcome` с `expected` из двух имён.
- [ ] **Шаг 2.** Красные: `python3 -m unittest tool/model_trace_test.py`.
- [ ] **Шаг 3.** Раннер по интерфейсам.
- [ ] **Шаг 4.** Зелёные: оба набора тестов раннера;
  `python3 tool/model_check.py trace fresh --jobs 4` доходит до итога (красный
  итог здесь ожидаем — его чинит задача 5).
- [ ] **Шаг 5.** Коммит:
  `feat: run corpora of solo queue logs against the model`.

### Задача 5. Первый прогон и разбор расхождений

**Files:**
- Create: `docs/records/2026-12/2026-12-01-solo-model-trace-check-report.md`
- Modify по находкам: `model/solo/SoloQueue.tla`, `model/solo/mutations.txt`,
  `model/solo/trace/known.txt`, генератор, `tool/model_trace.py` (`NESTED_MIN`)

**Interfaces:**
- Consumes: `trace fresh`, `trace check`, `trace fixtures` из задач 1 и 4.
- Produces: свежий корпус обоих размеров зелёный, кроме журналов
  из `known.txt`; `NESTED_MIN`.

- [ ] **Шаг 1.** `trace fixtures`, затем `trace fresh --size push`
  и `trace fresh --size full` фоновым режимом; по каждому отвергнутому
  журналу — `rejected_at`, событие и снимок кода.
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
  - **Код** — строка в `known.txt` (корпус, журнал, ход, имя отчёта) и находка
    в отчёте владельцу; код не правится.
- [ ] **Шаг 3.** Коммит на каждую находку: `fix: …` для модели и генератора,
  `docs: …` для известного расхождения; в отчёте — раздел на находку: журнал,
  ход, что сделал код, чего ждала модель, зонд с выводом, вердикт, что сделано.
- [ ] **Шаг 4. Числа.** `NESTED_MIN` — половина счёта первого зелёного прогона
  `fresh --size push` по каждому виду, не меньше 5.
- [ ] **Шаг 5.** Отчёт: шапка, первый прогон, находки, числа. Отдельным
  пунктом — известное расхождение, которое сверка пропускает по построению:
  строка «queue has no ready jobs» после закрытия с отменой, которой у модели
  нет; фикстура `close-from-rules` проходит его без `checked`, поэтому
  в `known.txt` его нет. Коммит:
  `docs: record the first run of the solo queue log check`.

### Задача 6. Эталонный корпус, нацеленные сценарии, таблица мутаций

**Files:**
- Modify: `model/solo/trace/lib/src/driver.dart` (`targetedNames`,
  `runTargeted`, `targetedMutant`)
- Create: `model/solo/trace/reference/*.json`
- Modify: `model/solo/trace/mutations.txt`, `tool/model_trace.py`
- Test: `model/solo/trace/test/targeted_test.dart`, `tool/model_trace_test.py`

**Interfaces:**
- Consumes: `update-reference`, `mutations` из задачи 4.
- Produces: `targetedNames` — не меньше `lineKeepsStepping`, `noPumpOnUnlink`,
  `noPumpOnDrainDrop`, `dropStopsInterval`;
  `Map<String, String> targetedMutant` — мутант, ради которого написан
  сценарий; CLI `--targeted-mutants` печатает эту карту в JSON; таблица на все
  28 различных имён `model/solo/mutations.txt`.
- Produces (раннер): `load_reference` требует, чтобы нацеленные файлы эталона
  были ровно ключами `targetedMutant`; `push` проверяет каждый нацеленный
  журнал эталона дважды — чистая модель его проходит, его мутант отвергает;
  иначе красное.

Круг эталона. Любая смена состава эталона — `REFERENCE_SEEDS`,
`targetedNames` — проходит его целиком: `update-reference`,
`trace mutations --measure --jobs 4`, сверка напечатанного с таблицей
(изменённая строка — в отчёт с причиной), строгие `trace mutations`
и `trace push --jobs 4`; круг повторяется, пока строгие команды не зелёные.
`update-reference` отверг обычное зерно — это расхождение кода или модели:
разбор по задаче 5. Если врёт модель или генератор — правка, и зерно остаётся.
Если врёт код — номер зерна в `REFERENCE_SEEDS` заменяется первым свободным
выше наибольшего: не из `REFERENCE_SEEDS`, не из `pinned` и не из зёрен свежего
корпуса `push` и `full`; пересечения проверяются до запуска генератора.
А в `known.txt` встаёт строка `pinned seed-N EVENT RECORD`: `push` гоняет это
зерно каждый раз и краснеет, когда код починят или первый отказ сместится.
Замена — в отчёт.

- [ ] **Шаг 1.** Падающие тесты: `runTargeted(name)` для каждого имени даёт
  журнал без события `error` с формой, которую мутация трогает, — по строке
  на сценарий. У `noPumpOnDrainDrop`: при `cl = draining` насос стоит,
  единственная ждущая — debounce-группа, `cancel` её, `flush`, `quiet`
  в `closed` (код: `drain-last-drop cl=closed windows=0`). В раннере —
  `test_targeted_needs_its_mutant`: нацеленный журнал, который мутант прошёл, —
  красное.
- [ ] **Шаг 2.** Сценарии; `dart test` зелёный; `trace check` на журналах
  `--targeted all` — все `passed`, и каждый отвергнут под своим мутантом
  (`trace check --mut NAME`); иначе — разбор по задаче 5.
- [ ] **Шаг 3.** `python3 tool/model_check.py trace update-reference`; списки
  команды: только добавленные журналы, по одному на зерно и на нацеленный
  сценарий.
- [ ] **Шаг 4. Таблица.** `trace mutations --measure --jobs 4` печатает строки;
  в таблицу — `caught` или `missed` с причиной. Новый нацеленный сценарий
  меняет состав эталона — круг эталона с начала. Ожидаемые `missed` —
  `noRestart`, `closeKeepsTimers`, `noSealOnTake` (дизайн, «Самопроверка
  сверки»); любое другое `missed` — сначала нацеленный сценарий, и только если
  форма недостижима генератором, `missed` с причиной. Исход `error` — разбор,
  а не строка таблицы.
- [ ] **Шаг 5.** Строгие команды: `trace mutations` по таблице и `trace push` —
  код 0; время обеих — в отчёт.
- [ ] **Шаг 6.** Коммит:
  `test: pin the solo queue log check with a reference corpus`.

### Задача 7. Задания CI и документы

**Files:**
- Modify: `.github/workflows/gate.yml` — новое задание `trace`; в `docs` — шаг
  `python3 -m unittest tool/model_trace_test.py`
- Modify: `.github/workflows/model-full.yml` — `trace` в матрице, `FULL_ITEMS`
  раннера
- Modify: `tool/model_trace.py` — размеры корпусов;
  `model/solo/trace/reference/*.json` и `model/solo/trace/mutations.txt` —
  кругом эталона, если сменился его состав
- Modify: `AGENTS.md`, `docs/handoff.md`, шапки дизайна, плана и отчёта

**Interfaces:**
- Consumes: `trace push`, `trace full` из задач 4 и 6.

- [ ] **Шаг 1. Калибровка.** `trace push --jobs 4` на готовом содержимом —
  фикстуры, свежий корпус, эталонный с нацеленными; время по частям (запуск
  генератора, каждый корпус, фикстуры) — в отчёт. Размеры `PUSH_SEEDS`
  и `REFERENCE_SEEDS` подбираются так, чтобы `push` шёл здесь не дольше трёх
  минут: в CI к нему добавятся установка Dart и Java, `pub get`, анализ
  и тесты. Нацеленные сценарии и пороги `NESTED_MIN` не урезаются. Смена
  `REFERENCE_SEEDS` — круг эталона задачи 6; без него `push` краснеет
  на `load_reference`. Пороги `NESTED_MIN` проверяются на окончательном
  `PUSH_SEEDS`. `FULL_SEEDS` — чтобы `full` без мутаций шёл не дольше часа.
- [ ] **Шаг 2. Задание `trace`** в `gate.yml`: `runs-on: ubuntu-26.04`,
  `timeout-minutes: 10`; `actions/checkout@v7`, `dart-lang/setup-dart@v1`
  (`sdk: stable`), `actions/setup-java@v6` (temurin 21), кэш TLC тем же ключом,
  что у `model`; шаги — в `model/solo/trace` `dart pub get`,
  `dart format --output=none --set-exit-if-changed .`,
  `dart analyze --fatal-infos`, `dart test`; затем
  `MODEL_LOG_DIR="$RUNNER_TEMP/trace-logs" python3 tool/model_check.py trace
  push --jobs 4` с `timeout-minutes: 8`; выкладка `trace-logs` при `failure()`,
  «Nothing drifted». Фикстуры TLC гоняет сам `push`, отдельного прогона с TLC
  в задании нет.
- [ ] **Шаг 3. `model-full.yml`:** пункт `trace` —
  `python3 tool/model_check.py tier full --item trace`, который зовёт
  `trace full`; Dart ставится только для него.
- [ ] **Шаг 4. `AGENTS.md`, «Проверки»:** семь заданий вместо шести, абзац
  о `trace` — что доказывает и чего нет, команда
  `python3 tool/model_check.py trace push`; правка насоса
  в `packages/solo/lib/src/` и правка `model/solo/` гоняют `trace push`
  до коммита; красная сверка — правка модели тем же коммитом вместе
  с `model/solo/mutations.txt`, `model/solo/trace/mutations.txt` и эталонным
  корпусом, либо строка в `known.txt` и владельцу; упавший журнал — артефакт
  CI. «Оверрайды разработки»: `model/solo/trace` получает свой
  `pubspec_overrides.yaml`, пока они живут у `packages/solo`. Правило —
  с причиной одной фразой, без истории.
- [ ] **Шаг 5.** `docs/handoff.md` — состояние: сверка в CI, известные
  расхождения и что ждёт владельца; шапки дизайна, плана и отчёта — «сделано».
- [ ] **Шаг 6. Проверки:** `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `offenders` записей,
  `python3 -m unittest tool/model_check_test.py tool/model_trace_test.py`,
  `trace push` — зелёный.
- [ ] **Шаг 7.** Коммит:
  `ci: check logs of the solo queue against its model in the gate`.
- [ ] **Шаг 8. Приёмка.** Первый прогон на GitHub — после пуша по слову
  владельца. Время задания `trace` по шагам и пункта `trace`
  в `model-full.yml` — в отчёт отдельным коммитом. Задание `trace` дольше пяти
  минут — размеры корпусов урезаются тем же коммитом, эталон — кругом эталона,
  а решение пишется в отчёт.
