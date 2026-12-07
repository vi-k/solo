> **Состояние на 2026-12-07:** одобрен владельцем («план одобряю, делай сам.
> ревью codex astra») и исполнен в сессии: задача 1 — `22602636`, задача 2 —
> следующий коммит; ревью codex — `2026-12-07-riverpod-page-bridge-review-report.md`, C1 и I1–I4 исправлены, M1 и M2 ждут владельца; в `main` локально, не отправлено.
> **Что это:** план работ по `2026-12-07-riverpod-page-bridge-design.md` —
> страница `solo` под riverpod оставляет мост и его цену.
> **Связанные записи:** `2026-12-07-riverpod-page-bridge-design.md`,
> `2026-12-07-riverpod-page-narrowing-design.md`.

# «solo under riverpod» — встраивание: план

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps
> use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `packages/solo/doc/riverpod.md` держит мост контроллера под
провайдером и его цену, без разделов о камере, форме и цене; всё, что на них
ссылалось, починено.

**Architecture:** страница, её перевод, стенд `tool/riverpod_snippets.py`
и README `solo` меняются одним коммитом: стенд требует, чтобы каждый dart-блок
страницы вошёл в драйвер, и печатает трассы, которые `tool/check_traces.py`
сверяет со страницей, а README ссылается на якорь уходящего раздела,
и `check_links.py` без его правки краснеет. Вторым коммитом — CHANGELOG,
решения и шапки записей.

**Tech Stack:** Markdown, Python-стенд, Dart (riverpod 3.5, `solo` из дерева).

**Spec:** `docs/records/2026-12/2026-12-07-riverpod-page-bridge-design.md`.

## Global Constraints

- Ширина 79, перенос жадный: `python3 tool/reflow.py`, `--check`
  и `python3 tool/check_line_width.py`; свежие записи — `reflow.py <файл>`.
- Правка английского документа идёт с правкой перевода тем же коммитом:
  `python3 tool/check_translations.py`.
- Изменённые абзацы `docs/ru/` и `README.ru.md` — через линтер
  `~/.claude/skills/humanizer--ru/scripts/lint.py`, смотреть только `ERROR`.
- Ссылки и якоря: `python3 tool/check_links.py`.
- Коммиты — Conventional Commits, по-английски,
  с `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; перед коммитом
  `git status`, чужого не брать.
- Не трогать: `packages/async_job/doc/riverpod-and-bloc.md`,
  `packages/solo/doc/vs-bloc.md`, `packages/solo/doc/bloc.md`.
- Push — только по слову владельца.

## Review Focus

1. Ссылка на якорь ушедшего раздела где угодно в дереве, включая русские якоря
   `README.ru.md` и перевод страницы: `check_links.py` и `grep` по трём именам
   разделов в задаче 1, шаг 9, и в задаче 2, шаг 3.
2. Трасса моста на 80 мс на странице, которую не печатает ни один драйвер:
   `check_traces.py` в задаче 1, шаг 6.
3. `Camera` с `onClose` меняет поведение драйверов моста на 10 мс (уход
   во время открытия): `require` в `bridge` и `bridge_first` остаются и должны
   пройти, задача 1, шаг 6.
4. Строка «resource» таблицы ловушек ведёт на мост, где теперь и `discard`,
   и `onClose`, — проверка глазами в задаче 1, шаг 4.
5. Сайт собирает страницы из `doc/` и перевода: сборка `tool/build_site.py`
   в задании `docs`, задача 2, шаг 3.

---

### Task 1: страница, перевод, стенд и README

**Files:**
- Modify: `tool/riverpod_snippets.py`
- Modify: `packages/solo/doc/riverpod.md`
- Modify: `docs/ru/solo/riverpod.md`
- Modify: `packages/solo/README.md:337`, `:379-382`
- Modify: `packages/solo/README.ru.md:347`, `:390-392`

**Interfaces:**
- Produces: страница с разделами «A controller under a provider» и «What you
  take on»; якорь `#a-controller-under-a-provider` для таблицы ловушек и для
  README в задаче 2.

- [ ] **Step 1: Стенд под новую страницу (RED)**

В `tool/riverpod_snippets.py`:
- убрать `CAMERA_SECTION`, `FORM`, `PRICE`, драйверы `camera_naive`,
  `camera_flag`, `camera_late`, `camera_on_close`, `closing_join`,
  `form_unguarded`, `form_mutation`, `form_droppable`, `form_cancelled`,
  `saved_price_first`, `saved_price_after` и всё, что служило только им
  (`WATCHER`, `MUTATION_HEAD`, `FORM_STATES`, подделки формы и цены,
  `price_scenario` и прочее — по отсутствию других пользователей);
