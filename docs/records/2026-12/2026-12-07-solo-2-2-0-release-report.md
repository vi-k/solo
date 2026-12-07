> **Состояние на 2026-12-07:** выпущено по слову владельца «опубликуй solo
> 2.2.0»: релизный коммит `5ca42837`, тег `solo-v2.2.0`, на pub.dev 2.2.0;
> оверрайды выше `solo` сняты, кроме пути на ядро у `flutter_solo`
> и `camera_example` до scopo. Подготовка
> — `c54fbf68` по слову «готовь выпуск async_job 1.1.0 и solo 2.1.2», номер
> 2.2.0 владелец принял; правки по ревью codex
> (`2026-12-07-releases-prep-review-report.md`); вторая часть после выхода
> `async_job` 1.1.0 — `959631a3`, `livep` на нём зелёный.
> **Что это:** подготовка минорного выпуска `solo` 2.2.0 под `async_job` 1.1 —
> правки насоса после 2.1.1 и страница о riverpod.
> **Связанные записи:** `2026-12-07-async-job-1-1-0-release-report.md`,
> `2026-12-07-releases-prep-review-report.md`,
> `2026-11-29-solo-2-1-1-release-report.md`,
> `2026-12-01-solo-close-from-rules-line-report.md`,
> `2026-12-07-riverpod-page-bridge-review-report.md`.

# Выпуск solo 2.2.0

По слову владельца 2026-12-07 «готовь выпуск async_job 1.1.0 и solo 2.1.2».
Слово понято как подготовка: разрешение на связку каждого пакета приходит
отдельным запросом, состоящим только из просьбы опубликовать.

## Почему 2.2.0, а не 2.1.2

Владелец назвал 2.1.2: так выпуск звался в `docs/handoff.md` с 2026-12-01,
когда в дереве была одна правка насоса и нового ядра он не требовал. С тех пор
насос `solo` взял два новых члена протокола движка, и выпуск идёт под минор
ядра. `docs/conventions.md` говорит прямо: «выпуск `solo` под минор ядра —
минор `solo`». Довод тот же, что у правила: `solo` реэкспортирует `async_job`
целиком, и `onCancel` у `join` становится и его публичным API — новый
необязательный параметр, минор. Патч 2.1.2 с этим составом был бы исключением
из правила версий проекта. Владелец 2026-12-07: «согласен на solo 2.2.0».

## Что в выпуске

Раздел «Unreleased» `CHANGELOG.md`, который вторая часть подготовки сделает
разделом «2.2.0»:

- над разделами — абзац о реэкспорте ядра, как у 1.0.0;
- «Added» — `solo` требует `async_job` 1.1 (`>=1.1.0 <1.2.0`) и реэкспортирует
  то, что ядро добавило;
- «Changed» — отмена, которую `cancelAll` просит у работающей задачи, несёт
  трассу вызова `cancelAll`;
- «Fixed» — тринадцать правок насоса: шаг, кончившийся закрытием из правил
  (`2026-12-01-solo-close-from-rules-line-report.md`), строки `Solo.debug` и их
  обратные вызовы, задачи, которые держит вызов `solo`, пока его обработчики
  пускают чужой код;
- «Documentation» — страница о riverpod: мост и его цена
  (`2026-12-07-riverpod-page-bridge-review-report.md`).

## Зависимости и порядок

`solo` выходит после `async_job` 1.1.0: граница `>=1.1.0 <1.2.0` на pub.dev
разрешится только после него. От scopo `solo` не зависит, и его связка может
идти сразу за ядром. `docs/handoff.md` прежде ставил scopo перед `solo`; ждёт
scopo только `flutter_solo`.

### Первая часть — сделана

Коммит `c54fbf68` «chore: prepare solo 2.2.0», поправленный по ревью:

- `async_job: '>=1.1.0 <1.2.0'` в `packages/solo/pubspec.yaml` и у генератора
  сверки `model/solo/trace/pubspec.yaml`: он берёт `solo` путём, и со старой
  границей pub его не разрешит;
- раздел «Added» и абзац о реэкспорте в «Unreleased» `CHANGELOG.md`
  и в переводе;
- первые строки оверрайдов `async_job_lints`, `solo_lints` и примера
  `flutter_solo` называют `solo` 2.2.0; у `flutter_solo` и `camera_example`
  первая строка ещё и говорит, что оверрайд на ядро живёт до scopo под
  `async_job` 1.1.

Номер 2.2.0 и заголовок раздела `c54fbf68` поставил сразу, а ревью (I6) вернуло
их: в `main` `solo` остаётся `2.1.1` с «Unreleased» и «Не выпущено». Иначе пуш
связки ядра собрал бы сайт со страницей «2.2.0» списка изменений `solo`, пока
на pub.dev 2.1.1, — тот же довод, что у `solo` 2.1.0
(`2026-11-27-solo-2-1-0-release-report.md`, «Зависимости и порядок»).

