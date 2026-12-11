> **Состояние на 2026-12-11:** одобрен владельцем, исполнен в `main`
> самим исполнителем: задачи 1–6, коммиты с `b797734e` по `5de76e95`;
> ревью — три круга, правки `34bb1422` и `0eb82c83`. Итог и решения
> исполнителя — `2026-12-11-invariant-stage-one-report.md`.
> **Что это:** план работ ступени 1 проверки инвариантов: перебор порядков
> на ядре, цепочки на уровне тел на `solo`, калибровка мутациями, CI.
> **Связанные записи:** `2026-12-11-invariant-stage-one-report.md`,
> `2026-12-11-invariant-stage-one-design.md` (дизайн,
> одобрен владельцем 2026-12-11), `2026-11-26-core-explorer-domain-report.md`
> (код перебора), `2026-11-26-solo-invariant-spike-report.md` (код цепочек).

# Ступень 1 проверки инвариантов: план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** перебор порядков событий на ядре и случайные цепочки на уровне тел
на `solo` живут в дереве, проверены своей калибровкой и стоят в CI.

**Architecture:** два инструмента в `tool/` своих пакетов, по одному входу
на каждый, собираются `dart compile exe`. Ими и таблицами калибровки правит
один скрипт `tool/invariants.py` в корне: ярусы `push` и `full`, прогон мутаций
в копии пакетов, список известных нарушений. Гейт гоняет `push`, недельный
`model-full.yml` — `full` и мутации.

**Tech Stack:** Dart 3.10+ (`package:async_job/engine.dart`, `solo`,
`fake_async`), Python 3 (стандартная библиотека), GitHub Actions.

**Spec:** `2026-12-11-invariant-stage-one-design.md`.

## Global Constraints

- Код, комментарии, сообщения коммитов и тексты вывода инструментов —
  по-английски; записи и `AGENTS.md` — по-русски.
- Код `tool/` проходит `dart analyze --fatal-infos` с правилами пакета
  и `dart format`. Подавление правила — `// ignore:` с причиной в той же
  строке, только там, где нарушение и есть смысл проверки (ловля `StateError`
  оракулом).
- Новых зависимостей нет: `fake_async` уже в `dev_dependencies` обоих пакетов.
- В архив pub.dev не попадает ничего нового: `tool/` и тест входа каждого
  пакета — в его `.pubignore`.
- Код ядра и `solo` по находке инструмента без слова владельца не правится:
  строка в `known.txt` и вопрос владельцу.
- Долгие прогоны локально — `nice -n 20`, память группы процессов не выше 4 ГБ
  на мутацию.
- Ширина Markdown — 79, заливка `python3 tool/reflow.py <файл>`.
- Коммиты — Conventional Commits, `test:` для инструментов, `ci:` для workflow,
  `docs:` для документов, в конце строка
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Работа — в `main`,
  без push.

## Решения плана, которых нет в дизайне

- **`holdsOwnTimeout` — геттер, не переопределяется.** Дизайн пишет «движок
  переопределяет `holdsOwnTimeout`»; в ядре это `@protected bool get`
  `JobBase`, его спрашивают, а не переопределяют. Слово `handtimeout` поэтому —
  домен отменяет задачу с `TimeoutCancelReason`, созданной руками, пока
  у задачи идёт свой дедлайн, а `XJob` читает `holdsOwnTimeout` на входе
  в секцию `shield` и на выходе из неё. Цена, если не так: одно слово оракула.
- **Калибровка идёт на копии рабочего дерева, а не на `HEAD`.** Дизайн называет
  `git worktree add` на `HEAD`. Но строка калибровки слова меряется до коммита
  дважды: без слова она не ловится, со словом ловится. Поэтому `invariants.py`
  копирует `packages/async_job` и `packages/solo` из рабочего дерева
  в `<tmp>/packages/` без `.dart_tool` и `build`, а незакоммиченное видно.
  Дерево делят параллельные сессии, поэтому каждый прогон печатает в шапке
  `git status --porcelain` обоих `lib/`. Полный прогон `mutations` при правках
  там отказывает без ключа `--allow-dirty-lib`: чужая правка сдвинула бы основу
  под мутантом. `push`, `full` и `mutations --check` идут на дереве как есть —
  их и гоняют до коммита после правки `lib/`. Цена, если не так: нужен коммит
  перед замером.
- **Оракулы помечены.** Каждое сообщение нарушения начинается с метки
  в квадратных скобках: `[C4]` у ядра, `[S3]` у `solo`. Строка калибровки
  и строка `known.txt` называют метку, а не текст. Номера ядра `C1`–`C20` —
  номера оракулов прототипа, новые — с `C21`. Нарушения, которые прототип
  печатал без номера — прогон бросил, путь зациклился (livelock), таймер
  не взведён, — получают `[C0]`; у `solo` то же — `[S0]`.
- **Заплатки откатов пишутся руками.** Исправления ядра после 1.0.5 код с тех
  пор переписал, и `git show <коммит> | git apply -R` не ложится ни у одного
  из четырёх. Заплатка возвращает действие исправления на коде `HEAD`,
  смотрится глазами по диффу, а строка называет коммит:
  `reverts <sha> on the code of HEAD`. Цена, если не так: строка меряет не тот
  дефект; ловит это проверка «падает до слова», задача 3, шаг 1.

## Карта файлов

Ядро, `packages/async_job/`:

- `tool/explore.dart` — вход: разбор аргументов, `--bound`, печать, код выхода;
- `tool/explore/config.dart` — `Config`, таблица именованных границ, ярусы;
- `tool/explore/path.dart` — `Path`, `Nondeterminism`;
- `tool/explore/sched.dart` — зона пути, `Sched`, `FakeTimer`;
- `tool/explore/domain.dart` — `XJob`, `XContext`, правило, `childRefusal`,
  строгий `addCancelCallback`;
- `tool/explore/scenario.dart` — шаги, события, формы, `Run1` без оракулов;
- `tool/explore/oracles.dart` — оракулы `C0`… и `Violation`;
- `tool/explore/explorer.dart` — внешняя зона, обход путей, углубление,
  урезание, отчёт;
- `tool/explore/mutations.txt`, `tool/explore/mutations/*.patch`,
  `tool/explore/known.txt` — калибровка и известные нарушения;
- `test/explore_test.dart` — тест входа;
- `.pubignore` — `test/explore_test.dart` (строка `tool/` уже есть).

`solo`, `packages/solo/`:

- `tool/chains.dart` — вход;
- `tool/chains/scenario.dart` — словарь, описания задач, генератор по seed;
- `tool/chains/world.dart` — контроллеры, задачи, журнал, применение событий;
- `tool/chains/oracles.dart` — оракулы `S0`…;
- `tool/chains/runner.dart` — прогон, урезание, отчёт, ярусы;
- `tool/chains/mutations.txt`, `tool/chains/mutations/*.patch`,
  `tool/chains/known.txt`, `tool/chains/seeds.txt`;
- `test/chains_test.dart`;
- `.pubignore` — `tool/` и `test/chains_test.dart`.

Корень:

- `tool/invariants.py`, `tool/invariants_test.py`;
- `.github/workflows/gate.yml`, `.github/workflows/model-full.yml`;
- `AGENTS.md`, `docs/architecture.md`, `docs/handoff.md`, отчёт
  `docs/records/2026-12/<дата>-invariant-stage-one-report.md`.

Код прототипов берётся из записей: перебор — блок `dart` раздела «Код перебора»
`2026-11-26-core-explorer-domain-report.md`, цепочки — блок раздела «Код
прототипа» `2026-11-26-solo-invariant-spike-report.md`.

## Review Focus

1. Недетерминизм пути — переигранный путь дал другую ширину выбора или другой
   журнал. Ожидание: код выхода 2 и сообщение `NONDETERMINISM`, а не «нарушений
   нет». Тест — задача 1, шаг 1.