- `CLOSING = HEAD + STATES + CAMERA + ANSWER`;
- `price_read` → `cost_read`, `price_invalidate` → `cost_invalidate`,
  заголовок-комментарий над ними — `# -- what you take on`;
- `camera_join` остаётся с `CAMERA`; строку
  `// ignore_for_file: unreachable_from_main` и комментарий над ней убрать,
  если анализатор в шаге 6 скажет, что игнор лишний: `onClose` читает
  `Ready.device`;
- в драйвере `bridge` после `leave(10)` и его `require` — второй уход:

```dart
  final late = await leave(80);
  require(late is Done, 'the opening was over: $late');
  require(alive.isEmpty, 'onClose closes the open device: $alive');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
```

- в docstring модуля ничего о камере, форме и цене не остаётся.

- [ ] **Step 2: Прогнать стенд — должен упасть**

Run: `python3 tool/riverpod_snippets.py "$W"` (W — новый пустой каталог вне
репозитория). Expected:
`AssertionError: blocks of the page no driver builds: [...]` — блоки камеры,
формы и цены ещё на странице.

- [ ] **Step 3: Страница — убрать три раздела**

В `packages/solo/doc/riverpod.md` удалить целиком разделы «A camera closed when
the screen goes», «A form sent once», «A price riverpod reads and a controller
saves».

- [ ] **Step 4: Страница — вступление**

- Таблица ловушек: строки о форме и цене удалить; строка «A resource taken
  before its cleanup is registered» ведёт
  на `[A controller under a provider](#a-controller-under-a-provider)`;
  остальные строки — как есть.
- Предложение «Each section opens with the version riverpod's own API leads to
  and shows what that code does.» заменить: страница показывает мост и его
  цену, а сравнение сценариев — на странице
  [solo and bloc, side by side](vs-bloc.md). Предложение о трассах («The states
  and traces under the fragments are what the code prints when it runs.»)
  остаётся.

- [ ] **Step 5: Страница — мост и цена**

- Блок `Camera` раздела «A controller under a provider» получает `onClose`
  из удалённого раздела — тот же код:

```dart
  @override
  void onClose() {
    if (currentState case Ready(:final device)) {
      unawaited(device.close());
    }
  }
```

