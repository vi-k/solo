> **Состояние на 2026-12-07:** все находки приняты и исправлены в дереве под
> «Unreleased» ядра; в опубликованный `async_job` 1.1.0 правка не попала,
> следующий выпуск ядра — по слову владельца.
> **Что это:** второй круг ревью — по дельте — правки `onCancel` у `join`
> (`9c312245`, находка C1 первого круга), codex `gpt-6.2-sol`, `xhigh`, слово
> в слово, с вердиктами.
> **Связанные записи:** `2026-12-07-releases-prep-review-report.md`,
> `2026-12-07-join-on-cancel-delta-3-review-report.md`,
> `2026-12-07-async-job-1-1-0-release-report.md`.

# Круг по дельте: снятие `onCancel` у `join`

Слово владельца 2026-12-07: «запусти круг по дельте на 9c312245». Это второй
круг из трёх по правилу кругов: первый, полный, —
`2026-12-07-releases-prep-review-report.md`. Дельта —
`git diff f0d1c975 08a995de -- packages/async_job docs/ru/async_job`. Задание:
дефекты, внесённые правкой, и находки P1/P2; Minor в нетронутом коде не искать;
P1 — только то, до чего доходит обычный код. Копия дерева, в которой ревьюер
работал, удалена; путь каталога отчёта в его тексте заменён
на `<каталог отчёта>`.

## ПРОГОН

Дельта `f0d1c975..08a995de` в `async_job` и русском CHANGELOG. Dart VM 3.14.0,
macOS ARM64. В командах выставлены `TMPDIR="$PWD/.review-tmp"`, переходник
`mktemp` первым в `PATH`
и `ANALYZER_STATE_LOCATION_OVERRIDE="$TMPDIR/analyzer"`. За пределами отдельно
отмеченной копии команды Dart выполнялись из `packages/async_job`.

### A. Код на `08a995de`

Команды выполнены последовательно через `&&`. В таблице приведены последние
строки вывода.

| Команда | Код выхода | Последняя строка |
| --- | ---: | --- |
| `dart pub get` | 0 | `Changed 52 dependencies!` |
| `dart analyze --fatal-infos` | 0 | `No issues found!` |
| `dart test test/join_on_cancel_test.dart` | 0 | `00:00 +19: All tests passed!` |
| `dart test` | 0 | `00:32 +2029: All tests passed!` |

### B. Два новых теста на старом теле `join`

Подменил только участок `try/finally` со строкой `result = await action();`
из `f0d1c975`. Новый dartdoc и оба теста оставил на месте.

```sh
dart test test/join_on_cancel_test.dart --plain-name 'after a value the action returns at once, before join goes on'
dart test test/join_on_cancel_test.dart --plain-name 'but a future lets it go only once join has its value'
```

- Первый, код 1. На строке 192 ожидался пустой журнал, получен `['stop']`.
  Последняя строка команды — `For example, 'dart test --chain-stack-traces'.`
- Второй, код 0. Он требует `['stop']` после `Completer.complete(7)`
  до доставки результата в `join`. Старое тело выполняет это условие. Последняя
  строка — `00:00 +1: All tests passed!`.

Вернул исходник через `cp` из `job_context.dart.orig`. Сразу после возврата
`git status --short` напечатал только `?? .review-tmp/`. `cmp` подтвердил
побайтовое совпадение. Повторил всю группу на восстановленном теле:

```sh
dart test test/join_on_cancel_test.dart --plain-name 'a cancellation after the action came back never calls the callback'
```

Код 0, последняя строка `00:00 +5: All tests passed!`.

### C. Зонды

```sh
dart --packages=.dart_tool/package_config.json "$TMPDIR/core_join_probe.dart"
dart --packages=.dart_tool/package_config.json "$TMPDIR/remover_probe.dart"
```

Обе команды завершились с кодом 0 на каждом теле. Зонд печатает пойманное
исключение движка. Вывод первого зонда на `08a995de` целиком, последняя строка
относится к `unattended`.

```text
synchronous throw then cancel: same error=true
cancel inside action: stop, returning, cancelled
int with dispose: cleanup identity=true, cancelled, outcome cancelled=true
null with discard: cleanup identity=true, cancelled, outcome cancelled=true
Future<int> as T: cleanup identity=true, cancelled, outcome cancelled=true
Future<void> as Object: cleanup identity=true, cancelled, outcome cancelled=true
Future<Future<int>> as Future<T>: stop, waiting=true, discard identity=true, cancelled
Future<int> as Future<Object?>: stop, waiting=true, discard identity=true, cancelled
Future<int> as Future<dynamic>: stop, waiting=true, discard identity=true, cancelled
Completer.sync earns result before cancellation: returned from join call, value reached caller, returned from complete, cancelled
unattended after body: bodyEnded=true, dispose 7, cancelled, outcome cancelled=true
```

