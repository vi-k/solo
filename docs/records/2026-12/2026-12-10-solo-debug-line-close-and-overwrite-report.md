> **Состояние на 2026-12-10:** сделано, не отправлено: `d7b238fb` и правка
> по ревью Opus (Codex стоял по лимиту), три Minor закрыты тестами, коммит
> с этим разделом. Правка находок 2 и 8
> `2026-12-02-solo-debug-line-order-report.md` по слову владельца; выпуск —
> `solo` 2.2.1, по слову владельца.
> **Что это:** отчёт о правке записи после закрытия из отладочной строки
> и пропавшего предупреждения о перезаписи чужой линии.
> **Связанные записи:** `2026-12-02-solo-debug-line-order-report.md` (находки
> 2 и 8), `2026-12-02-solo-debug-line-holes-report.md` (дыры того же рода).

# Запись после закрытия и пропавшее предупреждение

## Что было

Обе дыры — колбэк `Solo.debug`, который зовёт API посреди записи состояния.

**Запись после закрытия.** `externalSetState` проверяет закрытие, затем говорит
строку `externalSetState: X`, а `_setState` — строку `state: X`. Колбэк любой
из двух, который закрывает пустой контроллер и прокручивает микрозадачи
`fakeAsync`, даёт закрытию кончиться до записи. Зонд на `fbb32a7e`:

| Где колбэк закрыл | Исход |
|---|---|
| строка `externalSetState: 1` | `AssertionError` из `_setState`; без `assert` состояние сдвигалось бы |
| строка `state: 1` | `finished=true state=1`: окончательное состояние сдвинуто |

Без прокрутки микрозадач в колбэке не дойти: закрытие пустого контроллера
кончается микрозадачей позже.

**Пропавшее предупреждение.** `emit` спрашивает `_wroteSinceSeen` до строки
`state:`. Колбэк строки будит задачу другой линии — хватает `Completer.sync()`,
`fakeAsync` не нужен, — она пишет, и `emit` затирает её запись молча. Зонд
на двух линиях:

```text
Job(reload) emit: 1
state: 1
Job(like) emit: 10
state: 10
```

Контроллер на `1`, запись `like` потеряна, строки
`Job(reload) emit over a write of lane …` нет, хотя `doc/lanes.md` её обещает.
Дыра — от `7fbc0da`, когда строка `state:` переехала до записи.

## Решение владельца

Разбор с зондами и ценой правки владелец принял словами «делай правку обеих,
потом ревью».

## Что сделано

- `SoloController._checkWritable(emitter)` — проверка закрытия: внешняя запись
  получает `StateError`, запись задачи — `assert`, как прежде. Её зовут
  `externalSetState` до своей строки и `_setState` до строки `state:` и после
  неё.
- `_setState` получил флаг `emitted`: для записи `emit` после строки `state:`
  он заново спрашивает о чужой записи, но считает только записи, сделанные
  во время строки (`_wroteSinceSeen(job, after: before)`). Уже сказанное
  до строки не повторяется.
- Текст предупреждения переехал из `emit` в `SoloController._sayWroteSince`:
  его зовут оба места.
- Записи в `### Fixed` нового раздела `Unreleased` `packages/solo/CHANGELOG.md`
  и в перевод `docs/ru/solo/CHANGELOG.md`. Отладочный вывод в публичный API
  не входит, но строка `queue has no ready jobs` в 2.2.0 уже стоит там же,
  и предупреждение описано в `doc/lanes.md`.
- Оверрайды на `solo` вернулись: у `async_job_lints`, `solo_lints`,
  `flutter_solo`, его примера и `camera_example`, «until solo 2.2.1 is
  published». У примера `solo` и генератора сверки `solo` и так путём.

Тесты — `packages/solo/test/debug_reentry_test.dart`, группа
`state from the state line`:

- `a state set after the line "externalSetState: 1" finished closing is
  refused` и то же для `"state: 1"` — `StateError`, контроллер закрыт на `0`,
  слушатели ничего не слышали. До правки оба красные: `AssertionError`
  и `null`.
- `an emit over a write of another lane made from its state line says so` —
  пять строк, последняя — предупреждение о линии `b`. До правки красный: четыре
  строки.
- `an emit told of a write before its state line is told once,
  whatever the line writes` — запись `externalSetState` из строки не повторяет
  уже сказанное предупреждение. Зелёный и до правки; сторожит порог `after`:
  мутация без него даёт две строки, тест красный.