- Абзац под блоком дополняется одной-двумя фразами: устройство в `Ready`
  принадлежит контроллеру, `close()` его не закрывает, `onClose` закрывает,
  когда все задачи контроллера кончились; ссылка
  на [Disposing of the camera](camera.md#disposing-of-the-camera) переезжает
  сюда.
- Трасса под «Removing the listener» получает вторую половину — уход на 80 мс,
  в той форме, что напечатает `bridge` (шаг 6), — и фраза о ней: открытие
  кончилось `Done`, и устройство закрыл `onClose`.
- В «What you take on» удалить предложение «`Policy.droppable` loses the
  arguments of a second call, as the form shows.»; абзац с ним залить заново.

- [ ] **Step 6: Стенд зелёный, трассы сверены**

Run (из корня; `W` из шага 2):

```sh
python3 tool/riverpod_snippets.py "$W"
cd "$W/riverpod_check" && dart pub get && dart analyze --fatal-infos bin/v
: > "$W/riverpod.out"
for f in bin/v/*.dart; do dart run "$f" | tee -a "$W/riverpod.out"; done
cd - && python3 tool/check_traces.py packages/solo/doc/riverpod.md "$W/riverpod.out"
```

Expected: генератор пишет файлы без `AssertionError`; `No issues found!`;
каждый драйвер доходит до конца без `require`-ошибки; `check_traces` без
расхождений. Расхождение трассы — правится страница по выводу драйвера,
не драйвер.

- [ ] **Step 7: Перевод**

`docs/ru/solo/riverpod.md` — те же удаления и правки, код блоков — байт в байт
с английским, кроме комментариев. Run: `python3 tool/check_translations.py` →
`no differences`. Изменённые абзацы — через линтер `humanizer--ru`, 0 `ERROR`.

- [ ] **Step 8: README**

- Строка таблицы страниц (`README.md:337`): «A controller under a provider: the
  bridge and what the controller costs there»; перевод — так же.
- Абзац «A command over one entity of such a family…» под таблицей «Where
  another package fits better» (`README.md:379-382`) и его перевод
  (`README.ru.md:390-392`) — удалить. Изменённые строки `README.ru.md` — через
  линтер `humanizer--ru`.

- [ ] **Step 9: Проверки документов**

Run: `python3 tool/reflow.py && python3 tool/reflow.py --check && python3
tool/check_line_width.py && python3 tool/check_links.py`, затем `grep -rn
"a-camera-closed\|a-form-sent-once\|a-price-riverpod" packages docs/ru site/src
2>/dev/null` (`rtk proxy grep`). Expected: все проверки зелёные; `grep` находит
только записи `CHANGELOG.md` прошлых выпусков и их перевод — это история. Сайт
(`site/src`) генерируется, руками не правится.

- [ ] **Step 10: Commit**

```bash
git add tool/riverpod_snippets.py packages/solo/doc/riverpod.md docs/ru/solo/riverpod.md packages/solo/README.md packages/solo/README.ru.md
git commit -m "docs: keep the bridge and its cost on the solo page under riverpod"
```

### Task 2: CHANGELOG, решения и записи

**Files:**
- Modify: `packages/solo/CHANGELOG.md`, `docs/ru/solo/CHANGELOG.md`
- Modify: `docs/settled.md` (решения 133 и 157)
- Modify: шапки `2026-12-07-riverpod-page-narrowing-design.md`,
  `2026-11-19-riverpod-second-phase-census-report.md`,
  `2026-12-07-riverpod-page-bridge-design.md` и этого плана; `docs/handoff.md`

**Interfaces:**
- Consumes: страница и README из задачи 1.

- [ ] **Step 1: CHANGELOG**

Под `## Unreleased` `packages/solo/CHANGELOG.md` — новый раздел
`### Documentation` после `### Fixed`, одна запись: «`doc/riverpod.md` keeps
the bridge of a controller under a provider and what it costs; the sections on
a camera, a form and a price are gone, and the side-by-side scenarios stay on
`doc/vs-bloc.md`.» Перевод — в `docs/ru/solo/CHANGELOG.md` под «Не выпущено»,
раздел «Документация» после «Исправлено», как в прошлых выпусках перевода.

- [ ] **Step 2: Решения и шапки**

- Решение 133: фраза о `doc/riverpod.md` — страница встраивания: мост и его
  цена, без сравнений с одним riverpod; дополнение «Пересмотрено 2026-12-07
  по слову владельца «бери вариант 1: оставить мост и цену»» со ссылкой на обе
  записи; там же — что решение 142 о перестройке страниц перекрыто этим словом.
- Решение 157: «Связку показывает раздел `riverpod.md` …» заменить: кеш сервера
  у riverpod, связки на странице больше нет (дата и ссылка на дизайн); «рецепта
  фасада свежести нет» остаётся.
- Шапки: дизайн сужения — «пересмотрен: вариант 1,
  `2026-12-07-riverpod-page-bridge-design.md`»; перепись — «вторая фаза закрыта
  без новых разделов»; дизайн и план встраивания — «сделано» с коммитами.
- `docs/handoff.md`: работа сделана, не отправлена.

- [ ] **Step 3: Проверки**

Run: `python3 tool/reflow.py && python3 tool/reflow.py --check && python3
tool/check_line_width.py && python3 tool/check_links.py && python3
tool/check_translations.py`, линтер `humanizer--ru` по изменённым абзацам
перевода CHANGELOG, ширина изменённых записей `docs/records/`, затем задание
`docs` целиком, как в `gate.yml` (питоновские проверки, их сторожа,
`tool/build_site.py` и `build_site_test.py`), и `dart test` в `packages/solo`
(README `solo` изменён в задаче 1 без сторожей, но прогон дешёвый). Expected:
всё зелёное; `grep` из задачи 1, шаг 9, находит только историю CHANGELOG.

- [ ] **Step 4: Commit**

```bash
git add packages/solo/CHANGELOG.md docs/ru/solo/CHANGELOG.md docs/settled.md docs/handoff.md docs/records/2026-12/ docs/records/2026-11/2026-11-19-riverpod-second-phase-census-report.md
git commit -m "docs: record the riverpod page as the bridge and its cost"
```

### После задач

Ревью готовой работы свежим агентом Opus в своей копии дерева: страница
читается сама по себе, ничего не обещает о сравнении, стенд держит каждый блок,
ссылок на ушедшие разделы нет. Отчёт — запись
`2026-12-07-riverpod-page-bridge-review-report.md` с вердиктами.
