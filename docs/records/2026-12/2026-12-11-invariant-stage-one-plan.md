> **Состояние на 2026-12-11:** план, ждёт ревью и одобрения владельца.
> **Что это:** план работ ступени 1 проверки инвариантов: перебор порядков
> на ядре, цепочки на уровне тел на `solo`, калибровка мутациями, CI.
> **Связанные записи:** `2026-12-11-invariant-stage-one-design.md` (дизайн,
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
  у задачи идёт свой дедлайн, а `check()` домена читает `holdsOwnTimeout`
  и записывает ответ. Цена, если не так: одно слово оракула.
- **Калибровка идёт на копии рабочего дерева, а не на `HEAD`.** Дизайн называет
  `git worktree add` на `HEAD`. Но слово и его строка калибровки меряются
  до коммита — это и есть проверка «падает до слова, ловится после». Поэтому
  `invariants.py` копирует `packages/async_job` и `packages/solo` из рабочего
  дерева в `<tmp>/packages/` без `.dart_tool` и `build`: пути между ними
  и `pubspec_overrides.yaml` работают, как в дереве, а незакоммиченное видно.
  Цена, если не так: нужен коммит перед замером.
- **Оракулы помечены.** Каждое сообщение нарушения начинается с метки оракула
  в квадратных скобках: `[C4]` у ядра, `[S3]` у `solo`. Строка калибровки
  и строка `known.txt` называют метку, а не текст. Номера ядра `C1`–`C20` —
  номера оракулов прототипа, новые — с `C21`; у `solo` — `S1` и дальше
  в порядке списка дизайна.

## Карта файлов

Ядро, `packages/async_job/`:

- `tool/explore.dart` — вход: разбор аргументов, `--bound`, печать, код выхода;
- `tool/explore/config.dart` — `Config`, таблица именованных границ, ярусы;
- `tool/explore/path.dart` — `Path`, `Nondeterminism`;
- `tool/explore/sched.dart` — зона пути, `Sched`, `FakeTimer`;
- `tool/explore/domain.dart` — `XJob`, `XContext`, правило, `childRefusal`,
  строгий `addCancelCallback`;
- `tool/explore/scenario.dart` — шаги, события, формы, `Run1` без оракулов;
- `tool/explore/oracles.dart` — оракулы `C1`… и `Violation`;
- `tool/explore/explorer.dart` — обход путей, углубление, урезание, отчёт;
- `tool/explore/mutations.txt`, `tool/explore/mutations/*.patch`,
  `tool/explore/known.txt` — калибровка и известные нарушения;
- `test/explore_test.dart` — тест входа;
- `.pubignore` — `test/explore_test.dart` (строка `tool/` уже есть).

`solo`, `packages/solo/`:

- `tool/chains.dart` — вход;
- `tool/chains/scenario.dart` — словарь, описания задач, генератор по seed;
- `tool/chains/world.dart` — контроллеры, задачи, журнал, применение событий;
- `tool/chains/oracles.dart` — оракулы `S1`…;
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
2. Мутация, на которой инструмент зависает или съедает память. Ожидание: строка
   калибровки — «не поймано», а не «поймано». Тест — задача 2, шаг 1.
3. Строка калибровки, чей текст после рефакторинга не находится или находится
   дважды, и заплатка, которая не ложится. Ожидание: `mutations --check`
   красный, и он идёт в `push`. Тест — задача 2, шаг 1.
4. Статика, протекающая между границами одного процесса,
   `Job.isCancellationError` после границы со словом `answer`. Ожидание:
   граница без `answer`, пройденная после неё, даёт то же число путей, что
   и первой. Тест — задача 1, шаг 1.
5. Известное нарушение, которое пропало или сменило оракул. Ожидание: `push`
   красный, строку надо снять. Тест — задача 2, шаг 1.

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
    List<String> violations; final bool nondeterministic; }`;
  - `ExploreResult explore(Config config, {required String bound,
    void Function(String line)? out})` в `tool/explore/explorer.dart`;
  - `Config Config.parse(List<String> args)`
    и `Config Config.bound(String name)` в `tool/explore/config.dart`;
  - `const Map<String, String> bounds` — имя границы → строка аргументов;
    `const List<String> pushBounds`, `const List<String> fullBounds`;
  - вход: `explore [--bound NAME]... [--tier push|full] [args] [--path 1,0,2]`.
    Печатает `bound NAME: paths N, violations V, T s` на границу. Нарушение —
    строка `VIOLATION [Cn] bound NAME path 1,0,2: <текст>`, затем урезанный
    путь и журнал. Выход 0 — чисто, 1 — нарушение, 2 — недетерминизм или ошибка
    аргументов.
- Consumes: ничего.

Таблица `bounds` — все границы трёх записей с их аргументами и общими
`--depth 1 --disrupt 2`: `A`, `P`, `B`, `AB`, `TO`, `AL1`, `FRP`, `ABP`, `ALP`,
`TOP`, `MIX`, `FR`, `AL`, `DI`, `LO`, `RU`, `AN`, `DIA`, `LOT`, `RUF`, `RUA`,
`ANF`, `ANA`, `DIAP`; плюс `S` —
`--steps 1 --depth 1 --jobs 1 --events 2 --disrupt 1` для теста входа. Слова
границы — ключ `--with`, как в записях.

- [ ] **Шаг 1: тест входа**

`test/explore_test.dart`, импорт `../tool/explore/explorer.dart`
и `../tool/explore/config.dart`:

```dart
test('the smallest bound passes', () {
  final r = explore(Config.bound('S'), bound: 'S');
  expect(r.violations, isEmpty);
  expect(r.nondeterministic, isFalse);
  expect(r.paths, greaterThan(0));
});

