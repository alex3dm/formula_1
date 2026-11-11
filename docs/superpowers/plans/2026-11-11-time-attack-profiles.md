# Three-Lap Time Attack and Driver Profiles Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Добавить одиночный заезд с хода на три круга, выбор/создание локального гонщика и постоянную историю с результатом по лучшему кругу.

**Architecture:** Существующая `main.tscn` остаётся независимо запускаемым игровым миром. Новая оболочка связывает чистую модель результатов, надёжное хранилище, геометрию маршрута, автомат сессии и UI. Хронометраж работает по физическим наблюдениям, а запись результатов — только после завершения трёх кругов и всегда по зафиксированному ID гонщика.

**Tech Stack:** Godot 4.7.2, GDScript, существующие встроенные headless-suite и Python unittest; без новых зависимостей. Renderer Mobile остаётся прежним.

**Spec:** `docs/superpowers/specs/2026-11-10-time-attack-profiles-design.md` — утверждён 2026-11-11. Прочитать оба документа перед исполнением.

## Global Constraints

- «В заезде ровно три зачётных круга»; «Главный результат — один лучший круг, не сумма трёх времён».
- «Срезка и возврат машины после вылета не аннулируют круг: его время учитывается, в том числе при выборе лучшего».
- «Выбран старт с хода, без отдельного разогревочного круга»; ориентир подводки — 100 м, скорость у линии — 120 км/ч.
- Хронометраж использует контрольную линию `s = 0`, не отдельную стартовую линию `s = 200 м`; длина основного маршрута берётся из манифеста, сейчас 5850,911647 м.
- «При запуске можно выбрать существующего гонщика или создать нового»; имена — от 1 до 24 символов Unicode, без дублей по регистронезависимому нормализованному имени.
- «Смена профиля никогда не перепривязывает прошлые результаты»; постоянная история содержит только полностью завершённые три круга.
- «При возврате таймер продолжает идти; дополнительных штрафных секунд нет»; R возвращает поблизости, Esc останавливает физику и таймер.
- «Более строгий QA запрещает сбросы/спасения при проверочном физическом проезде»; не ослаблять эти проверки ради игровых правил.
- Не менять физические коэффициенты, габариты машины, трассу, GLB, Blender или `blender/cars/ferrary_red.blend`; не удалять атрибуцию.
- Тесты используют изолированное хранилище, никогда настоящий `user://time_attack.json`; не добавлять сервер, аккаунты, призрак, рейтинг, выбор машин или сторонний test framework.

## Review Focus

- Повреждённый/будущий формат, потеря доступа при записи и сбой замены файла: старые данные сохраняются, успех не имитируется — тесты Task 2.
- Русские имена, граничная длина, пробелы, управляющие символы и дубли другого регистра: один устойчивый профиль, без использования имени как пути или node name — Task 1 и Task 6.
- Возврат по обе стороны финиша, обратный ход, соседняя ветка и пит-путь: нет ложного круга, потери накопленного прогресса или дополнительного полного круга — Task 3–5.
- Повтор записи, смена профиля и закрытие окна после ошибки сохранения: прежний владелец/ID попытки сохраняются, потеря результата требует подтверждения — Task 2 и Task 7.
- Остановка автомобиля, пауза, медленный рендер и одинаковые времена: стоящий автомобиль тратит время, пауза — нет; частота HUD не влияет на результат и равенство не становится рекордом — Task 1, Task 4 и Task 7.

---

## Подготовка исполнителя и карта файлов

Не начинать исполнение до просмотра плана пользователем и выбора метода. На старте исполнения применить `using-git-worktrees`; проверить текущие пользовательские изменения и доступность Godot. Это один связанный режим, не независимые проекты: сохранение, сессия и UI имеют общие контракты ниже.

Новые production-файлы, по одной ответственности:

| Путь | Ответственность |
|---|---|
| `godot/scripts/race_records.gd` | Чистая модель документа, имена, валидация и статистика |
| `godot/scripts/race_file_io.gd` | Реальные чтение/запись/rename с проверкой ошибок |
| `godot/scripts/race_store.gd` | Транзакции профилей/заездов, восстановление и ID |
| `godot/scripts/race_route.gd` | Проекция пути, контрольная линия, локальный возврат |
| `godot/scripts/race_session.gd` | Фазы заезда, продвижение, три времени, пауза |
| `godot/scripts/time_attack_controller.gd` | Физическая подводка, ввод, наблюдение и спасение |
| `godot/scenes/time_attack.tscn` | Контроллер с инстансом прежней `main.tscn` как `World` |
| `godot/scripts/race_menu.gd`, `godot/scenes/race_menu.tscn` | Представление профилей, истории, результатов и диалогов |
| `godot/scripts/race_app.gd`, `godot/scenes/race_app.tscn` | Запуск приложения, переходы, pending-save и управление паузой |

Изменяем существующие `test_vehicle.gd` только для явной установки начального состояния подводки; `hud.gd`/`hud.tscn` — для представления сессии; `project.godot` — для нового входного экрана. `main.tscn` и режим её прямого запуска остаются без навязанного меню/сохранения.

Тесты: `godot/tests/test_race_{records,store,route,session,drive,menu,app,flow}.gd`, общие данные в `godot/tests/fixtures/race_fixtures.gd`, fault-double в `godot/tests/fixtures/race_memory_io.gd`. Каждая suite реализует существующий `run(tree: SceneTree, t: RefCounted)` и регистрируется в `run_all.gd` вместе со своей задачей.

`godot/tools/smoke_time_attack.gd` — только проверочный графический запуск с явно переданным временным save-path, не новый игровой режим или production debug-переключатель.

### Общие контракты данных

`race_records.gd` объявляет `class_name RaceRecords`, `extends RefCounted`. Документ:

```text
{schema_version: 1, profiles: Array[Dictionary], runs: Array[Dictionary], last_profile_id: String}
profile = {id: String, name: String, created_at_utc: String}
run = {id: String, driver_id: String, finished_at_utc: String,
       profile_run_number: int, track_id: "sochi-2021", ruleset_version: 1,
       lap_times_ms: Array[int]}  # ровно три положительных целых значения
```

Номер заезда возрастает внутри профиля, в том числе при совпадающих/переставленных системных датах. ID — случайная непрозрачная строка, не имя и не timestamp. Версия формата и версия правил — разные поля.

