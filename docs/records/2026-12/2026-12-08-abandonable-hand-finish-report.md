> **Состояние на 2026-12-08:** правка в `main`, не выпущена; ревью codex —
> три круга разобраны, все находки исправлены, третий чистый. Ждёт выпуска
> патча `async_job` 1.1.2.
> **Что это:** ручной `finish` в каскаде принятой отмены больше не оставляет
> ожидание `abandonable` висеть до значения действия.
> **Связанные записи:** `2026-11-25-invariant-checking-plan.md`,
> `2026-11-26-core-tla-draft-report.md`,
> `2026-11-26-async-job-1-0-5-release-report.md`.

# Ожидание abandonable при ручном finish

По слову владельца 2026-12-08 «разбери ожидание abandonable при ручном finish»,
затем «делай правку кода, ревью - codex».

## Дефект

Модель ядра на TLA+ нашла его 2026-11-26
(`2026-11-26-core-tla-draft-report.md`, трасса `AbandonableEndsAtOnce`),
и с выпуска 1.0.5 он стоял пунктом «не тронуто». Движок кончает задачу руками
через `finish` изнутри каскада отмены, которую задача приняла, — например,
из `onCancel` ребёнка. `finish` очищает колбэки отмены, и проход по ним,
который идёт после каскада, до гонки `abandonable` не доходит. Тело, ждущее
`abandonable`, слышало отмену только тогда, когда действие возвращало значение,
а при действии, которое не кончается, — никогда. Dartdoc `abandonable` обещает
обратное: ждать «no longer than this job lives» и кончить ожидание с приходом
отмены.

Зонд на ядре 1.1.1, отмена в 0 мс, действие кончается в 1000 мс:

| Случай | Задача кончилась | Тело слышит отмену |
|---|---|---|
| Обычная отмена | 0 мс | 0 мс |
| Ручной `finish` в каскаде | 0 мс | 1000 мс, после освобождения значения |
| Ручной `finish`, действие не кончается | 0 мс | никогда |

`onError` и зона в третьем случае молчат: тело висит на кончившейся задаче,
и об этом не слышит никто. Путь открыт только стороннему движку: `solo` роняет
руками лишь задачи, ещё не начавшие тело, scopo `finish` не зовёт.

## Правка

`JobBase` держит второй список, `_races`, с колбэками гонок `abandonable`
в полёте; они стоят и среди колбэков отмены. `finish` на задаче с принятой
отменой зовёт их до очистки, и ожидание кончается этой отменой сразу. Значение,
пришедшее позже, освобождается, как при обычной гонке. Колбэк гонки снимается
из обоих списков, когда вызов кончился.

Комментарий в `forward` больше не называет ручной `finish` причиной
непройденного прохода: осталась одна — бросивший сырой колбэк
`addCancelCallback`, зарегистрированный раньше гонки. Этот случай описан
в dartdoc `addCancelCallback` и правкой не тронут.

Тексты: dartdoc `JobBase.finish`, раздел «Finishing a job by hand»
`doc/extending.md`, раздел «Unreleased» `CHANGELOG.md` с «Fixed»; переводы
в `docs/ru/async_job/`. Оверрайды восьми корней на `async_job` возвращены
до выпуска ядра.

## Тесты

В `test/late_value_test.dart` три теста закрепляли прежний порядок «значение
освобождено, потом отмена». Они переписаны на время событий:

- тело ждёт вызов, ловит отмену или пропускает её, значение приходит или нет —
  четыре варианта; отмена в 0 мс, значение, если пришло, освобождается в 1000
  мс, `onError` и зона пусты;
- будущее вызова держит не тело — отмена в 0 мс, освобождение в 1000 мс.

На ядре без правки красные все пять, с правкой ядро +2040.

## Проверки

С оверрайдами на дерево ядра: формат и `dart analyze --fatal-infos` чистые;
`async_job` +2040, `solo` +3036, `async_job_lints` +234, `solo_lints` +174,
генератор сверки +62, пример `solo` +112; `flutter analyze` чистый,
`flutter_solo` +344, его пример +6, `camera_example` +291.

## Ревью Codex, круг 1