Старое тело дало те же строки с дополнительным `stop` в следующих случаях.
Последняя строка команды приведена целиком.

```text
int with dispose: stop, cleanup identity=true, cancelled, outcome cancelled=true
null with discard: stop, cleanup identity=true, cancelled, outcome cancelled=true
Future<int> as T: stop, cleanup identity=true, cancelled, outcome cancelled=true
Future<void> as Object: stop, cleanup identity=true, cancelled, outcome cancelled=true
unattended after body: bodyEnded=true, stop, dispose 7, cancelled, outcome cancelled=true
```

Зонд движка переопределяет `addCancelCallback`, вызывает `super` и оборачивает
полученную функцию снятия. Обёртка записывает `unregistered` и вызывает
исходную функцию. Во втором запуске она дополнительно завершает
`Completer<void>.sync()` как сигнал о снятии регистрации.
`join<int>(() => 7, onCancel: …, dispose: …)` проходит без запроса отмены.

Вывод зонда на старом теле.

```text
value=7; trace=[registered, unregistered, dispose 7]
value=7; trace=[registered, unregistered, unregistration reported, dispose 7]
```

Вывод зонда на `08a995de`.

```text
value=7; trace=[registered, unregistered, unregistered, dispose 7]
error=Bad state: Future already completed; trace=[registered, unregistered, unregistration reported, unregistered]
```

Проверка второй границы для `Future` в отдельной копии пакета. Мутация
откладывает снятие регистрации для ветки `Future<T>` через
`scheduleMicrotask(remove)` вместо вызова в `finally`. Ветка обычного значения
и синхронный бросок идут как в дельте.

```sh
cd "$TMPDIR/later-removal"
dart pub get --offline
dart test test/join_on_cancel_test.dart --plain-name 'a cancellation after the action came back never calls the callback'
dart --packages=.dart_tool/package_config.json "$TMPDIR/core_join_probe.dart"
```

Все три кода 0. Последние строки приведены в порядке выполнения.

```text
Changed 52 dependencies!
00:00 +5: All tests passed!
unattended after body: bodyEnded=true, dispose 7, cancelled, outcome cancelled=true
```

На мутации строка про `Completer.sync` содержит `stop`.

```text
Completer.sync earns result before cancellation: returned from join call, value reached caller, returned from complete, stop, cancelled
```

Проверка пункта CHANGELOG о `runAll` на `08a995de`.

```sh
dart test test/extending_test.dart --plain-name 'an old domain whose pendingCancel throws'
```

Код 0, последняя строка `00:00 +1: All tests passed!`.

### Запись отчёта

Обе попытки скопировать отчёт командой `cp` с обычными правами завершились
с кодом 1 и одинаковой последней строкой.

```text
cp: <каталог отчёта>/review.md: Operation not permitted
```

## Critical

Находок нет.

## Important

### I1 (P2). Синхронный `join` дважды вызывает функцию снятия регистрации

`packages/async_job/lib/src/job_context.dart:807`, строки 814 и 817. При
обычном значении и заданном `onCancel` один remover вызывается перед `await`
и затем в `finally`. В стандартном контексте повторный вызов пропускается
по `_linked` (`packages/async_job/lib/src/job_base.dart:106`). Для движка
`addCancelCallback` — переопределяемый защищённый метод. Его dartdoc (строка
742) описывает возвращённую функцию как remover.

Зонд C оборачивает штатное снятие и сигнализирует о нём через `Completer`.
Старое тело возвращает `7`, вызывает обёртку один раз и освобождает значение.
На `08a995de` второй вызов даёт `Bad state: Future already completed`. Успешное
действие превращается в ошибку `join`. Обработка результата расположена после
`finally`, поэтому `dispose` из вызова теряется. Такой эффект воспроизведён
на контексте движка.

Снимать каждую регистрацию один раз. Для раннего снятия забрать ссылку
и обнулить её перед вызовом. Тогда `finally` обслужит будущее и синхронное
исключение из `action`. Сохранить `await` обычного значения, чтобы сохранить
порядок контрольной точки после действия.

