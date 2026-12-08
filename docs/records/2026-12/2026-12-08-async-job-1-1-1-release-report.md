> **Состояние на 2026-12-08:** подготовлено по слову владельца «готовь выпуск
> async_job 1.1.1», не выпущено: связка — отдельным запросом владельца.
> **Что это:** подготовка патча `async_job` 1.1.1 — `join` с `onCancel`
> снимает колбэк один раз.
> **Связанные записи:** `2026-12-07-async-job-1-1-0-release-report.md`,
> `2026-12-07-join-on-cancel-delta-review-report.md`,
> `2026-12-07-join-on-cancel-delta-3-review-report.md`.

# Выпуск async_job 1.1.1

По слову владельца 2026-12-08 «готовь выпуск async_job 1.1.1». Слово понято как
подготовка: разрешение на связку приходит отдельным запросом, состоящим только
из просьбы опубликовать.

## Что в выпуске

Раздел «1.1.1» `CHANGELOG.md`, «Fixed»: `JobContext.join` с `onCancel` снимает
колбэк один раз. В 1.1.0 значение, которое действие вернуло сразу, снимало его
дважды — до `await` и в `finally`; встроенный remover ядра второй вызов
пропускает, а движок, чьё переопределение `addCancelCallback` отдаёт remover
без второго вызова, ронял успешный `join` и терял значение без `dispose`.
Правки — `4972e22f` (найдено вторым кругом ревью,
`2026-12-07-join-on-cancel-delta-review-report.md`, I1) и `40b7a592` (remover,
который бросил, вызывался второй раз из `finally`; третий круг,
`2026-12-07-join-on-cancel-delta-3-review-report.md`). Ревью правки закрыто
тремя кругами по правилу.

Кроме кода, с 1.1.0 в ядре менялись только тесты: `join_on_cancel_test.dart`
к правке, а тесты с настоящим временем в `observing_rakes_test.dart`,
`run_all_test.dart` и `callback_removal_test.dart` больше не краснеют под
нагрузкой (`e424b401`, `9a91451e`). В архив тесты входят, но поведения пакета
не меняют.

## Почему патч

Только исправление поведения, без новых членов и без смены протокола движка:
патч по `docs/conventions.md`.

## Зависимости и порядок

Выпускается одно ядро. Выше него никто нижнюю границу не поднимает:
`addCancelCallback` не переопределяет ни `solo`, ни `flutter_solo`, ни scopo,
и встроенный remover ядра второй вызов пропускал и в 1.1.0; пользователь `solo`
получает патч обычным разрешением `>=1.1.0 <1.2.0`.

Оверрайды на `async_job` из дерева живут до выхода патча: у `solo`, его
примера, генератора сверки `model/solo/trace`, обоих линтов и примера
`flutter_solo` — с первой строкой «Until the next async_job release is
published.»; после связки они снимаются с проверкой по `pubspec.lock`.
`flutter_solo` и `camera_example` держат свой оверрайд дальше, пока не выйдет
scopo под ядро 1.1; после связки у них остаётся в первой строке одно условие —
scopo.

## Подготовка

Коммит «chore: prepare async_job 1.1.1»:

- `version: 1.1.1` в `packages/async_job/pubspec.yaml`;
- «Unreleased» в `CHANGELOG.md` стал разделом «1.1.1», «Не выпущено» в переводе
  `docs/ru/async_job/CHANGELOG.md` — тоже; `check_translations.py` — «no
  differences».

README и `extending.md` называют `1.1.0` и `>=1.0.0 <1.1.0` только как общие
примеры и остаются.

## Чем проверено

На копии дерева на `ea0b6cb2`, коммите подготовки, — Dart 3.14.0 и Flutter
3.50.0, локально, шаги гейта по `.github/workflows/gate.yml`:

- задание `dart`: формат — «0 changed», `dart analyze --fatal-infos` везде «No
  issues found!», `dart doc --dry-run` у ядра, `solo` и обоих линтов — «Found 0
  warnings and 0 errors.»; `async_job` +2034, `solo` +3026, пример `solo` +112,
  `async_job_lints` +234, `solo_lints` +174; `tool/plugin_probe.py` — «ok
  solo_lints, async_job_lints»; пакеты выше ядра — с оверрайдами дерева,
  то есть против 1.1.1;
- генератор сверки `model/solo/trace`: формат, анализ, +62;
- задание `flutter`: анализ чистый, `flutter_solo` +344, его пример +6,
  `camera_example` +291. Первый `flutter analyze` пакета `flutter_solo` нашёл
  1629 замечаний в `camera_example`: скрипт проверки звал его
  до `flutter pub get` приложения, а анализ пакета обходит и приложение; после
  него — «No issues found!»;
- задание `docs`: заливка, ширина, ссылки, dartdoc, переводы, сборка сайта (100
  страниц) и `build_site_test.py` — зелёные;
- `dart pub publish --dry-run` в `packages/async_job` — «Package has 0
  warnings.»;
