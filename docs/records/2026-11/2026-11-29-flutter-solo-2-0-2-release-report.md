> **Состояние на 2026-11-29:** выпущен по слову владельца «опубликуй
> flutter_solo 2.0.2»: релизный коммит «Release flutter_solo 2.0.2»,
> аннотированный тег `flutter_solo-v2.0.2`, `git push --follow-tags`,
> `flutter pub publish`.
> **Что это:** подготовка патча `flutter_solo` 2.0.2 — README просит
> `solo_lints: ^0.4.0`.
> **Связанные записи:** `2026-11-29-solo-2-1-1-release-report.md`,
> `2026-11-19-solo-flutter-solo-2-0-1-release-report.md`,
> `2026-11-27-solo-lints-0-4-0-release-report.md`.

# Выпуск flutter_solo 2.0.2

По слову владельца 2026-11-29 «готовь выпуск flutter_solo». Слово понято как
подготовка: разрешение на связку приходит отдельным запросом, состоящим только
из просьбы опубликовать.

## Что в выпуске

С тега `flutter_solo-v2.0.1` в `packages/flutter_solo` изменилась одна вещь,
записанная в разделе «2.0.2» `CHANGELOG.md`: README и его перевод просят
`solo_lints: ^0.4.0`, правила которого видят пулы `SoloLanes`,
а `analysis_options.yaml` примера и `camera_example` включают плагин той же
версии. Кода пакета выпуск не меняет, поэтому патч, как 2.0.1.

## Зависимости и порядок

`flutter_solo` по-прежнему требует `solo: ^2.0.0`. Пакет пул не называет
ни в коде, ни в документах, а новая установка и так берёт `solo` 2.1.1
с правкой пула; поднимать нижнюю границу значило бы заставить обновиться тех,
кто держит `solo` 2.0.x, без нужды самого пакета. Так же решено в 2.0.1:
граница поднимается, когда пакету нужны новые члены `solo`.

Ядро не меняется: на pub.dev `async_job` 1.0.6, и scopo 1.0.0, dev-зависимость
ради примеров README, разрешается против него, так что выпуск scopo между
пакетами не нужен. Оверрайдов в дереве нет: `solo` 2.1.1 вышел, и коммит
«chore: drop the overrides on solo after 2.1.1» их снял.

Подготовка в origin не отправлена: сайт показал бы раздел «2.0.2» до выхода
на pub.dev. Она уходит вместе с релизным коммитом, а с ней и снятие оверрайдов.

## Подготовка

Коммит `ef511672` «chore: prepare flutter_solo 2.0.2»:

- `version: 2.0.2` в `packages/flutter_solo/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «2.0.2», «Не выпущено» в переводе
  `docs/ru/flutter_solo/CHANGELOG.md` тоже; `check_translations.py` — «no
  differences».

README версию не называет.

## Чем проверено

На Flutter 3.50 и Dart 3.14, на чистом дереве `ef511672`, без оверрайдов,
полный локальный гейт всеми пятью заданиями, статус 0:

- `docs`: все питоновские проверки, их сторожа и сборка сайта, 100 страниц;
- `dart`: формат, `dart analyze --fatal-infos` и `dart doc --dry-run` чистые;
  `async_job` +1936, `solo` +2590, пример `solo` +112, `async_job_lints` +234,
  `solo_lints` +174 против `solo` 2.1.1 с pub.dev; оба плагина через сервер
  анализа;
- `snippets`: шесть пакетов стендов, все драйверы, трассы шести страниц
  сходятся, 0 не напечатано;
- `flutter` против `solo` 2.1.1 с pub.dev: формат, `flutter analyze`
  и `dart analyze --fatal-infos` чистые, `dart doc --dry-run` без замечаний;
  `flutter_solo` +344, его пример +6, `camera_example` +291, стенд
  `flutter_solo` +59, трассы `mixins.md` — 8, 0 не напечатано; раскладка
  архивов без предупреждений;
- `floor` на Flutter 3.38.1 — «every archive passes its gate on the floor: 7
  roots», `flutter_solo` +344 и его пример +6 на полу;
- дерево после каждого задания не сдвинулось.

`flutter pub publish --dry-run` в `packages/flutter_solo` на том же дереве —
«Publishing flutter_solo 2.0.2», «Package has 0 warnings.».

Пол приложения `camera_example` на Flutter 3.44.0 локально не прогнан: SDK
не установлен. `gate` CI на `605418fc` прогнал его зелёным, когда приложение
шло против `solo` из дерева через оверрайд; теперь оно идёт против `solo` 2.1.1
с pub.dev, код которого тот же. Задание `floor` CI прогонит его заново на пуше
релизного коммита.

## Состояние

На 2026-11-29 до связки: на pub.dev `flutter_solo` 2.0.1; тега
`flutter_solo-v2.0.2` нет ни локально, ни в origin. `main` впереди
`origin/main` (`605418fc`) на снятие оверрайдов, подготовку и эту запись
и не отстаёт.

## Связка

Владелец разрешил публикацию 2026-11-29 отдельным запросом «опубликуй
flutter_solo 2.0.2», следующим сообщением после доклада о подготовке. Перед
связкой на pub.dev стоял `flutter_solo` 2.0.1, тега `flutter_solo-v2.0.2`
не было ни локально, ни в origin, `main` был впереди `origin/main` (`605418fc`)
на три коммита — снятие оверрайдов, подготовку и эту запись — и не отставал
от него; они уходят в origin вместе с релизным коммитом.

Связка: релизный коммит «Release flutter_solo 2.0.2», аннотированный тег
`flutter_solo-v2.0.2`, `git push --follow-tags` и `flutter pub publish --force`
из чистого дерева `packages/flutter_solo`.

Связка прошла подряд: релизный коммит `a37c9ad0` «Release flutter_solo 2.0.2»,
аннотированный тег `flutter_solo-v2.0.2` на нём, `git push --follow-tags` —
`origin/main` с `605418fc` на `a37c9ad0` вместе с тегом, —
и `flutter pub publish --force` из чистого дерева `packages/flutter_solo`:
«Successfully uploaded https://pub.dev/packages/flutter_solo version 2.0.2».
API pub.dev отдаёт версию 2.0.2 с датой публикации 2026-11-29. `gate` и `site`
CI на `a37c9ad0` зелёные; с `gate` пол приложения `camera_example` на Flutter
3.44.0 прошёл и против `solo` 2.1.1 с pub.dev.