**Вердикт исполнителя.** Принята; тяжесть — P2: до неё доходит только движок,
чьё переопределение `addCancelCallback` отдаёт remover, не принимающий второго
вызова; в `solo` и scopo 1.0.0 `addCancelCallback` никто не переопределяет,
встроенный remover ядра второй вызов пропускает. Исправлено коммитом этой
записи: после раннего вызова `remove` обнуляется, и `finally` зовёт его только
для будущего и броска. Тесты `join calls the remover once after a value`,
`… a future` и `… a throw` в `join_on_cancel_test.dart`: на коде до правки
красный первый — «Expected: <1>, Actual: <2>». Пункт «Fixed» в «Unreleased»
CHANGELOG ядра и перевода; в опубликованный 1.1.0 правка не попала, выйдет
следующим выпуском ядра по слову владельца. Третий круг по этой правке —
`2026-12-07-join-on-cancel-delta-3-review-report.md`: P1/P2 нет, Minor
о бросающем remover исправлена тестом.

## Minor

- **M1.** `packages/async_job/test/join_on_cancel_test.dart:197` проверяет, что
  регистрация ещё действует после `Completer.complete`, до доставки значения.
  Группа целиком пропускает снятие на микрозадачу позже, хотя `Completer.sync`
  уже отдал значение даже вызывающему и поздняя отмена зовёт `stop` (C).
  Добавить случай `Completer.sync` с отменой сразу после `complete`.
- **M2.** `packages/async_job/lib/src/job_context.dart:87` формулирует границу
  только через получение значения. Зонд C и тест на строке 218 показывают
  снятие и при исключении. Указать получение значения или ошибки, в том числе
  синхронный бросок, в dartdoc и в соответствующей фразе про будущее в обоих
  CHANGELOG.

**Вердикт исполнителя по M1.** Принята. Исправлено коммитом этой записи: тест
`nor after a future that a sync completer completes` — отмена сразу после
`complete` у `Completer.sync` не зовёт колбэк. На мутации ревьюера, которая
снимает регистрацию будущего микрозадачей позже, он единственный красный из 23
тестов файла.

**Вердикт исполнителя по M2.** Принята частично. Dartdoc `JobContext.join`
теперь говорит «until [action] hands this call its value or error» — коммит
этой записи. Раздел 1.1.0 CHANGELOG выпущен и не правится; его «It is let go of
as the action ends, whatever its end» ошибку и так покрывает.

## Что проверил и счёл верным

- Синхронный бросок сохраняет тот же объект ошибки и снимает регистрацию
  до отмены со стороны вызывающего. Отмена из начала самого действия видит уже
  установленную регистрацию и зовёт `stop` до возврата значения.
- Проверка `pending is Future<T>` согласуется с ожиданием `FutureOr<T>`.
  `Future<int>` при `T = Future<int>` передаётся как само значение,
  `Future<Future<int>>` при том же `T` ожидается. Ковариантный `Future<int>`
  при `T = Object?` и `T = dynamic` ожидается и слышит принятую отмену.
  `Future<void>` при `T = Object` прошёл как обычное значение. Во всех этих
  случаях уборка получила тот же объект.
- Принятая после синхронного значения отмена ведёт в `dispose` или `discard`
  ровно один раз, затем `join` бросает `Cancelled`. То же наблюдается
  в `unattended` при `bodyEnded=true`, пока жива дочерняя задача.
- Сохранённая в обоих CHANGELOG граница для обычного `Completer` соответствует
  коду. Снятие происходит при возобновлении `join`. Второй новый тест защищает
  эту сторону границы. Первый воспроизводит исправленный дефект.
- Пункты Engine protocol требуют принять `onCancel` в переопределённой
  сигнатуре и передать его делегату. Это соответствует сигнатуре
  `JobContext.join` и размещению регистрации в `JobContextBase.join`.
  `Job.isCancellationError` классифицирует ошибку при ответе задачи, а `join`
  пропускает исключение самого действия.
- Пункт о `runAll` соответствует чтению `_running` и `_finished`
  в `packages/async_job/lib/src/run_all.dart` и перехвату ошибки
  `pendingCancel` в `_isPendingOfContext`. Узкий тест сохранил ошибку правила
  у вызывающего и сообщил об ошибке геттера наблюдателю.

## Вердикт

Одна регрессия P2 в наследуемом `join` движка. На стандартном контексте
воспроизведено исправление исходного дефекта и подтверждён успешный прогон всех
2029 тестов. На старом теле упал один из двух новых тестов, как следует
из сохранённого поведения ветки `Future`. Проверки выполнены на Dart VM.
В конце `git status --short` напечатал `?? .review-tmp/`.