- раскладка архивов и прогон на полу Flutter 3.38.1 с Dart 3.10.0 — «every
  archive passes its gate on the floor: 7 roots», `async_job` +2034, `solo`
  +3010 и 16 пропущенных, `solo_lints` +143 — с третьего прогона. Первый
  кончился «red: solo», причина не сохранилась: скрипт оставил только хвост
  вывода. Второй — «red: async_job»: `chains_rakes_test.dart`, «The code of the
  page ctx.run does not take the continuation: the error the page quotes»,
  получил одну и ту же ошибку анализатора дважды при одной ожидаемой. Нагрузка
  машины тогда — около 50; при нагрузке около 12 этот тест прошёл на полу 10
  раз из 10 и на Dart 3.14.0 — 10 из 10, третий прогон пола — зелёный. Тест
  и `compile_errors.dart` с 1.1.0 не менялись; разбор — ниже, раздел «Двойная
  ошибка анализатора»;
- дерево копии после прогонов не сдвинулось.

Задание `snippets`, стенд экранов `flutter_snippets.py` и пол приложения
`camera_example` на Flutter 3.44.0 локально не гонялись: код страниц
и приложения с 1.1.0 не менялся; их проверит CI на пуше связки.

## Двойная ошибка анализатора

По слову владельца «разбери двойную ошибку анализатора в chains_rakes_test».
Тесты, которые ждут ошибку компиляции, зовут помощник `compileErrors`
из `test/support/compile_errors.dart`; у `solo` — его копия. Помощник пишет
библиотеку во временный каталог, запускает `dart analyze --format=machine`
и берёт сообщения строк `ERROR`.

Набор ядра в раскладке архива на полу Dart 3.10.0 прошёл десять раз при
нагрузке 30–50, с помощником, который сохранял вывод анализатора, когда строки
повторялись. Один прогон из десяти покраснел, на этот раз в другом тесте —
`run_all_test.dart`, «a job that starts itself is no branch: the compiler turns
it away», — и вывод `dart analyze` (код выхода 3) был таким:

```text
ERROR|COMPILE_TIME_ERROR|ARGUMENT_TYPE_NOT_ASSIGNABLE|/private/tmp/compile_errorsSQ1lA0/attempt.dart|5|20|8|The argument type 'List<Job<int>>' can't be assigned to the parameter type 'Iterable<ChildJob<dynamic>>'.
ERROR|COMPILE_TIME_ERROR|ARGUMENT_TYPE_NOT_ASSIGNABLE|/private/tmp/compile_errorsSQ1lA0/attempt.dart|5|20|8|The argument type 'List<Job<int>>' can't be assigned to the parameter type 'Iterable<ChildJob<dynamic>>'.
```

Строки совпадают целиком: файл, строка, колонка, длина и текст. Дубль даёт сам
`dart analyze`, а не код тестов и не ядро. Почему анализатор повторил
диагностику, не выяснено: исходников `dartdev` и сервера анализа в SDK нет,
а зонды его не вызвали — ни перезапись файла через 0,3–2,5 с после запуска
анализатора на Dart 3.14.0, ни 60 анализов по десять параллельно на Dart 3.14.0
и на 3.10.0. На Dart 3.14.0 тот же набор в той же раскладке прошёл десять раз
из десяти, и ни одного дубля помощник не записал. Значит, сбой виден на полу,
где его гоняет задание `floor` CI, и под нагрузкой; на текущем SDK за эти
прогоны его не было.

По слову владельца «почини помощник compile_errors» обе копии помощника
разбирают вывод функцией `machineMessages` и строку машинного вывода, которая
целиком повторяет уже взятую, берут один раз. Разных диагностик это
не склеивает: две разные расходятся хотя бы в одном поле. Держат правку тесты
`compile_errors_test.dart` в обоих пакетах — копии друг друга. Тест «a line the
analyzer repeats whole is taken once» на разборе без правки красный: вместо
одной ошибки — две; с правкой зелёный, как и два соседних — то же сообщение
в другом месте остаётся второй ошибкой, предупреждение сохраняет код. Наборы:
ядро +2037, `solo` +3029.

Архив ядра несёт тесты, поэтому на копии дерева на `146acbfa` раскладка и пол
прогнаны заново, трижды подряд, при нагрузке 30–36;
`dart pub publish --dry-run` ядра — «Package has 0 warnings.». Первый и третий
прогоны — «every archive passes its gate on the floor: 7 roots», ядро +2037.
Во втором ядро тоже зелёное, а покраснел `solo`: два теста `queue_test.dart`
с бюджетом в 6 с — «a long queue costs each job the same, not the length of the
queue» (8,84 с) и «a policy with a key asks the jobs of its key, not the queue»
(9,03 с). Это тот же род, что тесты ядра на линейное время до `9a91451e`:
абсолютный бюджет, который нагрузка переходит; к выпуску ядра они не относятся.
Возможно, и «red: solo» первого прогона пола на `ea0b6cb2` — они же: его вывод
не сохранился.

## Связка

Перед связкой, тем же заходом: дерево чистое, `main` не отстаёт
от `origin/main`, тега `async_job-v1.1.1` нет ни локально, ни в origin,
на pub.dev (API `https://pub.dev/api/packages/async_job`) последняя — 1.1.0.

Связка — релизный коммит «Release async_job 1.1.1» с этой записью,
аннотированный тег `async_job-v1.1.1` на нём, `git push --follow-tags`
и `dart pub publish` из чистого дерева `packages/async_job`.

После неё: API pub.dev отдаёт 1.1.1 последней, тег в origin указывает
на релизный коммит, `gate` и `site` CI по пушу зелёные. Затем — снятие
оверрайдов выше ядра, шапка этой записи и `docs/handoff.md`.
