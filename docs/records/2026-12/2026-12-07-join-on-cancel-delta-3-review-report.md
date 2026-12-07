> **Состояние на 2026-12-07:** P1/P2 нет; единственная Minor исправлена
> в дереве под «Unreleased» ядра. Это последний, третий круг по правилу кругов
> ревью.
> **Что это:** третий круг ревью — по дельте — правки I1 второго круга
> (`4972e22f`), codex `gpt-6.2-sol`, `xhigh`, слово в слово, с вердиктом.
> **Связанные записи:** `2026-12-07-join-on-cancel-delta-review-report.md`,
> `2026-12-07-releases-prep-review-report.md`.

# Третий круг: однократное снятие `onCancel` у `join`

Слово владельца 2026-12-07: «запусти третий круг на 4972e22f». Дельта —
`git diff 08a995de 4972e22f`; задание то же, что у второго круга: дефекты,
внесённые правкой, и P1/P2, без Minor в нетронутом коде. Копия дерева,
в которой ревьюер работал, удалена; путь каталога отчёта в его тексте заменён
на `<каталог отчёта>`.

Падения `queue_test.dart` у ревьюера в разделе C — замеры очереди с порогом в 6
с; `solo` у исполнителя на том же дереве — +3026. Тем же вечером в наборе ядра
раз покраснел `observing_rakes_test.dart`, тест с настоящим секундомером:
«Expected: a value greater than or equal to <80>, Actual: <64>» при нагрузке
машины около 60; отдельно он прошёл трижды, повторный полный набор — +2034.
Правки `join` ни один из них не касается.

По слову владельца «почини все три теста с секундомером» группа «Timing a
cancellation with the Stopwatch of the page» считает нижние границы
не от таймера в 10 мс, а от момента, который тест видит сам. Секундомер
`cancel()` запускается раньше, чем тест читает время вызова; момент принятия
отмены даёт свой слушатель `whenCancelled`, зарегистрированный после слушателя
наблюдателя. Первая версия считала от вызова `cancel()` и от броска тела —
и раз покраснела: 210 при границе 265, процесс сняли с процессора между вызовом
и принятием отмены. Итог при нагрузке около 65: 30 прогонов группы из 30
зелёные; копия без `retry` — 19 из 20, единственный красный — верхняя граница
«меньше 50 мс» (80): остановку процесса она увидеть не может, повторы остались
ради неё. В тех же полных прогонах ядра при этой нагрузке краснели два других
теста на замер — `run_all_test.dart`, «branches that end one a turn are
gathered in linear time» (763 при границе 600), и `callback_removal_test.dart`,
«a registration leaves without a search thousands of calls of abandonable in
flight in one job» (18075 при границе 14000); их не трогали.

По слову владельца «почини оба теста на линейное время» оба меряют
не миллисекунды, а отношение, которое нагрузка не двигает:

- `callback_removal_test.dart`: все четыре теста группы «a registration leaves
  without a search» — два упомянутых делят бюджет с двумя соседними — ставят
  свою работу рядом с той же работой без регистраций, по очереди, и берут
  лучший из пяти прогонов каждой. Порог — 50 раз. На ядре при нагрузке около
  50 — до 10 раз, файл зелёный 20 прогонов из 20. Мутация, которая ищет
  снимаемую запись с конца цепочки, роняет тесты `abandonable`, `join`
  и слушателей (1024, 252 и 1099 раз); поиск с начала — тест `onCancel`, снятых
  от новых к старым (1859).
- `run_all_test.dart`: прогон делится на шестнадцать отрезков по 10 000 ветвей,
  и медиана последних четырёх ставится против первой восьмой целиком. Эталон
  вне прогона не годился: те же ветви отдельными `Job` под нагрузкой меряются
  с разбросом вдвое, и отношение у мутации (6,4) почти сходилось с ядром
  (до 3,3). Порог — 3. На ядре — до 1,3, файл зелёный 10 прогонов из 10 при
  нагрузке около 70. Мутация, при которой обход барьеров каждый раз начинается
  с первой ветви (`_atFirstBarrier = 0` в начале
  `_everyBranchIsAtFirstBarrier`), даёт 6,2–8,1 и краснеет три раза из трёх.

Весь набор ядра после правки — +2034 три раза подряд, последний с `nice` при
нагрузке до 110.

## ПРОГОН

Дельта `08a995de..4972e22f`. Dart 3.14.0, macOS ARM64. Для команд заданы
`TMPDIR="$PWD/.review-tmp"`, переходник `mktemp` первым в `PATH`
и `ANALYZER_STATE_LOCATION_OVERRIDE="$TMPDIR/analyzer"`. В таблицах приведены
дословные последние строки вывода.

