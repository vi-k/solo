# solo под riverpod

Приложение на riverpod остаётся на riverpod: граф провайдеров, кеш,
`AsyncValue`, по которому ветвится экран. Эта страница о том, что встаёт под
провайдер, когда у работы в нём есть порядок, который надо держать, и ресурс,
который надо закрыть. Контроллер `solo` живёт в провайдере: провайдер его
создаёт, экран читает через провайдер его состояние, а освобождение провайдера
контроллер закрывает. Код идёт на riverpod 3.5, на чистом Dart:
`flutter_riverpod` даёт тот же `Ref`.

Там, где riverpod оставляет работу приложению, её разбирают эта страница и её
соседи:

| Ловушка в riverpod | Что на неё отвечает | Где |
| --- | --- | --- |
| `Ref` после `await` в методе нотифаера, поле, которое сверяют с текущим вызовом | Следующий вызов отменяет задачу, которую держит поле, а сверка с этим полем перед записью не пускает отменённую задачу в состояние | [Нотифаер, который начинает заново](../async_job/riverpod-and-bloc.md#нотифаер-который-начинает-заново) |
| Провайдер освобождён, пока идёт его работа | `ref.onDispose(job.cancel)` | [Провайдер, которого больше нет](../async_job/riverpod-and-bloc.md#провайдер-которого-больше-нет) |
| Флаг и бросок после освобождения в debounce | `ctx.pause` в задаче под провайдером; в `solo` — `accumulate` с `debounce` | [Пауза самой задачи](../async_job/time.md#пауза-самой-задачи), [Поиск, который стреляет на каждый символ](accumulation.md#поиск-который-стреляет-на-каждый-символ) |
| Состояние контроллера на экране | `ref.notifyListeners` и `select` | [Контроллер под провайдером](#контроллер-под-провайдером) |
| Ресурс взят раньше, чем зарегистрирована его уборка | `discard` там, где ресурс берётся, `onClose` для того, что держит контроллер | [Контроллер под провайдером](#контроллер-под-провайдером) |

Рецепт debounce из [руководства](https://riverpod.dev/docs/how_to/cancel)
riverpod после освобождения бросает `Exception('Cancelled')`. Приложение,
которое хочет отличать эту отмену от сбоя по типу, бросает свой класс;
`async_job` уже даёт этот тип всему коду: `Cancelled`.

Страница показывает мост и его цену. Как контроллер отвечает на сценарии,
с которыми встречается слой состояния, рядом с bloc, — на странице
[«solo и bloc рядом»](vs-bloc.md). Состояния и трассы под фрагментами — то, что
код печатает при запуске.

## Контроллер под провайдером

Контроллер — камера. `open()` публикует `Opening`, открывает устройство
и публикует `Ready` с ним:

```dart
sealed class CameraState {
  const CameraState();
}

final class Closed extends CameraState {
  const Closed();
}

final class Opening extends CameraState {
  const Opening();
}

final class Ready extends CameraState {
  const Ready(this.device);

  final Device device;
}
```

```dart
final class Camera extends Solo<CameraState> {
  Camera() : super(const Closed());

  Job<void> open() => enqueue<CameraState, void>(
    key: #camera,
    policy: Policy.restart,
    canStart: (state) => state is! Ready,
    ifCancelled: (state, cancelled) => const Closed(),
    (ctx) async {
      ctx.emit(const Opening());
      final device = await ctx.join(
        Device.open,
        discard: (device) => device.close(),
      );
      ctx.emit(Ready(device));
    },
  );

  @override
  void onClose() {
    if (currentState case Ready(:final device)) {
      unawaited(device.close());
    }
  }
}
```

`Device` изображает камеру платформы: открытие занимает 50 мс, а `close()` её
освобождает. `ctx.join` ждёт открытия, даже если задачу тем временем отменили,
а его `discard` закрывает устройство, которое пришло к задаче, не закончившейся
`Done`. `ifCancelled` возвращает камеру в `Closed`, когда задачу отменяют, —
следующим `open()` при `Policy.restart` или `close()` контроллера. `canStart`
отбрасывает `open()` камеры, которая уже в `Ready`: его задача опубликовала бы
`Opening` поверх устройства, которое держит `Ready`, и это устройство никто бы
не закрыл. Устройство в `Ready` принадлежит контроллеру, а не задаче,
и `close()` его не закрывает: закрывает `onClose`, когда все задачи контроллера
закончились. Контроллер, у которого закрытие — отдельная задача, ждущая
оборудование, разобран в разделе
[Освобождение камеры](camera.md#освобождение-камеры). В трассах устройство
названо номером: `Ready(1)` держит первое открытое.

Провайдер создаёт контроллер и закрывает его при освобождении. Экрану нужно
и состояние, а контроллер зовёт своих слушателей при каждом изменении.
`ref.notifyListeners` — то, что riverpod даёт провайдеру, чей объект меняется
на месте, поэтому слушателем контроллера становится этот вызов.

### Первая попытка

```dart
// Первая попытка: контроллер зовёт уже освобождённый Ref.
final camera = Provider.autoDispose<Camera>((ref) {
  final controller = Camera()..addListener(ref.notifyListeners);
  ref.onDispose(() => unawaited(controller.close()));
  return controller;
});
```

Экран открывает камеру и уходит через 10 мс, пока устройство ещё открывается.
`outcome` — исход задачи, которую вернул `open()`, `states` — состояния,
которые видел экран, а `device` — то, что стало с устройством:

```text
screen left at 10 ms
outcome: Cancelled(closed)
states: Closed, Opening
device: open 1 start, open 1 done, close 1
zone: Cannot use the Ref of Provider<Camera> after it has been disposed.
```

Экран был последним слушателем провайдера, поэтому riverpod освобождает
провайдер, а `onDispose` закрывает контроллер. `close()` отменяет открытие,
и его `ifCancelled` публикует `Closed`. Слушатель контроллера — всё ещё
`ref.notifyListeners` у `Ref`, освобождённого мгновением раньше; вызов бросает,
а ошибку слушателя контроллер отдаёт зоне.

### Снятие слушателя

```dart
final camera = Provider.autoDispose<Camera>((ref) {
  final controller = Camera()..addListener(ref.notifyListeners);
  ref.onDispose(() {
    controller.removeListener(ref.notifyListeners);
    unawaited(controller.close());
  });
  return controller;
});

// Экран: ref.watch(camera.select((camera) => camera.currentState))
```

Тот же экран уходит через 10 мс, а затем, со свежим провайдером, через 80 мс:

```text
screen left at 10 ms
outcome: Cancelled(closed)
states: Closed, Opening
device: open 1 start, open 1 done, close 1
zone: nothing
screen left at 80 ms
outcome: Done(null)
states: Closed, Opening, Ready(1)
device: open 1 start, open 1 done, close 1
```

Слушатель уходит раньше, чем закрывается контроллер, и `Closed` отмены
не доходит ни до кого: экран ушёл вместе с провайдером. `removeListener`
сравнивает через `==`, а два отрыва метода `ref.notifyListeners` равны, поэтому
второе упоминание метода снимает то, что добавила первая строка. При уходе
через 80 мс, после открытия, задача уже кончилась `Done`, и `close()` нечего
отменять: устройство, которое держит `Ready`, закрывает `onClose`.

Экран читает состояние через `select`: сам провайдер ничего не меняет, а только
оповещает, и `select` отдаёт экрану каждый новый `currentState`.
`StreamProvider` над потоком `SoloStream` не подошёл бы: поток несёт изменения,
а не состояние, в котором камера находится, когда экран подписывается.
Во Flutter экран может и взять контроллер через
`ref.watch(camera.select((camera) => camera))`, и строить по нему `SoloBuilder`
из [`flutter_solo`](https://pub.dev/packages/flutter_solo). `select` здесь
нужен: мост оповещает слушателей `camera` при каждой смене состояния, и виджет
с `ref.watch(camera)` перестраивался бы на каждую.

## Что вы берёте на себя

Контроллер добавляет слой. Провайдер держит контроллер, контроллер держит
состояние, и это состояние — тип контроллера, а не `AsyncValue`. Мост
из первого раздела — код приложения, по одному на контроллер,
и `removeListener` в его `onDispose` обязателен.

Сколько живёт контроллер, решает провайдер. `ref.read`
у `autoDispose`-провайдера без слушателя создаёт контроллер, но не удерживает
его: riverpod освобождает провайдер в конце следующего оборота цикла событий,
если к тому времени не появился слушатель. Открытие камеры длится дольше,
и задача, о которой его попросили, кончается `Cancelled`:

```text
read without a listener
outcome: Cancelled(closed)
device: open 1 start, open 1 done, close 1
```

Перестройка провайдера закрывает контроллер и отменяет его задачи:
`ref.invalidate` или изменение провайдера, который мост читает через
`ref.watch`.  Здесь экран остаётся, пока камера открыта, а провайдер
инвалидируют; экран получает новый контроллер, в `Closed`:

```text
camera invalidated
states: Closed, Opening, Ready(1), Closed
device: open 1 start, open 1 done, close 1
the first controller finished: true
```

Упавшую задачу контроллера riverpod не повторяет: его повтор — для провайдера,
который не смог построиться, а провайдер контроллера не падает. Повтор пишется
в теле задачи, как показывает раздел
[Повтор упавшего вызова](errors.md#повтор-упавшего-вызова).

`solo` — ещё одна зависимость со своей моделью: очередь, ключи, политики,
правила состояния.

`solo` не нужен для одной операции под провайдером: это задача `async_job`, как
показывает страница [С riverpod и bloc](../async_job/riverpod-and-bloc.md).
Не нужен он и для запроса, который riverpod держит на каждый аргумент через
семейство провайдеров: с этим справляется сам riverpod.