## Проверки

- `packages/solo`: `dart format lib test` — `0 changed`,
  `dart analyze --fatal-infos` — `No issues found!`, `dart test` —
  `+3040: All tests passed!` (было `+3036`); после правки по ревью — `+3045`,
  `trace push` снова `trace: green`.
- `packages/solo/example`: `+112: All tests passed!`.
- Против `solo` из дерева: `async_job_lints` `+234`, `solo_lints` `+174`,
  `flutter_solo` `+344`, его пример `+6`, `camera_example` `+291`, генератор
  сверки `+62`.
- `python3 tool/model_check.py trace push` — `trace: green`, эталонный корпус
  не изменился.
- `python3 tool/check_translations.py` — `no differences`; линтер перевода —
  `0 errors`.

## Ревью

Один полный круг. Ревьюер — свежий агент Claude Opus без истории работы,
а не Codex: прогон `gpt-6.2-sol` на `xhigh` 2026-12-10 отказал через 9 с,
не выполнив ни одной команды, — «You've hit your usage limit … try again at Dec
14th, 2026 8:48 AM». Правило владельца на этот случай — ревью делает Opus.
Копия на `d7b238fb`, задание — все пути записи, порог `after`, порядок строк,
тексты, свои мутации против новых тестов. Отчёт ниже дословно, кроме путей
временных каталогов, заменённых на `<копия>` и `<каталог зондов>`; вердикты —
после каждой находки. P1 и P2 нет, поэтому круга по дельте нет: три Minor
исправлены и закрыты тестами по правилу кругов.

### Прогон ревьюера

Всё выполнялось в <копия> на d7b238fb, с TMPDIR=<каталог зондов>, тесты
и мутации — под nice -n 10. Отказов песочницы не было.

- `packages/solo`: `dart analyze --fatal-infos` → `No issues found!`;
  `dart test` → `+3040: All tests passed!`;
  `dart format --output=none --set-exit-if-changed lib test` →
  `Formatted 183 files (0 changed) in 0.63 seconds.`
- `packages/solo/example`: `dart test` → `+112: All tests passed!`
- Из корня: `python3 tool/check_translations.py` → `No differences`.
  `python3 tool/reflow.py --check` → `every paragraph is filled to 79 columns`.
  `python3 tool/check_line_width.py` →
  `no Markdown line over 79 columns, no blank line doubled`. Те же
  `reflow.py --check` и `check_line_width.py`
  на `2026-12-10-solo-debug-line-close-and-overwrite-report.md` дали те же
  строки. Две строки шире 79 в этой записи — это строки таблицы, они разрешены.
- Утверждения отчёта «до правки красные» проверил: подменил `lib/src/solo.dart`
  и `lib/src/job_context.dart` версиями из `fbb32a7e` и прогнал группу
  `state from the state line`. Итог `+5 -3: Some tests failed.`. Тест
  «"externalSetState: 1"» получил `Actual: _AssertionError:<... '!_finished':
  the state of a closed controller is final>`. Тест «"state: 1"» получил
  `Actual: <null>`. Тест emit получил 4 строки вместо 5. Тест «told once»
  на старом коде зелёный. Всё совпадает с отчётом. Файлы вернул копией.
- `trace push`, пол и пакеты против `solo` из дерева (lints, flutter_solo,
  camera_example) не запускал.

Зонды. Временный файл `packages/solo/test/zz_probe_review_test.dart` удалён,
`git status --short` после этого пуст. Итоги на HEAD:
- A. Колбэк строки `state: 1` у `emit` зовёт `close()` и `flushMicrotasks`.
  Вывод: `errors=[] state=1 closed=true fin=true outcome=Cancelled(closed)`.
  Закрытие ждёт задачу, assert не срабатывает.
- B. То же на строке `state: 7` коррекции `ifCancelled`. Вывод:
  `errors=[] state=7 fin=true outcome=Cancelled(manual)`, assert
  не срабатывает: `_done` у задачи завершается только после `finished()`.
- C. Пул `p` на два места: во время строки `state: 1` корня A пишет корень B.
  Вывод: `state=1` и строка
  `... emit over a write of another job of pool p ...`. На `fbb32a7e` вывод
  `overs=[]`.
- D. Во время строки пишет ребёнок той же задачи в пуле. Вывод: `overs=[]`, это
  верно: работа своя.
- E. Во время строки пишет линия b, потом внешняя запись. Одно предупреждение
  о линии b.