test('bound A walks the paths it walked on the prototype', () {
  final r = explore(Config.bound('A'), bound: 'A');
  expect(r.violations, isEmpty);
  expect(r.paths, 83946);
});

test('a bound after one with answer walks the same paths', () {
  final first = explore(Config.bound('RUF'), bound: 'RUF').paths;
  explore(Config.bound('ANF'), bound: 'ANF');
  expect(explore(Config.bound('RUF'), bound: 'RUF').paths, first);
});

test('a path replayed differently is nondeterminism, not a clean run', () {
  final r = explore(
    Config.bound('S')..testUnsteady = true,
    bound: 'S',
  );
  expect(r.nondeterministic, isTrue);
});
```

`Config.testUnsteady` — поле только для этого теста: путь берёт ширину выбора
от счётчика переигрываний, и сверка ширины обязана это поймать.

- [ ] **Шаг 2: тест падает**

Run: `cd packages/async_job && dart test test/explore_test.dart` Expected: FAIL
при загрузке — `tool/explore/explorer.dart` нет.

- [ ] **Шаг 3: перенос кода прототипа по файлам карты**

Код третьего шага — как есть, разложенный по файлам; `main` прототипа
становится `explore` плюс вход. Каждое сообщение нарушения получает метку
оракула `[Cn]` по номеру из записей; три оракула третьего шага — `C18`, `C19`,
`C20`. `explore` в конце возвращает `Job.isCancellationError` в значение,
которое было до границы. Числа путей переносимых границ меняться не должны: это
сторож переноса.

- [ ] **Шаг 4: тест проходит, числа сходятся**

Run: `cd packages/async_job && dart test test/explore_test.dart` Expected:
PASS, 4 теста.

Run: `cd packages/async_job && dart compile exe tool/explore.dart -o
$TMPDIR/explore && nice -n 20 $TMPDIR/explore --bound A --bound P --bound AB
--bound DI --bound AN` Expected: `paths` — 83 946, 413 110, 170 094, 181 614, 1
419 702; `violations 0` у каждой, выход 0.

- [ ] **Шаг 5: архив и формат**

`.pubignore` ядра — строка `test/explore_test.dart` с комментарием «loads the
explorer of tool/, which the archive leaves out». В `gate.yml` шаг Formatting —
`tool` в списке обоих пакетов.

Run: `cd packages/async_job && dart format --output=none --set-exit-if-changed
lib test example tool && dart analyze --fatal-infos && dart test` Expected:
формат чист, `No issues found!`, весь набор зелёный.

Run:
`cd packages/async_job && dart pub publish --dry-run 2>&1 | grep -c 'explore'`
Expected: `0`.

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
  `packages/async_job/tool/explore/known.txt`

**Interfaces:**

- Consumes: вход `explore` задачи 1, его метки `[Cn]` и коды выхода.
- Produces:
  - `python3 tool/invariants.py push [--tool core|solo]` — сборка входов, ярус
    `push`, `mutations --check`, сверка с `known.txt`;
  - `python3 tool/invariants.py full [--tool core|solo]`;
  - `python3 tool/invariants.py mutations [--tool core|solo] [--only ID]...
    [--jobs N] [--check]`;
  - формат строки калибровки (общий для обоих инструментов), блок на мутацию:

    ```text
    K1 lib/src/job_base.dart run=A expect=C4
    - (_pendingCancel ?? outcome)
    + outcome
    ```

    или `R112 patch=mutations/R112.patch run=AB expect=C1` без строк
    `-`/`+`. `run=` — граница (у ядра) или `seeds=A..B` (у `solo`), можно
    несколько через запятую. `expect=` — метка оракула или `miss`; у `miss`
    в той же строке `why=` до конца строки. Строки `#` — комментарии.
  - формат `known.txt`: `<run> <метка> <имя записи>` — граница или seed,
    метка оракула, запись с вопросом владельцу.