Codex `gpt-6.2-sol`, `xhigh`, полный круг по `521964ef`, отчёт дословно.
Песочница не пустила `dart test` через FVM (запись в кеш `~/fvm`): прогоны
зондов он делал бинарником Dart VM напрямую. Ссылки на копию дерева заменены
путями от корня. Правки по находкам — коммитом следом.

### Прогон

Первый полный круг по `521964ef`. `git show HEAD` завершился строкой
`+    path: ../async_job`. После удаления обоих временных зондов
`git status --short` вернул пустой вывод.

В `packages/async_job` и `packages/solo` я по два раза вызвал `dart test`
и `dart analyze --fatal-infos`. Все восемь попыток завершились с кодом 1
до запуска тестов или анализатора. У всех была одна и та же последняя строка,
включая отдельный вызов `dart --version`:

```text
/Users/user/fvm/versions/3.50.0/bin/internal/update_engine_version.sh: line 78: /Users/user/fvm/versions/3.50.0/bin/cache/engine.realm: Operation not permitted
```

`mkdir -p "$TMPDIR"` вернул пустой вывод. Обе попытки записи в заданный каталог
закончились строкой `touch:
/Users/user/.claude/jobs/1fa26c13/tmp/review-out/scratch/write-probe: Operation
not permitted`. Для отдельных зондов я воспользовался разрешённым временным
файлом в `packages/async_job/test/`. Его запускал бинарником Dart VM
с `--packages=packages/async_job/.dart_tool/package_config.json`. Последняя
строка финального прогона — `Probe checks failed: 0`. Проверки зонда прошли,
а диагностические трассы воспроизвели находки ниже.

Для ожидающего тела, внешнего держателя future и работы `unattended` проверил
позднее значение, позднюю ошибку и действие, которое не завершается. Во всех
девяти случаях ожидание закончилось принятой `Cancelled(manual)`. Позднее
значение освободилось один раз через `dispose` или `discard`, поздняя ошибка
один раз дошла до `onError` и затем до зоны. Без принятой отмены ручной
`finish` сохранял прежнее поведение, в том числе когда движок передавал ему
`Cancelled`. Повторный `finish` сохранял исход. Проверил также ветку `runAll`,
ручное завершение из уборки после броска `onCancelRaw` и ручное завершение
из соседней ветки того же каскада после броска сырого колбэка ребёнка.

Для мутаций `python3 -` собрал отдельный временный Dart-файл из исходников
и пяти новых тел тестов из `late_value_test.dart`. Последняя строка команды —
`Mutation comparison finished`. Счёт именно по этим пяти телам тестов:

- `HEAD` — `New test bodies: 5 passed, 0 failed`.
- `HEAD^` и удаление пробуждения гонок — в каждом случае
  `New test bodies: 0 passed, 5 failed`.
- Безусловное пробуждение — `New test bodies: 5 passed, 0 failed`. Зонд без
  принятой отмены поймал `Null check operator used on a null value`.
- Удаление `removeRace()` — `New test bodies: 5 passed, 0 failed`. Зонд увидел
  одну запись в `_races` после завершения вызова.
- Пробуждение после `_done.complete` — `New test bodies: 5 passed, 0 failed`.
  В зонде `done` возобновился раньше ожидающего `abandonable`. На `HEAD`
  порядок обратный.
- Пробуждение перед `onFinish` — `New test bodies: 5 passed, 0 failed`. Мутация
  закрыла случай синхронной ошибки из `onFinish`, но воспроизвела потерю
  ресурса и незавершённый `done`.

`git diff --check HEAD^ HEAD` вернул пустой вывод. Последние строки проверок
документов — `no differences` у `python3 tool/check_translations.py`,
`every paragraph is filled to 79 columns` у `python3 tool/reflow.py --check`
и `no Markdown line over 79 columns, no blank line doubled`
у `python3 tool/check_line_width.py`. Английские правки и русские переводы
совпадают по смыслу. Зонд подтвердил, что строка «runs none» в таблице
`extending.md` верна для пользовательских `onCancel`. Внутреннюю гонку `finish`
будит напрямую, минуя переопределённый `addCancelCallback`. Ограничения в шапке
`JobContext` относятся к новым вызовам, а проверенная гонка началась
до завершения задачи.

Задание назначило Codex ревьюером первого круга и потребовало чистого дерева.
Это имеет приоритет над общим правилом про Opus и требованиями обновить
`handoff`, записать вердикты и закоммитить их.