2. Мутация, на которой инструмент зависает, съедает память или не собирается.
   Ожидание: зависание и память — «не поймано», сборка и выход 2 — строка
   сломана, красная; ни то, ни другое не «поймано». Тест — задача 2, шаг 1.
3. Строка калибровки, чей текст после рефакторинга не находится или находится
   дважды, и заплатка, которая не ложится, — в том числе проверенная
   из подкаталога репозитория, где `git apply --check` молча пропускает чужие
   пути. Ожидание: `mutations --check` красный, и он идёт в `push`. Тест —
   задача 2, шаг 1.
4. Статика, протекающая между границами одного процесса,
   `Job.isCancellationError` после границы со словом `answer`. Ожидание: после
   `explore` значение то же, что до него. Тест — задача 1, шаг 1.
5. Известное нарушение, которое пропало или сменило оракул, и известное
   нарушение прогона, который в этот ярус не входит. Ожидание: первое красное,
   второе ярус не судит. Тест — задача 2, шаг 1.

---

### Task 1: перебор ядра в дереве

**Files:**

- Create: `packages/async_job/tool/explore.dart`,
  `packages/async_job/tool/explore/{config,path,sched,domain,scenario,oracles,explorer}.dart`
- Create: `packages/async_job/test/explore_test.dart`
- Modify: `packages/async_job/.pubignore`, `.github/workflows/gate.yml` (шаг
  Formatting задания `dart`: `lib test example tool` у `async_job` и `solo`)

**Interfaces:**

- Produces:
  - `final class ExploreResult { final String bound; final int paths; final
    List<Violation> violations; final bool nondeterministic; }`, `Violation` —
    `{ String label; int events; List<int> path; String text; }`;
  - `ExploreResult explore(Config config, {required String bound,
    bool stopFirst = false, void Function(String line)? out})`
    в `tool/explore/explorer.dart`; оборачивает границу во внешнюю зону,
    которая считает ушедшие мимо пути микрозадачи и таймеры (оракул `C12`
    прототипа), и возвращает `Job.isCancellationError` в значение до вызова;
  - `Config Config.parse(List<String> args)`
    и `Config Config.bound(String name)` в `tool/explore/config.dart`;
  - `const Map<String, String> bounds` — имя границы → полная строка
    аргументов; `const List<String> pushBounds`,
    `const List<String> fullBounds`;
  - вход: `explore [--bound NAME]... [--tier push|full] [--list-tier push|full]
    [--stop-first] [args] [--path 1,0,2 --events K]`. `--list-tier` печатает
    имена границ яруса по строке. На границу — строка
    `bound NAME: paths N, violations V, T s`. Нарушение — строка
    `VIOLATION [Cn] bound NAME events<=K path 1,0,2: <текст>`, затем урезанный
    путь и журнал; `--path` с `--events K` его воспроизводит. `--stop-first`
    кончает прогон на первом нарушении. Выход 0 — чисто, 1 — нарушение, 2 —
    недетерминизм или ошибка аргументов.
- Consumes: ничего.

Таблица `bounds` — все границы трёх записей с их аргументами, как они записаны
в таблицах (`B` — `--depth 2 --no-deepen`, остальные —
`--depth 1 --disrupt 2`): `A`, `P`, `B`, `AB`, `TO`, `AL1`, `FRP`, `ABP`,
`ALP`, `TOP`, `MIX`, `FR`, `AL`, `DI`, `LO`, `RU`, `AN`, `DIA`, `LOT`, `RUF`,
`RUA`, `ANF`, `ANA`, `DIAP`. Новые: `S` —
`--steps 1 --depth 1 --jobs 1 --events 2 --disrupt 1`, для теста входа (62
пути); `TOS` — `--with timeout --steps 1 --jobs 2 --events 4`, малая граница
с дедлайном для `push`.

- [ ] **Шаг 1: тест входа**

`test/explore_test.dart`, импорт `../tool/explore/explorer.dart`
и `../tool/explore/config.dart`:

```dart
test('the smallest bound passes', () {
  final r = explore(Config.bound('S'), bound: 'S');
  expect(r.violations, isEmpty);
  expect(r.nondeterministic, isFalse);
  expect(r.paths, 62);
});

test('bound A walks the paths it walked on the prototype', () {
  final r = explore(Config.bound('A'), bound: 'A');
  expect(r.violations, isEmpty);
  expect(r.paths, 83946);
});

test('a bound with answer leaves the filter as it found it', () {
  final before = Job.isCancellationError;
  explore(Config.bound('ANF'), bound: 'ANF');
  expect(identical(Job.isCancellationError, before), isTrue);
});

test('a path replayed differently is nondeterminism, not a clean run', () {
  final r = explore(Config.bound('S')..testUnsteady = true, bound: 'S');
  expect(r.nondeterministic, isTrue);
});
```

`Config.testUnsteady` — поле только для этого теста: путь берёт ширину выбора
от счётчика переигрываний, и сверка ширины обязана это поймать. Граница `A`
в JIT идёт около 5 с — в пределах 30 с теста.

- [ ] **Шаг 2: тест падает**

Run: `cd packages/async_job && dart test test/explore_test.dart`

Expected: FAIL при загрузке — `tool/explore/explorer.dart` нет.

- [ ] **Шаг 3: перенос кода прототипа по файлам карты**

Код третьего шага — как есть, разложенный по файлам; `main` прототипа
становится `explore` плюс вход. Каждое сообщение нарушения получает метку
`[Cn]` по номеру из записей (три оракула третьего шага — `C18`, `C19`, `C20`;
без номера — `C0`). Числа путей переносимых границ меняться не должны: это
сторож переноса.

- [ ] **Шаг 4: тест проходит, числа сходятся**

Run: `cd packages/async_job && dart test test/explore_test.dart`

Expected: PASS, 4 теста.

Run: `cd packages/async_job && dart compile exe tool/explore.dart -o
$TMPDIR/explore && nice -n 20 $TMPDIR/explore --bound A --bound P --bound AB
--bound DI --bound AN`

Expected: `paths` — 83946, 413110, 170094, 181614, 1419702; `violations 0`
у каждой, выход 0.

- [ ] **Шаг 5: архив и формат**

`.pubignore` ядра — строка `test/explore_test.dart` с комментарием «loads the
explorer of tool/, which the archive leaves out». В `gate.yml` шаг Formatting —
`tool` в списке обоих пакетов.

Run: `cd packages/async_job && dart format --output=none --set-exit-if-changed
lib test example tool && dart analyze --fatal-infos && dart test`

Expected: формат чист, `No issues found!`, весь набор зелёный.

Run:
`cd packages/async_job && dart pub publish --dry-run 2>&1 | grep -c explore`

Expected: печатает `0` (код выхода `grep` при этом 1 — не склеивать с `&&`).

- [ ] **Шаг 6: коммит**

```bash
git add packages/async_job/tool packages/async_job/test/explore_test.dart \
  packages/async_job/.pubignore .github/workflows/gate.yml
git commit -m "test: explore the event orders of the core in its tool"
```

### Task 2: `tool/invariants.py` и калибровка ядра

**Files:**

- Create: `tool/invariants.py`, `tool/invariants_test.py`
- Create: `packages/async_job/tool/explore/mutations.txt`,
  `packages/async_job/tool/explore/known.txt`,
  `packages/async_job/tool/explore/mutations/M10.patch`

**Interfaces:**

- Consumes: вход `explore` задачи 1: `--list-tier`, `--stop-first`, `--bound`,
  строка `VIOLATION [Cn] …`, коды выхода.