### A. Ядро на `4972e22f`

Последовательно из `packages/async_job` через `&&`.

| Команда | Выход | Последняя строка |
| --- | ---: | --- |
| `dart pub get` | 0 | `Changed 52 dependencies!` |
| `dart analyze --fatal-infos` | 0 | `No issues found!` |
| `dart test test/join_on_cancel_test.dart` | 0 | `00:00 +23: All tests passed!` |
| `dart test` | 0 | `00:41 +2033: All tests passed!` |

### B. Старое тело `join` и новые тесты

Взял только реализацию `JobContextBase.join` из `08a995de`. Dartdoc и тесты
оставил на `4972e22f`. Запустил из `packages/async_job`
`dart test test/join_on_cancel_test.dart`, выход 1. Последняя строка вывода
приведена ниже.

```text
For example, 'dart test --chain-stack-traces'.
```

Из 23 тестов упал только `join calls the remover once after a value`
на проверке числа вызовов.

```text
  Expected: <1>
    Actual: <2>
```

Тесты `… a future`, `… a throw`
и `nor after a future that a sync completer completes` прошли. Вернул исходник
через `cp` из `job_context.dart.orig`. Сразу после возврата
`git status --short` выдал `?? .review-tmp/`. Команда `cmp` завершилась с кодом
0, без вывода.

### C. `solo` с ядром из дерева

Обе команды запускал из `packages/solo` через `&&`. Путь ядра подтверждён
по `packages/solo/.dart_tool/package_config.json` в D.

| Команда | Выход | Последняя строка |
| --- | ---: | --- |
| `dart pub get`, первый прогон | 0 | ``Got dependencies in `./example`.`` |
| `dart test`, первый прогон | 1 | `For example, 'dart test --chain-stack-traces'.` |
| `dart pub get`, повтор | 0 | ``Got dependencies in `./example`.`` |
| `dart test`, повтор | 1 | `For example, 'dart test --chain-stack-traces'.` |
| `dart test --concurrency=1` | 0 | `01:50 +3026: All tests passed!` |

В первом прогоне упал
`a long queue costs each job the same, not the length of the queue`
(`test/queue_test.dart:396`), 6.955244 с при пороге 6 с. Во втором упал
`a policy with a key asks the jobs of its key, not the queue`
(`test/queue_test.dart:437`), 6.047086 с при том же пороге. В обоих тестах
`join` ждёт `gate.future` без `onCancel` (`test/queue_test.dart:382` и 418).
На этом пути `remove` равен `null` в обеих версиях, а `await` стоит в том же
месте.

### D. Зонды и сверки

**Границы снятия и ошибка функции снятия.** Из `packages/async_job` на каждом
теле `join`.

```sh
dart --packages=.dart_tool/package_config.json "$TMPDIR/join-probe.dart"
```

Оба запуска завершились с кодом 0. Ниже полный вывод на `4972e22f`.

```text
int: removals=1/1, same value=true, dispose=true
Future<int> as T: removals=1/1, same value=true, dispose=true
Future<void> as Object: removals=1/1, same value=true, dispose=true
future error (sync=false): removals=0/0/1, same error=true, events=[stop]
future error (sync=true): removals=0/1/1, same error=true, events=[]
synchronous throw: removals=1/1, same error=true
nested future: removals=0/1, events=[stop, discard=true, cancelled]
cancel in action: removals=1, events=[stop, action returns, dispose=7, cancelled]
throwing remover: removals=2, error=Bad state: remover call 2, events=[]
```

На `08a995de` в первых трёх строках было `removals=1/2`, а в `cancel in action`
было `removals=2`. Остальные строки совпали, включая последнюю
`throwing remover: removals=2, error=Bad state: remover call 2, events=[]`.

В копии `"$TMPDIR/clear-first"` сохранил ранний remover в локальную переменную,
обнулил `remove` и вызвал сохранённую функцию. Команды и строки для этой копии
приведены в таблице.

| Команда | Выход | Последняя строка |
| --- | ---: | --- |
| `dart pub get --offline` | 0 | `Changed 52 dependencies!` |
| `dart --packages=.dart_tool/package_config.json "$TMPDIR/join-probe.dart"` | 0 | `throwing remover: removals=1, error=Bad state: remover call 1, events=[]` |

**Тест с `Completer.sync`.** В копии `"$TMPDIR/later-removal"` перенёс вызов
из `finally` в `scheduleMicrotask`, сохранив раннее снятие для обычного
значения.

