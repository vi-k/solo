> **Состояние на 2026-12-07:** сделано по плану
> `2026-12-07-riverpod-page-bridge-plan.md`, коммиты `22602636` и следующий;
> ревью codex — `2026-12-07-riverpod-page-bridge-review-report.md`, C1 и I1–I4 исправлены, M1 и M2 ждут владельца; в `main` локально, не отправлено.
> **Что это:** страница `packages/solo/doc/riverpod.md` становится
> встраиванием: мост контроллера под провайдером и его цена, без разделов,
> которые сравнивают контроллер с одним riverpod.
> **Связанные записи:** `2026-12-07-riverpod-page-narrowing-design.md`
> (зонды, ревью и почему сравнений не остаётся),
> `2026-11-19-riverpod-second-phase-census-report.md`,
> `2026-11-02-riverpod-page-design.md`.

# «solo under riverpod» — встраивание: дизайн

## Зачем

Дизайн `2026-12-07-riverpod-page-narrowing-design.md` хотел оставить
на странице разделы, где контроллер снимает обходной приём сильнейшего ответа
одного riverpod. Ревью на Opus и перепроверка показали: под провайдером такого
раздела нет. Ответ одного riverpod на любом сценарии `vs-bloc.md` — блокировка,
одно-два поля и пара проверок, 5–7 строк, а мост контроллера стоит 5–6;
и `invalidate` бьёт каждый ответ на блокировке одинаково, лечится строкой
в `build`. Владелец выбрал 2026-12-07 «бери вариант 1: оставить мост и цену»
из трёх: встраивание, двойник `bloc.md` с пятью разделами, снять страницу.

Читатель страницы — тот, кто уже взял `solo` в приложение на riverpod: ему
нужно, как поставить контроллер под провайдер и что это стоит. Сравнения
сценариев остаются в `vs-bloc.md`. Так же устроена страница ядра
`riverpod-and-bloc.md`: встраивание, а не спор.

## Цели, не-цели, анти-цели

Цели: на странице — мост («A controller under a provider») и цена («What you
take on»), обе рабочие и под стендом; ни одного раздела, где контроллер
противопоставлен одному riverpod.

Не-цели: страница ядра `riverpod-and-bloc.md`, `vs-bloc.md` и `bloc.md`
не меняются. Ответ ядра «хвостом» на запись перед перезапуском, найденный
ревью, на страницы не идёт: владелец о нём не спрашивал.

Анти-цели: фраза, которая подаёт контроллер сильнее одного riverpod; висячая
ссылка на ушедший раздел.

## Подходы

Выбор владельца из трёх — выше. Внутри варианта 1 один путь: убрать три раздела
и починить то, что на них опиралось.

## Страница

1. **Вступление.** Первый абзац остаётся. Таблица ловушек остаётся навигацией:
   строки со ссылками на ядро и `accumulation.md` — как есть; строка
   о состоянии контроллера на экране и строка о ресурсе, взятом раньше
   регистрации уборки, ведут к мосту, где теперь и `discard`, и `onClose`;
   строки о форме и цене уходят. Абзац о debounce гайда riverpod и `Cancelled`
   остаётся. Предложение «Each section opens with the version riverpod's own
   API leads to…» заменяется словами о том, что на странице: мост и его цена,
   а сравнения сценариев — на странице
   [solo and bloc, side by side](vs-bloc.md).
2. **«A controller under a provider».** Первая попытка и «Removing the
   listener» остаются. `Camera` получает `onClose` из уходящего раздела
   о камере, и короткий абзац о нём переезжает сюда: устройство в `Ready`
   принадлежит контроллеру, `close()` его не закрывает, `onClose` закрывает,
   когда все задачи кончились; ссылка на `camera.md`, «Disposing of the
   camera», остаётся. Без `onClose` трасса «camera invalidated» раздела «What
   you take on» не закрыла бы устройство.
3. **«What you take on».** Остаётся. Предложение «`Policy.droppable` loses the
   arguments of a second call, as the form shows» уходит вместе с формой.
   Последний абзац («`solo` is not needed for one operation…») остаётся.
4. Разделы «A camera closed when the screen goes», «A form sent once» и «A
   price riverpod reads and a controller saves» уходят целиком.

## Что ещё меняется

- **Перевод** `docs/ru/solo/riverpod.md` — той же правкой; `check_translations`
  и линтер `humanizer--ru` по изменённым абзацам.
- **README `solo`** и `README.ru.md`: строка таблицы страниц (`README.md:337`,
  RU `:347`) — «A controller under a provider: the bridge and what the
  controller costs there»; абзац о команде над сущностью семейства под таблицей
  «Where another package fits better» (`README.md:379-382`, RU `:390-392`)
  уходит: он ссылался на раздел о цене.
- **Стенд** `tool/riverpod_snippets.py`: уходят драйверы `camera_naive`,
  `camera_flag`, `camera_late`, `camera_on_close`, `form_unguarded`,
  `form_mutation`, `form_droppable`, `form_cancelled`, `saved_price_first`,
  `saved_price_after` и их подделки; из `camera_join` и `closing_join` остаётся
  тот, что держит `ctx.join` блока `Camera` моста. `price_read`
  и `price_invalidate` — трассы «What you take on» — остаются и получают имена
  по разделу. Драйверы моста берут `Camera` с `onClose`. Задание `snippets`
  и `check_traces.py` (`gate.yml:470`) не меняются.
- **`docs/settled.md`**: решение 133 — `riverpod.md` встраивание без сравнений,
  со словами владельца и ссылкой на обе записи; решение 157 — ссылки на раздел
  о цене нет, «рецепта фасада свежести нет» остаётся, кеш сервера у riverpod.
  Решение 142 («перестройка страниц ждёт 1.0») перекрыто словом владельца —
  сказать в 133.
- **`CHANGELOG.md` `solo`**: под «Unreleased» новый раздел «Documentation»,
  одна фраза — страница о riverpod оставляет мост и его цену; перевод тем же
  коммитом.
- **Шапки записей**: `2026-12-07-riverpod-page-narrowing-design.md` —
  пересмотрен этим дизайном;
  `2026-11-19-riverpod-second-phase-census-report.md` — вторая фаза закрыта без
  новых разделов.
- `docs/handoff.md` — по ходу работы.

## Что оставлено строителю

Формулировки прозы; новые имена драйверов `price_read` и `price_invalidate`;
какой из `camera_join` и `closing_join` остаётся; деление на коммиты.