- Produces:
  - `python3 tool/invariants.py push [--tool core|solo]` — сборка входов, ярус
    `push`, `mutations --check`, сверка с `known.txt`;
  - `python3 tool/invariants.py full [--tool core|solo]`;
  - `python3 tool/invariants.py mutations [--tool core|solo] [--only ID]...
    [--jobs N] [--check]`;
  - ключ `--allow-dirty-lib` у `mutations` (без `--check`);
  - команда `dart` берётся из переменной `INVARIANTS_DART` (по умолчанию
    `dart`): тесты подставляют поддельную;
  - формат строки калибровки (общий для обоих инструментов), блок на мутацию:

    ```text
    K1 lib/src/job_base.dart run=A expect=C4
    -        : (_pendingCancel ?? outcome);
    +        : outcome;
    ```

    `-` и `+` — одна или несколько смежных строк кода, точно, с отступом
    после знака и пробела; весь блок `-` встречается в файле ровно раз. Или
    `R112 patch=mutations/R112.patch run=HC expect=C23` без строк `-`/`+`.
    `run=` — граница (у ядра) или `seeds=A..B` (у `solo`), несколько через
    запятую: строка поймана, если поймана хоть на одной, и прогоны идут
    по порядку до первой поимки. `expect=` — метка или `miss`; у `miss`
    в той же строке `why=` до конца строки. Строки `#` — комментарии.
  - формат `known.txt`: `<run> <метка> <имя записи>`.

Поведение, которое пиннят тесты:

- `-` блок обязан встречаться в файле ровно раз. Заплатка проверяется
  `git apply --check --directory=packages/<пакет>` из корня репозитория:
  из подкаталога `git apply` пропускает пути, которых не узнаёт, и выходит
  с нулём.
- Копия — как в решении 2 выше, по копии на поток; `dart pub get --offline`
  в каждом пакете копии; каталог создаётся `tempfile.mkdtemp` и удаляется
  только он.
- Прогон строки — инструмент с `--stop-first`, группа процессов, потолок 300
  с и 4 ГБ RSS группы. Поймано — выход 1 и метка первого нарушения равна
  `expect=`. Другая метка — «поймано не тем», красное. Таймаут и память —
  «не поймано», с причиной. Мутант не собрался, инструмент упал без строки
  `VIOLATION` или вышел с 2 — строка сломана, красная. `miss` красный, если
  поймано.
- `run=` строки калибровки не совпадает ни с одним прогоном `known.txt`:
  известное нарушение мешало бы отличить поимку. Совпадение — ошибка разбора
  таблицы.
- `push` и `full` судят только строки `known.txt`, чей прогон входит в ярус.
  Нарушение из списка на своём прогоне и со своей меткой — зелёное;
  не из списка — красное; строка списка своего яруса, которая
  не воспроизвелась, — красная. У `solo` seed из `seeds.txt` идут в обоих
  ярусах, поэтому строки `known.txt` `solo` — только на них.

- [ ] **Шаг 1: тесты скрипта**

`tool/invariants_test.py`, `unittest`, на поддельном инструменте — маленьком
скрипте Python, который печатает и выходит так, как велит аргумент,
и поддельном `dart` через `INVARIANTS_DART`:

- `test_parse_text_row`, `test_parse_multiline_row`, `test_parse_patch_row` —
  блоки разбираются в поля;
- `test_old_text_missing_is_red`, `test_old_text_twice_is_red`,
  `test_patch_that_does_not_apply_is_red`,
  `test_patch_checked_inside_a_subdirectory_is_red` — в репозитории `git init`
  во временном каталоге, пакет в подкаталоге, заплатка, которая не ложится;
  `check_rows` возвращает ошибку с идентификатором строки;
- `test_hang_counts_as_missed` — поддельный инструмент спит дольше потолка
  (потолок в тесте — 2 с), итог строки `missed`, причина `timeout`;
- `test_build_failure_is_red`, `test_exit_2_is_red`,
  `test_crash_without_violation_is_red`;
- `test_wrong_oracle_is_red` — первая метка `[C2]` при `expect=C4`;
- `test_caught_on_second_run` — `run=A,B`, поймано на `B`;
- `test_miss_row_caught_is_red`;
- `test_row_on_known_run_is_red`;
- `test_known_violation_is_green`, `test_unknown_violation_is_red`,
  `test_known_line_not_reproduced_is_red`,
  `test_known_line_of_other_tier_is_not_judged`;
- `test_dirty_lib_refused_by_mutations`, `test_dirty_lib_allowed_with_flag`,
  `test_dirty_lib_runs_push_full_and_check` — `push`, `full`
  и `mutations --check` на грязном `lib/` идут и печатают шапку;
- `test_copy_leaves_tree_alone` — после прогона в дереве нет новых файлов,
  а временный каталог удалён.

- [ ] **Шаг 2: тесты падают**

Run: `python3 -m unittest tool/invariants_test.py`

Expected: ошибка импорта `invariants`.

- [ ] **Шаг 3: скрипт**

Устройство — по образцу `tool/model_check.py`: `argparse` с подкомандами,
функции `parse_rows(path) -> list[Row]`, `check_rows(rows, pkg) -> list[str]`,
`run_row(row, copy, ceiling_s, ceiling_mb) -> RowResult`,
`read_known(path) -> list[Known]`, `judge(results, known, tier) -> list[str]`.
Ярусы ядра — `explore --list-tier`. Сторож памяти — опрос
`ps -o rss= -g <pgid>` раз в секунду, как в драйверах мутантов записей.

- [ ] **Шаг 4: тесты проходят**

Run: `python3 -m unittest tool/invariants_test.py`

Expected: OK.

- [ ] **Шаг 5: таблица ядра — переносимые строки**

`mutations.txt` ядра: K1–K7 и M08, M11, M12, M19 с `expect=` по оракулу,
которым их поймал прототип, и `run=` по границе поимки из таблиц записей (K1,
K2 — `A`; M08 — `RUF`; M11, M12 — `AN`; M19 — `DIAP`; K3–K7 — их границы
по записи третьего шага). Номера строк в записях устарели; текст берётся
из нынешнего кода с соседними строками, пока блок `-` не станет единственным:
`notifyError(error, stackTrace);` у K4 стоит в шести местах, `check();` у K6 —
в семи, `if (isFinished) {` у M19 — в трёх. M10 — заплатка руками (решение 4):
вернуть условие `(fromFork || !_owner.bodyEnded)` туда, где его сняла
`e501fe10`; `expect=miss why=a probe found it,
the explorer does not reach the call the body walked away from`, если прогон
не скажет иного.

Run: `nice -n 20 python3 tool/invariants.py mutations --tool core --jobs 3`

Expected: каждая строка — поймана своим оракулом или `miss` не пойман; выход 0.

- [ ] **Шаг 6: ярус `push` ядра**

`pushBounds` — границы из `A`, `P`, `AB`, `TOS`, `DI`, `LO`, `RU`, `RUF`,
`RUA`, `ANF`, `FRP`, `AL1`, которые вместе идут не дольше 30 с исполняемым
файлом на этой машине (CI вдвое медленнее); каждое слово прототипа — хотя бы
в одной, `timeout` — в `TOS`. `fullBounds` — все, кроме `S`.

Run: `time python3 tool/invariants.py push --tool core`

Expected: выход 0, время — в отчёт.

- [ ] **Шаг 7: коммит**

```bash
git add tool/invariants.py tool/invariants_test.py \
  packages/async_job/tool/explore
git commit -m "test: calibrate the core explorer against mutations of the core"
```

### Task 3: новые слова перебора ядра

**Files:**

- Modify:
  `packages/async_job/tool/explore/{config,domain,scenario,oracles}.dart`
- Modify: `packages/async_job/tool/explore/mutations.txt`; Create:
  `packages/async_job/tool/explore/mutations/{R110,R111,R112}.patch`

**Interfaces:**

- Consumes: `explore`, `Config` (задача 1), формат строк
  и `invariants.py mutations --only` (задача 2).
- Produces: ключи `--with cancelcb,handcascade,refuse,handtimeout`; границы
  `CB`, `HC`, `RF`, `HT` и по одной с вклиниванием (`CBP`, `HCP`, `RFP`, `HTP`)
  в `bounds`; оракулы `C21`–`C26`.

Заплатки — руками, по решению 4:

- `R111` — откат `4972e22f`: в `join` убрать строку `remove = null;` ветки
  готового значения, чтобы снимающий звался второй раз в `finally`;
- `R112` — откат `521964ef`: убрать цикл по `_races` в `finish` `JobBase`;
- `R110` — откат `a193fe28`: убрать вызов `_checkStillOpen('run a child')`.

Слова и оракулы:

- `cancelcb` — шаг тела `ctx.join(action, onCancel: cb)`, где `action` отдаёт
  будущее ворот или, вторым вариантом выбора, готовое значение.
  `XContext.addCancelCallback` оборачивает снимающий ядра; второй вызов
  снимающего — нарушение `C21`. `C22` — `cb` слышен ровно тогда, когда задача
  приняла отмену, пока будущее `action` ещё не отдало значение, и не больше
  раза. Строка `R111 … expect=C21`.
- `handcascade` — ребёнок кончает родителя руками изнутри каскада отмены:
  колбэк `whenCancelled` или `ctx.onCancel` ребёнка зовёт `finish` родителя.
  Свой `whenCancelled` задачи не годится: гонка `abandonable` — колбэк
  `_onCancel` той же задачи и слышит отмену раньше, зонд ревью на ядре 1.1.1
  чист. Родитель в это время ждёт `abandonable`, пока ребёнок идёт; тело ждёт
  шаги по одному, поэтому это работа `unattended`: граница `HC` —
  `--with aband,free,handcascade`, `--jobs` не меньше 2, форма вроде
  `root [free[aband] run[wait]]`. `C23` — по метке, а не по концу задачи:
  работу `unattended` ядро не ждёт, а `finish` будит гонки `abandonable` только
  при метке отмены (`_pendingCancel != null`), поэтому ожидание на кончившейся
  задаче без метки законно висит. `XJob` даёт оракулу `pendingCancel != null`
  (не `rec.accepted`: его ставит и ручной `finish(Cancelled)` без метки).
  Оракул проверяется после `flush()` каждого события основного цикла
  `Run1.run`, до того как конец пути откроет все ворота: у отмеченной задачи
  после слива микрозадач события нет висящего ожидания `abandonable` ни её
  тела, ни её работы `unattended`. Висит ли ожидание, знает сам шаг `Aband`:
  ставит флаг перед `await ctx.abandonable` и снимает его в `finally`;
  заместитель вроде «ворота не открыты и ресурс не пришёл» кричал бы после
  каждой отмены — отменённый вызов ресурса не получает. На откате `R112`
  ожидание дожидается конца пути и кончается там меткой, как на `HEAD`, —
  проверка в конце его не видит. Строка `R112 … run=HC expect=C23`.

  Ручной `finish`, который зовёт код домена — колбэк ребёнка в `handcascade`,
  ответ `childRefusal` в `refuse`, — идёт той же процедурой, что событие `Hand`
  прототипа: ставит `rec.hand`, `anyHand`, `handFirst`, `markBefore`, `handed`,
  `keptByHand` и `handExpect`, от которых зависят прежние оракулы («$p finished
  before its child» и ошибки зоны «has already finished, cannot»). Бюджета
  `--disrupt` он не тратит: это не событие пути, а ответ на него.
- `refuse` — `XContext` переопределяет `childRefusal` по контракту dartdoc:
  отдаёт `super.childRefusal` или свою отмену. Своя отмена — один экземпляр
  на задачу, пока ответ стоит; домен заставляет задачу принять его
  `cancelOwnJob` на следующем `check()` её тела. `C24` — ребёнок, которому
  отказали, кончается `Cancelled` с причиной `ParentCancelReason`, чей
  `cause` — тот самый экземпляр отказа (по тождеству); `run` бросает сам отказ;
  тело ребёнка не начиналось. Второй вариант слова: ответ домена кончает
  родителя руками и всё же впускает ребёнка (`null`). `C26` — ребёнок,
  впущенный после того, как родитель кончился или кончил тело, своего тела
  не начинает и кончается `Failed(StateError)` или отказом. Строка
  `R110 … run=RF expect=C26`.
- `handtimeout` — у задачи дедлайн (`timeout`), а событие `Cancel` получает
  вариант с `TimeoutCancelReason`, созданной руками. `XJob` даёт оракулу
  `holdsOwnTimeout` (свой геттер поверх защищённого), оракул читает его
  в `checkShield` прототипа на входе в секцию `shield` и на выходе из неё.
  `C25` — внутри секции `holdsOwnTimeout` истинен ровно тогда, когда
  придержанная отмена несёт причину своего дедлайна задачи, а не созданную
  руками (по тождеству экземпляра). Строка `HT1` — в `holdsOwnTimeout`
  `job_base.dart` `return held != null && _isOwnTimeout(held);` →
  `return held != null && held.reason is TimeoutCancelReason;`, `expect=C25`:
  от `HEAD` её отличает только придержанная `TimeoutCancelReason`, созданная
  руками, без своего дедлайна впереди. Замена на `held != null` поймалась бы
  и простой отменой в секции, без слова.

Для каждого слова — один цикл:

- [ ] **Шаг 1: строка калибровки до слова не ловится**

Добавить строку слова в `mutations.txt` с `expect=<метка>`, но `run=` пока —
границы без нового слова, где её мутация достижима по коду: `HC` — `AB,FR`;
`RF` — `RU,RUF`; `CB` — `A,P`; `HT` — `TO,TOS`.

Run: `python3 tool/invariants.py mutations --tool core --only <ID>`

Expected: строка не поймана (итог `missed`): без слова поломку не видно.

- [ ] **Шаг 2: слово, граница, оракул**

Слово в `Config` (ключ `--with`), шаги или события в `scenario.dart`, домен
в `domain.dart`, оракул в `oracles.dart`, граница в `bounds`. Граница — самая
малая, на которой строка ловится; её вариант с `--preempt 1` — во `fullBounds`.
`run=` строки — новая граница.

- [ ] **Шаг 3: чистое ядро чисто, мутация ловится**

Run: `cd packages/async_job && dart compile exe tool/explore.dart -o
$TMPDIR/explore && $TMPDIR/explore --bound <имя> --bound <имя>P`

Expected: `violations 0` на обеих, выход 0.

Run: `python3 tool/invariants.py mutations --tool core --only <ID>`

Expected: строка поймана меткой `expect=`.

У `HT1` ещё: с оракулом `C25` на месте строка с `run=TO,TOS` не ловится —
значит, её ловит само слово, а не любой придержанный дедлайн.

Если чистое ядро даёт нарушение — разбор: ошибка оракула правится с разбором
в отчёте; дефект ядра — строка в `known.txt`, зонд и вопрос владельцу, работа
над словом встаёт до ответа.

- [ ] **Шаг 4: коммит на слово**

```bash
git add packages/async_job/tool/explore
git commit -m "test: explore <слово по-английски> in the core explorer"
```

После четырёх слов:

- [ ] **Шаг 5: `push` с новыми словами и вся таблица**

Границы `CB`, `HC`, `RF`, `HT` — в `pushBounds`, если `push` ядра остаётся в 30
с; иначе в `push` — самые малые, в `full` — остальные.

Run: `nice -n 20 python3 tool/invariants.py mutations --tool core --jobs 3 &&
python3 tool/invariants.py push --tool core && (cd packages/async_job && dart
analyze --fatal-infos && dart test test/explore_test.dart)`

Expected: выход 0 у всех.

- [ ] **Шаг 6: коммит**

```bash
git add packages/async_job/tool/explore
git commit -m "test: put the new words of the core explorer in its push tier"
```

### Task 4: цепочки `solo` в дереве

**Files:**

- Create: `packages/solo/tool/chains.dart`,
  `packages/solo/tool/chains/{scenario,world,oracles,runner}.dart`,
  `packages/solo/tool/chains/{known.txt,seeds.txt}`
- Create: `packages/solo/test/chains_test.dart`
- Modify: `packages/solo/.pubignore`; `tool/invariants.py` (инструмент `solo`)

