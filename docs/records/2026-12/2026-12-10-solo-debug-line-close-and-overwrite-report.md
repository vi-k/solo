> **Состояние на 2026-12-10:** сделано, не отправлено, ревью Codex идёт.
> Правка находок 2 и 8 `2026-12-02-solo-debug-line-order-report.md`
> по слову владельца; выпуск — `solo` 2.2.1, по слову владельца.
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
  `+3040: All tests passed!` (было `+3036`).
- `packages/solo/example`: `+112: All tests passed!`.
- Против `solo` из дерева: `async_job_lints` `+234`, `solo_lints` `+174`,
  `flutter_solo` `+344`, его пример `+6`, `camera_example` `+291`, генератор
  сверки `+62`.
- `python3 tool/model_check.py trace push` — `trace: green`, эталонный корпус
  не изменился.
- `python3 tool/check_translations.py` — `no differences`; линтер перевода —
  `0 errors`.

## Ревью
