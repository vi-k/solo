> **Состояние на 2026-12-07:** выпущено по слову владельца «опубликуй
> async_job 1.1.0»: релизный коммит `3fb03aed`, тег `async_job-v1.1.0`,
> на pub.dev 1.1.0; подготовка — `03d47622`, правки по ревью codex
> (`2026-12-07-releases-prep-review-report.md`) — `9c312245`.
> **Что это:** подготовка минорного выпуска `async_job` 1.1.0 — `onCancel`
> у `ctx.join`, два члена протокола движка и правка отказа ребёнку.
> **Связанные записи:** `2026-12-07-solo-2-2-0-release-report.md`,
> `2026-12-07-releases-prep-review-report.md`,
> `2026-12-06-join-on-cancel-design.md`,
> `2026-12-06-join-on-cancel-review-report.md`,
> `2026-11-27-async-job-1-0-6-release-report.md`.

# Выпуск async_job 1.1.0

По слову владельца 2026-12-07 «готовь выпуск async_job 1.1.0 и solo 2.1.2».
Слово понято как подготовка: разрешение на связку каждого пакета приходит
отдельным запросом, состоящим только из просьбы опубликовать.

## Что в выпуске

Раздел «1.1.0» `CHANGELOG.md`:

- «Added» — `onCancel` у `JobContext.join`: колбэк, который слышит отмену,
  принятую задачей, пока действие не отдало `join` значение (`fc78c1ed`, дизайн
  `2026-12-06-join-on-cancel-design.md`, ревью
  `2026-12-06-join-on-cancel-review-report.md`; граница снятия — `9c312245`,
  ниже);
- «Engine protocol» — что делать движку, который переопределяет `join`;
  `JobBase.holdsOwnTimeout` (`9e987dae`) и `JobContextBase.childRefusal`
  (`82900cd4` и правки за ним): их спрашивает насос `solo`, пока его вызов
  держит задачи;
- «Fixed» — ребёнок, которого правило домена пустило, когда оно уже кончило
  тело родителя, получает отказ `StateError` (`a193fe28`); группа читает
  состояние ветки у ядра, а не у геттеров движка, и бросивший геттер
  не выбрасывает её, пока ветки не остановлены (`06bd5f5e`).

Ревью нашло, что `onCancel` слышал отмену и после того, как действие уже
вернуло значение: снятие стояло после `await`, а `await` уступает ход даже
готовому значению. `9c312245` снимает колбэк до `await`, когда действие вернуло
значение сразу, а будущее — когда `join` его получил; тесты
`join_on_cancel_test.dart` держат обе границы.

## Почему минор

Новый необязательный параметр `join` — минор по `docs/conventions.md`; класс,
который реализует `JobContext` руками, должен его добавить, и `CHANGELOG.md`
это называет. Два новых члена протокола движка — минор с разделом «Engine
protocol» по решению 128 `docs/settled.md`. В «Unreleased» они стояли
в «Added»; подготовка перенесла их в «Engine protocol», в переводе —
в «Протокол движка».

## Зависимости и порядок

Ядро — первое. Выше него:

- `solo` берёт оба члена протокола и выходит под этот минор своим минором,
  2.2.0 — `2026-12-07-solo-2-2-0-release-report.md`. Его граница поднята
  до `>=1.1.0 <1.2.0` подготовкой `solo`; генератор сверки `model/solo/trace`
  берёт `solo` путём и поднял границу тем же коммитом.
- `async_job_lints` и `solo_lints` держат `async_job: ^1.0.0` и выпуска
  не требуют: в их «Unreleased» ничего нет.
- scopo 1.0.0 на pub.dev держит `async_job: '>=1.0.0 <1.1.0'` и под 1.1.0
  не разрешится; это движок, и он выходит под минор ядра своей сессией. До его
  выхода `flutter_solo` (scopo — его dev-зависимость) и `camera_example`
  (обычная) живут с оверрайдом на `async_job` из дерева. Пример `flutter_solo`
  берёт `flutter_solo` путём, dev-зависимости в его граф не входят, и он
  снимает оба оверрайда сразу после выхода `solo`.

## Подготовка

Коммит `03d47622` «chore: prepare async_job 1.1.0»:

- `version: 1.1.0` в `packages/async_job/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «1.1.0», члены движка перенесены
  в «Engine protocol»; в переводе `docs/ru/async_job/CHANGELOG.md` так же;
  `check_translations.py` — «no differences».

README версию не называет; примеры «such as `1.1.0`» и «`>=1.0.0 <1.1.0`»
в README и `extending.md` — общие и остаются.

## Чем проверено

На копии дерева на `c54fbf68` — коммите подготовки `solo`, поверх подготовки
ядра, — Dart 3.14.0 и Flutter 3.50.0, локально, шаги гейта
по `.github/workflows/gate.yml`:

- задание `dart`: формат — «0 changed», `dart analyze --fatal-infos` везде «No
  issues found!», `dart doc --dry-run` у ядра, `solo` и обоих линтов — «Found 0
  warnings and 0 errors.»; `async_job` +2027, `solo` +3026, пример `solo` +112,
  `async_job_lints` +234, `solo_lints` +174; `tool/plugin_probe.py` — «ok
  solo_lints, async_job_lints»;
- задание `flutter`: анализ чистый, `flutter_solo` +344, его пример +6,
  `camera_example` +291, стенд README и `doc/mixins.md` — «every quoted trace
  is what the bench prints»;
- генератор сверки `model/solo/trace` с новой границей: формат, анализ, +62;
- задание `snippets`: пять стендов, все драйверы прошли, 37 процитированных
  трасс на шести страницах — «every quoted trace is what the bench prints»;
- задание `docs` целиком зелёное;
- раскладка архивов и прогон на полу Flutter 3.38.1 с Dart 3.10.0 — «every
  archive passes its gate on the floor: 7 roots»; числа тестов те же, что
  в задании `floor` CI по `7a5d2f69` (`solo` +3010 и 16 пропущенных,
  `solo_lints` +143 — состав архива); пакеты выше ядра в раскладке идут
  с оверрайдами дерева, то есть против ядра 1.1.0 и `solo` 2.2.0;
- дерево после прогонов не сдвинулось.

Пол приложения `camera_example` на Flutter 3.44.0 локально не прогнан: SDK
не установлен; его проверит задание `floor` CI на пуше связки.

`dart pub publish --dry-run` в `packages/async_job` из чистой копии — «Package
has 0 warnings.», `tool/` в списке нет.

## Связка

Перед связкой, тем же заходом: дерево чистое, `main` не отстаёт
от `origin/main`, тега `async_job-v1.1.0` нет ни локально (`git tag --list`),
ни в origin (`git ls-remote --tags`), на pub.dev (API
`https://pub.dev/api/packages/async_job`) — 1.0.6, а заголовок списка изменений
`solo` в `main` — «Unreleased»: пуш связки собирает сайт.

Связка — релизный коммит «Release async_job 1.1.0» с этой записью,
аннотированный тег `async_job-v1.1.0` на нём, `git push --follow-tags`
и `dart pub publish` из чистого дерева `packages/async_job`.

Перед связкой на `8372571a`, Dart 3.14.0: дерево чистое, `main` впереди
`origin/main` на шесть коммитов и не отстаёт, тега `async_job-v1.1.0` нет
ни локально, ни в origin, API pub.dev — 1.0.6, заголовок `solo` — «Unreleased».
После правки `join` раскладка архивов на полу Flutter 3.38.1 — «every archive
passes its gate on the floor: 7 roots», `dart doc --dry-run` ядра — «Found 0
warnings and 0 errors.».

После неё: API pub.dev отдаёт 1.1.0 последней, тег `async_job-v1.1.0` в origin
указывает на релизный коммит, `gate` и `site` CI по пушу зелёные; обе страницы
списка изменений `solo` на сайте — с «Unreleased» и «Не выпущено». Затем шапка
этой записи, `docs/handoff.md` и вторая часть подготовки `solo` —
`2026-12-07-solo-2-2-0-release-report.md`.

## Как прошло

Связка прошла подряд: релизный коммит `3fb03aed` «Release async_job 1.1.0»,
аннотированный тег `async_job-v1.1.0` на нём, `git push --follow-tags` —
`origin/main` с `a6c29331` на `3fb03aed` вместе с тегом, —
и `dart pub publish --force` из чистого дерева `packages/async_job`:
«Successfully uploaded https://pub.dev/packages/async_job version 1.1.0». API
pub.dev отдаёт 1.1.0 последней, тег в origin указывает на `3fb03aed`, `gate`
(прогон 47792372762) и `site` (47792372725) по пушу зелёные.