Поведение, которое пиннят тесты:

- `-` текст обязан встречаться в файле ровно раз, заплатка — ложиться
  `git apply --check`; иначе строка красная и в `--check`.
- Копия: `packages/async_job` и `packages/solo` рабочего дерева
  в `<tmp>/packages/` без `.dart_tool` и `build`, `dart pub get --offline`
  в каждом пакете копии; по копии на поток; каталог создаётся
  `tempfile.mkdtemp` и удаляется только он.
- Прогон строки — группа процессов, потолок 300 с и 4 ГБ RSS группы; таймаут
  и выход за память — «не поймано», с причиной в выводе.
- Поймано — выход 1 и метка `expect=` в выводе. Нарушение другого оракула —
  «поймано не тем»: красное, с меткой в выводе. `miss` красный, если поймано.
- `push` и `full`: нарушение из `known.txt` на своём прогоне и со своей
  меткой — зелёное; нарушение не из списка — красное; строка списка, которая
  не воспроизвелась, — красная.

- [ ] **Шаг 1: тесты скрипта**

`tool/invariants_test.py`, `unittest`, на поддельном инструменте — маленьком
скрипте Python, который печатает и выходит так, как велит аргумент:

- `test_parse_text_row` и `test_parse_patch_row` — блоки разбираются в поля;
- `test_old_text_missing_is_red`, `test_old_text_twice_is_red`,
  `test_patch_that_does_not_apply_is_red` — `check_rows` возвращает ошибку
  с идентификатором строки;
- `test_hang_counts_as_missed` — поддельный инструмент спит дольше потолка
  (потолок в тесте — 2 с), итог строки `missed`, причина `timeout`;
- `test_wrong_oracle_is_red` — выход 1 с меткой `[C2]` при `expect=C4`;
- `test_miss_row_caught_is_red`;
- `test_known_violation_is_green`, `test_unknown_violation_is_red`,
  `test_known_line_not_reproduced_is_red`;
- `test_copy_leaves_tree_alone` — после прогона в дереве нет новых файлов,
  а временный каталог удалён.

- [ ] **Шаг 2: тесты падают**

Run: `python3 -m unittest tool/invariants_test.py` Expected: ошибка импорта
`invariants`.

- [ ] **Шаг 3: скрипт**

Устройство — по образцу `tool/model_check.py`: `argparse` с подкомандами,
функции `parse_rows(path) -> list[Row]`, `check_rows(rows, pkg) -> list[str]`,
`run_row(row, copy, ceiling_s, ceiling_mb) -> RowResult`,
`read_known(path) -> list[Known]`, `judge(results, known) -> list[str]`. Ярусы
ядра берёт из `pushBounds`/`fullBounds` входа (`explore --list-tier push`
печатает имена). Сторож памяти — опрос `ps -o rss= -g <pgid>` раз в секунду,
как в драйверах мутантов записей.

- [ ] **Шаг 4: тесты проходят**

Run: `python3 -m unittest tool/invariants_test.py` Expected: OK.

- [ ] **Шаг 5: таблица ядра — переносимые строки**

