> **Состояние на 2026-12-08:** выпущен по слову владельца «опубликуй
> flutter_solo 2.1.0»: релизный коммит «Release flutter_solo 2.1.0»,
> аннотированный тег `flutter_solo-v2.1.0`, `git push --follow-tags`,
> `flutter pub publish`.
> **Что это:** подготовка минора `flutter_solo` 2.1.0 — пакет требует `solo`
> 2.2 и реэкспортирует то, что он добавил; README учит `onCancel` у `join`.
> **Связанные записи:** `2026-12-07-solo-2-2-0-release-report.md`,
> `2026-12-08-async-job-1-1-1-release-report.md`,
> `2026-11-29-flutter-solo-2-0-2-release-report.md`.

# Выпуск flutter_solo 2.1.0

По слову владельца 2026-12-08 «отправь main и готовь выпуск flutter_solo
2.1.0». Слово понято как подготовка: разрешение на связку приходит отдельным
запросом, состоящим только из просьбы опубликовать.

## Что в выпуске

С тега `flutter_solo-v2.0.2` в `packages/flutter_solo` изменились две вещи,
записанные в разделе «2.1.0» `CHANGELOG.md` и его переводе:

- пакет требует `solo: ^2.2.0` и реэкспортирует то, что `solo` 2.2.0 и ядро 1.1
  под ним добавили; над разделами — абзац о реэкспорте со ссылкой на список
  изменений `solo`, как у 2.0.0;
- README и его перевод показывают клиента, который умеет остановить свой
  запрос: его ждут через `ctx.join`, а `onCancel` этого `join` отменяет его
  токен (коммит `0f832420`).

Кода `lib/` выпуск не меняет.

## Почему минор

По `docs/conventions.md` номер выбирают по разделу «Unreleased»: есть «Added» —
минор. Раздел «Added» здесь — реэкспорт новых членов `solo` 2.2 и `async_job`
1.1, которые пользователь `flutter_solo` получает тем же импортом. Так же вышел
`solo` 2.2.0 под минор ядра.

## Зависимости и порядок

Граница `solo` поднята с `^2.0.0` до `^2.2.0`: README учит `join(onCancel:)`,
которого до `async_job` 1.1 нет, и задание `floor`, опустив `solo` до нижней
границы, иначе покраснело бы на тестах README. Это то правило, по которому
граница не поднималась в 2.0.1 и 2.0.2: поднимать, когда пакету нужно новое
из `solo`.

scopo 1.1.0, dev-зависимость ради примеров README и зависимость приложения
`camera_example`, вышел 2026-12-08 и берёт `async_job >=1.1.0 <1.2.0`. С ним
коммит «chore: drop the overrides of flutter_solo after scopo 1.1.0» снял
последние оверрайды на ядро, у `flutter_solo` и `camera_example`; все три корня
разрешаются против `async_job` 1.1.1, `solo` 2.2.0 и scopo 1.1.0 с pub.dev.
Оверрайдов в дереве нет. Граница scopo `^1.0.0` осталась: при `solo: ^2.2.0`
pub сам не возьмёт scopo 1.0.0, который держит ядро ниже 1.1.

Подготовка в origin не отправлена: сайт показал бы раздел «2.1.0» до выхода
на pub.dev. Она уходит вместе с релизным коммитом.

## Подготовка

Коммит `89226571` «chore: prepare flutter_solo 2.1.0»:

- `version: 2.1.0` в `packages/flutter_solo/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «2.1.0», «Не выпущено» в переводе
  `docs/ru/flutter_solo/CHANGELOG.md` тоже; `check_translations.py` — «no
  differences».

README версию не называет.

## Чем проверено

На Flutter 3.50 и Dart 3.14, на копии дерева на `89226571`, без оверрайдов,
шаги гейта по `.github/workflows/gate.yml`:

- `dart`: формат — «0 changed», `dart analyze --fatal-infos` везде «No issues
  found!», `dart doc --dry-run` у ядра, `solo` и обоих линтов — «Found 0
  warnings and 0 errors.»; `async_job` +2038, `solo` +3035, пример `solo` +112,
  `async_job_lints` +234, `solo_lints` +174; `tool/plugin_probe.py` — «ok
  solo_lints, async_job_lints»;
- генератор сверки `model/solo/trace`: формат, анализ, +62;
- `flutter` против `async_job` 1.1.1, `solo` 2.2.0 и scopo 1.1.0 с pub.dev:
  формат и анализ чистые, `dart doc --dry-run` — «Found 0 warnings and 0
  errors.»; `flutter_solo` +344, его пример +6, `camera_example` +291; стенд
  `flutter_solo` — «every quoted trace is what the bench prints»;
- `docs`: заливка, ширина, форма страниц, dartdoc, код страниц, переводы,
  ссылки, сборка сайта и сторожа скриптов — зелёные;
- задание `snippets` не гонялось: оно собирает страницы `solo` и ядра, а выпуск
  их не трогает; `gate` по `cc8f78d2` гонял его зелёным;
- дерево копии после всех шагов не сдвинулось.

`flutter pub publish --dry-run` в `packages/flutter_solo` на том же дереве —
«Publishing flutter_solo 2.1.0», «Package has 0 warnings.».

Раскладка архивов и прогон на полу Flutter 3.38.1 с Dart 3.10.0 — «every
archive passes its gate on the floor: 7 roots»; `flutter_solo` после
`downgrade solo` до 2.2.0 — +344, его пример +6.

Пол приложения `camera_example` на Flutter 3.44.0 локально не прогнан: SDK
не установлен. Задание `floor` CI прогонит его на пуше релизного коммита,
впервые против `async_job` 1.1.1, `solo` 2.2.0 и scopo 1.1.0 с pub.dev.

## Состояние

На 2026-12-08 до связки: на pub.dev `flutter_solo` 2.0.2; тега
`flutter_solo-v2.1.0` нет ни локально, ни в origin. `origin/main` — `f2e4f75f`;
`main` впереди него на подготовку `89226571` и коммит с этой записью
и не отстаёт.

## Связка

Владелец разрешил публикацию 2026-12-08 отдельным запросом «опубликуй
flutter_solo 2.1.0», следующим сообщением после доклада о подготовке. Перед
связкой на pub.dev стоял `flutter_solo` 2.0.2, тега `flutter_solo-v2.1.0`
не было ни локально, ни в origin, `main` был впереди `origin/main` (`f2e4f75f`)
на два коммита — подготовку и эту запись — и не отставал от него; они уходят
в origin вместе с релизным коммитом.

Связка: релизный коммит «Release flutter_solo 2.1.0», аннотированный тег
`flutter_solo-v2.1.0`, `git push --follow-tags` и `flutter pub publish --force`
из чистого дерева `packages/flutter_solo`.

Связка прошла подряд: релизный коммит `9a454301` «Release flutter_solo 2.1.0»,
аннотированный тег `flutter_solo-v2.1.0` на нём, `git push --follow-tags` —
`origin/main` с `f2e4f75f` на `9a454301` вместе с тегом, —
и `flutter pub publish --force` из чистого дерева `packages/flutter_solo`:
«Successfully uploaded https://pub.dev/packages/flutter_solo version 2.1.0».
API pub.dev отдаёт версию 2.1.0 с датой публикации 2026-12-08 и `solo: ^2.2.0`.
`gate` и `site` CI на `9a454301` зелёные всеми заданиями; с `floor` пол
приложения `camera_example` на Flutter 3.44.0 прошёл против `async_job` 1.1.1,
`solo` 2.2.0 и scopo 1.1.0 с pub.dev.