Операции возвращают `Dictionary`: успех `{ok: true, ...}`, ошибка `{ok: false, error: String}`. Ни один ошибочный вызов не меняет документ/выбранный профиль. Модель возвращает копии, не ссылки на внутренние массивы хранилища. Nullable-значения статистики представлены `null`, не выдуманным временем `0`.

### Проверки и источники

Команды выполнять из корня рабочей копии. Пример focused-suite:

```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite race_records
```

Успех — exit 0, `SUITE <name>: PASSED (N checks)` с N > 0, итог `GODOT TESTS: PASSED`, без `SCRIPT ERROR`, `Parse Error` и `ERROR:`. При RED нужен ненулевой выход из-за ещё не реализованного контракта, не случайной ошибки другой suite. Новые тесты не должны зависать, если загружаемый script отсутствует/не инстанцируется: следовать защитам существующего runner.

После добавления новых `class_name`/сцен перед GREEN выполнить `"/Applications/Godot.app/Contents/MacOS/Godot" --headless --path godot --import`, проверить exit 0 и отсутствие parse/import errors; затем запускать указанные focused-suite. В примерах suite `Fixtures` и `MemoryIO` — явные preload соответствующих fixture scripts, а не неопределённые глобальные классы.

Документация Godot 4.7 проверена через Context7:
- [FileAccess](https://docs.godotengine.org/en/4.7/classes/class_fileaccess.html): `close()` сбрасывает буфер, `flush()` и `get_error()` позволяют проверить запись.
- [DirAccess](https://docs.godotengine.org/en/4.7/classes/class_diraccess.html): `rename_absolute()` требует абсолютные пути; допустима замена не защищённой цели. Преобразовывать `user://` через `ProjectSettings.globalize_path()`.
- [JSON](https://docs.godotengine.org/en/4.7/classes/class_json.html): успешный parse не заменяет проверку схемы/чисел; JSON-числа могут приходить float.
- [Pausing games](https://docs.godotengine.org/en/4.7/tutorials/scripting/pausing_games.html), [Node](https://docs.godotengine.org/en/4.7/classes/class_node.html): UI может иметь `PROCESS_MODE_ALWAYS`, мир должен быть явно `PROCESS_MODE_PAUSABLE`; меньший `process_physics_priority` исполняется раньше.

## Task 1: Чистые профили, заезды и сравнение

**Files:** Create `godot/scripts/race_records.gd`, `godot/tests/test_race_records.gd`, `godot/tests/fixtures/race_fixtures.gd`; modify `godot/tests/run_all.gd:4` (добавить `race_records`, не заменять прежние suite).

**Interfaces:**
- Consumes: схема выше, существующий `TestHelpers.expect(condition: bool, label: String)`.
- Produces static methods: `empty_document() -> Dictionary`; `normalize_name(raw: String) -> Dictionary` (`name`, `key`); `validate_document(value: Variant) -> Dictionary` (`document`); `add_profile(document: Dictionary, raw_name: String, profile_id: String, created_at_utc: String) -> Dictionary` (`document`, `profile`); `add_run(document: Dictionary, run: Dictionary) -> Dictionary` (`document`, `run`); `list_profiles(document: Dictionary, track_id: String, ruleset_version: int) -> Array[Dictionary]`; `history(document: Dictionary, driver_id: String, track_id: String, ruleset_version: int) -> Array[Dictionary]`; `summarize(document: Dictionary, run: Dictionary) -> Dictionary`.
- Profile rows: `id`, `name`, `best_ms` (nullable, текущие трасса/правила), `run_count` (все завершённые заезды профиля). Summary: `best_ms`, `best_lap_number` (1-based), `previous_best_ms`, `record_before_ms`, `delta_previous_ms`, `delta_record_ms`, `is_record`.
- Fixture `document_with_history() -> Dictionary`: гонщики `ivan`/«Иван» и `marina`/«Марина»; у Ивана заезды №1 `[134330,132240,133002]`, №2 `[135107,133608,134420]`; у Марины №1 `[138090,136503,139221]`. Fixture `next_run() -> Dictionary`: Иван №3, ID `run-next`, `[134832,132516,131764]`, UTC `2026-11-11T12:00:00Z`, текущая трасса/версия.

- [ ] **Step 1: Добавить failing-suite и проверяемые функции**

```gdscript
func test_names(t: RefCounted) -> void:
    t.expect(RaceRecords.normalize_name("  Иван   Петров  ").name == "Иван Петров", "collapse spaces")
    for raw in ["", "   ", "А".repeat(25), "Иван\nПетров"]:
        t.expect(not RaceRecords.normalize_name(raw).ok, "reject invalid name: " + raw)
    t.expect(RaceRecords.normalize_name("А".repeat(24)).ok, "24 Unicode characters allowed")
    var document := Fixtures.document_with_history()
    t.expect(not RaceRecords.add_profile(document, "  иВАН ", "other", "2026-11-11T12:00:00Z").ok, "case duplicate rejected")
    t.expect(document.profiles.size() == 2, "failed create leaves document intact")

func test_comparison_and_idempotence(t: RefCounted) -> void:
    var document := Fixtures.document_with_history()
    var run := Fixtures.next_run()
    var summary := RaceRecords.summarize(document, run)
    t.expect(summary.best_ms == 131764 and summary.best_lap_number == 3, "best of three")
    t.expect(summary.delta_previous_ms == -1844 and summary.delta_record_ms == -476, "both previous baselines")
    var saved := RaceRecords.add_run(document, run)
    var retry := RaceRecords.add_run(saved.document, run)
    t.expect(retry.ok and retry.document.runs.size() == saved.document.runs.size(), "same ID retry is idempotent")
    t.expect(RaceRecords.history(saved.document, "marina", "sochi-2021", 1).size() == 1, "other history unchanged")
```

Также задать в этой suite таблицу assertions: первый рекорд → nullable baseline и delta; `[132240,132240,132240]` → круг 1, не новый рекорд; более медленный заезд всё равно добавляется; чужой `driver_id`, дублирующий ID с другим payload, не три времени, `0`, отрицательные, дробные и нечисловые времена → ошибка без изменения документа. После JSON round-trip `132240.0` принимается как целое `132240`, `132240.5` — нет. Валидировать уникальность profile/run ID, ссылки владельцев и последовательность номеров; будущая схема → `unsupported_schema`. Записи другой версии правил не участвуют в текущем рекорде. Переставленные даты не меняют порядок номеров.

- [ ] **Step 2: Запустить focused-suite `race_records`, подтвердить RED** командой из раздела проверок с `--suite race_records`.
- [ ] **Step 3: Реализовать перечисленные static interfaces** в `race_records.gd`. Сначала validate/normalize, затем операции над копиями; сравнение всегда по истории до нового run. Успешный add_profile также выставляет last_profile_id нового гонщика. Новый run имеет profile_run_number на единицу больше максимального номера владельца во всех версиях; идентичный retry проверяется до требования следующего номера. Для ID/путей не использовать имя. Допускать только конечные целочисленные числа в безопасном для JSON диапазоне (не более `9007199254740991`), потом явно преобразовывать к int; не полагаться на неявное округление typed Array.
- [ ] **Step 4: Повторить `--suite race_records`, потребовать PASS** со всеми содержательными проверками.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_records.gd godot/tests/test_race_records.gd godot/tests/fixtures/race_fixtures.gd godot/tests/run_all.gd
git commit -m "feat: model driver profiles and best-lap records"
```

## Task 2: Надёжное локальное хранилище

**Files:** Create `godot/scripts/race_file_io.gd`, `godot/scripts/race_store.gd`, `godot/tests/test_race_store.gd`, `godot/tests/fixtures/race_memory_io.gd`; modify `godot/tests/run_all.gd:4` (`race_store`).

**Interfaces:**
- Consumes: `RaceRecords` из Task 1; файл `user://time_attack.json` по умолчанию, возможность явно передать другой path.
- `RaceFileIO extends RefCounted`: `exists(path: String) -> bool`; `read_text(path: String) -> Dictionary` (`text`); `write_text(path: String, text: String) -> Dictionary`; `rename_file(from: String, to: String) -> Dictionary`; `remove_file(path: String) -> Dictionary`.
- `RaceStore extends RefCounted`: `_init(path: String = "user://time_attack.json", io: RefCounted = null)`; `open() -> Dictionary` (`recovered: bool`); `snapshot() -> Dictionary`; `list_profiles() -> Array[Dictionary]`; `create_profile(raw_name: String) -> Dictionary` (`profile`); `select_profile(driver_id: String) -> Dictionary`; `history(driver_id: String) -> Array[Dictionary]`; `make_run(driver_id: String, lap_times_ms: Array[int]) -> Dictionary` (полный `run`, ещё не сохранён); `comparison(run: Dictionary) -> Dictionary`; `save_run(run: Dictionary) -> Dictionary` (`run`). Текущие `TRACK_ID = "sochi-2021"`, `RULESET_VERSION = 1` — константы хранилища.
- Memory IO имеет те же операции и `fail_next_write(path: String) -> void`, `fail_next_rename_to(path: String) -> void`. Real IO не содержит тестовых failure switches.

- [ ] **Step 1: Добавить failing-suite с round-trip и fault injection**

```gdscript
func test_failed_promote_and_retry(t: RefCounted) -> void:
    var io := MemoryIO.new()
    var store := RaceStore.new("memory/save.json", io)
    t.expect(store.open().ok, "new empty store")
    var driver_id: String = store.create_profile("Иван").profile.id
    var pending := store.make_run(driver_id, [134832,132516,131764]).run
    var before: String = io.read_text("memory/save.json").text
    io.fail_next_rename_to("memory/save.json")
    t.expect(not store.save_run(pending).ok, "promotion fails visibly")
    t.expect(io.read_text("memory/save.json").text == before, "old primary preserved")
    t.expect(store.history(driver_id).is_empty(), "failed save not committed in memory")
    t.expect(store.save_run(pending).ok and store.save_run(pending).ok, "same pending ID may be retried")
    t.expect(store.history(driver_id).size() == 1, "retry never duplicates")
```

Отдельные tests с явно указанными assertions: повторное `RaceStore.new(path, io).open()` восстанавливает ID/имя/три времени; `fail_next_write(path + ".tmp")` и `fail_next_rename_to(path + ".bak")` сохраняют primary и in-memory snapshot; ошибка create не добавляет профиль и не меняет last_profile_id (поле ввода сохраняет UI в Task 6). Future-version primary при корректном backup → `unsupported_schema`, primary/backup побайтно неизменны, create/save блокируются. Corrupt primary + valid backup → `recovered == true`, исходные corrupt bytes сохранены отдельным именем; corrupt без backup → видимая ошибка, не пустой успешный документ. Отсутствующий primary + корректный backup восстанавливается; ошибка чтения существующего файла не трактуется как новый пользователь. Повтор ID с изменённым владельцем/временем отклоняется. Добавить один real-file round-trip в уникальной тестовой папке, удаляя только созданные тестом файлы.

- [ ] **Step 2: Запустить `--suite race_store`, подтвердить RED**.
- [ ] **Step 3: Реализовать IO и транзакции**. Подготовить/валидировать candidate; записать `<path>.tmp`, проверить error после flush и закрыть; перечитать/валидировать. Для существующего primary подготовить его корректную копию через `<path>.bak.tmp` и заменить `<path>.bak`; только после этого заменить primary через rename tmp. Не удалять primary перед заменой. При ошибке ничего не публиковать в памяти. Никаких silent resets; восстановление сохраняет corrupt-файл до замены, неизвестный будущий формат не восстанавливать старым backup поверх него. Генерировать ID однажды для pending run, UTC-дату и следующий номер профиля — в `make_run()`. Счётчики/рекорды не хранить второй независимой копией.
- [ ] **Step 4: Запустить `--suite race_store` и `--suite race_records`, потребовать PASS**. Не заявлять абсолютную устойчивость к отключению питания: проверяются ошибки API и сохранение последней корректной копии.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_file_io.gd godot/scripts/race_store.gd godot/tests/test_race_store.gd godot/tests/fixtures/race_memory_io.gd godot/tests/run_all.gd
git commit -m "feat: persist profiles and results with safe save retries"
```

## Task 3: Геометрия маршрута, линия и локальный возврат

**Files:** Create `godot/scripts/race_route.gd`, `godot/tests/test_race_route.gd`; modify `godot/tests/fixtures/race_fixtures.gd`, `godot/tests/run_all.gd:4` (`race_route`).

**Interfaces:**
- Consumes: прежний metric manifest `route_samples`, `pit_samples`, `measured_length_m`, `line_annotations.control_line_s_m`; не изменяет его.
- `RaceRoute extends RefCounted`: `configure(manifest: Dictionary) -> Dictionary`; `get_length_m() -> float`; `point_at(s_m: float, lane: String = "main") -> Dictionary`; `project(position: Vector3, hint_s_m: float, lane_hint: String = "main") -> Dictionary`; `crossing_fraction(from: Vector3, to: Vector3) -> float`; `recovery_point(position: Vector3, hint_s_m: float, finish_armed: bool) -> Dictionary`.
- Point: `s_m`, `pose: Transform3D`, `left_width_m`, `right_width_m`, `lane`; project добавляет `lateral_m`, `outside_m`. Все s — метрическая координата основного круга относительно контрольной линии, в `[0,L)`; пит-путь отображается непрерывно в тот же диапазон между въездом/выездом. Поза возврата поднимается на прежние `0.2 м`.
- Crossing: доля физического отрезка `[0,1]` только вперёд через допустимый коридор, иначе `-1.0`. Recovery возвращает `s_m` и `pose`, не двигает автомобиль.
- Fixture `rect_manifest() -> Dictionary`: основной круг длиной 400 м через `(0,0,0)`, `(0,0,-50)`, `(100,0,-50)`, `(100,0,50)`, `(0,0,50)` и назад; control 0, отдельная start 40; ширины по 5 м; пит-путь пересекает плоскость линии на x = -12 с полушириной 3 м. Сэмплировать достаточно плотно для local search.

- [ ] **Step 1: Написать failing geometry-suite**

```gdscript
func test_direction_and_gate(t: RefCounted) -> void:
    var route := RaceRoute.new()
    t.expect(route.configure(Fixtures.rect_manifest()).ok, "fixture accepted")
    t.expect(is_equal_approx(route.crossing_fraction(Vector3(0,0,2), Vector3(0,0,-2)), 0.5), "forward timing fraction")
    t.expect(route.crossing_fraction(Vector3(0,0,-2), Vector3(0,0,2)) < 0, "reverse not a crossing")
    t.expect(route.crossing_fraction(Vector3(100,0,2), Vector3(100,0,-2)) < 0, "opposite branch not a finish")
    t.expect(route.crossing_fraction(Vector3(-12,0,2), Vector3(-12,0,-2)) >= 0, "pit crossing supported")
    var rescue := route.recovery_point(Vector3(0,0,-2), 398.0, true)
    t.expect(rescue.s_m >= 390.0 and rescue.s_m < 400.0, "armed rescue stays before finish")
```

Дополнить assertions: points at `-100` и `300` совпадают; `project` на срезке шире асфальта возвращает валидное s, не invalid-lap; local hint не выбирает близкую, но далёкую вдоль пути ветку. При последовательных pit samples s развивается через seam в правильном направлении без скачков на основной путь. На настоящем manifest line 200 не равна control 0; main/pit пересечения проходят, дальняя дорога — нет. Невалидный manifest даёт ошибку, не позицию в начале координат.

- [ ] **Step 2: Запустить `--suite race_route`, подтвердить RED**.
- [ ] **Step 3: Реализовать route interfaces**. Интерполировать метрические сегменты; искать возле hint в пределах 150 м по ходу маршрута, не делать безусловный переход на глобально ближайшую ветку. Для pit сохранять lane-continuity и отображение entry/exit на основной круг. Коридор пересечения покрывает основную ширину и пересечение пит-пути, с допуском существующего возврата 10 м, но не бесконечную плоскость. При `finish_armed` и спасении в 5 м по обе стороны линии выбирать точку за 5 м до неё: следующая настоящая поездка через линию завершит круг, перенос — нет. Иначе возвращать локально ближайший подходящий основной участок.
- [ ] **Step 4: Запустить `--suite race_route`, потребовать PASS** на синтетических и реальных данных.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_route.gd godot/tests/test_race_route.gd godot/tests/fixtures/race_fixtures.gd godot/tests/run_all.gd
git commit -m "feat: track route progress and timing-line crossings"
```

## Task 4: Автомат сессии и независимый от HUD таймер

**Files:** Create `godot/scripts/race_session.gd`, `godot/tests/test_race_session.gd`; modify `godot/tests/run_all.gd:4` (`race_session`).

**Interfaces:**
- Consumes: длина и s из Task 3; доля пересечения, вычисленная по реальному физическому отрезку.
- `RaceSession extends RefCounted`: `begin(driver_id: String, length_m: float, initial_s_m: float) -> Dictionary`; `tick(delta: float, s_m: float, crossing_fraction: float = -1.0, discontinuity: bool = false) -> void`; `set_paused(paused: bool) -> void`; `cancel() -> void`; `snapshot() -> Dictionary`; `result() -> Dictionary`.
- Phases в snapshot: `idle`, `roll_in`, `running`, `paused`, `finished`, `cancelled`; поля `driver_id`, `lap_number` (0 в подводке, 1–3 в движении), `elapsed_lap_ms`, `lap_times_ms`, `finish_armed`, `completed`. `result()` пуст до finished; затем `{driver_id, lap_times_ms}`. ID владельца доступен только для чтения после begin.

- [ ] **Step 1: Написать failing tests часов и трёх кругов**

```gdscript
func test_three_laps_and_subtick_start(t: RefCounted) -> void:
    var session := RaceSession.new()
    t.expect(session.begin("ivan", 400.0, 390.0).ok, "begin roll-in")
    session.tick(1.0, 10.0, 0.5)
    t.expect(session.snapshot().lap_times_ms.is_empty(), "first crossing only starts lap")
    t.expect(session.snapshot().elapsed_lap_ms == 500, "exclude part before starting line")
    for lap in range(3):
        for s in [110.0,210.0,310.0]:
            session.tick(1.0, s)
        session.tick(1.0, 10.0, 0.9)
    t.expect(session.result().lap_times_ms == [4400,4000,4000], "exact three interpolated times")
    session.tick(99.0, 210.0)
    t.expect(session.result().lap_times_ms.size() == 3, "no fourth lap")

func test_stationary_and_pause(t: RefCounted) -> void:
    var session := RaceSession.new()
    session.begin("ivan", 400.0, 390.0)
    session.tick(1.0, 10.0, 0.5)
    session.tick(2.0, 10.0)
    t.expect(session.snapshot().elapsed_lap_ms == 2500, "standing still spends time")
    session.set_paused(true)
    session.tick(30.0, 10.0)
    session.set_paused(false)
    t.expect(session.snapshot().elapsed_lap_ms == 2500, "pause does not spend time")
```

Добавить cases с assertions: колебания `398 → 2 → 398 → 2` без дистанции не завершают круг; срезка с продвижением через несколько сегментов не сбрасывает прогресс; `discontinuity=true` сохраняет достигнутые отметки/времена, тратит текущее delta, но не создаёт crossing. Спасение около финиша и следующее естественное пересечение завершают ровно один круг. Cancel после 1–2 кругов → пустой result; pause во время roll-in возобновляет roll-in. Эквивалентные траектории с dt 1/60 и 1/120 дают одинаковые сохранённые миллисекунды; отсутствие чтения snapshot/HUD не меняет время. Неконечные/отрицательные dt или s отклоняются без порчи состояния.

- [ ] **Step 2: Запустить `--suite race_session`, подтвердить RED**.
- [ ] **Step 3: Реализовать session interfaces**. Часы накапливают double-precision simulation seconds; округлять в ms один раз на границе каждого круга. Пересечение делит tick на время до/после линии; остаток относится к следующему кругу, после третьего отбрасывается. Нормализовать signed seam-delta; для защиты от качания отслеживать прохождение отметок 1/4, 1/2, 3/4 по порядку, считая перескоченные при обычном непрерывном продвижении отметки пройденными. Это координатные отметки, не узкие ворота и не проверка ширины дороги. Discontinuity только перебазирует последнюю позицию, не даёт бесплатных отметок и не сбрасывает уже пройденные. После настоящего финиша переармить следующий круг с учётом остатка движения.
- [ ] **Step 4: Запустить `--suite race_session` и `--suite race_route`, потребовать PASS**.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_session.gd godot/tests/test_race_session.gd godot/tests/run_all.gd
git commit -m "feat: time three forgiving laps with pause support"
```

## Task 5: Физическая подводка и игровой возврат

**Files:** Create `godot/scripts/time_attack_controller.gd`, `godot/scenes/time_attack.tscn`, `godot/tests/test_race_drive.gd`; modify `godot/scripts/test_vehicle.gd:70-100`, `godot/tests/test_vehicle.gd`, `godot/tests/run_all.gd:4` (`race_drive`).

**Interfaces:**
- Consumes: `RaceRoute`, `RaceSession`, прежние `TestVehicle.set_controls`, `rescue_to`, `get_speed_kph`, `main.gd.track_return_enabled`, `CameraRig.bind`.
- New vehicle method `prepare_rolling_start(spawn: Transform3D, speed_mps: float) -> void`: выставляет начальную позу, согласованные `_speed`/velocity и очищенные controls/visual state; используется только до отсчёта, не меняет коэффициенты и прежние контракты reset/rescue.
- `TimeAttackController extends Node3D`: `start(driver_id: String) -> Dictionary`; `snapshot() -> Dictionary`; `set_paused(paused: bool) -> void`; `request_rescue() -> void`; `cancel() -> void`; `get_vehicle() -> CharacterBody3D`. Signals `state_changed(state: Dictionary)`, `finished(result: Dictionary)` — finished ровно однажды. `player_input_enabled: bool = true` отключает только клавиатуру, не автоподводку; так физический тестовый водитель может задавать controls напрямую.
- Scene children: `World` — прежняя main, `AfterMotion` — небольшой observer, объявленный внутренним классом в том же controller script. До start мир не движется. В этом инстансе у машины `read_player_input=false`, у World `track_return_enabled=false`; standalone main сохраняет прежние defaults.

- [ ] **Step 1: Написать failing runtime tests**. `test_roll_in_is_physical_and_locked`: запустить настоящий World, начать заезд, подать W/A/R во время подводки; наблюдать позиции каждый physics tick. Assertions: дистанция подводки около 100 м, нет скачка после начальной расстановки, raw-ввод не меняет траекторию, первый crossing даёт running/lap 1 с пустыми lap_times, скорость у линии 120 ± 1 км/ч. `test_rescue_keeps_session`: в running задать ручное и автоматическое спасение, сравнить driver_id/lap_number/lap_times до/после, таймер растёт, скорость после rescue около нуля, reset counter не вырос. Остановка настоящего finished дополнительно проверяется сквозным проездом в Task 8, без искусственного заполнения внутреннего state.

В `test_vehicle.gd` добавить test начальной согласованности:

```gdscript
func test_prepare_rolling_start(car: CharacterBody3D, t: RefCounted) -> void:
    var pose := Transform3D(Basis.IDENTITY, Vector3(0,0.2,0))
    car.call("prepare_rolling_start", pose, 120.0 / 3.6)
    t.expect(is_equal_approx(float(car.call("get_speed_kph")), 120.0), "initial rolling speed")
    t.expect(is_equal_approx(car.velocity.dot(-car.global_basis.z), 120.0 / 3.6), "velocity matches internal speed")
```

Добавить наблюдение спасения по обе стороны реальной линии: нет crossing от переноса, следующее естественное пересечение после armed-rescue даёт один круг; на геометрически соседней ветке возврат остаётся рядом с текущим маршрутом. Начальные teleport/setup допускаются только до начала наблюдения.

- [ ] **Step 2: Запустить `--suite race_drive` и focused vehicle-test, подтвердить RED** по отсутствующей подводке/контроллеру.
- [ ] **Step 3: Реализовать адаптер**. Root читает controls/ведёт автоподводку с priority -10; машина сохраняет priority 0; AfterMotion с priority 10 наблюдает действительный отрезок после `move_and_slide()`, проецирует и вызывает session.tick. Использовать ту же эффективную длину физического шага, что автомобиль (`min(delta,0.05)`), а не render delta. Во время подводки один раз установить начальную скорость, затем ехать физически через `set_controls`, не телепортировать/назначать pose каждый tick. Контролировать скорость у линии 120 км/ч, руление по оси. После crossing передать ввод игроку. Если `outside_m > 10`, выполнить тот же локальный rescue, что для R; до/после переноса явно обозначить discontinuity. Настоящее пересечение, случившееся до auto-rescue в этом tick, не терять. R игнорировать вне running; после rescue не оставлять удержанные команды этого же tick. По finished остановить физическое движение, сохранить мир для показа финиша. Пауза останавливает модель, а SceneTree/мир будет останавливать оболочка Task 7.
- [ ] **Step 4: Запустить `--suite race_drive`, `--suite vehicle`, `--suite integration`, потребовать PASS**. В последней остаётся строгая проверка непрерывности и прежних auto-return/reset API.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/time_attack_controller.gd godot/scenes/time_attack.tscn godot/scripts/test_vehicle.gd godot/tests/test_vehicle.gd godot/tests/test_race_drive.gd godot/tests/run_all.gd
git commit -m "feat: add physical rolling starts and session-safe recovery"
```

## Task 6: Представление профилей, истории и результата

**Files:** Create `godot/scripts/race_menu.gd`, `godot/scenes/race_menu.tscn`, `godot/tests/test_race_menu.gd`; modify `godot/tests/run_all.gd:4` (`race_menu`).

**Interfaces:**
- Consumes: profile rows, canonical run и comparison из Task 1–2. View не читает диск, не считает круги и не назначает владельца.
- `RaceMenu extends Control`: `show_profiles(profiles: Array[Dictionary], selected_id: String, error: String = "") -> void`; `show_history(driver: Dictionary, runs: Array[Dictionary]) -> void`; `show_result(driver: Dictionary, run: Dictionary, comparison: Dictionary, saved: bool, error: String = "") -> void`; `show_pause() -> void`; `show_confirmation(message: String) -> void`; `show_load_error(message: String) -> void`.
- Signals: `profile_selected(driver_id: String)`, `profile_create_requested(name: String)`, `start_requested()`, `history_requested()`, `repeat_requested()`, `profile_picker_requested()`, `pause_resume_requested()`, `restart_requested()`, `retry_save_requested()`, `retry_load_requested()`, `quit_requested()`, `leave_confirmed(accepted: bool)`.
- Стабильные узлы view: `ProfilePage/DriverList`, `ProfilePage/NameInput`, `ProfilePage/CreateButton`, `ProfilePage/StartButton`, `ProfilePage/HistoryButton`; `ResultPage/SavedLabel`, `ResultPage/RetrySaveButton`, `HistoryPage`, `PausePage`, `ConfirmDialog`, `LoadErrorPage`. Динамические строки несут ID в metadata, не в имени узла.

- [ ] **Step 1: Написать failing view-suite**. Для пустых profiles assertions: Start disabled, доступно создание, record «—». Для двух профилей выбрать строку Марины и проверить сигнал с ID `marina`, не текстом имени; в истории только переданные заезды Марины. Для результата Ивана из fixture проверить крупное `02:11.764`, круг 3, дельты `−1.844`/`−0.476` и имя. Первый заезд показывает «Первый личный рекорд»/нет выдуманных delta; равенство не показывает «Новый рекорд»; положительная разница подписана «медленнее». `saved=false` не показывает успех и даёт retry. Имя `"[b]Иван[/b]"` показывается обычным текстом, не BBCode. Имя длиной 24 русских символа не обрезается/не перекрывает кнопки. Ошибка создания не очищает поле. Список из 50 профилей прокручивается и сохраняет выбор по ID.

```gdscript
func test_empty_profiles_and_unsaved_result(tree: SceneTree, t: RefCounted) -> void:
    var menu := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate()
    tree.root.add_child(menu)
    await tree.process_frame
    menu.show_profiles([], "")
    t.expect(menu.get_node("ProfilePage/StartButton").disabled, "no driver means no start")
    var document := Fixtures.document_with_history()
    var run := Fixtures.next_run()
    menu.show_result(document.profiles[0], run, RaceRecords.summarize(document, run), false, "fixture write failure")
    t.expect(not menu.get_node("ResultPage/SavedLabel").visible, "do not claim saved")
    t.expect(menu.get_node("ResultPage/RetrySaveButton").visible, "retry available")
    menu.free()
```

- [ ] **Step 2: Запустить `--suite race_menu`, подтвердить RED**.
- [ ] **Step 3: Реализовать scene/view methods и сигналы**. Повторить структуру согласованного макета встроенными Control/Container: тёмные панели, бирюзовый акцент, крупное время, русский текст. История/список в ScrollContainer; длинные имена переносятся либо занимают выделенное поле без перекрытия. View отправляет сырой ввод модели, а не обрезает 25-символьную вставку молча до другого допустимого имени. Скрытые страницы не ловят ввод/фокус; кнопки не отправляют повторные команды при заблокированной операции. Диалоги не создают вторую копию state.
- [ ] **Step 4: Запустить `--suite race_menu`, потребовать PASS**; проверить Control-layout при 1280×720 и 1920×1080 без добавления зависимостей/шрифтов с неизвестной лицензией.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_menu.gd godot/scenes/race_menu.tscn godot/tests/test_race_menu.gd godot/tests/run_all.gd
git commit -m "feat: add driver picker and personal result screens"
```

## Task 7: Оболочка приложения, HUD, пауза и pending-save

**Files:** Create `godot/scripts/race_app.gd`, `godot/scenes/race_app.tscn`, `godot/tests/test_race_app.gd`; modify `godot/scripts/hud.gd`, `godot/scenes/hud.tscn`, `godot/project.godot:14`, `godot/tests/run_all.gd:4` (`race_app`).

**Interfaces:**
- Consumes: Store и Menu из Task 2/6, controller из Task 5. Production default path только `user://time_attack.json`.
- `RaceApp extends Node`: `configure(store: RefCounted, runtime_factory: Callable = Callable()) -> void` (до `_ready`, для изолированного IO/test-double); `create_profile(raw_name: String) -> Dictionary`; `select_profile(driver_id: String) -> Dictionary`; `start_race() -> Dictionary`; `save_pending_result() -> Dictionary`; `set_paused(paused: bool) -> void`; `request_leave(action: String) -> void` (`restart`, `profiles`, `quit`); `confirm_leave(accepted: bool) -> void`; `get_state() -> Dictionary`; `get_runtime() -> Node`.
- State: `screen` (`profiles`, `race`, `pause`, `results`, `history`, `load_error`, `confirm`), `selected_profile_id`, `pending_run_id`, `save_status` (`none`, `pending`, `saved`, `failed`), `confirm_action`. Default runtime_factory инстанцирует `time_attack.tscn`. В test-suite локальный `StubRuntime` реализует ровно controller interface/signals из Task 5 и test-only `finish_for_test(lap_times_ms: Array[int]) -> void`, выставляющий finished snapshot и выдающий тот же driver_id; это проверка orchestration, не доказательство физического проезда.
- HUD сохраняет `set_status(speed_kph: float, camera_label: String)`; добавляет `set_race_state(state: Dictionary, driver_name: String, record_ms: Variant) -> void` и `clear_race_state() -> void`. Nullable record — «—». Прямой main без вызова set_race_state выглядит/управляется как прежде.

- [ ] **Step 1: Написать failing app-suite**. Stub finish с `[134832,132516,131764]` и фиксированным driver_id должен создать один pending run, показать до-save comparison и после-save одну запись. Повторный finished/save не добавляет новую. Ошибка IO оставляет тот же pending ID/владельца; retry сохраняет один результат и прежнюю comparison. Во время running попытка сменить профиль отклоняется без изменения store. После failed save `request_leave("quit")`/`request_leave("profiles")` открывают confirm; отказ оставляет результат/профиль/ID. Подтверждённый уход в profiles отбрасывает только несохранённый pending, не старую историю. Отмена после 1–2 кругов не вызывает save_run. Create/select/read failures отображаются, Start заблокирован до корректного профиля/загрузки.

```gdscript
func test_pending_owner_and_quit_confirmation(tree: SceneTree, t: RefCounted) -> void:
    var io := MemoryIO.new()
    var store := RaceStore.new("memory/app.json", io)
    store.open()
    var driver_id: String = store.create_profile("Иван").profile.id
    var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
    app.configure(store, func() -> Node: return StubRuntime.new())
    tree.root.add_child(app)
    await tree.process_frame
    t.expect(app.start_race().ok, "selected new driver may start")
    io.fail_next_rename_to("memory/app.json")
    app.get_runtime().finish_for_test([134832,132516,131764])
    var pending_id: String = app.get_state().pending_run_id
    t.expect(app.get_state().save_status == "failed", "save error is visible")
    app.request_leave("quit")
    t.expect(app.get_state().screen == "confirm", "quit needs confirmation")
    app.confirm_leave(false)
    t.expect(app.get_state().pending_run_id == pending_id, "declining exit retains pending ID")
    t.expect(app.save_pending_result().ok, "retry succeeds")
    t.expect(store.history(driver_id).size() == 1, "result remains with original driver")
    app.free()
    t.expect(not tree.paused, "app cleanup restores tree")
```


Также tests реального приложения с временным IO: ввод W/A/R в NameInput не двигает автомобиль (мир ещё не инстанцирован); обычный запуск открывает profiles, не запускает сессию; история доступна до старта. Во время настоящего running нажатие Esc замораживает car position и elapsed ms на 60 process frames, меню может продолжить; после выхода из паузы физика/таймер снова идут. Повтор/уход/queue_free не оставляют SceneTree.paused=true и зажатых actions для следующих тестов. Новые HUD-поля показывают lap 1/2/3 и имя, старые источники/атрибуция остаются. Window-close notification с pending save вызывает тот же confirm, не немедленный quit.

- [ ] **Step 2: Запустить `--suite race_app`, подтвердить RED**.
- [ ] **Step 3: Реализовать app transitions и HUD presentation**. `race_app.tscn` содержит `Menu` и `RuntimeHost`; shell/UI — Always, Runtime/World — явно Pausable, не наследуют Always. Настоящий мир создаётся при старте. Зафиксировать driver_id до подводки, отключить выбор до отмены/финиша. При finished один раз вызвать make_run и comparison до save; сохранить pending/comparison при ошибке, не пересчитывать baseline после успешной записи или retry. Intercept закрытие окна (`auto_accept_quit=false`), все маршруты ухода проходят проверку unsaved/active; `set_paused` согласует SceneTree и модель. Cleanup восстанавливает unpaused tree. После финиша — результат, Repeat без нового выбора, History/Profiles без перезапуска. Подпись R в игровом HUD — «на трассу», не «на старт»; в standalone main прежняя. Время отображения не участвует в его измерении. Переставлять существующие attribution-панели разрешено, удалять текст/ссылки — нет. Последним переключить `run/main_scene` на `res://scenes/race_app.tscn`.
- [ ] **Step 4: Запустить `--suite race_app`, `--suite race_menu`, `--suite cameras` и `--suite integration`, потребовать PASS**.
- [ ] **Step 5: Commit**

```sh
git add godot/scripts/race_app.gd godot/scenes/race_app.tscn godot/scripts/hud.gd godot/scenes/hud.tscn godot/project.godot godot/tests/test_race_app.gd godot/tests/run_all.gd
git commit -m "feat: connect profiles racing HUD pause and save recovery"
```

## Task 8: Сквозной проезд и обязательная полная проверка

**Files:** Create `godot/tests/test_race_flow.gd`, `godot/tools/smoke_time_attack.gd`; modify `godot/tests/run_all.gd:4` (`race_flow`), `tools/verify.py:38-57,130-132`, `tests/test_verification.py`, `README.md:20-31,36-52`, `docs/references/vehicle.md`, `docs/references/acceptance.md`.

**Interfaces:**
- Consumes: рабочая оболочка из Task 7; прежний `godot/tests/qa_lap.gd` используется только как физический водитель, не как источник игровых времён; Game state/actual body наблюдаются независимо.
- Produces `tools.verify.REQUIRED_GODOT_SUITES`: `import`, `vehicle`, `cameras`, `integration`, `race_records`, `race_store`, `race_route`, `race_session`, `race_drive`, `race_menu`, `race_app`, `race_flow`. `main()` передаёт этот список в прежний `check_test_result(..., required_suites=...)`; generic default `required_suites=()` не менять, чтобы сохранить существующий контракт unit-validator.
- Сквозная suite создаёт временный Store, профиль и настоящий runtime (не stub). Наблюдатель прекращает test-only водителя после finished; если QA-driver возвращает `cancelled=true` из-за такого прекращения, это не называется успешным QA-кругом — успех здесь доказывают фактическая непрерывная дистанция/переходы game state.
- Графический smoke-tool — `SceneTree`, аргумент `--save-path <absolute temporary path>` обязателен. Он инстанцирует настоящий app с `configure(RaceStore.new(path, io))`. Опциональный `--fail-result-save` использует только внутри инструмента IO-wrapper, отклоняющий одну замену primary при увеличении количества runs; профили создаются нормально, retry проходит. Production FileIO не получает failure switches.

- [ ] **Step 1: Добавить failing verifier regression** в `tests/test_verification.py`:

```python
def test_required_racing_suites_cannot_be_omitted(self):
    verify = require_module('tools.verify')
    required = getattr(verify, 'REQUIRED_GODOT_SUITES', ())
    self.assertIn('race_flow', required)
    text = '\n'.join(f'SUITE {name}: PASSED (1 checks)' for name in required if name != 'race_flow')
    text += '\nGODOT TESTS: PASSED (12 checks)'
    self.assertTrue(verify.check_test_result('godot', 0, text, '', required_suites=required))
```

- [ ] **Step 2: Запустить `python3 -m unittest tests.test_verification.VerificationTests.test_required_racing_suites_cannot_be_omitted -v`, подтвердить RED**.
- [ ] **Step 3: Реализовать REQUIRED_GODOT_SUITES и добавить сквозную suite/smoke-tool**. Проехать настоящие три круга после подводки через set_controls/физику, не назначая позы/velocity после начального setup; использовать test-only observer с hard timeout 1800 simulation seconds. Проверить ровно три положительных времени (не требовать, чтобы следующий круг был медленнее), finish один раз, реальную дистанцию трёх кругов с допуском 3%, ноль reset/rescue после подводки. После finished позиция неподвижна ещё 60 physics ticks, signal не повторяется. Пересоздать Store из файла и проверить владельца/все времена; отдельный профиль остаётся пустым. Это проверка интеграции, её нельзя заменить вручную выданным finished или правдоподобным отчётом драйвера. Существующие строгие QA-suite не менять. Проверить соответствие REQUIRED_GODOT_SUITES фактическим ключам runner. Визуальные/документационные шаги ниже не маркировать заранее выполненными.

В конце реального проезда вызвать проверку, где `audit.distance_m` получен независимым наблюдением тела после подводки, а `finish_count` — отдельным счётчиком сигнала:

```gdscript
func test_completed_flow(runtime: Node, audit: Node, finish_count: int, t: RefCounted) -> void:
    var state: Dictionary = runtime.snapshot()
    t.expect(state.completed and state.lap_times_ms.size() == 3, "real run finished three laps")
    for ms in state.lap_times_ms:
        t.expect(ms > 0, "positive measured lap time")
    var expected_m := 3.0 * 5850.911647220893
    t.expect(absf(audit.distance_m - expected_m) < expected_m * 0.03, "independent real-body distance")
    t.expect(finish_count == 1, "one finish event")
```

- [ ] **Step 4: Запустить `python3 -m unittest tests.test_verification -v`, потребовать PASS**.
- [ ] **Step 5: Запустить headless `--suite race_flow`, потребовать PASS** с независимыми измерениями, не только заполненными массивами.
- [ ] **Step 6: Запустить `python3 tools/verify.py --all`, потребовать `VERIFICATION: PASSED`** и содержательные PASS-маркеры всех 12 Godot-suite. Проверить полные логи и отсутствие engine errors. Если добавленный проезд превышает текущий timeout 600 wall seconds, сначала измерить причину/время; нельзя убирать проверки, телепортировать водителя или молча продлевать зависание.
- [ ] **Step 7: Выполнить ручной графический smoke в Godot** на 1280×720 и 1920×1080 с временным сохранением, не профилями игрока: пустой список, создание/выбор/длинное имя, подводка, камеры 1/2/3/Tab, R и auto-return, пауза, круги 1/2/3, финиш, история до старта, повтор, смена гонщика, перезапуск, отказ записи и подтверждение выхода. Команда: `"/Applications/Godot.app/Contents/MacOS/Godot" --path godot --script res://tools/smoke_time_attack.gd -- --save-path "<new approved temporary directory>/time_attack.json"`; для отказа добавить `--fail-result-save`. Создать только новую изолированную папку в одобренном каталоге временных файлов. Не представлять headless-тест как визуальную проверку или FPS-замер. Сохранить снимки/измерения в `.verification/`.
- [ ] **Step 8: Обновить README/vehicle/acceptance фактическими правилами и проверенными результатами**. Указать место пользовательских сохранений, что сумма времени не является результатом, что R в игровом режиме возвращает поблизости, а прямой `main.tscn` остаётся QA-проездом. Не переписывать старый GPU-бенчмарк как новый. Если какого-то ручного шага не было, оставить его явно непроверенным.
- [ ] **Step 9: Запустить `git diff --check` и проверить итоговый diff/список файлов**: только планируемый scope, без изменений Blender/GLB/машины и пользовательских данных. Перед завершением нужен whole-branch review по выбранному пользователем workflow; результаты тестов и замечания проверять самостоятельно.
- [ ] **Step 10: Commit проверенной поставки**

```sh
git add godot/tests/test_race_flow.gd godot/tools/smoke_time_attack.gd godot/tests/run_all.gd tools/verify.py tests/test_verification.py README.md docs/references/vehicle.md docs/references/acceptance.md
git commit -m "test: verify full three-lap racing and persistent player results"
```

## Самопроверка плана и handoff

- [x] Требования spec §§1–4 покрыты всей цепочкой; §§5/12 — Tasks 5/7/8 без изменения standalone QA.
- [x] Профили §6 — Tasks 1/2/6/7; старт/круги §§7–8 — Tasks 3/4/5/7.
- [x] Финиш/сравнения §9 — Tasks 1/2/6/7; UI §10 — Tasks 6/7/8; надёжное хранение §11 — Tasks 1/2/7.
- [x] Все 15 пунктов приёмки §13 имеют модельные, файловые, runtime/UI или сквозные проверки; отдельно сохранён ручной visual smoke.
- [x] Пять классов Review Focus привязаны к указанным tasks; типы, ключи данных и имена методов сведены в Interfaces, без неопределённых соседних API.
- [x] Тестовые snapshots/телепортации не выдаются за физический проезд; нет нового production-кода или выполненных implementation-шагов на момент написания плана.
- [ ] Пользователь просмотрел план и выбрал Native либо Subagent-driven.

Рекомендация автора — **Native**: восемь последовательных задач тесно связаны интерфейсами; исполнение одним агентом экономит повторную загрузку контекста. Итоговый свежий review остаётся обязательным; при желании независимого review после каждой задачи выбрать Subagent-driven. Не начинать ни один вариант до ответа пользователя.