| Команда | Выход | Последняя строка |
| --- | ---: | --- |
| `dart pub get --offline` | 0 | `Changed 52 dependencies!` |
| `dart test test/join_on_cancel_test.dart` | 1 | `For example, 'dart test --chain-stack-traces'.` |

Упал только `nor after a future that a sync completer completes`. На строке 270
ожидался пустой журнал, получен `['stop']`.

**Оверрайды и выпущенный исходник.** Команды выполнены из корня.

```sh
python3 "$TMPDIR/check-overrides.py"
git diff --exit-code async_job-v1.1.0 08a995de -- packages/async_job/lib/src/job_context.dart
cmp "$TMPDIR/job_context.dart.base" "$HOME/.pub-cache/hosted/pub.dev/async_job-1.1.0/lib/src/job_context.dart"
```

Скрипт разрешил восемь путей в `packages/async_job` и проверил имя пакета.
Последняя строка `solo resolved async_job to packages/async_job`. Сверки
`git diff` и `cmp` завершились с кодом 0, без вывода. Двойной вызов из B
присутствовал в опубликованном 1.1.0.

| Команда из корня | Последняя строка |
| --- | --- |
| `python3 tool/reflow.py --check` | `every paragraph is filled to 79 columns` |
| `python3 tool/check_line_width.py` | `no Markdown line over 79 columns, no blank line doubled` |
| `python3 tool/check_translations.py` | `no differences` |
| `git diff --check 08a995de 4972e22f` | Вывода нет. |

### Запись отчёта

Две попытки прямой записи в заданный каталог завершились с кодом 1 и одинаковой
последней строкой.

```text
tee: <каталог отчёта>/review.md: Operation not permitted
```

## Critical

Находок нет.

## Important

Находок нет.

## Minor

- **M1 (P3).** `packages/async_job/lib/src/job_context.dart:817` и оба
  CHANGELOG на строке 5. Новое обещание однократного снятия расходится с путём,
  где обёртка движка снимает регистрацию и бросает. Присваивание
  `remove = null` пропускается, `finally` зовёт ту же функцию, и ошибка второго
  вызова заслоняет первую. Зонд D получил два вызова на обоих телах, так что
  этот путь унаследован от 1.1.0. Обнуление ссылки до вызова сохранённой
  функции в копии дало один вызов и сохранило первую ошибку.

**Вердикт исполнителя по M1.** Принята; по правилу кругов Minor проверен
тестом, отдельного круга нет. Исправлено коммитом этой записи: ранний remover
берётся в локальную переменную, `remove` обнуляется до вызова, и бросивший
remover `finally` второй раз не зовёт. Тест
`join calls a remover that throws once, and throws its error`: на коде
`4972e22f` красный — «Expected: <1>, Actual: <2>», после правки зелёный; `join`
бросает ошибку первого вызова. Пункт «Unreleased» CHANGELOG — «lets go of the
callback once» — покрывает и этот путь, его текст не менялся.

## Что проверил и счёл верным

- Сразу возвращённые `int`, `Future<int>` при `T = Future<int>`
  и `Future<void>` при `T = Object` идут как значения. Remover вызван
  до возобновления после `await`, а `dispose` получает тот же объект.
  `Future<Future<int>>` при `T = Future<int>` ожидается. Отмена до доставки
  вызывает `stop`, и `discard` получает внутреннюю future.
- Синхронный бросок действия сохраняет исходную ошибку и снимает регистрацию
  один раз. Отмена из начала действия вызывает `stop` до возврата значения,
  затем единожды вызывается remover и работает `dispose`.
- Граница `Future` сохранена. Для обычного `Completer` отмена сразу после
  `completeError` ещё вызывает `stop`, для `Completer.sync` регистрация к этому
  моменту уже снята. Ошибка сохраняется в обоих случаях. Новая фраза dartdoc
  о доставке значения или ошибки соответствует этой границе.
- Первые строки всех оверрайдов называют ожидание следующего выпуска ядра. Для
  `flutter_solo` и `camera_example` комментарии сохраняют второе условие,
  выпуск scopo под ядро 1.1. Пути ведут в дерево. Записи владельца верно
  называют исправление двойного вызова для значения, возвращённого сразу.

## Вердикт

Регрессий P1/P2 в дельте не обнаружил. Тест на обычное значение воспроизводит
дефект 1.1.0, а тест с `Completer.sync` ловит снятие на микрозадачу позже.
Осталась оговорка M1 для бросающего remover движка. В финальном
`git status --short` только `?? .review-tmp/`.