- F. Во время строки пишет b, потом из колбэка вложенный `emit` той же задачи.
  Одно предупреждение: его говорит вложенный `emit`, внешний не повторяет.
- G. Отказ после строки `externalSetState: 1`. Вывод:
  `Bad state: _Solo has finished closing, cannot set state`, строки
  `[externalSetState: 1, close, closed]`, строки `state:` нет. На `fbb32a7e` —
  `Failed assertion ... '!_finished'`.
- H. Задача читает состояние в момент записи (`ctx.emit(ctx.state + 1)`),
  а во время строки пишет b. Теперь предупреждение есть, на `fbb32a7e` его
  не было.
- J. Коррекция `ifCancelled` поверх записи b, сделанной во время её строки
  `state: 1`. Вывод: `state=1`, запись b (10) потеряна, предупреждения нет. Так
  и задумано: коррекции о перезаписи не спрашивали никогда.
- K, L — см. находку 1.

Мутации. Каждую вносил копией с возвратом и после каждой проверял, что
`git status` чист.
- M1: убрать проверку после строки `state:` (остаётся только проверка до неё).
  В `debug_reentry_test.dart` `+439 -1` — падает
  `a state set after the line "state: 1" finished closing is refused`. Поймана.
- M3: спрашивать после строки без порога `after`. Падает
  `an emit told of a write before its state line is told once...`. Поймана.
- M5: не спрашивать после строки вовсе. Падает
  `an emit over a write of another lane made from its state line says so`.
  Поймана.
- M2: убрать `_checkWritable(emitter)` до строки в `_setState`. Полный набор
  `+3051: All tests passed!` (3040 плюс 11 моих зондов). Выживает.
- M7: убрать `_checkWritable(null)` в `externalSetState` до его строки. Полный
  набор `+3051: All tests passed!`. Выживает.
- M4: спрашивать после строки и для коррекций (`if (emitted || correction)`).
  Полный набор `+3040: All tests passed!`. Выживает. На зонде J появляется
  строка `Job(A: A) emit over a write of lane b ...` у коррекции, а на HEAD её
  нет.
- M6: порог вместо прочтения (`final seen = after > 0 ? after : read;`). Полный
  набор `+3040: All tests passed!`. Выживает. На зонде F (с внешней записью
  до строки, чтобы порог был больше 0) предупреждение о b звучит дважды,
  а на HEAD — один раз.

### Находки

P1 и P2 нет. Закрытие после строки обычным кодом недостижимо. Запись задачи
до `_checkWritable` после закрытия не доходит (зонды A и B): `close` ждёт
`untilFinished` каждого корня, коррекция идёт внутри `finished()`,
до `_done.complete`, а ребёнка ждёт родитель. Законные пути проходят: `onClose`
зовётся до `_listeners = _closedListeners`, вложенные записи слушателей тоже
работают. Отказ после строки не оставляет следов: `_state`, ревизия,
`_unpublished` и права коррекции не тронуты. Остаётся только сказанная строка
`state: X` для записи, которой не было.

**1. Minor.** `SoloController._setState` и `_SoloContext.emit`
(lib/src/solo.dart, lib/src/job_context.dart): запись из колбэка самой строки
`emit over a write` по-прежнему затирается молча. Класс дыры из находки 8
закрыт только для строки `state:`.
- Механика, вариант 1: `before` берётся в `_setState`, то есть после
  предварительной строки `emit over`. Запись, которую будит колбэк этой строки,
  имеет ревизию не больше `before`, и проверка после строки её не видит.
- Механика, вариант 2: строку `emit over` после строки `state:` говорят уже
  после второй проверки, прямо перед `_state = next`. Запись из её колбэка
  не видит никто.
- Зонд K, линии a, b, c. A прочла, c записала 100, A пишет 1, колбэк строки
  `... lane c made ...` будит b. Строки: `Job(C) emit: 100`, `state: 100`,
  `Job(A) emit: 1`, `Job(A) emit over a write of lane c ...`,
  `Job(B) emit: 110`, `state: 110`, `state: 1`. Итог `state=1`, о записи b
  ни слова.
- Зонд L. Колбэк строки `... lane b made ...` (сказанной после `state: 1`)
  будит c. Строки: `... emit over a write of lane b ...`, `Job(C) emit: 110`,
  `state: 110`, дальше ничего. Итог `state=1`.