**Interfaces:**

- Consumes: формат строк, `known.txt` и подкоманды `invariants.py` (задача 2).
- Produces:
  - `final class ChainsResult { final int scenarios; final List<ChainViolation>
    violations; }`, `ChainViolation` —
    `{ String label; int seed; String text; }`;
  - `ChainsResult runChains({required int seedBase, required int count,
    Iterable<int> extraSeeds = const [], Duration? budget,
    bool stopFirst = false, void Function(String line)? out})`
    в `tool/chains/runner.dart`;
  - `Scenario generate(int seed)` в `tool/chains/scenario.dart` —
    детерминирован по seed;
  - вход: `chains [--tier push|full] [--seed-base N] [--count N] [--minutes M]
    [--seed N] [--stop-first]`. Печатает первой строкой `seed-base N`, затем
    `scenarios N, violations V, T s`. Нарушение —
    `VIOLATION [Sn] seed N: <текст>`, урезанная цепочка и журнал; `--seed N`
    его воспроизводит. Выход 0 / 1 / 2, как у ядра.
  - ярус `push` — seed `0..C-1` и все seed из `seeds.txt`, не дольше 30
    с на этой машине; `full` — `--minutes 20`, `seed-base` — дата прогона
    `YYYYMMDD` × 10⁶, и тоже все seed из `seeds.txt`.

Оракулы. Из прототипа уходят оракулы формы очереди: что `droppable`,
`keepLatest`, `restart` и `clear` оставляют в очереди, и `Cancelled(duplicate)`
новой задачи `droppable`. Остаются, с метками:

- `S1` — корень стартует, только когда на его месте никто не идёт: у `Solo`
  и линии — одна за раз, у пула — не больше мест и не больше одной на ключ
  (инвариант 1 `docs/architecture.md`); при верном `canStart`; не после
  `close(cancel)`;
- `S2` — `keepWhile`; `S3` — принявшая отмену кончается `Cancelled`; `S4` —
  `Failed` слышен в `onError` ровно раз; `S5` — `onFinish` ровно раз, ресурс
  убран ровно раз, родитель после детей;
- `S6` — `emit` после конца — `StateError` без перемены состояния;
- `S7` — внутри `uncancellable` чужая отмена не принимается;
- `S8` — в зону доходят только ошибки тел и отмены;
- `S9` — `close` возвращается, когда кончилось всё и очереди пусты;
  `close(cancel)` снимает очередь `Cancelled(closed)`, `drain` не снимает;
  задача, поставленная после `close`, кончается `Cancelled(closed)`;
- `S10` — `cancel()` возвращается после конца задачи, `cancelAll` — после конца
  отменяемых работающих, которые были на момент вызова;
- `S11` — повторная постановка бросает `StateError` и ничего не трогает;
- `S12` — `externalSetState` отказывает `StateError` после конца закрытия
  и только тогда;
- `S13` — `cancellable: false` после постановки принимает только отмену своими
  правилами, а в очереди — ещё `close(cancel)` и `clear(force: true)`;
- `S14` — поправка `ifFailed`/`ifCancelled` пишет состояние только с правом
  на неё (оракул прототипа, который дизайн оставляет).

- [ ] **Шаг 1: тест входа**

`test/chains_test.dart`:

```dart
test('pinned seeds pass', () {
  final r = runChains(seedBase: 0, count: 2000);
  expect(r.violations, isEmpty);
  expect(r.scenarios, 2000);
});

test('a seed makes the same scenario every time', () {
  expect(generate(41).toString(), generate(41).toString());
});
```

- [ ] **Шаг 2: тест падает**

Run: `cd packages/solo && dart test test/chains_test.dart`

Expected: FAIL при загрузке — `tool/chains/runner.dart` нет.

- [ ] **Шаг 3: перенос прототипа**

Код прототипа — по файлам карты, без оракулов формы очереди, с метками `[Sn]`;
нарушения без своего оракула — `[S0]`. 11 замечаний анализа прототипа
исправить, а ловлю `StateError` оракулами `S6`, `S11`, `S12` оставить
с `// ignore: avoid_catching_errors, <причина>`. Пока на `Solo<int>`, как
прототип.

- [ ] **Шаг 4: тест проходит**

Run: `cd packages/solo && dart test test/chains_test.dart && dart analyze
--fatal-infos`

Expected: PASS, `No issues found!`.

- [ ] **Шаг 5: архив, `invariants.py`**

`.pubignore` `solo`: `tool/` и `test/chains_test.dart`, с комментарием, как
у ядра. `invariants.py` получает инструмент `solo`: сборка `tool/chains.dart`,
ярусы через `--tier`, `seeds=` в строках калибровки.

Run: `cd packages/solo && dart pub publish --dry-run 2>&1 | grep -c chains`

Expected: печатает `0`.

Run: `python3 -m unittest tool/invariants_test.py && python3 tool/invariants.py
push --tool solo`

Expected: OK, выход 0; `C` подобран так, чтобы ярус шёл не дольше 30 с.

- [ ] **Шаг 6: коммит**

```bash
git add packages/solo/tool packages/solo/test/chains_test.dart \
  packages/solo/.pubignore tool/invariants.py tool/invariants_test.py
git commit -m "test: run random chains of job bodies on solo in its tool"
```

### Task 5: словарь `solo` и его калибровка

**Files:**

- Modify: `packages/solo/tool/chains/{scenario,world,oracles}.dart`
- Create: `packages/solo/tool/chains/mutations.txt`,
  `packages/solo/tool/chains/mutations/*.patch`

**Interfaces:**

- Consumes: `runChains`, `generate` (задача 4);
  `invariants.py mutations --tool solo` (задача 4).
- Produces: контроллеры `Solo<int>` и `SoloLanes<int>` с линией и пулом на два
  места (подкласс, как `_PoolThenLane` в `test/debug_reentry_test.dart`: `pool`
  и `lane` защищены); шаги `read`, `aband`, задача с `timeout`, событие «ход
  времени»; оракул `S15`.

`S15` — по dartdoc `TimeoutCancelReason` и `timeout` `solo`: дедлайн
отсчитывается от старта тела; кончился у идущего тела — задача кончается
`Cancelled` с причиной своего дедлайна, если раньше не приняла другую отмену
(та остаётся); секция `uncancellable`, которую тело ждёт, придерживает её
до своего конца, и тело кончается с этой же причиной. Генератор не даёт
`timeout` вместе с `cancellable: false`: `solo` бросает на этом
`ArgumentError`.

- [ ] **Шаг 1: строки калибровки до словаря**

`mutations.txt` `solo` — по строке на каждый оракул `S1`–`S15`, написанной
заново на нынешнем коде: поломка правила, которое оракул стережёт (номера строк
прототипа — на `1ded8216`, сами 55 мутантов в записи не сохранены). Для `S1` —
три строки: место пула, ключ пула и линия. Откат `e0568bd9` (`R221`, вложенный
проход насоса; в файле — обратная заплатка с путями от пакета,
`git show -R --relative=packages/solo e0568bd9 -- packages/solo/lib`, она
ложится на `HEAD` чисто) — строкой с `expect=S1`, а если словарь до него
не дойдёт — `expect=miss` с причиной.

Run: `nice -n 20 python3 tool/invariants.py mutations --tool solo --jobs 3`

Expected: FAIL — строки линии, пула и `S15` не пойманы.

- [ ] **Шаг 2: словарь**

Линия и пул, `read`, `aband`, `timeout` и ход времени — в генератор по seed;
`S1` для пула и линии, `S15`.

- [ ] **Шаг 3: чисто и поймано**

Run: `python3 tool/invariants.py push --tool solo && nice -n 20 python3
tool/invariants.py mutations --tool solo --jobs 3`

Expected: выход 0 у обоих; время `push` — в отчёт, `C` поправлен, если ярус
вышел из 30 с.

Нарушение на чистом `solo` — как в задаче 3: разбор, оракул или `known.txt`
и вопрос владельцу.

