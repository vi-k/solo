> **Состояние на 2026-12-08:** выпущен по слову владельца «опубликуй
> async_job 1.1.2»: релизный коммит `27542f6d`, тег `async_job-v1.1.2`,
> на pub.dev 1.1.2; оверрайды выше ядра сняты.
> **Что это:** подготовка патча `async_job` 1.1.2 — ручной `finish` в каскаде
> принятой отмены кончает ожидание `abandonable`.
> **Связанные записи:** `2026-12-08-abandonable-hand-finish-report.md`,
> `2026-12-08-async-job-1-1-1-release-report.md`.

# Выпуск async_job 1.1.2

По слову владельца 2026-12-08 «отправь main и готовь выпуск async_job 1.1.2».
Слово понято как подготовка: разрешение на связку приходит отдельным запросом,
состоящим только из просьбы опубликовать.

## Что в выпуске

Раздел «1.1.2» `CHANGELOG.md`, «Fixed»: движок, который кончает задачу руками
через `finish` изнутри каскада принятой ею отмены, больше не оставляет вызов
`JobContext.abandonable` ждать значения действия, а при действии, которое
не кончается, — ждать вечно. Вызов кончается принятой отменой сразу, значение
уходит на освобождение. Ошибка действия на отменённой задаче, пришедшая раньше,
чем вызов услышал отмену, тоже больше не доходит до вызывающего, а идёт
в `onError` как поздняя. Работа, три круга ревью и вердикты —
`2026-12-08-abandonable-hand-finish-report.md`; коммиты `521964ef`, `420653c2`
и `3f13b6c2`.

Тексты: `doc/extending.md` («Finishing a job by hand»), `doc/cleanup-rules.md`
(абзац о четвёртой строке таблицы «A value that comes late») с переводами;
решение 167 `docs/settled.md` получило оговорку о задаче, принявшей отмену.

Кроме этого, с 1.1.1 в ядре менялись только тесты: `8c4b2272` закрепил правило
вызова внутри секции и группы.

## Почему патч

Только исправление поведения, без новых членов и без смены протокола движка:
патч по `docs/conventions.md`.

## Зависимости и порядок

Выпускается одно ядро. Нижнюю границу выше никто не поднимает: путь открыт
только стороннему движку, `solo` роняет руками лишь задачи, ещё не начавшие
тело, scopo `finish` не зовёт. Пользователи `solo`, `flutter_solo` и scopo
получают патч обычным разрешением `>=1.1.0 <1.2.0`.

Оверрайды на `async_job` живут в восьми корнях до выхода патча: у `solo`, его
примера, обоих линтов, `flutter_solo`, его примера, `camera_example`
и генератора сверки `model/solo/trace`, все с первой строкой «Until the next
async_job release is published.». После связки они снимаются все, с проверкой
по `pubspec.lock`.

## Подготовка

Коммит `b8325223` «chore: prepare async_job 1.1.2»:

- `version: 1.1.2` в `packages/async_job/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «1.1.2», «Не выпущено» в переводе
  `docs/ru/async_job/CHANGELOG.md` — тоже; `check_translations.py` — «no
  differences».

`main` с правкой отправлен до подготовки (`b435d91b`); подготовка в origin
не отправлена: сайт показал бы раздел «1.1.2» до выхода на pub.dev. Она уходит
вместе с релизным коммитом.

## Чем проверено

На копии дерева на `b8325223`, коммите подготовки, — Dart 3.14.0 и Flutter
3.50.0, локально, шаги гейта по `.github/workflows/gate.yml`:

- задание `dart`: формат — «0 changed», `dart analyze --fatal-infos` везде «No
  issues found!», `dart doc --dry-run` у ядра, `solo` и обоих линтов — «Found 0
  warnings and 0 errors.»; `async_job` +2045, `solo` +3036, пример `solo` +112,
  `async_job_lints` +234, `solo_lints` +174; `tool/plugin_probe.py` — «ok
  solo_lints, async_job_lints»; пакеты выше ядра — с оверрайдами дерева,
  то есть против 1.1.2;
- генератор сверки `model/solo/trace`: формат, анализ, +62;
- задание `flutter`: формат и анализ чистые, `dart doc --dry-run` — «Found 0
  warnings and 0 errors.»; `flutter_solo` +344, его пример +6, `camera_example`
  +291; стенд `flutter_solo` — «every quoted trace is what the bench prints»;
- задание `docs` покраснело на одном: `check_dartdoc.py` — «JobBase.finish: 32
  lines, over 30». Фразу об `abandonable`, добавленную в dartdoc `finish`
  правкой, коммит `31cfebb3` убрал: страница `extending.md`, на которую dartdoc
  ссылается, говорит то же, а обещание стоит в dartdoc самого `abandonable`.
  После него задание `docs` целиком зелёное на дереве: заливка, ширина, форма
  страниц, dartdoc, код страниц, переводы, ссылки, сборка сайта и сторожа
  скриптов. Правка — только комментарий, код и тесты она не трогает;
- `dart pub publish --dry-run` в `packages/async_job` — «Publishing async_job
  1.1.2», «Package has 0 warnings.»;
- раскладка архивов и прогон на полу Flutter 3.38.1 с Dart 3.10.0 — «every
  archive passes its gate on the floor: 7 roots»: `async_job` +2045, `solo`
  +3020 и 16 пропущенных, пример `solo` +112, `async_job_lints` +234,
  `solo_lints` +143, `flutter_solo` +344, его пример +6;
- дерево копии после прогонов не сдвинулось.

Задание `snippets` и пол приложения `camera_example` на Flutter 3.44.0 локально
не гонялись: код страниц и приложения с 1.1.1 не менялся; их проверит CI
на пуше связки.

Отправленный до подготовки `main` (`b435d91b`) несёт тот же длинный dartdoc,
и задание `docs` гейта по нему покраснеет; правка уходит в origin с релизным
коммитом.

## Состояние

На 2026-12-08 до связки: на pub.dev `async_job` 1.1.1; тега `async_job-v1.1.2`
нет ни локально, ни в origin. `origin/main` — `b435d91b`; `main` впереди него
на подготовку `b8325223`, правку dartdoc `31cfebb3` и коммит с этой записью
и не отстаёт.

## Связка

Перед связкой, тем же заходом: дерево чистое, `main` не отстаёт
от `origin/main`, тега `async_job-v1.1.2` нет ни локально, ни в origin,
на pub.dev (API `https://pub.dev/api/packages/async_job`) последняя — 1.1.1.

Владелец разрешил публикацию 2026-12-08 отдельным запросом «опубликуй async_job
1.1.2», следующим сообщением после доклада о подготовке. Перед связкой дерево
было чистым, `main` впереди `origin/main` (`b435d91b`) на три коммита —
подготовку, правку dartdoc и эту запись — и не отставал от него; тега
`async_job-v1.1.2` не было ни локально, ни в origin; API pub.dev отдавал
последней 1.1.1.

Связка — релизный коммит «Release async_job 1.1.2» с этой записью,
аннотированный тег `async_job-v1.1.2` на нём, `git push --follow-tags`
и `dart pub publish` из чистого дерева `packages/async_job`.

После неё: API pub.dev отдаёт 1.1.2 последней, тег в origin указывает
на релизный коммит, `gate` и `site` CI по пушу зелёные. Затем — снятие
оверрайдов выше ядра, шапка этой записи и `docs/handoff.md`.

Связка прошла подряд: релизный коммит `27542f6d` «Release async_job 1.1.2»,
аннотированный тег `async_job-v1.1.2` на нём, `git push --follow-tags` —
`origin/main` с `b435d91b` на `27542f6d` вместе с тегом, —
и `dart pub publish --force` из чистого дерева `packages/async_job`:
«Successfully uploaded https://pub.dev/packages/async_job version 1.1.2». API
pub.dev отдаёт 1.1.2 последней, опубликована 2026-12-08T16:16:25Z; тег в origin
указывает на `27542f6d`. `gate` и `site` CI на `27542f6d` зелёные всеми
заданиями, `docs` — с правкой dartdoc `finish`.

## Снятие оверрайдов

Все восемь файлов `pubspec_overrides.yaml` удалены и сняты из индекса. После
`pub get` три корня — генератор сверки, `async_job_lints` и `camera_example` —
взяли из кеша 1.1.1, и `pub upgrade async_job` поднял их; `pubspec.lock` всех
восьми называет `async_job` 1.1.2 с pub.dev. Против него: формат и анализ
чистые; `async_job` +2045, `solo` +3036, пример `solo` +112, `async_job_lints`
+234, `solo_lints` +174, генератор +62, `flutter_solo` +344, его пример +6,
`camera_example` +291.