### Находки

#### P1 — ручной `finish` теряет значение между регистрацией уборки и доставкой держателю

`JobContextBase._race.forward` получает значение после выхода тела,
регистрирует его уборку через `_keepLate` и уступает микрозадачу. В это окно
движок может принять отмену и вызвать `JobBase.finish` из колбэка ребёнка.
`finish` завершает future отменой и сбрасывает стек уборки. Когда `forward`
возобновляется, `completer` уже завершён, и значение остаётся без получателя
и без уборки.

Зонд вызывает `Completer.sync.complete('db')` и сразу `job.cancel()`. Перед
отменой на стеке уже была одна регистрация. При обычной отмене держатель
получил `Cancelled(manual)`, а `discard` сработал. При ручном `finish`
держатель получил ту же отмену, но ни `discard`, ни `dispose` в отдельных
прогонах не сработали. На `HEAD^` держатель хотя бы получал `db`. Передача
значения и выбор владельца его уборки должны завершаться до уступки
микрозадачи. Если отмена всё же выигрывает после постановки уборки, её
регистрация должна пережить ручной `finish` и исполниться ровно один раз.
`packages/async_job/lib/src/job_context.dart`, строка 1246,
`packages/async_job/lib/src/job_base.dart`, строка 1594

**Вердикт:** принято, P1 подтверждён тестом «a value the holder the body walked
away from took before the job was ended by hand in the cascade of its
cancellation reaches the holder»: на `521964ef` держатель получал
`Cancelled(manual)`, значение пропадало без освобождения. Исправлено: гонка
уходит из `_races`, как только действие кончилось, и `finish` будит только
вызовы, которые ещё ждут действие; держатель получает значение, как до правки.
Разошлось с предложенным: регистрация, сброшенная ручным `finish`,
не переживает его — `finish` уборку не разматывает, так говорит `extending.md`.

#### P1 — синхронная ошибка из `onFinish` подменяет уже принятую отмену

`JobBase.finish` вызывает `onFinish` до пробуждения гонок. Если наблюдатель
завершает действие через `Completer.sync.completeError`,
`JobContextBase._race.forward` передаёт ошибку напрямую ожидающему телу. Гонка
уже завершена к моменту обхода `_races`. Зонд получил `StateError(operation)`
в теле и пустые `onError` и зону. Та же ошибка из `whenCancelled`, когда обход
`_races` уже прошёл, дала телу `Cancelled(manual)`, а ошибку отправила
наблюдателю и в зону.

Случай воспроизводится и на `HEAD^`. Коммит закрывает ожидание позднего
значения, но оставляет эту ветку обещанного поведения открытой. После принятия
отмены ветка ошибки действия должна завершать ожидающего этой отменой
и направлять ошибку действия по правилам поздней ошибки. Мутация с пробуждением
до `onFinish` подтвердила порядок, но сама по себе оставила следующую находку.
`packages/async_job/lib/src/job_base.dart`, строка 1584,
`packages/async_job/lib/src/job_context.dart`, строка 1258

**Вердикт:** принято, P1 подтверждён тестом «an error the action throws while a
job ended by hand in the cascade of its cancellation tells its observer is a
late error»; случай старше правки. Исправлено как предложено: в ветке ошибки
`forward`, если действие кончилось ошибкой на отмеченной задаче раньше, чем
гонка услышала отмену, вызов кончается отменой, а ошибка идёт как поздняя,
в `onError`. Так же уже работала ветка значения. Запись в `CHANGELOG.md`
с переводом.

#### P2 — исключение из гонки оставляет задачу с исходом и навсегда незавершённым `done`

Вызов `race()` внутри `JobBase.finish` идёт без защиты после установки статуса
`finished`, но до `_done.complete`. При этом `onCancel` синхронно читает
переопределяемый `JobContextBase.pendingCancel`, а `Completer.completeError`
синхронно зовёт `ZoneSpecification.errorCallback`. Обычная обёртка
`addCancelCallback` в этот вызов не входит.

