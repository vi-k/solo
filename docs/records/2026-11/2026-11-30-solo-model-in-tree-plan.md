> **Состояние на 2026-11-30:** план прошёл независимое ревью и одобрен
> владельцем в тот же день словами «одобряю, исполняй по задачам с ревью»;
> сделан целиком: «docs: record the rerun of the solo queue model before the
> move» (`d497b243`), «feat: move the solo queue model into the tree»
> (`ac234807`), «feat: check the mutations of the solo queue model»
> (`f489bb59`), «ci: run the solo queue model in the gate» (`e825c787`)
> и «fix: address the final review of the solo model move»; задача 5 — первый
> прогон на GitHub, зелёный, число частей и ярусы прежние, итог
> в `2026-11-30-solo-model-in-tree-report.md`.
> **Что это:** план работ по переезду модели очереди `solo` на TLA+ в дерево
> и в CI: перепрогон на нынешней модели, раннер, таблица мутаций, задания CI,
> документы.
> **Связанные записи:** `2026-11-30-solo-model-in-tree-design.md` (дизайн),
> `2026-11-28-solo-queue-tla-pass-callbacks-report.md` (модель),
> `2026-11-28-solo-queue-tla-accumulators-report.md` (мутации),
> `2026-11-30-solo-model-in-tree-report.md` (отчёт).

# Модель очереди solo в дереве и в CI: план работ

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** модель очереди `solo` лежит в `model/solo/`, гоняется командой
`python3 tool/model_check.py` и сторожится CI: на каждый пуш — очередь без
накопителей и мутации, раз в неделю и руками — долгие настройки.

**Architecture:** модель и её настройки переезжают из черновика без правок,
кроме одной: константа `FIXLINE` становится мутацией `lineKeepsStepping`.
Мутации описаны таблицей `model/solo/mutations.txt`; раннер собирает настройку
мутации из базовой подменой строк, запускает TLC и сверяет вердикт с таблицей.
CI зовёт тот же раннер: `gate.yml` — новое задание `model`, `model-full.yml` —
долгий ярус.

**Tech Stack:** TLA+ и TLC из выпуска `tlaplus/tlaplus` v1.7.4, Java 21 в CI
(11 и новее местно), Python 3 только со стандартной библиотекой, `unittest`,
GitHub Actions.

**Spec:** `docs/records/2026-11/2026-11-30-solo-model-in-tree-design.md`,
одобрен владельцем 2026-11-30 со всеми пятью предложениями. Дизайн — источник
правды; где план с ним расходится, прав дизайн, а расхождение пишется решением
исполнителя в отчёт.

## Global Constraints

- **Копия и ветка.** Работа идёт в копии `solo-pool` на ветке
  `worktree-solo-pool`, первой командой `git merge --ff-only main`. В `main` —
  `git merge --ff-only` после ревью всей работы. Пуш — только по слову
  владельца; задача 5 ждёт его.
- **TLC.**
  `https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar`,
  SHA-256 `936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88`, 2
  274 532 байта. Это тот же файл, на котором шли черновики, поэтому числа
  черновиков с ним сравнимы. Другой файл раннер не запускает.
- **Черновик** — рабочий каталог сессии, где модель жила до переезда; путь даёт
  исполнителю ведущая сессия. Его читают и гоняют, но в документы, коммиты
  и фикстуры его путь не попадает: на временное не ссылаются (`AGENTS.md`). Всё
  нужное из него переносится в дерево или в отчёт.
- **Флаги TLC** везде: `-deadlock`, `-XX:+UseParallelGC`, явный `-Xmx`,
  `-metadir` во временный каталог вне репозитория, который раннер удаляет после
  прогона. `-lncheck final` — только у настроек с `PROPERTIES` без мутации
  (`livefix`, `livep`): живые мутации TLC ловит промежуточной проверкой графа,
  с `final` он сперва обошёл бы всё пространство мутанта.
- **Длины трасс** мутаций — из записи pass-callbacks, а не из записи
  накопителей: у пяти мутаций с окном строки трасса стала на состояние длиннее.