- [ ] **Шаг 4: коммит**

```bash
git add packages/solo/tool/chains
git commit -m "test: give the solo chains lanes, pools and deadlines"
```

### Task 6: CI и документы

**Files:**

- Modify: `.github/workflows/gate.yml`, `.github/workflows/model-full.yml`
- Modify: `AGENTS.md`, `docs/architecture.md`, `docs/handoff.md`,
  `2026-12-11-invariant-stage-one-design.md` (шапка), этот план (шапка)
- Create: `docs/records/2026-12/<дата>-invariant-stage-one-report.md`

**Interfaces:**

- Consumes: `python3 tool/invariants.py push|full|mutations` (задачи 2, 4).

- [ ] **Шаг 1: гейт**

Задание `invariants` в `gate.yml` после `trace`, по его образцу, без Java:
`runs-on: ubuntu-26.04`, `timeout-minutes: 10`, `setup-dart` stable,
`dart pub get` в `packages/async_job` и `packages/solo` (кэш pub для копий
`--offline`), шаг `python3 -m unittest tool/invariants_test.py`, шаг
`python3 tool/invariants.py push` с `timeout-minutes: 6`, затем «Nothing
drifted», как у `trace`. Тесты скрипта — здесь, а не в `docs`: у `docs` нет
Dart, а скрипт его зовёт. Комментарий над заданием — что оно доказывает и чего
нет, как у соседних; число заданий в шапке файла — восемь.

- [ ] **Шаг 2: неделя**

В `model-full.yml` — отдельное задание `invariants` вне матрицы модели,
со своей матрицей `item: [full, mutations]`, `timeout-minutes: 120`, без Java:
`setup-dart` stable, `dart pub get` в обоих пакетах,
`python3 tool/invariants.py ${{ matrix.item }}`. Шапка файла говорит о нём.

- [ ] **Шаг 3: локальный прогон команд CI**

CI по этой работе идёт только после push, а push — по слову владельца.
До того — команды обоих заданий из корня.

Run: `python3 -m unittest tool/invariants_test.py && python3 tool/invariants.py
push`

Expected: OK, выход 0.

- [ ] **Шаг 4: документы**

- `AGENTS.md`, «Проверки»: задание `invariants` в списке заданий (их восемь),
  что оно гоняет; абзац о `model-full.yml` — его задание `invariants`; ярусы
  и команды `invariants.py`; формат `mutations.txt` и `known.txt`; когда гонять
  руками — после правки `packages/async_job/lib/` или
  `packages/solo/lib/src/` — `push`, после правки инструмента или его таблиц —
  `mutations`; намеренная перемена поведения правит оракул и таблицу тем же
  коммитом; дефект — `known.txt` и вопрос владельцу; seed, на котором `full`
  нашёл нарушение, после разбора — в `seeds.txt`; `tool` в формате пакетов;
  ключ `--allow-dirty-lib` и почему он есть.
- `docs/architecture.md`, «Инварианты»: у каждого инварианта — метка оракула
  (`Cn`, `Sn`), который его проверяет, или «тесты и модель».
- Отчёт: перенос, числа путей и время ярусов, ложные тревоги с разбором,
  таблицы калибровки с итогом каждой строки, непойманные с причиной.
- Шапки дизайна и плана — «сделано» с коммитами; `handoff` — состояние.

Run: `python3 tool/reflow.py && python3 tool/reflow.py
docs/records/2026-12/<отчёт> && python3 tool/check_line_width.py && python3
tool/check_links.py`

Expected: без замечаний.

- [ ] **Шаг 5: коммит**

```bash
git add .github/workflows AGENTS.md docs
git commit -m "ci: run the invariant checks in the gate and weekly"
```

### Финал

- [ ] Полный режим проверок пакетов: `async_job` и `solo` — `dart format`,
  `dart analyze --fatal-infos`, `dart test`; пример `solo`; верхние пакеты
  с оверрайдами, если они в дереве.
- [ ] Пол: `tool/archive_floor.py stage` и `run` на 3.38.1 в копии на коммите —
  тесты входов не попали в архивы.
- [ ] Ревью всей работы — codex `gpt-6.2-sol:xhigh`, если его пул вернулся,
  иначе свежий Claude Opus без истории; не больше трёх кругов.

## Ревью плана

Первый круг, полный: свежий агент Claude Opus без истории работы, на копии
дерева на `68880a78`, только чтение. Codex не звали: его пул исчерпан
до 2026-12-14. Ниже — замеры ревьюера и его находки, под каждой — вердикт. P1
сверены по коду: `_markCancelled` зовёт колбэки `_onCancel` раньше
`whenCancelled`, `_cancelChild` строит `ParentCancelReason(cause:)`.

### Что ревьюер проверил запуском

- Перебор прототипа на `HEAD`: граница `S` — 62 пути; `A` исполняемым файлом —
  83 946 путей, 2,4 с; `A` в `dart test` — 4,6 с; RUF, ANF, RUF в одном
  процессе — 8,3 с. Под нагрузкой с `nice 10`: TO — 37 с, P — 13 с, DI — 12 с,
  LO — 19 с, AL1 и RU — 9,5 с, AB — 7,5 с, A — 3,8 с, RUF, RUA, ANF, FRP —
  0,2–1,4 с. Нарушений нет, числа путей совпадают с записями.
- Прототип `solo` на `HEAD`: 20 000 сценариев — 5,9 с в `dart run`, нарушений
  нет, 11 замечаний анализа.
- Копия `packages/async_job` и `packages/solo` без `.dart_tool` и `build`:
  `dart pub get --offline` проходит; `pubspec_overrides.yaml` у этих двух
  на `HEAD` нет.
- `dart pub publish --dry-run | grep -c explore` с тестом в `.pubignore` — `0`,
  код выхода 1. `dart format … tool` без каталога `tool/` — выход 0.
- `git show <sha> -- packages/<pkg>/lib | git apply -R --check` на `HEAD`:
  `a193fe28` — не ложатся 2 из 3 кусков, `4972e22f` — 1 из 3, `521964ef` — 3
  из 5, `e501fe10` — 1 из 1 (и с `patch -F3`); `e0568bd9` ложится чисто.
- `git apply --check` из подкаталога пакета внутри репозитория печатает
  `Skipped patch 'lib/src/solo.dart'.` и выходит с 0 — даже на заплатке
  с несуществующим файлом.
- Зонд R112: тело ждёт `ctx.abandonable(() => never)`, затем `cancel()`. Ручной
  `finish` из своего `whenCancelled` и из своего `onCancel`, поставленного
  до `abandonable`, — тело слышит отмену и на 1.1.1, и на `HEAD`.
  Из `whenCancelled` ребёнка (родитель кончен в каскаде) — на 1.1.1 тело
  не слышит ничего, на `HEAD` слышит.

### Находки

**1. P1: `handcascade`, as written, cannot reach R112, so the row
`R112 … expect=C23` will never be caught.** Plan lines 400-405 put the hand
`finish` into `job.whenCancelled` of the same job. `_markCancelled` runs the
`_onCancel` callbacks first, and the `abandonable` race is one of them
(`job_context.dart:1324`); only after that `_notifyCancelled` tells the
`whenCancelled` listeners. The probe confirms it: on 1.1.1 the plan's variant
is clean. The defect needs `finish` of an ancestor from a callback that runs
during `_cascadeToChildren`, before the ancestor's own pass — as the fix's test
does, `ctx.onCancel(() => job.drop(...))` inside a child. The ancestor must
then await an `abandonable` while it has a running child; only `unattended`
work can do that, e.g. `root [free[aband] run[wait]]`. Change: define the
variant as "a child's `whenCancelled`/`onCancel` finishes its parent by hand",
give the bound `aband,free,handcascade` with jobs ≥ 2, extend C23 to
`unattended` work waiting on `abandonable`, prove the bound red on the R112
revert before committing the word.

Вердикт: принято как предложено; задача 3, слово `handcascade`.