Два зонда по отдельности бросили из геттера закрытого контекста
и из обработчика зоны. В обоих случаях `outcome` уже стоял, `done` остался
незавершённым, а `whenCancelled` и `whenFinished` не вызвались. Повторный
`finish` не восстановил задачу. На `HEAD^` тот же зонный зонд получил оба
уведомления и `done`. Стоит передавать гонкам уже прочитанную принятую отмену
и гарантировать завершение `done` и уведомлений даже при исключении из одной
гонки. `packages/async_job/lib/src/job_base.dart`, строка 1594,
`packages/async_job/lib/src/job_context.dart`, строка 1195

**Вердикт:** принято, P2 подтверждён тестом «a race that throws as a job ended
by hand in the cascade of its cancellation tells it does not keep the job from
finishing»: на `521964ef` ни `whenFinished`, ни `done`. Исправлено: каждый
вызов гонки в `finish` под `try`, ошибка — в `notifyError`, как у хука
`finished`. Передавать гонкам прочитанную отмену не стал: защиты хватает,
и геттер читается один раз на гонку.

#### Minor — действие может зарегистрировать гонку на уже завершённой задаче

`abandonable` зовёт `action()` до `_race`. Если действие синхронно приводит
к `finish` и возвращает future, `_race` добавляет колбэки после того, как
`finish` очистил списки. Зонд увидел по одной записи в `_races` и `_onCancel`
у уже завершённой задачи, с принятой отменой и без неё. Записи исчезли только
после завершения действия. Для незавершающегося действия второго прохода
очистки нет. Регистрация в `_onCancel` существовала раньше, `_races` добавляет
ещё одну. Достаточно пропускать обе регистрации после завершения задачи,
сохранив обработку результата действия.
`packages/async_job/lib/src/job_context.dart`, строка 1147,
`packages/async_job/lib/src/job_context.dart`, строка 1290

**Вердикт:** принято, Minor. Исправлено: на задаче, которую кончило само
действие, `_race` не регистрирует колбэков, а отмену, если она есть, отдаёт
сразу, как и раньше. Тест «a job its abandonable action ended lets go of the
call» в `retention_test.dart` красный без правки.

#### Minor — повтор решения 167. В правилах уборки не указано условие выдачи позднего значения

Абзац после таблицы `A value that comes late` обещает внешнему держателю
освобождённое значение, а `unattended` — `StateError`. Зонд без принятой отмены
подтвердил выдачу значения держателю. При принятой отмене держатель
и `unattended` получили `Cancelled(manual)` до прихода значения. Новый абзац
в `extending.md` описывает именно эту ветку. Стоит явно ограничить старый абзац
случаем без принятой отмены и внести то же уточнение в перевод.
`packages/async_job/doc/cleanup-rules.md`, строка 370,
`packages/async_job/doc/extending.md`, строка 217

**Вердикт:** принято с новым доводом к решению 167: абзац о четвёртой строке
не делал исключения для задачи, принявшей отмену, и до этой правки. Исправлено:
абзац `cleanup-rules.md` с переводом получил исключение, решение 167
в `docs/settled.md` — ту же оговорку.

## Проверки после круга 1

Ядро +2044: четыре новых теста, три в `late_value_test.dart` и один
в `retention_test.dart`; каждый красный на `521964ef`. Формат и анализ чистые;
`solo` +3036, `async_job_lints` +234, `solo_lints` +174, `flutter_solo` +344.

## Ревью Codex, круг 2

По дельте `521964ef..420653c2`, та же модель, с каталогами песочницы:
`dart test` шёл штатно. Отчёт дословно.

### Прогон

Второй круг по `521964ef..420653c2`. Последняя строка
`git diff 521964ef 420653c2` — `     final capture = captureInListener(job);`.
`git diff --check 521964ef 420653c2` и итоговый `git status --short` вернули
пустой вывод. Зонды и мутации запускал в `scratch`.

- `cd packages/async_job && dart test` — `00:08 +2044: All tests passed!`
- `cd packages/async_job && dart analyze --fatal-infos` — `No issues found!`
- `cd packages/solo && dart test` — `00:08 +3036: All tests passed!`
- `cd packages/solo && dart analyze --fatal-infos` — обе попытки завершились
  с кодом 4. Последняя непустая строка обеих попыток —
  `<asynchronous suspension>`, за ней две пустые строки. Отказ песочницы
  дословно:

```text
An error occurred while handling initialized notification: PathAccessException: Creation failed, path = '/Users/user/.dartServer/.plugin_manager/7412d22112b5c5f02bb6d9573de25a07' (OS Error: Operation not permitted, errno = 1)
```

- `python3 tool/check_translations.py` — `no differences`
- `python3 tool/reflow.py --check` — `every paragraph is filled to 79 columns`
- `python3 tool/check_line_width.py` —
  `no Markdown line over 79 columns, no blank line doubled`

`dart test test/late_value_test.dart test/retention_test.dart --name <четыре
новых теста> --reporter expanded` на исходном коде закончил строкой
`00:00 +4: All tests passed!`. Все четыре запрошенные мутации дали три прохода
и одно падение. Последняя строка каждого красного прогона —
`For example, 'dart test --chain-stack-traces'.`

- Без ранних `removeRace()` в `forward` держатель получил `Cancelled(manual)`
  вместо `db`.
- Без новой ветки ошибки тело получило `StateError(operation)` вместо отмены.
  Удаление только вызова `onCancel()` из этой ветки дало то же падение.
- Без `try` в `finish` пропали `whenFinished` и `done`.
- Без проверки `_owner.isFinished` тест удержания показал, что объект остался
  достижимым. Последняя строка `python3 round2_mutations.py` —
  `Mutation runs recorded.`

`dart --packages=.dart_tool/package_config.json test/round2_probe.dart`
закончил строкой `Passed 26 behavior probes.` Проверил тело, внешнего держателя
future и `unattended`. После принятой отмены каждому дошла та же `Cancelled`,
обычная ошибка действия была объявлена один раз, собственная отмена задачи
прошла без объявления. Без принятой отмены держатель получил исходную ошибку,
а правило её объявления после выхода тела сохранилось. При `finish(Done)` и при
`finish(Cancelled)` без принятой отмены дошли значение без уборки или исходная
ошибка, а значение с уборкой освободилось и вызов вернул `StateError`.
С принятой отменой ожидание завершилось сразу, позднее значение освободилось,
поздняя ошибка была объявлена. Зонды `_keepOnStack` и `_keepLate` получили
ошибку регистрации уборки. При обходе проверки `ended` оба вместо неё получили
отмену и упали.

`python3 round2_compare.py` закончил строкой `Comparison runs recorded.` Зонные
прогоны текущей ревизии, `521964ef` и пробной правки завершились строкой
`Zone probes recorded.` Их результаты приведены в находке. Flutter и TLC
не запускал.

Прямое задание назначило Codex ревьюером и потребовало чистого дерева. Поэтому
отчёт дан в чате. Правила о запуске Opus, обновлении `handoff`, записи
вердиктов и коммите уступили заданию.

### Находки

#### P2 — `abandonable` зависает и теряет ошибку действия, если доставка отмены бросает

В `JobContextBase._race.forward` новая ветка снимает гонку из `_races` и зовёт
`onCancel()` прямо из `catch`. Если `Completer.completeError` вызывает
бросающий `Zone.errorCallback`, completer остаётся незавершённым. Исключение
выходит из `forward` до объявления исходной ошибки. Обход в `JobBase.finish`
уже не видит снятую гонку. `packages/async_job/lib/src/job_context.dart`,
строка 1265, `packages/async_job/lib/src/job_base.dart`, строка 1597

Зонд с одной гонкой завершал действие через
`Completer.sync.completeError(StateError('operation'))` внутри `onFinish`. Зона
один раз бросала на `Cancelled`, как в новом штатном тесте. На `521964ef`
ожидающий получил `StateError(operation)` и `done` завершился. На `420653c2`
`done` тоже завершился, но ожидающий остался без ответа. Наблюдатель не услышал
ошибку действия, а зона получила только ошибку колбэка. Отдельный зонд
с незавершающимся действием показал, что защита в `finish` сохраняет `done`
и уведомления, но оставляет ожидающего висеть, если первая попытка доставки
бросила.

Стоит обработать сбой в самом `onCancel`: если зонный колбэк сорвал
`completeError` до завершения completer, повторить доставку принятой отмены без
этого перехватчика. Затем сообщить об ошибке колбэка и провести исходную ошибку
действия по маршруту поздней ошибки. Проба с повтором через `Zone.root.run`
доставила `Cancelled(manual)` и передала наблюдателю обе ошибки. Штатный тест
стоит дополнить проверкой, что само ожидание завершилось.