### Вторая часть — сделана после выхода ядра

Одним коммитом «chore: prepare solo 2.2.0 against async_job 1.1.0»:

- `version: 2.2.0`, «Unreleased» — раздел «2.2.0», в переводе так же;
- удалить оверрайды у `solo`, `packages/solo/example` и `model/solo/trace`
  и добавить удаление в индекс (`git add`), иначе `dart pub publish` ругается
  на то, чего в дереве нет.

Проверки этого коммита:

- в каждом из трёх корней `dart pub upgrade async_job` и по `pubspec.lock`:
  `async_job` 1.1.0, источник `hosted`. Индекс pub.dev отдаёт новую версию
  не сразу: после 1.0.6 шесть корней из семи остались на старой до повторного
  `upgrade`;
- анализ и тесты `solo`, его примера и генератора, `trace push`;
- `dart pub publish --dry-run` в чистом `packages/solo` — «Package has 0
  warnings.», без подсказки об оверрайдах, и `example/pubspec_overrides.yaml`
  в списке файлов больше нет: сейчас он попадает в архив, и пример из архива
  ищет ядро по пути `../../async_job`;
- раскладка архивов и прогон на полу Flutter 3.38.1.

Сделано 2026-12-07, когда API pub.dev отдал `async_job` 1.1.0. Все три корня
после `dart pub upgrade async_job` — `async_job` 1.1.0 `hosted` с первого раза.
Формат и «No issues found!» у всех трёх; `solo` +3026, пример +112, генератор
+62; `trace push` — «targeted: 14 of 14 as expected», «trace: green». Пробная
публикация из чистого дерева — «Package has 0 warnings.», `pubspec_overrides`
в выводе нет. Пол Flutter 3.38.1 — «every archive passes its gate on the floor:
7 roots», `solo` +3010 и 16 пропущенных, как в CI.

### `livep`

`AGENTS.md` велит гонять полную живость пула, `livep`, руками перед выпуском,
где менялся насос, и после правки модели. С 2.1.1 менялось и то, и другое.
Прежний прогон остановлен через 15 минут; в `docs/handoff.md` стояли «6–8 часов
с кучей 14 ГБ» — прикидка без замера; владелец 2026-12-06 сказал о нём «пока
не надо», 2026-12-07 — «livep пока не гоняй». До связки `solo` нужно было одно
из двух: прогон `livep` с зелёным итогом или слово владельца выпустить без
него.

Владелец 2026-12-07: «запусти livep, но так, чтобы он не мешал соседним
сессиям». Прогон на `959631a3` — коммите второй части подготовки: `nice -n 20`,
четыре потока, куча 6000 МБ, сторож, который остановил бы его на 9 ГБ
резидентной памяти java. Начат в 15:16:07, кончился в 16:47:43, за 1 ч 31 мин:
91 200 550 состояний, 21 924 866 различных, глубина 23; три ветви временных
свойств проверены за 24 мин 24 с — «Model checking completed. No error has been
found.». Оценка вероятности пропуска из-за совпавших отпечатков — 9.8E-5
по фактическим отпечаткам.

Прикидка в 6–8 часов не опиралась ни на один замер. Замеры, которые есть: 12
164 994 различных за 29 мин до рамок вызовов
(`2026-11-28-solo-queue-tla-accumulators-report.md`) и 2 ч 22 мин на шести
потоках с кучей 14 ГБ, когда модель переехала в дерево
(`2026-11-30-solo-model-in-tree-design.md`). Рамки и окна меньше чем удвоили
пространство, а живость с тех пор проверяется один раз в конце
(`-lncheck final`): обход шёл 67 минут, проверка живости — 24.

Что зелёный итог что-то значит, проверено мутациями живости на базе `livep`
из таблицы `model/solo/mutations.txt`:
`mutations --only noPumpOnUnlink lineKeepsStepping` на том же коммите,
`nice -n 20` — «4 of 4 caught»: обе мутации ловятся и инвариантом `NoIdleStall`
трассой в 7 состояний, и нарушением временного свойства трассой в 7 состояний,
за 584 и 212 с.

### После связки `solo`

- `async_job_lints` и `solo_lints` снимают оверрайды на оба пакета; их
  `async_job: ^1.0.0` и `solo: ^2.1.0` берут выпуски с pub.dev, своих выпусков
  им не нужно. Проверка: `dart pub upgrade async_job solo`, по `pubspec.lock` —
  1.1.0 и 2.2.0 из `hosted`, анализ и тесты. Свежий `pub get` со старым
  `pubspec.lock` оставляет прежнюю пару (зонд ревью I7).
- Пример `flutter_solo` снимает оба оверрайда: `flutter_solo` он берёт путём,
  а scopo — dev-зависимость `flutter_solo` и в граф примера не входит.