`mutations.txt` ядра: K1–K7 и M08, M11, M12, M19 с `expect=` по оракулу,
которым их поймал прототип, и с `run=` по границе поимки из таблиц записей (K1,
K2 — `A`; M08 — `RUF`; M11, M12 — `AN`; M19 — `DIAP`; K3–K7 — их границы
по записи третьего шага). Текст строк сверяется с нынешним кодом: номера строк
в записях устарели, `-` берётся с соседним текстом, пока не станет
единственным. M10 (`e501fe10`) — заплатка отката,
`expect=miss why=a probe found it,
the explorer does not reach the call the body walked away from` — если прогон
не скажет иного.

Run: `nice -n 20 python3 tool/invariants.py mutations --tool core --jobs 3`
Expected: каждая строка — «поймано» своим оракулом или `miss` не пойман; выход
0.

- [ ] **Шаг 6: ярус `push` ядра**

`pushBounds` — границы из `A`, `P`, `AB`, `DI`, `LO`, `RU`, `RUF`, `RUA`,
`ANF`, `FRP`, `AL1`, которые вместе идут не дольше 30 с исполняемым файлом
на этой машине (CI вдвое медленнее, потолок гейта — 60 с на ядро); каждое слово
прототипа — хотя бы в одной. `fullBounds` — все, кроме `S`.

Run: `time python3 tool/invariants.py push --tool core` Expected: выход 0,
время — в отчёт.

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
  в `bounds`; оракулы `C21`–`C25`.

Заплатки — откаты исправлений ядра:
`git show <коммит> -- packages/async_job/lib` в обратную сторону, пути от корня
пакета: `R110` — `a193fe28` (ребёнок, впущенный правилом после конца тела
родителя), `R111` — `4972e22f` (снимающий `onCancel` у `join` один раз),
`R112` — `521964ef` (ожидание `abandonable` при ручном `finish` изнутри
каскада).

Слова и оракулы:

- `cancelcb` — шаг тела `ctx.join(action, onCancel: cb)`, где `action` отдаёт
  будущее ворот или, вторым вариантом выбора, готовое значение;
  `XContext.addCancelCallback` оборачивает снимающий ядра, второй вызов
  снимающего — нарушение `C21`. `C22` — `cb` слышен не больше раза и только
  у задачи, принявшей отмену, пока её тело ждёт этот `join`. Строка
  `R111 … expect=C21`.
- `handcascade` — событие `Hand` получает вариант «из колбэка»: ручной `finish`
  ставится в `job.whenCancelled` задачи и срабатывает, когда она примет отмену;
  в словаре должна быть и `aband`. `C23` — тело, ждущее `abandonable`, кончает
  ожидание, когда задача приняла отмену: к концу пути оно не висит. Строка
  `R112 … expect=C23` (или `C1`, если пройдёт раньше: какой поймает — так
  и пишется, с разбором в отчёте).
- `refuse` — `XContext` переопределяет `childRefusal`: по выбору пути отдаёт
  `null` или отмену, которую задача примет (`Cancelled`, созданную доменом).
  `C24` — ребёнок, которому отказали, кончается `Cancelled` с тем же
  экземпляром, а его тело не начиналось. Строка `R110 … expect=C24` —
  с границей, где правило `rule` кончает тело родителя, а ребёнок стартует
  после.
- `handtimeout` — у задачи дедлайн (`timeout`), а событие `Cancel` получает
  вариант с `TimeoutCancelReason`, созданной руками; `check()` домена
  записывает `holdsOwnTimeout` в журнал. `C25` — `holdsOwnTimeout` истинен
  ровно тогда, когда придержанная отмена несёт причину своего дедлайна задачи,
  а не созданную руками (по тождеству экземпляра). Строка калибровки — `HT1`:
  `_isOwnTimeout(held)` → `true` в `job_base.dart`, `expect=C25`.

Для каждого слова — один цикл:

- [ ] **Шаг 1: строка калибровки до слова**

Добавить строку слова в `mutations.txt` с `expect=<метка>` и границей, которой
ещё нет в `bounds`.

Run: `python3 tool/invariants.py mutations --tool core --only <ID>` Expected:
FAIL — граница неизвестна (до слова поймать нечем).

- [ ] **Шаг 2: слово, граница, оракул**

Слово в `Config` (ключ `--with`), шаги или события в `scenario.dart`, домен
в `domain.dart`, оракул в `oracles.dart`, граница в `bounds`. Граница — самая
малая, на которой строка ловится; её вариант с `--preempt 1` — во `fullBounds`.