**2. P1: C24 contradicts the core, and R110 is unreachable with the `refuse`
vocabulary.** `_refuseChild` calls `_owner._cancelChild(child, pending)`, which
builds a new `Cancelled.by(reason: ParentCancelReason(cause: pending))`; the
`childRefusal` dartdoc agrees, and `run`/`start` throw the refusal itself. As
written, C24 fires on the clean core. `a193fe28` fixes the case where the
domain's code ends the parent's body, or the parent itself, while it answers,
and then the child is let in; the fixed behaviour is `Failed(StateError(...))`.
The prototype's `rule` only throws `RuleError` from `check()` and ends no body;
`refuse` only answers `null` or a cancellation. The `refuse` contract is broken
too: an override answers `super.childRefusal` or a cancellation of its own, the
same instance while the answer stands, and the plan never says when the domain
makes the job accept it. Change: `refuse` answers `super.childRefusal` or a
stable cancellation of its own, accepted through `cancelOwnJob` at a stated
point; C24 — `ParentCancelReason` whose `cause` is the refusal by identity,
`run` throws the refusal, the body never started; a variant where the domain's
answer finishes the parent by hand and still lets the child in; an oracle "a
child let in after its parent finished or ended its body never runs its body
and ends `Failed(StateError)` or with the refusal", on which R110 is
calibrated.

Вердикт: принято как предложено; новый оракул — `C26`, задача 3, слово
`refuse`.

**3. P2: none of the four core revert patches can be made the way the plan
says.** All four fail even with fuzz 3; later commits rewrote the same code.
Change: each patch is written by hand against HEAD and puts back the effect of
the fix (R111: remove `remove = null;`; R112: remove the `_races` loop in
`finish`; R110: remove `_checkStillOpen('run a child')`; M10: put back the
`(fromFork || !_owner.bodyEnded)` condition), reviewed by its diff, the row
says "reproduces `<sha>` on the code of HEAD".

Вердикт: принято; решение плана 4, задачи 2 и 3. Проверка, что заплатка меряет
тот дефект, — шаг 1 задачи 3 (не ловится без слова) вместе с шагом 3 (ловится
с ним).

**4. P2: `mutations --check` can pass on any patch.** `git apply --check` run
from `packages/<pkg>` inside the repository skips a patch whose paths are
relative to the package and exits 0, even for a bogus patch. Change: run it
from the root with `--directory=packages/<pkg>`, or in the copy outside git;
add a unit test inside a repository's subdirectory.

Вердикт: принято; из корня с `--directory`, тест
`test_patch_checked_inside_a_subdirectory_is_red`.

**5. P2: test 3 of Task 1 cannot fail.** `StopError` is built only when
`cfg.answer` is on, so with RUF the leaked filter changes nothing; after ANF
`Job.isCancellationError` is still a non-null closure and RUF still walks 61814
paths. Change: assert that `Job.isCancellationError` is identical to its value
before the call.

Вердикт: принято как предложено.

**6. P2: the RED of Task 3, step 1 tests nothing, and with it the justification
of decision 2.** "FAIL — граница неизвестна" fails on a typo just the same.
Change: step 1 runs the row on existing bounds and expects "not caught"; after
the word, it is caught on the new bound.

Вердикт: принято; шаг 1 задачи 3 называет прежние границы каждой строки.

**7. P2: the judging of `known.txt` makes tiers red for good.** A core row on a
bound outside `pushBounds` is red in `push`; a solo row's seed sits in
`seeds.txt` while `full` uses seeds from the date. The plan also does not say
how `mutations` treats a known violation. Change: judge only rows of the
current tier; run the pinned seeds in `full` as well or skip those rows; state
how known violations are treated in `mutations`.

Вердикт: принято; ярус судит свои строки, `full` `solo` гоняет и `seeds.txt`,
строка калибровки на прогоне из `known.txt` — ошибка разбора.

**8. P2: `invariants_test.py` runs in the `docs` job, which has no Dart.**
Change: make the `dart` command injectable and fake it in the tests, or move
the step into the `invariants` job.

Вердикт: принято, оба: `INVARIANTS_DART` и шаг тестов в задании `invariants`.

**9. P2: the row format cannot hold the rows that the uniqueness rule needs.**
`notifyError(error, stackTrace);` (K4) occurs 6 times, `check();` (K6) 7,
`if (isFinished) {` (M19) 3 with two identical lines, `_isOwnTimeout( held)`
(HT1) 3; K1's whole line is unique. Change: allow several contiguous `-`/`+`
lines matched exactly with indentation; name HT1's text
`return held != null && _isOwnTimeout(held);`.

Вердикт: принято как предложено.

**10. P2: the interface between the runner and the tool is left open.** Whether
the runner passes `--stop-first`; whether "caught" means the first label or
any; what several `run=` mean; what a crash, a mutant that does not compile or
exit 2 count as (should be red, not "missed"); `--list-tier` is not in Task 1's
interface. Change: add these to Task 1's "Produces" and Task 2's pinned
behaviour.

Вердикт: принято; первая метка, любая из `run=` по порядку, сломанное —
красное, `--list-tier` и `--stop-first` в интерфейсе задачи 1.

**11. P2: `check()` never sees `holdsOwnTimeout` set inside a `shield`.**
`uncancellable` calls `check()` once, before `enterUncancellable()`; the
prototype's `shield` awaits a gate with no checkpoint inside. Change: read it
through an `XJob` getter in `checkShield` on enter and leave inside the
section, or require `loose` in the HT bound.

Вердикт: принято, первый вариант.

**12. P2: solo oracles and calibration differ from the design.** The design's
`ifFailed`/`ifCancelled` oracle is missing; S14 contradicts the
`TimeoutCancelReason` dartdoc (a held request lands when the section closes, a
job that accepted another cancellation keeps it, the deadline counts from the
start of the body); `timeout` with `cancellable: false` throws `ArgumentError`;
prototype oracles `canStart`, start after `close`, outcomes of queued jobs at
`close`/`drain` are unassigned; the 55 mutants are not in the record; invariant
1 for the pool also says "не более одной на ключ".

Вердикт: принято по всем пунктам: `S14` — поправки, дедлайн — `S15` по dartdoc,
генератор не даёт запрещённую пару, `canStart` и `close` — в `S1`, исходы при
закрытии — в `S9`, строки калибровки пишутся заново, ключ пула — в `S1`.

**13. P2 (low): the push candidate list has no bound with `timeout`.** TO alone
took 37 s. Change: add a small timeout bound.

Вердикт: принято; граница `TOS`.

**14. Minor.** The escape zone must wrap each bound in `explore()`; the
VIOLATION line drops the deepening level and `--path` cannot replay it; labels
for violations outside C1–C20; decision 2 picks up another session's edits in
`lib/`; the `model-full` job needs `setup-dart` and `pub get`; AGENTS.md text
on `docs` and `model-full`; `grep -c` exits 1 on zero; solo `push` 15 s against
the design's 30 s; "общими `--depth 1 --disrupt 2`" does not fit B; C22 is
one-sided.

Вердикт: принято всё, кроме строки `AGENTS.md` о питоновских проверках `docs`:
тесты скрипта ушли в задание `invariants` (находка 8), и их число у `docs`
не меняется. Метки `[C0]`/`[S0]`, уровень `events<=K` в строке нарушения, отказ
на грязном `lib/` без `--allow-dirty-lib`, `push` `solo` — 30 с, `C22` — «ровно
тогда».

### Итог круга

Две P1 и одиннадцать P2 исправлены правкой плана, Minor тоже. Правка P1 меняет
задачу 3, поэтому по правилу кругов нужен круг по дельте: дефекты, внесённые
этой правкой, и P1/P2.

## Ревью плана, второй круг

Круг по дельте `68880a78..3c7bd213`: свежий агент Claude Opus без истории,
на копии дерева на `3c7bd213`, только чтение; задание — дефекты правки и P1/P2.
P1 сверена по коду: `finish` будит гонки `abandonable` только при
`_pendingCancel != null`, гонка, поставленная после метки, сразу зовёт
`onCancel()`.