- `flutter_solo` и `camera_example` снимают оверрайд на `solo` и держат
  оверрайд на `async_job`: scopo 1.0.0 держит `async_job: '>=1.0.0 <1.1.0'`,
  и без оверрайда pub выбирает старую пару `async_job` 1.0.6 и `solo` 2.1.1
  и проходит зелёным против чужого выпуска. Сперва `flutter pub get`
  в `camera_example`: `flutter analyze` пакета обходит приложение.
- После выхода scopo под ядро 1.1 оба снимают и этот оверрайд, с той же
  проверкой `pubspec.lock`.
- README `flutter_solo` с 2026-12-06 показывает `onCancel` у `join` и дойдёт
  до pub.dev с выпуском `flutter_solo` после scopo, с нижней границей
  `solo: ^2.2.0`: под старой границей пользователь `solo` 2.1 не получил бы
  параметра из README.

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
  с оверрайдами дерева, то есть против ядра 1.1.0 и `solo` из дерева;
- дерево после прогонов не сдвинулось.

Пол приложения `camera_example` на Flutter 3.44.0 локально не прогнан: SDK
не установлен; его проверит задание `floor` CI на пуше связки.

`dart pub publish --dry-run` в `packages/solo` из чистой копии — «Package has 0
warnings and 1 hint.»: подсказка «Non-dev dependencies are overridden in
pubspec_overrides.yaml» — об оверрайдах на ядро, которые снимает вторая часть
подготовки.

После правок по ревью, на дереве с `9c312245`: `solo` +3026 и «No issues
found!», пример `solo` +112, `flutter_solo` +344, задание `docs` зелёное.

## Связка

Перед связкой, тем же заходом: дерево чистое, `main` не отстаёт
от `origin/main`, тега `solo-v2.2.0` нет ни локально (`git tag --list`),
ни в origin (`git ls-remote --tags`), на pub.dev (API
`https://pub.dev/api/packages/solo`) — 2.1.1, а `async_job` — 1.1.0.

Связка — релизный коммит «Release solo 2.2.0» с этой записью, аннотированный
тег `solo-v2.2.0` на нём, `git push --follow-tags` и `dart pub publish`
из чистого дерева `packages/solo`.

После неё: API pub.dev отдаёт 2.2.0 последней, тег `solo-v2.2.0` в origin
указывает на релизный коммит, `gate` и `site` CI по пушу зелёные — `site`
запускается, раз пуш тронул документы; затем шапка этой записи
и `docs/handoff.md`, и шаги «После связки `solo`».

## Как прошло

Перед связкой: дерево чистое, `main` впереди `origin/main` на пять коммитов
и не отстаёт, тега `solo-v2.2.0` нет ни локально, ни в origin, API pub.dev —
`solo` 2.1.1 и `async_job` 1.1.0, пробная публикация — «Package has 0
warnings.».

Связка прошла подряд: релизный коммит `5ca42837` «Release solo 2.2.0»,
аннотированный тег `solo-v2.2.0` на нём, `git push --follow-tags` —
`origin/main` с `3fb03aed` на `5ca42837` вместе с тегом, —
и `dart pub publish --force` из чистого дерева `packages/solo`: «Successfully
uploaded https://pub.dev/packages/solo version 2.2.0». API pub.dev отдаёт 2.2.0
последней, тег в origin указывает на `5ca42837`, `gate` (прогон 47819361291)
и `site` (47819361112) по пушу зелёные.

## После выпуска

Коммитом «chore: drop the overrides on solo after 2.2.0»:

- `async_job_lints`, `solo_lints` и пример `flutter_solo` — без оверрайдов;
- `flutter_solo` и `camera_example` — только оверрайд на `async_job`, первая
  строка говорит, что он живёт до scopo под ядро 1.1.

`dart pub upgrade async_job solo` у линтов
и `flutter pub upgrade async_job solo` у трёх Flutter-корней, камера первой.
По `pubspec.lock`:

| Корень | `async_job` | `solo` | scopo |
|---|---|---|---|
| `async_job_lints` | 1.1.0 hosted | 2.2.0 hosted | — |
| `solo_lints` | 1.1.0 hosted | 2.2.0 hosted | — |
| `camera_example` | 1.1.0 path | 2.2.0 hosted | 1.0.0 hosted |
| `flutter_solo` | 1.1.0 path | 2.2.0 hosted | 1.0.0 hosted |
| пример `flutter_solo` | 1.1.0 hosted | 2.2.0 hosted | — |

Анализ везде «No issues found!», `flutter analyze` у трёх Flutter-корней тоже;
`async_job_lints` +234, `solo_lints` +174, `tool/plugin_probe.py` — «ok
solo_lints, async_job_lints»; `flutter_solo` +344, его пример +6,
`camera_example` +291. Пол Flutter 3.38.1 — «every archive passes its gate on
the floor: 7 roots».

После выхода scopo под ядро 1.1 `flutter_solo` и `camera_example` снимают
и оверрайд на `async_job`, с проверкой по `pubspec.lock`; затем выпуск
`flutter_solo` с нижней границей `solo: ^2.2.0`.