- **Код по-английски**, включая комментарии в `.tla`, `.cfg`, таблице, `.yml`
  и питоне. Документы для владельца — по-русски. Скрипты `tool/` — только
  стандартная библиотека, шапка-докстринг с командой запуска, как
  у `tool/check_line_width.py`.
- **Машина занята** чужим TLC (`wide_traces`, около 12 ГБ и 8 ядер). Свои
  прогоны — фоновым режимом Bash, с `--heap` и `--jobs` раннера (или `-Xmx`
  и `-workers` в черновике): не больше шести потоков и 10 ГБ на всё сразу, пока
  чужой жив. Чужой процесс не трогать.
- **Ширина и заливка.** `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`; свежие записи в `docs/records/`
  заливаются по имени и проверяются `check_line_width.offenders`.
- **Коммиты** — Conventional Commits по-английски,
  с `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. Битый, чужой или недокачанный `tla2tools.jar` — в кэше или по `TLA2TOOLS`:
   раннер отказывается его запускать и говорит почему, а не гоняет TLC другой
   версии — тесты в задаче 2.
2. TLC оборвался: память, сигнал, ошибка разбора. Вывод без «No error has been
   found» никогда не читается как успех — тест в задаче 2.
3. Подмена строки в базовой настройке не нашла свою строку: раннер падает,
   а не гоняет базовую настройку под именем мутации — тест в задаче 3,
   на каждую подменяемую строку.
4. Части матрицы покрывают таблицу целиком и не пересекаются, при любом числе
   частей от 1 до числа строк и сверх него — тест в задаче 3.
5. Живая мутация уходит в TLC с одним свойством в `PROPERTIES`, без `SYMMETRY`
   и без `-lncheck final` — тест в задаче 3.

---

### Задача 1. Перепрогон на нынешней модели

Дизайн, раздел «Что ещё не прогнано на нынешней модели». Числа `old`, `pool`,
`lane` и четырёх живых мутаций сняты до окна строки; без свежих чисел переезд
сверять не с чем. Кода нет, итог — раздел отчёта.

**Files:**
- Create: `docs/records/2026-11/2026-11-30-solo-model-in-tree-report.md`

**Interfaces:**
- Produces: числа нынешней модели, по которым сверяются задачи 2 и 3: `queue`
  (бывший `old`) и `small` на `-workers 1` — сгенерировано, различных, глубина;
  `pool` и `lane` — вердикт, различных, время; живые мутации — вердикт,
  свойство, время на одном потоке без `-lncheck final`.

- [ ] **Шаг 1.** В черновике прогнать `old.cfg` и `small.cfg` с `-workers 1`,
  по одному, `FIXLINE = TRUE`. `small` на одном потоке — около 30–45 минут.
  Ожидается: «No error has been found» у обоих. Числа на одном потоке
  от прогона не зависят.
- [ ] **Шаг 2.** Прогнать `lane.cfg` и `pool.cfg` с `-workers 6 -Xmx10g`,
  по очереди. Ожидается: «No error has been found». Нарушение — стоп, доклад
  владельцу: это находка, а не помеха переезду.
- [ ] **Шаг 3.** Прогнать четыре живые мутации `noPumpOn*` ровно так, как их
  будет гонять раннер: `-workers 1`, без `-lncheck final`. Сборка — `livep.cfg`
  с `MUT`, тайминг и политика из таблицы живых мутаций записи накопителей;
  `PROPERTIES` — одно свойство: `NoStarve` у `noPumpOnUnlink`, `CloseEnds`
  у `noPumpOnDrainDrop`; у `noPumpOnDebounce` и `noPumpOnThrottle` падают оба —
  взять `CloseEnds` и проверить прогоном. Можно по две сразу. Ожидается:
  «Temporal properties were violated» у всех четырёх. Мутация, которая идёт
  дольше 30 минут, — решение исполнителя в отчёт: гонять её на нескольких
  потоках или в ручном ярусе.
- [ ] **Шаг 4.** Так же прогнать `livefound.cfg` с одним свойством: каким
  свойством и за сколько ловится `lineKeepsStepping` в живом виде.
- [ ] **Шаг 5.** Отчёт: шапка, раздел «Перепрогон на нынешней модели» с числами
  всех прогонов и командой, которой они сняты (команда — в тексте, без путей
  черновика). Залить, проверить ширину, закоммитить:
  `docs: record the rerun of the solo queue model before the move`.

### Задача 2. Модель в дереве и раннер одной настройки

**Files:**
- Create: `model/solo/SoloQueue.tla`, `model/solo/queue.cfg`,
  `model/solo/small.cfg`, `model/solo/two.cfg`, `model/solo/both.cfg`,
  `model/solo/pool.cfg`, `model/solo/lane.cfg`, `model/solo/livefix.cfg`,
  `model/solo/livep.cfg`
- Create: `tool/model_check.py`
- Test: `tool/model_check_test.py`, готовые выводы TLC —
  `tool/model_check_fixtures/*.txt`

**Interfaces:**
- Consumes: числа `queue` из задачи 1.
- Produces (`tool/model_check.py`):
  - `Verdict` — `dataclass(frozen=True)`: `kind: str` — одно из `ok`,
    `invariant`, `temporal`, `deadlock`, `parse_error`, `out_of_memory`,
    `unknown`; `invariant: str | None`; `steps: int | None`;
    `generated: int | None`; `distinct: int | None`; `depth: int | None`.
  - `parse_tlc_output(text: str) -> Verdict` — `steps` — число строк `State N:`
    трассы без строки `Stuttering`.
  - `check_config(text: str) -> None` — `ValueError`, если в настройке вместе
    `SYMMETRY` и `PROPERTIES`.
  - `java_major(version_text: str) -> int` — из вывода `java -version`:
    `openjdk version "26.0.2"` — 26, `java version "1.8.0_382"` — 8.
  - `tlc_jar() -> pathlib.Path` — путь из `TLA2TOOLS`, иначе
    `~/.cache/solo-model/tla2tools-<sha256>.jar`; кэша нет — скачивает с адреса
    из `TLA2TOOLS_URL` (по умолчанию адрес из Global Constraints) во временное
    имя рядом и переименовывает только после сверки суммы. Файл с другой
    суммой — `RuntimeError` с обеими суммами и путём в тексте; файл в кэше
    раннер не удаляет сам.
  - `run_tlc(cfg_text: str, *, name: str, workers: int | str, heap_mb: int,
    final_liveness: bool) -> tuple[Verdict, pathlib.Path]` — пишет настройку
    во временный каталог, зовёт `check_config`, запускает TLC
    на `MODEL_DIR / SPEC`, удаляет `metadir`; второе — путь к полному выводу
    TLC в каталоге из `MODEL_LOG_DIR` или во временном.
  - `MODEL_DIR = <корень>/model/solo`, `SPEC = "SoloQueue.tla"`.
  - CLI: `run NAME [--workers N] [--heap MB]`; перед запуском — проверка Java
    11 и новее через `java_major`. Код выхода 0 только при `ok`.

- [ ] **Шаг 1. Готовые выводы.** Сложить в `tool/model_check_fixtures/` выводы
  TLC из черновика: успех (`small.log`), инвариант (`found.log`), живость
  (`livefound.log`). Вырезать из них строки `Parsing file`, `Running…` с pid
  и ОС и всё, где есть абсолютный путь. Написать руками три коротких: «Deadlock
  reached», ошибка разбора («Semantic errors» или «Parse Error»),
  `java.lang.OutOfMemoryError`. Плюс вывод, оборванный посреди прогона.
- [ ] **Шаг 2. Падающие тесты** в `tool/model_check_test.py`:
  - `test_success` — `kind == "ok"`, `generated == 13404016`,
    `distinct == 2616239`, `depth == 22`;
  - `test_invariant` — `kind == "invariant"`, `invariant == "NoIdleStall"`,
    `steps == 7`, `generated == 1167065`, `distinct == 245751`;
  - `test_temporal_does_not_count_stuttering` — `kind == "temporal"`,
    `steps == 7` (в выводе есть `State 8: Stuttering`);
  - `test_deadlock`, `test_parse_error`, `test_out_of_memory` — свой `kind`;
  - `test_cut_off_output_is_never_ok` — `kind == "unknown"`;
  - `test_symmetry_with_properties_is_refused` — `check_config` бросает
    `ValueError`; без `PROPERTIES` — не бросает;
  - `test_java_major` — 26 и 8 на двух строках выше;
  - `test_jar_with_another_sum_is_refused` — `TLA2TOOLS` на временный файл
    с чужим содержимым: `RuntimeError`, в тексте обе суммы;
  - `test_cached_jar_with_another_sum_is_refused` — домашний каталог подменён
    временным, в кэше файл с чужим содержимым: `RuntimeError`;
  - `test_download_keeps_nothing_on_a_wrong_sum` — `TLA2TOOLS_URL` на `file://`
    временного файла с чужим содержимым: `RuntimeError`, в кэше после вызова
    нет ни файла, ни временного имени;
  - `test_fixtures_hold_no_absolute_paths` — ни в одной фикстуре нет `/Users/`,
    `/private/`, `/home/`, `/tmp/`.

  Запуск: `python3 -m unittest tool/model_check_test.py`. Ожидается: падение
  на импорте `model_check`.
- [ ] **Шаг 3.** Скопировать `SoloQueue.tla` и настройки из черновика
  в `model/solo/` без правок; `old.cfg` ложится как `queue.cfg`. `FIXLINE` пока
  остаётся. Сверка копии — `cmp` с черновиком по каждому файлу.
- [ ] **Шаг 4.** Написать раннер по интерфейсам выше. `-Xmx` по умолчанию — три
  четверти памяти машины (`os.sysconf`), поделённые на число одновременных TLC;
  `--heap` его заменяет.
- [ ] **Шаг 5.** Тесты зелёные: `python3 -m unittest tool/model_check_test.py`.
- [ ] **Шаг 6. Сверка с задачей 1.**
  `python3 tool/model_check.py run queue --workers 1 --heap 4096`. Ожидается:
  `ok` и числа `queue` задачи 1, совпадающие точно. `small` здесь не гоняется:
  файлы совпали побайтно, а `small` на одном потоке проверяет задача 3, уже
  после правки.
- [ ] **Шаг 7.** Коммит: `feat: move the solo queue model into the tree`.

### Задача 3. FIXLINE — мутация, таблица мутаций

**Files:**
- Modify: `model/solo/SoloQueue.tla` — константа `FIXLINE` уходит,
  `MUT = "lineKeepsStepping"` даёт старое поведение
- Modify: все `model/solo/*.cfg` — строка `FIXLINE` уходит
- Create: `model/solo/mutations.txt`
- Modify: `tool/model_check.py`, `tool/model_check_test.py`

**Interfaces:**
- Consumes: `parse_tlc_output`, `run_tlc`, `check_config` из задачи 2.
- Produces:
  - Таблица: восемь полей через пробелы —
    `name kind base setup accs expected steps tier`. `kind` — `inv` или `live`;
    ключ строки — пара `name` и `kind`, она же в именах файлов вывода
    (`<name>-<kind>`). `accs` — `all` (как в `base`), `none` (`ACCS = {}`) или
    `TIMING/POLICY` либо `TIMING/POLICY/cn`: одна `ATIMES`, одна `APOLS`,
    а `cn` ещё и `ACNS = {TRUE}`. `steps` — число у `inv`, `-` у `live`.
    `tier` — `push` или `full`.
  - `Mutation` — `dataclass(frozen=True)`: `name`, `kind`, `base`, `setup`,
    `accs`, `expected: str`, `steps: int | None`, `tier: str`.
  - `load_mutations(path: pathlib.Path) -> list[Mutation]` — строки с `#`
    и пустые пропускаются; неверное число полей, неизвестный `kind`, `tier` или
    `accs`, повтор ключа — `ValueError` с номером строки.
  - `mutation_config(base_text: str, m: Mutation) -> str` — подменяет `MUT`,
    `SETUP` и поля накопителя по `accs`; у `live` оставляет в `PROPERTIES` одно
    `m.expected`. Каждая подмена, не нашедшая своей строки, — `ValueError` с её
    именем.
  - `shard(items: list, k: int, n: int) -> list` — часть `k` из `n`, по кругу:
    элемент `i` идёт в часть `i % n + 1`.
  - CLI: `mutations [--shard K/N] [--tier push|full] [--kind inv|live] [--only
    NAME ...] [--jobs J] [--heap MB]` — по одному потоку TLC на мутацию, `J`
    мутаций сразу (по умолчанию — число ядер), без `-lncheck final`; таблица
    в консоль; код выхода 0, если каждая поймана своим `expected` и у `inv`
    трассой длины `steps`.

- [ ] **Шаг 1. Падающие тесты:**
  - `test_table_rejects_a_bad_line` — короткая строка, неизвестный `kind`,
    неизвестный `accs`, повтор ключа: `ValueError` с номером строки;
  - `test_each_missing_line_is_refused` — по базе без каждой из строк `MUT`,
    `SETUP`, `ACCS`, `ATIMES`, `APOLS`, `ACNS`, `PROPERTIES` (там, где мутация
    её подменяет): `mutation_config` бросает `ValueError`;
  - `test_live_mutation_keeps_one_property` — из `livep.cfg`
    с `CloseEnds NoStarve` выходит `PROPERTIES` с одним `NoStarve`, без
    `SYMMETRY`, и `check_config` на итоге не бросает;
  - `test_live_mutation_runs_without_final_liveness` — команда TLC, которую
    раннер собирает для живой мутации, не содержит `-lncheck`;
  - `test_accs` — `none` даёт `ACCS = {}`; `throttle/join/cn` даёт
    `ATIMES = {"throttle"}`, `APOLS = {"join"}`, `ACNS = {TRUE}`;
    `debounce/replace` оставляет `ACNS` как в базе;
  - `test_shards_cover_the_table_once` — для `n` от 1 до 40 объединение частей
    равно списку, части не пересекаются.
- [ ] **Шаг 2.** Убрать `FIXLINE` из модели и настроек, добавить
  `lineKeepsStepping` в `MUT`: та же формула, что давала `FIXLINE = FALSE`.
- [ ] **Шаг 3. Таблица** `model/solo/mutations.txt`, 33 строки:
  - 27 `inv` из записи накопителей, инварианты — оттуда, длины трасс —
    из записи pass-callbacks (`noPumpOnEnd` 9, `noPumpOnUnlink`
    и `noPumpOnDrainDrop` 7, `noPumpOnDebounce` и `noPumpOnThrottle` 6,
    у остальных — как в записи накопителей);
  - `lineKeepsStepping inv` — `NoIdleStall`, 7;
  - пять `live` — четыре `noPumpOn*` и `lineKeepsStepping`, тайминг, политика
    и свойство — из задачи 1.

  `laneTwo` и `drainEndsEarly` — `setup` `lane`; `poolOverfill` — `base`
  `pool`, `accs` `none`; `dropStopsInterval` — `base` `pool`, `accs`
  `throttle/join/cn`. Ярус `full` — у `dropStopsInterval` и у всех `live`,
  у остальных `push`.
- [ ] **Шаг 4.** Раннер: `load_mutations`, `mutation_config`, `shard`, команда
  `mutations`. Тесты зелёные.
- [ ] **Шаг 5. Сверка правки** (дизайн, раздел о `FIXLINE`).
  `python3 tool/model_check.py mutations --only lineKeepsStepping --kind inv` —
  `NoIdleStall`, 1 167 065 сгенерированных, 245 751 различных, глубина 7, как
  у `found` в черновике. `run queue --workers 1` и `run small --workers 1`
  (около 30–45 минут) — числа задачи 1 точно.
- [ ] **Шаг 6.** `python3 tool/model_check.py mutations --tier push --jobs 6`
  и `--tier full --jobs 6`, в фоне. Ожидается: каждая мутация поймана своим
  `expected`, длины трасс сходятся. Время каждой — в отчёт.
- [ ] **Шаг 7.** Коммит: `feat: check the mutations of the solo queue model`.

### Задача 4. Задания CI и документы

**Files:**
- Modify: `.github/workflows/gate.yml` — задание `model`, шаг теста раннера
  в `docs`, шапка файла
- Create: `.github/workflows/model-full.yml`
- Modify: `tool/model_check.py` — команда `tier`
- Modify: `AGENTS.md`, `docs/handoff.md`,
  `docs/records/2026-11/2026-11-30-solo-model-in-tree-design.md` (шапка),
  `docs/records/2026-11/2026-11-28-solo-queue-tla-pass-callbacks-report.md`
  (шапка), отчёт

**Interfaces:**
- Consumes: команды `run` и `mutations` из задач 2 и 3.
- Produces: CLI `tier push [--shard K/N]` — `run queue` в части 1
  и `mutations --tier push --shard K/N`; `tier full --item NAME` — `run NAME`
  для `small`, `lane`, `two`, `pool`, `both`, `livefix` или
  `mutations --tier full` для `NAME = mutations`.

- [ ] **Шаг 1.** `tier` в раннере; местно
  `python3 tool/model_check.py tier push --shard 1/3` зелёный.
- [ ] **Шаг 2. Задание `model`** в `gate.yml`: `runs-on: ubuntu-26.04`,
  `timeout-minutes: 20`, матрица `shard: [1, 2, 3]`, `fail-fast: false`; шаги —
  checkout, `actions/setup-java` (Temurin 21, мажорная версия действия —
  текущая, как у соседних действий), `actions/cache` на `~/.cache/solo-model`
  с ключом по сумме TLC,
  `python3 tool/model_check.py tier push --shard ${{ matrix.shard }}/3`
  с `MODEL_LOG_DIR=$RUNNER_TEMP/model-logs`, при падении —
  `actions/upload-artifact` этого каталога. Комментарий над заданием — почему
  три части и что уходит в `model-full.yml`, в манере соседних комментариев.
  Шапку файла («Five jobs rather than one») — на шесть заданий.
- [ ] **Шаг 3.** В задании `docs` — шаг
  `python3 -m unittest tool/model_check_test.py`.
- [ ] **Шаг 4. `model-full.yml`:** `workflow_dispatch`
  и `schedule: cron "0 2 * * 1"`; матрица `item` — `small`, `lane`, `two`,
  `pool`, `both`, `livefix`, `mutations`; `fail-fast: false`;
  `timeout-minutes: 360`; те же Java, кэш и выгрузка логов; своя группа
  `concurrency` с `cancel-in-progress: false`, чтобы ручной запуск не убил
  шестичасовой. Тот же образ `ubuntu-26.04`, что в `gate.yml`, и абзац шапки
  `gate.yml` об образе — на оба файла.
- [ ] **Шаг 5. Документы.** `AGENTS.md`, «Проверки»: шесть заданий вместо пяти,
  в описании `docs` — ещё один тест `tool/` (тест раннера); абзац о модели: где
  лежит, что гоняет `model`, что `model-full.yml`, что `livep` гоняют руками
  перед выпуском, где менялся насос, и после правки модели, команды раннера.
  `docs/handoff.md` — модель в дереве; вопрос «брать ли ступень 2 на `solo`»
  закрыт словом владельца 2026-11-30. Шапки дизайна и записи pass-callbacks —
  источник правды теперь `model/solo/SoloQueue.tla`. Отчёт — раздел о переезде
  и итог сверки.
- [ ] **Шаг 6. Проверки.** `python3 tool/reflow.py --check`,
  `python3 tool/check_line_width.py`, `python3 tool/check_links.py`,
  `python3 -m unittest tool/model_check_test.py`; синтаксис обоих `.yml` —
  `actionlint` (местно его нет, ставится `brew install actionlint`).
- [ ] **Шаг 7.** Коммит: `ci: run the solo queue model in the gate`.

### Задача 5. Первый прогон на раннере

Только после слова владельца «запушь». До него задача не начинается.

- [ ] **Шаг 1.** Пуш `main`, затем ручной запуск `model-full.yml`
  (`gh workflow run model-full.yml`).
- [ ] **Шаг 2.** Время каждой части `model` и каждого задания
  `model-full.yml` — из `gh run view`. Если часть `model` идёт дольше 10 минут,
  число частей растёт так, чтобы самая долгая укладывалась; если задание
  полного яруса упёрлось в потолок — оно уходит в ручные, как `livep`.
- [ ] **Шаг 3.** Отчёт: время на раннере, принятое число частей, что изменилось
  в ярусах. Шапки плана, дизайна и отчёта — «сделано». Коммит
  `docs: record the first run of the solo queue model in CI`, при смене
  частей — вместе с правкой `gate.yml`.