**Вердикт:** принято, P2 подтверждён тестом «an error the action throws while a
job ended by hand in the cascade of its cancellation tells its observer reaches
the caller when the cancellation cannot»: на `420653c2` тело не получало
ничего. Исправлено проще предложенного: сбой доставки отмены в ветке ошибки
`forward` уходит в `notifyError`, и вызов получает ошибку действия, как
на `521964ef`; повтора через `Zone.root` нет. Ожидание, которое `finish`
не смог кончить из-за того же сбоя, остаётся до конца действия, как до правки:
зона, чей колбэк ошибок бросает, ломает всякое `completeError`.

Других находок в дельте нет.

## Проверки после круга 2

Ядро +2045: тест находки красный на `420653c2`. Формат и анализ чистые.

## Ревью Codex, круг 3

По дельте `420653c2..3f13b6c2`, последний разрешённый круг. Отчёт дословно.

### Прогон

Третий круг по дельте `420653c2..3f13b6c2`, на Dart 3.14.0.

- `git diff 420653c2 3f13b6c2` —
  `     // The race completes its future with the cancellation, and the zone's`
- `git diff --check 420653c2 3f13b6c2` — пустой вывод.
- `cd packages/async_job && dart test` — `00:12 +2045: All tests passed!`
- `cd packages/async_job && dart analyze --fatal-infos` — `No issues found!`
- `cd packages/solo && dart test` — `00:09 +3036: All tests passed!`
- `cd packages/solo && dart analyze --fatal-infos` — `No issues found!`
- `dart format --output=none --set-exit-if-changed lib/src/job_context.dart
  test/late_value_test.dart` из `packages/async_job` —
  `Formatted 2 files (0 changed) in 0.03 seconds.`
- `python3 tool/check_translations.py` — `no differences`
- `python3 tool/reflow.py --check` — `every paragraph is filled to 79 columns`
- `python3 tool/check_line_width.py` —
  `no Markdown line over 79 columns, no blank line doubled`

В копии пакета в `scratch` команда `dart test test/late_value_test.dart --name
'an error the action throws while a job ended by hand in the cascade.*(is a
late error|the cancellation cannot)' --reporter expanded` на исходном коде
закончилась строкой `00:00 +2: All tests passed!`. После удаления только
`try/catch` вокруг `onCancel()` прежний тест прошёл, новый упал
на `Actual: ['done']`. Тело не получило ошибку действия. Код выхода 1,
последняя строка — `For example, 'dart test --chain-stack-traces'.` После
возврата исходника повтор той же команды с дополнительной проверкой зоны
закончился строкой `00:00 +2: All tests passed!`.

Итоговый `git status --short` вернул пустой вывод. Flutter и TLC не запускал.
Прямое задание назначило Codex ревьюером и потребовало чистого дерева. Поэтому
отчёт дан в чате, без запуска Opus, обновления `handoff`, записи вердиктов
и коммита по регламенту `AGENTS.md`.

### Находки

**Новых находок нет.** Когда `onCancel()` бросает, сбой доставки переходит
из необработанной ошибки `forward` на штатный маршрут `notifyError`. Зонд
подтвердил, что наблюдатель и зона услышали один и тот же
`StateError('error callback')` по одному разу, тело получило
`StateError('operation')`, а `done` завершился. Доставка сбоя в зону
подчиняется обычным правилам `notifyError` и `JobAnswerer`.
`packages/async_job/lib/src/job_context.dart`, строка 1278

Когда `onCancel()` выполняется успешно, тело получает `Cancelled(manual)`,
а ошибка действия проходит по маршруту поздней ошибки к наблюдателю и в зону.
Тест этой ветки прошёл и на исходнике, и с мутацией.
`packages/async_job/test/late_value_test.dart`, строка 420

## Итог

Три круга: 2 P1, 1 P2 и 2 Minor в первом, 1 P2 во втором, ни одной в третьем;
все исправлены и закрыты тестами, которые красные на коде до правки. Ядро
+2045, `solo` +3036. Выпуск — патч `async_job` 1.1.2 по слову владельца;
оверрайды восьми корней живут до него.