- [ ] **Шаг 3: чистое ядро чисто, мутация ловится**

Run: `cd packages/async_job && dart compile exe tool/explore.dart -o
$TMPDIR/explore && $TMPDIR/explore --bound <имя> --bound <имя>P` Expected:
`violations 0` на обеих, выход 0.

Run: `python3 tool/invariants.py mutations --tool core --only <ID>` Expected:
строка поймана меткой `expect=`.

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
analyze --fatal-infos && dart test test/explore_test.dart)` Expected: выход 0
у всех.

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
  - `final class ChainsResult { final int scenarios; final List<String>
    violations; }`;
  - `ChainsResult runChains({required int seedBase, required int count,
    Duration? budget, void Function(String line)? out})`
    в `tool/chains/runner.dart`;
  - `Scenario generate(int seed)` в `tool/chains/scenario.dart` —
    детерминирован по seed;
  - вход: `chains [--tier push|full] [--seed-base N] [--count N] [--minutes M]
    [--seed N]`. Печатает первой строкой `seed-base N`, затем
    `scenarios N, violations V, T s`. Нарушение —
    `VIOLATION [Sn] seed N: <текст>`, урезанная цепочка и журнал. Выход 0 / 1 /
    2, как у ядра.
  - ярус `push` — seed `0..C-1` и все seed из `seeds.txt`; `full` —
    `--minutes 20`, `seed-base` — дата прогона `YYYYMMDD` × 10⁶.

Из прототипа уходят оракулы формы очереди: что `droppable`, `keepLatest`,
`restart` и `clear` оставляют в очереди, и `Cancelled(duplicate)` новой задачи
`droppable`. Остаются: один корень за раз (`S1`), `keepWhile` (`S2`), принявшая
отмену — `Cancelled` (`S3`), `Failed` в `onError` ровно раз (`S4`), `onFinish`
ровно раз, ресурс ровно раз, родитель после детей (`S5`), `emit` после конца —
`StateError` без перемены (`S6`), `uncancellable` не принимает чужой отмены
(`S7`), только ошибки тел и отмены в зоне (`S8`), `close` возвращается, когда
всё кончилось и очереди пусты (`S9`), `cancel()` и `cancelAll` возвращаются
после конца (`S10`), повторная постановка бросает и ничего не трогает (`S11`),
`externalSetState` отказывает после конца закрытия и только тогда (`S12`),
`cancellable: false` принимает только свою отмену, а в очереди ещё
`close(cancel)` и `clear(force: true)` (`S13`).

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

Run: `cd packages/solo && dart test test/chains_test.dart` Expected: FAIL при
загрузке — `tool/chains/runner.dart` нет.

- [ ] **Шаг 3: перенос прототипа**

Код прототипа — по файлам карты, без оракулов формы очереди, с метками `[Sn]`;
11 замечаний анализа прототипа исправить, а ловлю `StateError` оракулами `S6`,
`S11`, `S12` оставить с `// ignore: avoid_catching_errors, <причина>`. Пока
на `Solo<int>`, как прототип.

- [ ] **Шаг 4: тест проходит**

Run: `cd packages/solo && dart test test/chains_test.dart && dart analyze
--fatal-infos` Expected: PASS, `No issues found!`.

- [ ] **Шаг 5: архив, `invariants.py`**

`.pubignore` `solo`: `tool/` и `test/chains_test.dart`, с комментарием, как
у ядра. `invariants.py` получает инструмент `solo`: сборка `tool/chains.dart`,
ярусы через `--tier`, `seeds=` в строках калибровки.

Run: `cd packages/solo && dart pub publish --dry-run 2>&1 | grep -c 'chains'`
Expected: `0`.

Run: `python3 -m unittest tool/invariants_test.py && python3 tool/invariants.py
push --tool solo` Expected: OK, выход 0; число `C` в `push` — столько, чтобы
ярус шёл не дольше 15 с на этой машине.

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
  времени»; оракул `S14` — `timeout` кончает задачу `Cancelled` с причиной
  дедлайна, если она не кончилась раньше и не держит секцию; `S1` проверяет
  пул: работающих не больше мест.