### Что ревьюер проверил запуском

Зонды на копиях `packages/async_job`, `dart run`:

- R112, откат руками — снять в `finish` блок
  `if (_pendingCancel != null) { for (final race in _races.toList()) … }`;
  ложится. Тело `ctx.unattended(() => ctx.abandonable(gate))`, затем возврат:
  на `HEAD` задача кончается `Done(1)`, ожидание работы висит. Тело ждёт
  `abandonable(gate)`, движок кончает задачу `finish(Done)` руками без метки:
  на `HEAD` — `Done(7)`, ожидание тела висит. Форма
  `root [free[aband] run[wait]]`, `whenCancelled` или `ctx.onCancel` ребёнка
  зовёт `root.finish(Cancelled)` в каскаде `root.cancel()`: на `HEAD` ожидание
  работы кончилось до открытия ворот; на откате — нет, а после открытия ворот
  кончается меткой `Cancelled(manual)`, как на `HEAD`.
- R110, `HEAD` и `HEAD` без `_checkStillOpen('run a child');`; `childRefusal`
  кончает родителя руками на первом вопросе и отвечает `super.childRefusal`
  (`null`). `HEAD`: ребёнок кончается
  `Failed(StateError: … has already finished, cannot run a child)`, тело
  не идёт, `run` бросает этот `StateError`. Откат: тело идёт, ребёнок кончается
  `Done(2)`.

Чтением: R111 (`remove = null;`, `job_context.dart:819`, единственная) и `HT1`
(`return held != null && _isOwnTimeout(held);`, `job_base.dart:1186`,
единственная) ложатся; `refuse`/`C24`, `C26`/`R110`, `cancelcb`/`C21`/`R111`,
довод `handcascade` и границы шага 1 сходятся с кодом; интерфейсы задач 1 и 2
противоречий не дают.

### Находки

**1. P1: oracle C23, as revised, fires on the clean core and cannot catch
R112.** "когда их задача кончилась" was introduced by this revision; the old
text and the design say "приняла отмену". It is false on HEAD, as probes A and
A2 show: `unattended` work is never waited for, and `finish` tells races only
when `_pendingCancel != null` (job_base.dart:1587-1602). So every HC path like
`root [free[aband]]`, and every `Hand` event without a prior mark, leaves a
legitimate pending wait on a finished job. "к концу пути" cannot see R112: the
prototype opens all gates before `endChecks`, and on the revert `forward()`'s
`else if (pendingCancel != null) { onCancel(); ... }` branch then ends the wait
with the mark, the same as HEAD. Change: define C23 by the mark (XJob exposes
`pendingCancel != null`, not `rec.accepted`, which `whenCancelled` also sets on
an unmarked `finish(Cancelled)` by hand); check it after each event's `flush()`
in the main loop of `Run1.run`, before the end phase opens the gates: "a job
that has been marked has no `abandonable` wait of its body or its `unattended`
work pending once the microtasks after the event are drained". By the code this
holds on HEAD; on the revert it fires on the first `cancel root` path of the
form.

Вердикт: принято как предложено; задача 3, `C23`.

**2. P2: a finish by hand from domain code must go through the `Hand`
bookkeeping, or clean-core alarms appear and the rows get caught by the wrong
label.** The prototype's `apply(Hand)` sets `rec.hand`, `anyHand`, `handFirst`,
`markBefore`, `handed`, `keptByHand` and `handExpect`, and several oracles
depend on them ("$p finished before its child" is skipped only when `p.hand`;
zone errors "has already finished, cannot" are allowed only when `anyHand`).
Without it, HC and RF raise alarms on HEAD, and on the R110 mutant "j0 finished
before its child j1" can come before C26. Change: say that domain-initiated
hand finishes go through the same routine as the `Hand` event, and spend no
`--disrupt` budget unless intended.

Вердикт: принято как предложено; абзац после слова `handcascade`.

**3. P2: HT1 does not measure the `handtimeout` word.** With
`return held != null;`, C25 fires on any held cancellation that is not the
job's own deadline, including a plain `Cancel` inside a `shield`; TO or a bound
without `timeout` catches HT1 without a hand-made `TimeoutCancelReason`.
Change: make HT1 `return held != null && held.reason is TimeoutCancelReason;`;
in step 3 confirm HT1 is missed on TO,TOS with C25 in place.

Вердикт: принято как предложено.

**4. P2: `--allow-dirty-lib` as a "common" key contradicts the main local
workflow.** Task 6 and the design tell agents to run `push` after editing
`lib/`, before committing, which means always with a dirty `lib/`; the flag
would be passed every time and stop guarding. Change: refuse only full mutation
runs; `push`, `full` and `mutations --check` run on the tree as it is and only
print the `git status` header; pin this per subcommand.

Вердикт: принято как предложено; решение 2, интерфейс и тесты задачи 2.

**Minor.** The R221 hint in Task 5 invites storing a forward patch with
root-relative paths, while Task 2 checks patches with
`--directory=packages/<pkg>` and applies them forward. Say that the stored file
is the reverse, package-relative patch, e.g.
`git show -R --relative=packages/solo e0568bd9 -- packages/solo/lib`.

Вердикт: принято как предложено.

### Итог круга

Тяжесть падает: первый круг — 2 P1 и 11 P2, второй — 1 P1 и 3 P2. Правка P1
меняет оракул, поэтому нужен третий круг — последний разрешённый, по дельте
`3c7bd213..` этой правки.

## Ревью плана, третий круг

Последний разрешённый круг, по дельте `3c7bd213..42f585f1`: свежий агент Claude
Opus без истории, на копии дерева на `42f585f1`, только чтение. P1 и P2 нет.

Запуском ревьюер проверил на копии ядра зондом с `XJob` по образцу прототипа,
после слива микрозадач каждого события. `C23` на `HEAD` держится на семи путях
метки: каскад, где ребёнок кончает родителя руками; дедлайн; `cancelOwnJob`
домена; отмена, придержанная `uncancellable`, — до закрытия секции метки нет,
после — ожидание кончилось; `cancelOwnJob` внутри секции; `abandonable` работы
`unattended` после метки бросает сразу; метка из каскада родителя. На откате
`R112` меняется только первый путь, и `C23` краснеет. `HT1` собирается
и отличается от `HEAD` только на придержанной `TimeoutCancelReason`, созданной
руками. Заплатка `R221`
из `git show -R --relative=packages/solo e0568bd9 -- packages/solo/lib`
проходит `git apply --check --directory=packages/solo` из корня.

Чтением: всякий путь, ставящий `_pendingCancel`, будит гонки; учёт `Hand` для
ручного `finish` домена сходится с оракулом 4 и прочими; `HT1` на `TO,TOS`
эквивалентна `HEAD`, проверка «не ловится там» верна; `--allow-dirty-lib`
противоречий не даёт.

**Minor: the plan does not say how C23 knows a wait is "pending".** An obvious
proxy such as `!r.registered && !gate.opened` would alarm on HEAD after every
cancel: a cancelled `abandonable` never sets `registered`. Suggested change:
one clause saying the `Aband` step sets a flag before `await ctx.abandonable`
and clears it in `finally`, as the probe did. Also: the test list does not
cover `full` on a dirty `lib/` — a gap, not a contradiction.

Вердикт: принято; фраза о флаге — в `C23`, тест — `full`
в `test_dirty_lib_runs_push_full_and_check`. Нового круга не требует: это текст
плана, и ошибку заместителя поймал бы шаг 3 задачи 3 на чистом ядре.

### Итог ревью

Три круга: 2 P1 и 11 P2, затем 1 P1 и 3 P2, затем ни одной P1/P2. Обе P1
первого круга и P1 второго — в словах ядра задачи 3; все исправлены по зондам
на ядре 1.1.1 и `HEAD`.