- Затрагивает только диагностику и только колбэк, который зовёт API.
- Предложение: брать порог в `emit` до первого `_sayWroteSince` и передавать
  его в `_setState`, а после строк спрашивать в цикле, пока ревизия
  не перестанет расти. Другой путь — записать границу в `docs/settled.md` рядом
  с решением 177: строки самого предупреждения не охраняются.

Вердикт: подтверждено тестом. Итог: исправлено по первому предложению. `emit`
берёт ревизию до своего первого предупреждения и передаёт её в `_setState`
параметром `emittedAfter` вместо флага `emitted`; после строки `state:`
`_setState` спрашивает в цикле, пока ревизия растёт, и каждый проход считает
только новые записи. Тест
`an emit over writes made from the lines of its own warnings says each`: три
линии, колбэк первого предупреждения будит `c`, колбэк второго — `b`; ждёт три
предупреждения — `b`, `c`, `b`. На `d7b238fb` красный: одно. Мутации «ревизия
после первого предупреждения» и «один проход вместо цикла» тест ловит.

**2. Minor, пробелы тестов.** Выжили четыре мутации из перечисленных выше.
- M2 и M7: ни один тест не держит, что отказанная запись не говорит лишних
  строк. Зонд G показывает, что сейчас строк
  `[externalSetState: 1, close, closed]` и `state:` среди них нет. Предложение:
  в оба теста закрытия добавить сравнение строк, например проверить, что
  `state: 1` нет у варианта `externalSetState: 1`; и обычный `externalSetState`
  после закрытия без строки `externalSetState:`.
- M4: ничто не держит, что коррекция не говорит «emit over». Предложение: тест
  по образцу зонда J.
- M6: ничто не держит `max(read, after)`. Предложение: тест по образцу зонда
  F — внешняя запись до строки, во время строки пишет b, затем вложенный `emit`
  той же задачи; ожидается ровно одна строка.
- Кроме того, путь после строки для пулов (`ownPool`, `pool`) тестом не покрыт,
  хотя зонд C показывает, что он работает.

Вердикт: принято. Итог: тесты добавлены, все зелёные и на `d7b238fb` и сторожат
правку. В тесте закрытия на строке `externalSetState: 1` нет строки `state: 1`
(ловит M2); `a state set once closing has finished says no line` (M7);
`a correction over a write made from its state line says nothing of it` (M4);
`an emit whose state line makes the job read again says nothing of what it
read` (M6); `an emit over a write of another root of its pool made from its
state line says so` — путь пула. Каждую мутацию я внёс на правке копией
и прогнал группу: все пойманы, как и M1, M5 и две мутации цикла из находки 1.

**3. Minor, тексты.**
- Dartdoc `_wroteSinceSeen` не упоминает новый параметр `after`.
- Комментарий в `_setState` «A lane its callback woke can write too» — пишет
  и пул, и другая задача своего пула (зонд C).
- В записи CHANGELOG «The state of the closed controller moved instead, or an
  assertion failed» исходы перечислены в обратном порядке относительно случаев:
  на строке `externalSetState:` падал assert, на строке `state:` сдвигалось
  состояние. По смыслу всё верно, перевод совпадает, `check_translations` чист.
- `doc/lanes.md` говорит «neither does the read at the write» (строки
  не будет). Зонд H показывает, что теперь при колбэке, который будит чужую
  линию, строка приходит. Это правдивее прежнего: запись действительно
  потеряна. Править документ не обязательно, но если править — оговорка про
  колбэк `Solo.debug`.
- Шапка `2026-12-10-solo-debug-line-close-and-overwrite-report.md`
  и `docs/handoff.md` говорят «ревью Codex идёт», а ревью делает Opus.
  Поправить при закрытии.

Утверждения отчёта и сообщения коммита о прежнем поведении, о тестах
и об оверрайдах верны. Все пять `pubspec_overrides.yaml` начинаются
с `# Until solo 2.2.1 is published.`. Порядок строк «emit over» относительно
`state:` нигде не обещан: ни в `doc/lanes.md`, ни в `doc/diagnostics.md`,
ни в dartdoc.

Расхождений задания с `AGENTS.md` нет.

Вердикт: принято. Итог: dartdoc `_wroteSinceSeen` называет `after`; комментарий
в `_setState` переписан вместе с циклом и называет линию, пул и другой корень
своего пула; исходы в CHANGELOG и переводе переставлены по порядку случаев,
а второй пункт называет и строку самого предупреждения; шапка
и `docs/handoff.md` поправлены. `doc/lanes.md` оставлен — решение 190
`docs/settled.md`.
