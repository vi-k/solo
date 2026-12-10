> **Состояние на 2026-12-10:** выпущено по слову владельца «опубликуй solo
> 2.2.1»: релизный коммит «Release solo 2.2.1», тег `solo-v2.2.1`. Подготовка
> — `43a15013` по слову «отправь main и готовь выпуск solo 2.2.1»; `livep`
> по слову владельца зелёный на `94e7544a`. На pub.dev 2.2.1; оверрайды
> на `solo` у пяти корней сняты.
> **Что это:** подготовка патча `solo` 2.2.1 — запись после закрытия
> из отладочной строки и пропавшее предупреждение о перезаписи чужой линии.
> **Связанные записи:**
> `2026-12-10-solo-debug-line-close-and-overwrite-report.md`,
> `2026-12-07-solo-2-2-0-release-report.md`,
> `2026-12-08-async-job-1-1-2-release-report.md`.

# Выпуск solo 2.2.1

По слову владельца 2026-12-10 «отправь main и готовь выпуск solo 2.2.1». Слово
понято как подготовка: разрешение на связку приходит отдельным запросом,
состоящим только из просьбы опубликовать.

## Что в выпуске

Раздел «2.2.1» `CHANGELOG.md`, «Fixed»:

- `externalSetState` бросает свой `StateError`, когда колбэк `Solo.debug`
  на его строке или на строке `state:` даёт закрытию кончиться, прокрутив
  микрозадачи `fakeAsync`; прежде падал `assert` или сдвигалось состояние
  закрытого контроллера;
- `emit` поверх записи другой линии или пула получает строку
  `emit over a write`, когда запись делает задача, которую колбэк `Solo.debug`
  разбудил во время `emit`.

Работа, ревью и вердикты —
`2026-12-10-solo-debug-line-close-and-overwrite-report.md`; коммиты `d7b238fb`
и `1dcc7e22`.

С выпуском на pub.dev доходит и раздел «2.2.0» списка изменений, поправленный
на месте 2026-12-08 по находкам 7–10 «Повторного ревью охвата»
`2026-12-02-solo-call-claims-report.md`. Других правок в `lib/`, `doc/`, README
и примере `solo` с 2.2.0 нет.

## Почему патч

Только исправления поведения, без новых членов и без смены зависимостей: патч
по `docs/conventions.md`. Граница `async_job: '>=1.1.0 <1.2.0'` остаётся:
`solo` не опирается на правку ядра 1.1.2, и пользователь получает её обычным
разрешением.

## `livep`

`AGENTS.md` велит гонять полную живость пула руками перед выпуском, где менялся
насос, и после правки модели. Модель с 2.2.0 не менялась. Насос — шаги очереди,
взятие задач, политики и закрытие — тоже: правка трогает запись состояния
(`_setState`, `emit`) и строки `Solo.debug`, а `trace push` после обеих правок
зелёный с тем же эталонным корпусом. Поэтому подготовка `livep` не гоняла.
Владелец 2026-12-10: «сперва прогони livep». Прогон на `94e7544a` — коммите
с этой записью, модель та же, что на `43a15013`: `nice -n 20`, четыре потока,
куча 6000 МБ, сторож на 9 ГБ резидентной памяти java, который не сработал.
Начат в 14:32:52, кончился в 16:07:09, за 1 ч 34 мин: 91 200 550 состояний, 21
924 866 различных, глубина 23 — столько же, сколько перед 2.2.0; временные
свойства проверены за 21 мин 45 с — «Model checking completed. No error has
been found.». Оценка вероятности пропуска из-за совпавших отпечатков — 4.2E-5
по фактическим отпечаткам.

## Зависимости и порядок

Выпускается один `solo`. Ядро 1.1.2 уже на pub.dev, scopo от `solo` не зависит.
После связки снимаются оверрайды на `solo` у пяти корней — `async_job_lints`,
`solo_lints`, `flutter_solo`, его примера и `camera_example`, все с первой
строкой «Until solo 2.2.1 is published.», — с проверкой по `pubspec.lock`:
`solo` 2.2.1 из `hosted`. Своих выпусков им не нужно: `flutter_solo` держит
`solo: ^2.2.0`, линты — тесты против опубликованного.

## Подготовка

Коммит `43a15013` «chore: prepare solo 2.2.1»:

- `version: 2.2.1` в `packages/solo/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «2.2.1», «Не выпущено» в переводе
  `docs/ru/solo/CHANGELOG.md` — тоже; `check_translations.py` — «no
  differences».

`main` с правкой отправлен до подготовки (`1dcc7e22`); подготовка в origin
не отправлена: сайт показал бы раздел «2.2.1» до выхода на pub.dev. Она уходит
вместе с релизным коммитом.

## Чем проверено

На копии дерева на `43a15013`, коммите подготовки, — Dart 3.14.0 и Flutter
3.50.0, локально, шаги гейта по `.github/workflows/gate.yml`:

- задание `dart`: формат — «0 changed», `dart analyze --fatal-infos` везде «No
  issues found!», `dart doc --dry-run` у ядра, `solo` и обоих линтов — «Found 0
  warnings and 0 errors.»; `async_job` +2045, `solo` +3045, пример `solo` +112,
  `async_job_lints` +234, `solo_lints` +174; `tool/plugin_probe.py` — «ok
  solo_lints, async_job_lints»; линты — с оверрайдами дерева, то есть против
  `solo` 2.2.1;
- генератор сверки `model/solo/trace`: формат, анализ, +62;
- задание `flutter`: формат и анализ чистые, `dart doc --dry-run` — «Found 0
  warnings and 0 errors.»; `flutter_solo` +344, его пример +6, `camera_example`
  +291; стенд `flutter_solo` — «every quoted trace is what the bench prints»;
- задание `docs` целиком зелёное;
- `dart pub publish --dry-run` в `packages/solo` — «Publishing solo 2.2.1»,
  «Package has 0 warnings.»;
- раскладка архивов и прогон на полу Flutter 3.38.1 с Dart 3.10.0 — «every
  archive passes its gate on the floor: 7 roots»: `async_job` +2045, `solo`
  +3029 и 16 пропущенных, пример `solo` +112, `async_job_lints` +234,
  `solo_lints` +143, `flutter_solo` +344, его пример +6;
- дерево копии после прогонов не сдвинулось.

`trace push` гонялся на самих правках, `d7b238fb` и `1dcc7e22`, — «trace:
green», эталон не изменился; подготовка код не трогает. Задание `snippets`
и пол приложения `camera_example` на Flutter 3.44.0 локально не гонялись: код
страниц и приложения с 2.2.0 не менялся; их проверит CI на пуше связки.

## Состояние

На 2026-12-10 до связки: на pub.dev `solo` 2.2.0; тега `solo-v2.2.1` нет.
`origin/main` — `1dcc7e22`, `gate` и `site` по нему зелёные; `main` впереди
на подготовку `43a15013`, коммит с этой записью `94e7544a` и коммит с итогом
`livep` и не отстаёт.

## Связка

Перед связкой, тем же заходом: дерево чистое, `main` не отстаёт
от `origin/main`, тега `solo-v2.2.1` нет ни локально, ни в origin, на pub.dev
(API `https://pub.dev/api/packages/solo`) последняя — 2.2.0.

Связка — релизный коммит «Release solo 2.2.1» с этой записью, аннотированный
тег `solo-v2.2.1` на нём, `git push --follow-tags` и `dart pub publish`
из чистого дерева `packages/solo`. После неё: API pub.dev отдаёт 2.2.1
последней, тег в origin указывает на релизный коммит, `gate` и `site` CI
по пушу зелёные. Затем — снятие оверрайдов на `solo`, шапка этой записи
и `docs/handoff.md`.

## Как прошло

Перед связкой: дерево чистое, `main` впереди `origin/main` на три коммита
и не отстаёт, тега `solo-v2.2.1` нет ни локально, ни в origin, API pub.dev —
`solo` 2.2.0.

Связка прошла подряд: релизный коммит `15ed4a7c` «Release solo 2.2.1» — шапка
этой записи, — аннотированный тег `solo-v2.2.1` на нём,
`git push --follow-tags` — `origin/main` с `1dcc7e22` на `15ed4a7c` вместе
с тегом, — и `dart pub publish --force` из чистого дерева `packages/solo`:
«Successfully uploaded https://pub.dev/packages/solo version 2.2.1». API
pub.dev отдаёт 2.2.1 последней, тег в origin указывает на `15ed4a7c`, `gate`
(прогон 48609391289) и `site` (48609391091) по пушу зелёные.

## После выпуска

Коммитом «chore: drop the overrides on solo after 2.2.1» удалены все пять
файлов: у `async_job_lints`, `solo_lints`, `flutter_solo`, его примера
и `camera_example` оверрайд держал один `solo`. `dart pub get` у линтов
и `flutter pub get` у трёх Flutter-корней, камера первой; во всех пяти
`pubspec.lock` — `solo` 2.2.1 из `hosted`.

Анализ везде «No issues found!», `flutter analyze` у трёх Flutter-корней тоже;
`async_job_lints` +234, `solo_lints` +174, `tool/plugin_probe.py` — «ok
solo_lints, async_job_lints»; `flutter_solo` +344, его пример +6,
`camera_example` +291. Пол Flutter 3.38.1 на коммите снятия — «every archive
passes its gate on the floor: 7 roots»: `async_job` +2045, `solo` +3029 и 16
пропущенных, пример `solo` +112, `async_job_lints` +234, `solo_lints` +143,
`flutter_solo` +344, его пример +6.

С выпуском на pub.dev дошёл и раздел 2.2.0 `CHANGELOG.md`, поправленный
2026-12-08 по находкам 7–10 «Повторного ревью охвата»
`2026-12-02-solo-call-claims-report.md`.