- [ ] **Шаг 1: строки калибровки до словаря**

`mutations.txt` `solo` — по строке на каждый оракул `S1`–`S14`, из 55 мутантов,
пойманных прототипом (раздел «Генератор против тестов» записи прототипа), где
они ещё ложатся на код, иначе — своя поломка того же правила; для `S1` — строка
в коде пула (места) и строка в коде линии; для `S14` — поломка дедлайна задачи
`solo`. Откат `e0568bd9` (`R221`, вложенный проход насоса) — строкой
с `expect=S1`, а если словарь до него не дойдёт — `expect=miss` с причиной.

Run: `nice -n 20 python3 tool/invariants.py mutations --tool solo --jobs 3`
Expected: FAIL — строки линии, пула и `S14` не пойманы.

- [ ] **Шаг 2: словарь**

Линия и пул, `read`, `aband`, `timeout` и ход времени — в генератор по seed;
оракулы `S1` для пула и `S14`.

- [ ] **Шаг 3: чисто и поймано**

Run: `python3 tool/invariants.py push --tool solo && nice -n 20 python3
tool/invariants.py mutations --tool solo --jobs 3` Expected: выход 0 у обоих;
время `push` — в отчёт, `C` поправлен, если ярус вышел из 15 с.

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
`dart pub get` в `packages/async_job` и `packages/solo`, шаг
`python3 tool/invariants.py push` с `timeout-minutes: 6`, затем «Nothing
drifted», как у `trace`. В задании `docs` — шаг
`python3 -m unittest tool/invariants_test.py`. Комментарий над заданием — что
оно доказывает и чего нет, как у соседних; число заданий в шапке файла —
восемь.

- [ ] **Шаг 2: неделя**

В `model-full.yml` — отдельное задание `invariants` вне матрицы модели,
со своей матрицей `item: [full, mutations]`, `timeout-minutes: 120`, без Java:
`python3 tool/invariants.py ${{ matrix.item }}`. Шапка файла говорит о нём.

- [ ] **Шаг 3: прогон на CI**

Ход только после слова владельца о push: без push CI не идёт. До того —
локально все команды задания из корня на чистой копии.

Run: `python3 tool/invariants.py push && python3 -m unittest
tool/invariants_test.py` Expected: выход 0.

- [ ] **Шаг 4: документы**

- `AGENTS.md`, «Проверки»: задание `invariants` в списке заданий (их восемь),
  что оно гоняет; ярусы и команды `invariants.py`; формат `mutations.txt`
  и `known.txt`; когда гонять руками — после правки `packages/async_job/lib/`
  или `packages/solo/lib/src/` — `push`, после правки инструмента или его
  таблиц — `mutations`; намеренная перемена поведения правит оракул и таблицу
  тем же коммитом; дефект — `known.txt` и вопрос владельцу; seed, на котором
  `full` нашёл нарушение, после разбора — в `seeds.txt`; `tool` в формате
  пакетов.
- `docs/architecture.md`, «Инварианты»: у каждого инварианта — метка оракула
  (`Cn`, `Sn`), который его проверяет, или «тесты и модель».
- Отчёт: перенос, числа путей и время ярусов, ложные тревоги с разбором,
  таблицы калибровки с итогом каждой строки, непойманные с причиной.
- Шапки дизайна и плана — «сделано» с коммитами; `handoff` — состояние.

Run: `python3 tool/reflow.py && python3 tool/reflow.py
docs/records/2026-12/<отчёт> && python3 tool/check_line_width.py && python3
tool/check_links.py` Expected: без замечаний.

- [ ] **Шаг 5: коммит**

```bash
git add .github/workflows AGENTS.md docs
git commit -m "ci: run the invariant checks in the gate and weekly"
```

### Финал

- [ ] Полный режим проверок пакетов: `async_job` и `solo` — `dart format`,
  `dart analyze --fatal-infos`, `dart test`; пример `solo`; верхние пакеты
  с оверрайдами (их анализ видит `solo`).
- [ ] Пол: `tool/archive_floor.py stage` и `run` на 3.38.1 в копии на коммите —
  тесты входов не попали в архивы.
- [ ] Ревью всей работы — codex `gpt-6.2-sol:xhigh`, если его пул вернулся,
  иначе свежий Claude Opus без истории; не больше трёх кругов.
