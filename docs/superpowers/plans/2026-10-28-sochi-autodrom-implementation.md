# Sochi Autodrom 2021 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Создать редактируемую полноразмерную реконструкцию Сочи Автодрома 2021 года в Blender и Godot-проект для проезда полного круга с тремя переключаемыми камерами.

**Architecture:** Проверенные исторические источники превращаются в локальные метрические данные с реестром оценок; на их основе создаются раздельные визуальные и физические меши, затем вручную доводится окружение. GLB и небольшой JSON-манифест служат границей между Blender и Godot; повторный экспорт не затрагивает контроллер и камеры. Это один план для двух зависимых частей: тестовый проект потребляет экспортированную трассу и проверяет её, поэтому независимые проекты здесь не выделяются.

**Tech Stack:** Blender 5.2.1 LTS / Python `bpy`, Python standard library / `unittest`, glTF 2.0 GLB, Godot 4.7.2 / GDScript / Mobile renderer. Новые Python-пакеты и Godot-плагины по умолчанию не нужны.

**Spec:** [Утверждённый дизайн](../specs/2026-10-28-sochi-autodrom-design.md). Прочитать и спецификацию, и этот план перед исполнением.

## Global Constraints

- Историческое состояние: полный автодром Гран-при России 2021 года, а не современное короткое кольцо Сириус Автодрома.
- Полный круг: официальная длина осевой линии 5 848 м, 18 поворотов.
- Один метр соответствует одной единице измерения в игровых ассетах. Все проверочные измерения делаются в метрах.
- Неизвестные параметры помечаются как оценки; геодезическая точность не заявляется. Нельзя растягивать весь автодром только ради совпадения общей длины.
- Целевые ОС: macOS, Linux и Windows. Непроведённые проверки других ОС не объявляются выполненными.
- Основная машина: MacBook Air 15″ M3, 16 ГиБ. Внутреннее разрешение 1920×1080, цель 60 FPS, не жёсткое условие приёмки первой версии.
- Три камеры: сверху, сзади машины, из машины; активна одна, переключение не меняет движение.
- Реалистичный игровой вид, детальные близкие объекты, сухой дневной свет; простая проверочная машина, не полноценный симулятор болида.
- Источник модели — `blender/sochi_2021.blend`; игровой проект — `godot/`. Не перезаписывать чужие файлы, текущую пользовательскую Blender-сцену или глобальные настройки.
- Не переносить чужие игровые модели, непроверенную рекламу/логотипы или материалы с неустановленными правами. Все оценочные параметры и внешние источники регистрировать.
- Нет согласия на платные данные, аккаунты, глобальные установки, миграции существующих Godot-проектов или изменение MCP.
- В Blender искать shader-узлы по типу, не по локализованному имени; цвета задавать через входы shader-узлов. Перед назначением enum читать поддерживаемые значения текущей версии, не отправлять непроверенные идентификаторы движков/форматов.
- В рабочей папке нет Git-репозитория. Не выполнять `git init`, создавать worktree, коммиты или публикации без отдельного разрешения; вместо коммитов вести контрольные точки в журнале исполнения.
- Этот документ — план, не выполненная реализация. К исполнению переходить только после просмотра плана пользователем и выбора способа исполнения; перед кодом загрузить `test-driven-development`.

## Review Focus

1. Современные/неполные карты либо ошибка HTTP вместо исторического JSON: не выдавать их за полный автодром 2021; тесты Task 1.
2. Неполный контур, NaN, перепутанные широта/долгота, дубликаты и стыки с банковкой: диагностика вместо сломанной дороги; тесты Tasks 1–2.
3. Поворот осей/масштаб при экспорте, видимые коллизии и потерянные материалы: совпадение Blender/Godot, не двойная конвертация; тесты Task 5.
4. Переключение камеры, удержание клавиш, сброс и скачок времени кадра на скорости: не телепортировать машину и не оставлять старую скорость; тесты Tasks 6–7.
5. Повторная генерация/импорт и перенос в путь с пробелами, кириллицей либо иным регистром: сохранять ручную работу, находить ресурсы без зависимости от текущей папки; тесты Tasks 2, 5 и 8.

---

## Рабочая среда и границы файлов

Команды ниже выполняются из корня `f1`. На проверенном Mac доступны:

```sh
export BLENDER="/Applications/Blender.app/Contents/MacOS/Blender"
export GODOT="/Applications/Godot.app/Contents/MacOS/Godot"
```

Это переменные текущего процесса, не изменения shell-профиля. На других ОС пути передаются теми же переменными. Фактически проверены `Blender 5.2.1 LTS` и `4.7.2.stable.official.ed1daf0bf`; при несовпадении версии не обновлять приложение автоматически.

MCP Blender появился и чтение сцены проверено: пока исходные Cube/Camera/Light. Аддон сообщает об устаревшем протоколе, но команды чтения работают через fallback. Это не повод автоматически обновлять аддон: генерация и тесты опираются на отдельно запускаемый Blender CLI, а MCP можно использовать для безопасного просмотра. Не загружать новый файл поверх живой пользовательской сцены без сохранения её состояния и согласования такого переключения.

| Граница | Файлы и ответственность |
| --- | --- |
| Исходники и измерения | `data/sources.json`, `data/raw/`, `data/sochi_2021.json`, `data/infrastructure_2021.json`, `data/landmarks_2021.json`: происхождение и принятые параметры, не игровые скрипты |
| Чистая математика | `tools/track/geo.py`, `tools/track/model.py`: преобразования, проверка и сечения без `bpy`/сети |
| Blender | `tools/blender/scene_helpers.py`, `build_track.py`, `infrastructure.py`, `environment.py`, `materials.py`, `export_track.py`, `run_tests.py`: каждый модуль отвечает за свой этап |
| Обмен | `godot/assets/track/sochi_2021.glb`, `track_manifest.json`: подготовленная сцена и метрические ориентиры |
| Игра | `godot/scripts/track_loader.gd`, `test_vehicle.gd`, `camera_rig.gd`, `hud.gd` и одноимённые сцены: отдельно от импортированного GLB |
| Проверки | `tests/`, `tests/blender/`, `godot/tests/`, `tools/verify.py`: без стороннего тестового фреймворка |
| Документация | `docs/references/`, `README.md`, `THIRD_PARTY_NOTICES.md`: источники, ограничения, запуск и результаты |

### Общие контракты данных

- `data/sources.json`: `schema_version=1`, список источников с `id`, `url`, `license`, `license_url`, `usage`, `historical_epoch`, `local_path`, `sha256`, `review_status` (`approved/reference_only/blocked`), `evidence` и обязанностями по распространению. Флаг не заменяет реальную проверку прав.
- `data/sochi_2021.json`: `schema_version=1`, `circuit_id="sochi-2021"`, `historical_epoch="2021-09-26"`, `units="m"`, `official_length_m=5848.0`, `origin_wgs84=[lon,lat,height]`, `direction="clockwise"`, `main`, `pit`, `turns`, `spawn`.
- `main` / `pit`: `closed` и `stations`. Станция: `position_enu=[east,north,up]`, `left_width_m`, `right_width_m`, `bank_deg`, `source_ids`, `confidence` (`verified/estimated`). У главного пути первая/последняя позиции совпадают; у пит-лейна путь открыт. Статус оценки обязателен даже для предположения «высота/банковка нулевая».
- `turns`: ровно идентификаторы `1..18`, положение вдоль главного пути и ссылки на источники. `spawn`: позиция и направление в той же метрической системе. Нумерация и старт сверяются по FIA, не вычисляются по количеству изгибов автоматически.
- `TrackData`, `RoadPath`, `Station`, `RoadSection`, `Turn` определяются в `tools/track/model.py`. `TrackData` сохраняет одноимённые скалярные поля JSON, `main/pit: RoadPath`, `turns: list[Turn]`, `spawn: dict`. `RoadPath` имеет `closed: bool`, `stations: list[Station]`. `Station` имеет одноимённые поля записи станции, где `position_enu: Vec3`, ширины/`bank_deg: float`, `source_ids: list[str]`, `confidence: str`. `Turn` имеет `id: int`, `s_m: float`, `source_ids: list[str]`.
- `RoadSection`: `s_m: float`, `center: Vec3`, единичные `tangent/left/up: Vec3`, `left_width_m/right_width_m: float`, `source_ids: list[str]`, `confidence: str`. Сэмплирование замкнутого пути не возвращает вторую копию конечного сечения.
- Координаты Blender: `(east,north,up)`; Godot после стандартного GLB-экспорта: `(east,up,-north)`. Проверять контрольными точками, не добавлять второй поворот осей в сцене Godot.
- `track_manifest.json`: `schema_version=1`, `circuit_id`, `historical_epoch`, `units`, `official_length_m`, `measured_length_m`, `source_hashes`, `spawn_position`, `spawn_forward`, `route_samples`, `pit_samples`, `turns`, `landmarks`. Позиции/направления — в Godot-координатах, никакие абсолютные пути пользователя не нужны.
- Каждый `route_samples/pit_samples`-элемент: `s_m`, `position`, `forward`, `left`, `up`, `left_width_m`, `right_width_m`; векторы — массивы из трёх чисел. Главный путь замыкается по модулю длины, пит-путь открыт. Элемент `turns`: `id`, `s_m`, `position`; элемент `landmarks`: `id`, `position`, `extents`. Эти ожидаемые положения/размеры берутся из принятых исходных данных, а не вычисляются обратно из проверяемого меша.

## Task 1: Проверенные источники и метрическая основа

**Files:** Create `data/sources.json`, `data/raw/`, `data/sochi_2021.json`, `tools/__init__.py`, `tools/track/__init__.py`, `tools/track/geo.py`, `tools/track/model.py`, `tools/fetch_sources.py`, `tests/__init__.py`, `tests/test_sources.py`, `tests/test_geo.py`, `tests/test_track_data.py`, `tests/fixtures/valid_track.json`, `docs/references/sources.md`, `geometry-audit.md`, `uncertainties.md`.

**Interfaces:**
- Consumes: утверждённый дизайн, FIA 2021, исторические изображения и результаты исследования из `.superpowers/brainstorm/30987-1793131254/references.md`.
- Produces: `to_enu(lon_deg: float, lat_deg: float, height_m: float, origin_wgs84: tuple[float,float,float]) -> tuple[float,float,float]`; `load_track(path: Path) -> TrackData`; `validate_track(track: TrackData) -> list[str]`; `sample_sections(path: RoadPath, spacing_m: float) -> list[RoadSection]`; `edge_points(section: RoadSection) -> tuple[Vec3,Vec3]`, где `Vec3 = tuple[float,float,float]`.
- Produces: `fetch_snapshot(endpoint: str, query: str, cache_path: Path) -> dict` и `audit_sources(catalog: dict, root: Path) -> list[str]` в `tools/fetch_sources.py`; пригодные данные и отдельный список ограничений.

- [ ] **Step 1: Написать падающие проверки** в трёх указанных Python-тестах; синтетическая fixture не является реальной трассой и так и помечается. Обязательные assertions:

```python
self.assertEqual(to_enu(39.968, 43.410, 0.0, (39.968, 43.410, 0.0)), (0.0, 0.0, 0.0))
self.assertAlmostEqual(to_enu(math.degrees(1.0 / 6378137.0), 0.0, 0.0, (0.0, 0.0, 0.0))[0], 1.0, places=6)
track = load_track(Path("tests/fixtures/valid_track.json"))
self.assertEqual(track.circuit_id, "sochi-2021")
self.assertEqual(track.official_length_m, 5848.0)
self.assertEqual([turn.id for turn in track.turns], list(range(1, 19)))
self.assertEqual(validate_track(track), [])
```

Отдельные тесты: `test_rejects_nan_and_swapped_lat_lon`, `test_rejects_open_main_and_missing_widths`, `test_consecutive_duplicates_rejected_but_closed_endpoint_allowed`, `test_closed_endpoint_profiles_must_match`, `test_wrong_direction_detected`, `test_estimated_height_requires_provenance`, `test_http_502_preserves_cache_and_does_not_create_valid_source`, `test_current_short_layout_is_not_accepted_as_2021`, `test_blocked_license_prevents_geometry_use`. Для каждого assert: ошибка/непустой список диагностики, отсутствие нового «успешного» файла при сетевой ошибке; сетевые вызовы мокируются `unittest.mock`. NaN/недопустимые диапазоны отклоняются самой `to_enu`; переставленные, но глобально допустимые широта/долгота выявляются проверкой выбранного контура относительно области Сочи, а не запретом корректных координат в универсальной математической функции.

- [ ] **Step 2: Убедиться, что тесты красные.** Run `python3 -m unittest tests.test_sources tests.test_geo tests.test_track_data -v`. Expected: ненулевой код из-за отсутствующей реализации, а не HTTP/случайных пользовательских данных.
- [ ] **Step 3: Реализовать математику, валидатор и загрузку.** ENU через WGS84 ECEF (полуось `6378137.0`, обратное сжатие `298.257223563`); никаких внешних GIS-зависимостей. Удалять дубли при сэмплировании, не менять исходные измерения. Профиль и изгибы корректировать по источникам, не сглаживать произвольным сплайном, срезающим апексы.
- [ ] **Step 4: Получить и проверить реальные данные.** Кандидат — исторический OSM на `2021-09-26T00:00:00Z`, bbox `(43.398,39.942,43.417,39.975)`, через документированный Overpass `[out:json][timeout:60][date:…]`, выбор дорог/зданий и `out body geom;`. Сохранять запрос, ответ, дату, SHA256; максимум три ограниченные попытки, затем честный блокер, без установки собственного сервера. Текущая проверка endpoint вернула 502, доступность ещё не доказана. Проверить [ODbL/атрибуцию](https://www.openstreetmap.org/copyright), условия производной базы и поставку необходимых исходных данных; при неясных правах остановиться на этом шлюзе, не подставлять Google-производный GeoJSON. Полностью просмотреть медиакит FIA 2018 перед использованием его размеров, а перенос в 2021 помечать обоснованно. Отдельно сверить полный круг, пит-лейн, 18 поворотов, старт и расхождение измеренной/официальной длины. Не распространять CC BY-SA-снимок или производные из него как свободный игровой материал без проверки обязательств и нужного согласования.
- [ ] **Step 5: Зелёные тесты и ручная приёмка данных.** Повторить Step 2; затем `python3 -m tools.fetch_sources --audit-only` и `python3 -m tools.track.model --validate data/sochi_2021.json`. Expected: тесты `OK`, код 0, источники геометрии допустимы, `18` поворотов, замкнутый полный круг, отдельная фактическая длина и непустой реестр оценок. Построить и просмотреть сопоставление с FIA/исторической подложкой; одна лишь зелёная схема не доказывает точность. Зафиксировать результат в журнале исполнения, без Git. **Не переходить к моделированию, если реальная основа не прошла этот шлюз.**

## Task 2: Полотно и непрерывная физическая поверхность в Blender

**Files:** Create `tools/blender/__init__.py`, `tools/blender/scene_helpers.py`, `tools/blender/build_track.py`, `tools/blender/run_tests.py`, `tests/blender/test_road.py`, `blender/sochi_2021.blend`.

**Interfaces:**
- Consumes: `TrackData.main`, `sample_sections(path, spacing_m)`, `edge_points(section)` из Task 1.
- Produces: `replace_generated(scene: bpy.types.Scene, part: str) -> None` в `scene_helpers.py`; удаляет только объекты с `generator_owner="sochi_2021"` и данным `generator_part`, не ручные объекты.
- Produces: `build_road(scene: bpy.types.Scene, track: TrackData) -> list[bpy.types.Object]` в `build_track.py`; коллекции `TRACK_VISUAL`, `TRACK_COLLISION`, имена `Road_###` и `Road_###-colonly`, `generator_part="road"`. Сценой-владельцем является `SOCHI_2021`.
- CLI `build_track.py --track <json> --output <blend> [--update road|infrastructure|environment]`; runner `run_tests.py --pattern <test_file.py>` поднимает исключение при провале, чтобы Blender вернул ненулевой код.

- [ ] **Step 1: Написать падающие Blender-тесты** на синтетических закрытом и открытом профилях с разной шириной/банковкой. Проверки: `test_road_width_matches_profile` — `assert max_edge_error_m <= 1e-5`; `test_seam_has_no_gap_or_degenerate_faces` — `assert max_seam_gap_m < 1e-5` и `assert min_triangle_area_m2 > 1e-10`; `test_collision_matches_road_surface` — `assert max_hit_height_difference_m <= 1e-4` для центра и обеих кромок; `test_rebuild_preserves_untagged_manual_objects_and_other_parts` — `assert bpy.data.objects.get("ManualSentinel") is sentinel` после двух сборок, объекты другого `generator_part` остаются теми же. Локальные измерения теста получать из вершин/лучей фактически построенного меша, не из второго вызова генератора. Эти допуски — вычислительные, не заявление о точности реальной трассы.
- [ ] **Step 2: Run red.** `"$BLENDER" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_road.py`. Expected: exit 1 из-за отсутствующего генератора/контракта, не ложный `unittest`-успех с нулём тестов.
- [ ] **Step 3: Реализовать дорогу и безопасное обновление.** Создать отдельную сцену/файл, метрический профиль и согласованные края участков. Визуальная поверхность и физическая поверхность используют одну основу; физика не меняется с LOD. Шаг сечений начать с 2 м, уплотнять там, где это нужно форме, не менять размеры референсов. Перед перезаписью своего `.blend` сохранять резервную копию; существующий файл без ожидаемого владельца не перезаписывать. Не модифицировать живую пользовательскую сцену через глобальный сброс.
- [ ] **Step 4: Run green и создать настоящую основу.** Повторить Step 2, expected `BLENDER TESTS: PASSED` и exit 0, число тестов >0. Затем `"$BLENDER" --background --factory-startup --python-exit-code 1 --python tools/blender/build_track.py -- --track data/sochi_2021.json --output blender/sochi_2021.blend`. Просмотреть полный круг и характерные повороты в Blender; без видимой ломаной из исходных редких координат.
- [ ] **Step 5: Контрольная точка.** Записать измеренную длину, число мешей/треугольников и результаты проверки в `docs/references/geometry-audit.md`; отметить Task 2 в журнале. Не считать модель законченной без следующих этапов.

## Task 3: Поребрики, зоны вылета, ограждения и пит-лейн

**Files:** Create `data/infrastructure_2021.json`, `tools/blender/infrastructure.py`, `tests/blender/test_infrastructure.py`; Modify `tools/blender/build_track.py`, `blender/sochi_2021.blend`, `docs/references/uncertainties.md`.

**Interfaces:**
- Consumes: `TrackData.main/pit`, общие сечения и `replace_generated(scene, "infrastructure")`.
- Produces: `load_infrastructure(path: Path, track: TrackData) -> InfrastructureData`; `build_infrastructure(scene: bpy.types.Scene, track: TrackData, config: InfrastructureData) -> list[bpy.types.Object]` в `infrastructure.py`.
- `InfrastructureData` содержит интервалы пути, сторону, профиль, высоту/ширину и `source_ids/confidence` для поребриков, зон вылета и ограждений. Коллекции: `KERBS_RUNOFF`, `BARRIERS_COLLISION`, `PIT_LANE`; `generator_part="infrastructure"`. Пит-лейн открыт и соединён с основной трассой в принятых местах.

- [ ] **Step 1: Написать падающие тесты.** `test_kerb_edges_follow_variable_width_and_bank` — `assert max_kerb_base_error_m <= 1e-4`; `test_pit_entry_and_exit_have_no_collision_step` — на синтетическом гладком соединении `assert missing_hits == 0` и `assert max_join_height_error_m <= 1e-4`; `test_barriers_do_not_close_pit_or_cross_racing_surface` — `assert barrier_driveway_intersections == []`; `test_unknown_dimensions_are_marked_estimated` — отсутствие статуса/источника даёт `ValueError`. Измерения выполняются на фактических мешах. Реальные расположения проверяются по источникам отдельно от синтетических тестов.
- [ ] **Step 2: Run red.** `"$BLENDER" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_infrastructure.py`. Expected: exit 1, целевые отсутствующие элементы.
- [ ] **Step 3: Реализовать инфраструктуру по данным, не одинаковым кольцом вокруг всего пути.** Сверить историческое положение поребриков/ограждений и проёмов; придать поребрикам физический профиль без случайных острых стыков. Сетки/декоративные детали не превращать в тяжёлую физику; треугольную поверхность дороги не заменять общей выпуклой оболочкой. Не добавлять непроверенные рекламные текстуры.
- [ ] **Step 4: Run green и обновить только свой слой.** Повторить Step 2 до `BLENDER TESTS: PASSED`; затем `"$BLENDER" --background blender/sochi_2021.blend --python-exit-code 1 --python tools/blender/build_track.py -- --track data/sochi_2021.json --update infrastructure --output blender/sochi_2021.blend`. Проверить въезд/выезд пит-лейна и проезд вдоль обеих кромок с низкой точки.
- [ ] **Step 5: Контрольная точка.** Обновить геометрический аудит и реестр оценок, отметить готовность слоя. Не трогать ручное окружение и чужие объекты.

## Task 4: Узнаваемое окружение и экспортируемые материалы

**Files:** Create `data/landmarks_2021.json`, `tools/blender/environment.py`, `tools/blender/materials.py`, `tests/blender/test_environment.py`, `blender/textures/`, `docs/references/visual-audit.md`, `THIRD_PARTY_NOTICES.md`; Modify `tools/blender/build_track.py`, `blender/sochi_2021.blend`.

**Interfaces:**
- Consumes: метрическая основа Task 1, поверхность Task 2, источник/оценка для каждого здания.
- Produces: `load_landmarks(path: Path) -> list[Landmark]`; `build_environment(scene: bpy.types.Scene, landmarks: list[Landmark]) -> list[bpy.types.Object]` в `environment.py`; `create_game_materials(scene: bpy.types.Scene, texture_dir: Path) -> dict[str,bpy.types.Material]` в `materials.py`.
- `Landmark` определяется в `environment.py`: `id: str`, `position_enu: Vec3` (основание/центр footprint), `footprint_enu: list[Vec3]` в общей системе ENU, `height_m: float`, `source_ids: list[str]`, `confidence: str`, `reference_urls: list[str]`. Ожидаемый мировой AABB вычисляется по исходному footprint и высоте; габариты в манифесте переводятся в порядок осей Godot. Коллекции `ENVIRONMENT_NEAR/FAR`; `generator_part="environment"`. Ручные детали не получают метку автоматически удаляемых объектов.

- [ ] **Step 1: Написать падающие тесты.** `test_landmark_positions_and_extents_match_accepted_data` — `assert max_position_error_m <= 1e-4` и `assert max_extent_error_m <= 1e-4`; `test_export_materials_have_saved_images_and_uvs` — `assert missing_image_paths == []`, `assert meshes_without_uv == []`, `assert unbaked_required_inputs == []`; `test_environment_rebuild_preserves_manual_detail` — `assert bpy.data.objects.get("ManualDetail") is sentinel` после обновления; `test_every_external_resource_has_allowed_source` — `assert blocked_resource_ids == []` для допустимого набора и непустой список для fixture с неустановленными правами. `test_material_nodes_can_be_renamed_and_localized` — переименование Principled-узла в «Основной шейдер» не меняет выбор узла по типу и заданный через него цвет. Позиции/габариты сравнивать с принятыми данными, а не с самозаписанными метаданными меша.
- [ ] **Step 2: Run red.** `"$BLENDER" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_environment.py`. Expected: exit 1 по новым функциям/ассетам.
- [ ] **Step 3: Смоделировать и довести настоящий парк в видимых пределах.** Проверить по историческим материалам позиции и формы Фишта, Большого ледового дворца, Айсберга и других видимых сооружений, а также пит-здания/трибун. Не выдавать набор одинаковых коробок за принятый реалистичный результат. Сохранить характерные крыши/силуэты, детализировать ближайшие фасады и ограждения; дальние варианты упрощать без изменения места/основного объёма. Создать собственные асфальт, разметку, окраску поребриков и материалы зданий; запечь нужные процедурные результаты в изображения и использовать распознаваемый glTF PBR-набор. Чужие изображения не извлекать из онборда в игровые текстуры.
- [ ] **Step 4: Run green и визуальная проверка.** Повторить Step 2, затем обновить `--update environment` тем же вызовом `build_track.py`, что в Task 3. В `visual-audit.md` сопоставить общий вид, длинный поворот 3, пит-зону и последние повороты с источниками. Указать различия 2018/2021 и оценки; пройти ручную визуальную проверку, не заменять её тестом существования объектов.
- [ ] **Step 5: Контрольная точка.** Обновить источники/лицензии и зафиксировать качество близкого и дальнего окружения. Плотность сетки и разрешения карт выбирать по виду из машины и последующему профилированию, не вводить заранее неподтверждённый полигональный бюджет.

## Task 5: GLB-экспорт и воспроизводимый импорт в Godot

**Files:** Create `tools/blender/export_track.py`, `tests/blender/test_export.py`, `tests/test_export_contract.py`, `tests/test_verification.py`, `tools/verify.py`, `godot/project.godot`, `godot/assets/track/sochi_2021.glb`, `godot/assets/track/track_manifest.json`, `godot/scenes/track_root.tscn`, `godot/scripts/track_loader.gd`, `godot/tests/run_all.gd`, `godot/tests/test_helpers.gd`, `godot/tests/test_import.gd`.

**Interfaces:**
- Consumes: финальная Blender-сцена, `TrackData` и каталоги источников предыдущих задач.
- Produces: `export_track(scene: bpy.types.Scene, track: TrackData, landmarks: list[Landmark], sources: dict, output_dir: Path) -> dict` в `export_track.py`; пишет GLB и манифест общего контракта, возвращает тот же манифест. `Landmark/load_landmarks` берутся из `environment.py`, каталог источников — из Task 1; собственные исходные данные не заменяются измерениями самого экспортируемого меша.
- Produces: `class_name TrackLoader extends Node3D`, `instantiate_track() -> Node3D`, `get_manifest() -> Dictionary` в `track_loader.gd`; повторный вызов не дублирует импортированную сцену.
- Test contract: `class_name TestHelpers extends RefCounted`, `expect(condition: bool, label: String) -> void`, счётчики `check_count/failure_count`; каждый Godot-suite имеет `run(tree: SceneTree, t: TestHelpers) -> void`. Runner принимает `--suite import|vehicle|cameras|integration|all`, завершает кодом 1 при любой ошибке или нуле выполненных проверок, печатает `GODOT TESTS: PASSED` только при реальном успехе.
- `tools.verify.check_process(returncode: int, stdout: str, stderr: str) -> list[str]` также обнаруживает `SCRIPT ERROR`, `Parse Error` и ошибки импорта при exit 0; неизвестные ошибки не маскируются.

- [ ] **Step 1: Написать падающие проверки экспорта и импортера.** Синтетические ENU-точки `(1,0,0)`, `(0,1,0)`, `(0,0,1)` после экспорта/импорта становятся `(1,0,0)`, `(0,0,-1)`, `(0,1,0)` до `1e-4`; метровый отрезок остаётся метровым. `test_reference_collections_cameras_lights_not_exported`: `assert leaked_reference_nodes == []`; `test_collision_only_nodes_are_static_and_invisible`: `assert static_road_colliders > 0` и `assert visible_collision_meshes == []`; `test_export_contains_images_and_materials`: `assert missing_material_images == []`; `test_reimport_preserves_track_root_custom_nodes`: проверочный узел обёртки остаётся после двух импортов; `test_zero_exit_with_script_error_is_failure`: `assert check_process(0, "SCRIPT ERROR: fixture", "") != []`.
- [ ] **Step 2: Run red.** `python3 -m unittest tests.test_export_contract tests.test_verification -v` и Blender-runner с `--pattern test_export.py`; expected nonzero по отсутствующим контрактам. После минимального тестового project/runner из этого же шага `"$GODOT" --headless --path godot --script res://tests/run_all.gd -- --suite import` должен зарегистрировать проверки и упасть из-за отсутствующего/неверного GLB, а не считаться зелёным при ошибке разбора скрипта.
- [ ] **Step 3: Реализовать экспорт и сцену-обёртку.** Экспортировать только игровые коллекции, явный `.glb`, без reference/cameras/lights; static collision через корректные `-colonly`-узлы. Не вычислять игровой масштаб по размеру картинки. Настроить новый Godot-проект на Mobile и внутреннее 1920×1080; никаких правок глобальных editor-настроек. Сцена-обёртка и скрипты живут вне импортированного GLB; манифест содержит тот же маршрут и оценки, а не отдельно нарисованную «карту».
- [ ] **Step 4: Run green и реальный повторный импорт.** Run `"$BLENDER" --background blender/sochi_2021.blend --python-exit-code 1 --python tools/blender/export_track.py -- --track data/sochi_2021.json --landmarks data/landmarks_2021.json --sources data/sources.json --output-dir godot/assets/track`, затем `"$GODOT" --headless --path godot --import`, затем runner `--suite import`. Expected: проверки >0, exit 0, нет ошибок скриптов/ресурсов, физика статична и невидима, материалы присутствуют. Повторить экспорт и импорт, убедиться, что пользовательский sentinel сцены-обёртки сохранился. Графическую достоверность нельзя доказать headless-запуском.
- [ ] **Step 5: Контрольная точка.** Зафиксировать версии, SHA256 исходных данных и экспорта, импортные проверки и отсутствие двойного поворота осей. Существующий Godot-проект пользователя не мигрировать и его настройки не переносить в новый автоматически.

## Task 6: Проверочная машина и управляемый проезд

**Files:** Create `godot/scenes/main.tscn`, `godot/scenes/test_vehicle.tscn`, `godot/scripts/test_vehicle.gd`, `godot/tests/test_vehicle.gd`, `godot/tests/fixtures/vehicle_ground.tscn`; Modify `godot/project.godot`, `godot/tests/run_all.gd`.

**Interfaces:**
- Consumes: `TrackLoader`, `spawn_position/spawn_forward` из манифеста.
- Produces: `class_name TestVehicle extends CharacterBody3D`; `read_player_input: bool = true`; `set_controls(throttle: float, steering: float) -> void`; `get_speed_kph() -> float`; `reset_to(spawn: Transform3D) -> void`.
- Actions: `vehicle_accelerate` (W), `vehicle_brake_reverse` (S), `vehicle_left` (A), `vehicle_right` (D), `vehicle_reset` (R). Тесты выключают чтение клавиатуры через `read_player_input=false` и подают тот же контроллер через `set_controls`.

- [ ] **Step 1: Написать падающие тесты** в `godot/tests/test_vehicle.gd`:

```gdscript
vehicle.reset_to(spawn)
t.expect(vehicle.global_transform.is_equal_approx(spawn), "reset position")
t.expect(vehicle.velocity.is_zero_approx(), "reset velocity")
t.expect(is_zero_approx(vehicle.get_speed_kph()), "reset speed")
vehicle.set_controls(1.0, 0.0)
# После 60 реальных physics_frame на синтетической плоскости:
t.expect(vehicle.get_speed_kph() > 0.0, "accelerates")
t.expect(vehicle.is_on_floor(), "keeps road contact")
```

Дополнительно: `test_s_brakes_before_reversing`, `test_reset_clears_internal_speed_and_controls`, `test_high_speed_wall_contact_and_frame_spike_do_not_tunnel`, `test_drive_on_banked_and_sloped_fixture`, `test_inputs_do_not_rotate_stationary_vehicle_in_place`. Для скачка кадра проверяются конечные значения, отсутствие NaN и прохода сквозь препятствие, а не точность гоночной физики.
- [ ] **Step 2: Run red.** Godot runner `--suite vehicle` после импорта; expected зарегистрированные проверки с nonzero из-за отсутствующего контроллера/машины.
- [ ] **Step 3: Реализовать простую машину и сборку.** Метрическая оригинальная модель с передними колёсами/носом и условным местом водителя; не скачанный болид. Динамику считать на physics ticks, боковое управление ограничивать на скорости, торможение и задний ход различать. Сохранять контакт с принятым рельефом, движение не связывать с направлением камеры. Свет/окружение — одна сухая дневная сцена; `main.tscn` загружает `track_root` и машину на реальный старт. Значения скорости/ускорения подобрать под проезд всех поворотов и проверку быстрых участков, записать в README; не менять трассу под неудобный контроллер.
- [ ] **Step 4: Run green.** `"$GODOT" --headless --path godot --script res://tests/run_all.gd -- --suite vehicle`, expected `GODOT TESTS: PASSED`, exit 0; import-suite продолжает проходить. Проверить реальную стартовую зону, пит-лейн и контакт на нескольких участках. Полный круг будет отдельной проверкой Task 8.
- [ ] **Step 5: Контрольная точка.** Записать выбранные параметры машины и оговорку «проверочный контроллер, не симулятор F1». Отметить функциональную готовность управления отдельно от полного испытания трассы.

## Task 7: Три камеры, переключение на ходу и HUD

**Files:** Create `godot/scenes/camera_rig.tscn`, `godot/scenes/hud.tscn`, `godot/scripts/camera_rig.gd`, `godot/scripts/hud.gd`, `godot/tests/test_cameras.gd`; Modify `godot/project.godot`, `godot/scenes/main.tscn`, `godot/tests/run_all.gd`.

**Interfaces:**
- Consumes: `TestVehicle` и `get_speed_kph()` из Task 6.
- Produces: `class_name CameraRig extends Node3D`; `enum Mode { TOP, CHASE, COCKPIT }`; `bind(vehicle: TestVehicle) -> void`; `set_mode(mode: int) -> void`; `cycle_mode() -> void`; `get_mode_label() -> String`; signal `mode_changed(mode: int, label: String)`.
- Produces: `class_name Hud extends Control`, `set_status(speed_kph: float, camera_label: String) -> void` в `hud.gd`.
- Actions: `camera_top` (1), `camera_chase` (2), `camera_cockpit` (3), `camera_cycle` (Tab); русские названия режимов «Сверху», «Сзади», «Из машины».

- [ ] **Step 1: Написать падающие тесты переключения.** Основной контракт проверять в одном кадре, чтобы движение не спутать с побочным эффектом переключения:

```gdscript
var before_pose := vehicle.global_transform
var before_velocity := vehicle.velocity
rig.set_mode(CameraRig.Mode.COCKPIT)
t.expect(vehicle.global_transform.is_equal_approx(before_pose), "camera preserves pose")
t.expect(vehicle.velocity.is_equal_approx(before_velocity), "camera preserves velocity")
t.expect(rig.get_mode_label() == "Из машины", "cockpit label")
```

Другие assertions: ровно одна `Camera3D.current` после каждого прямого/циклического выбора; цикл `TOP→CHASE→COCKPIT→TOP`; удержание/echo Tab не вызывает переключение на каждом кадре; сброс машины во время каждого режима сохраняет работоспособность; chase не смотрит изнутри стены; cockpit не перекрыт собственной кузовной геометрией; верхняя камера следует за машиной, но не меняет управление.
- [ ] **Step 2: Run red.** Godot runner `--suite cameras`; expected nonzero по новой системе, при зелёных import/vehicle suites.
- [ ] **Step 3: Реализовать камеры и интерфейс.** Верхняя — следящая обзорная, сзади — сглаженная с защитой от стен и исключением собственного коллайдера, из машины — в месте водителя с видимым носом/колёсами. Отдельные Viewport для трёх одновременных изображений не создавать. Привязки использовать в игровом InputMap, не в настройках ОС. HUD показывает скорость, режим и управление без чемпионата/меню/таймера круга. Физические клавиши выбирать так, чтобы управление не зависело от русской/латинской раскладки.
- [ ] **Step 4: Run green и видимый запуск.** Runner `--suite all` должен выполнить import, vehicle и cameras и завершиться exit 0. Run `"$GODOT" --path godot` без `--headless`: проверить переключение на скорости, видимость поворотов/поребриков и кокпит, не только свойства узлов.
- [ ] **Step 5: Контрольная точка.** Сохранить изображения трёх камер и замечания в `docs/references/visual-audit.md`; при несоответствии согласованным ракурсам исправить камеру/меш, а не менять управление автомобиля.

## Task 8: Полный круг, качество, длительный замер и переносимая поставка

**Files:** Create `godot/tests/test_integration.gd`, `godot/tests/qa_lap.gd`, `godot/tools/capture_views.gd`, `godot/tools/benchmark_route.gd`, `tests/test_portability.py`, `README.md`, `docs/references/performance.md`, `docs/references/platforms.md`, `docs/references/screenshots/`; Modify `tools/verify.py`, `godot/tests/run_all.gd`, `docs/references/geometry-audit.md`, `visual-audit.md`, `uncertainties.md`, `THIRD_PARTY_NOTICES.md` и только те собственные ассеты, которым требуется оптимизация.

**Interfaces:**
- Consumes: GLB/манифест, `TestVehicle.set_controls/reset_to`, `CameraRig.set_mode` и все предыдущие suites.
- Produces: `run_lap(tree: SceneTree, vehicle: TestVehicle, manifest: Dictionary, timeout_seconds: float = 480.0) -> Dictionary` в `qa_lap.gd`; возвращает `completed`, `distance_m`, `visited_turns`, `fell_through`, `resets`, `failures` и trace. Это тестовый маршрутный водитель, не игровая функция соперников: использует реальные органы управления/физику, не телепортацию по точкам.
- Produces: `python3 tools/verify.py --all` — единая проверка Python, Blender и headless Godot с ненулевым кодом при провале; визуальный/длительный GPU-тест не скрывается под headless-успехом.
- `verify.py` запускает обычный Python только для корневых `tests/test_*.py`; `tests/blender/test_*.py` запускаются отдельным Blender-runner, не импортируются системным Python. Папки тестов/fixtures исполняются явно, по нулю найденных тестов выдаётся ошибка.
- CLI capture: `res://tools/capture_views.gd -- --output <absolute_dir>`; benchmark: `res://tools/benchmark_route.gd -- --seconds 600 --report <absolute_json>`. Оба выполняются с реальным рендером, не `--headless`.

- [ ] **Step 1: Написать падающие интеграционные и переносимые проверки.** `test_complete_lap_visits_all_18_turns_in_order_without_reset` — `completed=true`, `visited_turns==[1..18]`, `fell_through=false`, `resets=0`; trace подтверждает движение по пути, не скачки между воротами. `test_road_and_pit_raycast_coverage` — лучи по всем сечениям, краям и переходам не пропадают. `test_manifest_matches_imported_landmarks_and_meter_units` — размеры/ориентиры совпадают до вычислительного допуска. `test_project_runs_from_cyrillic_path_with_spaces` — проверка копии в отдельной временной папке «Тест трассы с пробелами», без абсолютных путей. `test_resource_paths_match_exact_filename_case` — неверный регистр выявляется даже на нечувствительной к регистру macOS. `test_verifier_rejects_zero_checks_and_error_logs` — ни один suite не может тихо пропуститься.
- [ ] **Step 2: Run red.** `python3 -m unittest tests.test_portability tests.test_verification -v` и Godot runner `--suite integration`. Expected: осмысленные провалы нового QA/проверок; не исправлять их отключением проверок или подменой трассы тестовой окружностью.
- [ ] **Step 3: Реализовать QA-инструменты и исправить найденные дефекты.** Тестовый водитель следует принятому маршруту через тот же `set_controls`, ограничивает скорость перед поворотами; авария/таймаут — ошибка, не повод незаметно reset/teleport. Сначала довести полный круг и пит-лейн, затем оптимизировать по измерениям: culling участков, материалы, LOD дальних объектов и тени. Не уменьшать маршрут, масштаб, физическую детализацию проезда или исключать здания молча. Проверить повторный экспорт после оптимизации.
- [ ] **Step 4: Полная автоматическая проверка.** Run `python3 tools/verify.py --all`. Expected: Python `OK`, Blender `BLENDER TESTS: PASSED`, Godot `GODOT TESTS: PASSED`, suites/проверки >0, отсутствие ошибок импорта, подтверждённый полный круг. Затем реальный экспорт/импорт повторить ещё раз и снова выполнить import/integration suites, доказывая сохранность обёртки, контроллера и камер.
- [ ] **Step 5: Графика и производительность.** Run `"$GODOT" --path godot --script res://tools/capture_views.gd -- --output "$PWD/docs/references/screenshots"`; просмотреть три ракурса в стартовой зоне, повороте 3, пит-лейне и финальном секторе, сверить исторические ориентиры/материалы. Затем `"$GODOT" --path godot --script res://tools/benchmark_route.gd -- --seconds 600 --report "$PWD/docs/references/performance-raw.json"`. Прогреть сцену 60 секунд до измерения; выполнять настоящий маршрут, по 200 секунд использовать каждую камеру, фиксировать внутреннее 1920×1080, драйвер, renderer, VSync/лимиты кадров, медиану/p95 времени кадра и пиковую память процесса. Сбой проезда не считать успешным benchmark. Указать реальный результат; не объявлять 60 FPS достигнутыми, если измерения этого не показывают. Цель 60 FPS не блокирует функционально готовую первую версию.
- [ ] **Step 6: Документация и платформы.** README: версии, запуск, управление W/S/A/D/1/2/3/Tab/R, повторный экспорт, структура и границы тестового контроллера. `platforms.md`: macOS — фактически проведённые проверки; Linux/Windows — фактические результаты при наличии машин, иначе явно «не проверено», без обещания подписанных сборок. В поставке должны быть `.blend`, GLB, Godot-проект, необходимые исходные данные/лицензии и реестр оценок; временные caches/`.superpowers` не являются игровыми ресурсами. Существующие пользовательские файлы не удалять ради «чистой» папки.
- [ ] **Step 7: Финальная контрольная точка и ревью.** Самостоятельно сверить все 10 пунктов приёмки спецификации; выполнить `verification-before-completion` и независимое итоговое ревью в соответствии с выбранным способом исполнения. Завершать с перечнем доказанных проверок, ограничений точности, фактического FPS и непроверенных платформ, а не с заявлением о лазерно-точной/универсально протестированной копии.

## Самопроверка плана перед передачей

- [x] **Spec coverage:** §§1–6 → Task 1; §7 → Tasks 2–4; §8 → Tasks 4–5; §9 → Tasks 6–7; §§10–12 → Task 8; ограничения прав/масштаба/ручной работы действуют на все задачи. Непокрытых требований дизайна не найдено.
- [x] **Step scan:** каждый этап содержит красный тест, реализацию и конкретную проверку; ручное моделирование и визуальная сверка не заменены пустыми автоматическими assertions. Команды реализации/тестов из этого плана не выполнялись при его написании; выполнялись только чтение, проверки версий и исследование источников.
- [x] **Type consistency:** проверены `TrackData.main/pit`, `RoadSection`, `Turn`, `TrackLoader`, `TestVehicle`, `CameraRig` и CLI. Исправлены недостающие `pit_samples/landmarks` в манифесте и явные входы экспортера, чтобы проверки не сравнивали меш с метаданными, взятыми из него же.
- [x] **Review Focus:** пять классов ошибок сверху закреплены именованными проверками в Tasks 1, 2, 5, 6, 7 и 8; дополнительно проверены граница системного Python/Blender и локализованные shader-узлы.
- [x] **Proportion:** план фиксирует границы, интерфейсы и assertions; не содержит тел будущих генераторов/контроллера. Самопроверка выполнена самостоятельно, без новой делегации ревью.

## Перед исполнением

Показать этот план пользователю и получить подтверждение, что он отражает задачу, а также выбор способа исполнения. **Рекомендация для этого проекта — Native:** восемь последовательных задач тесно связаны общей Blender-сценой и контрактом GLB/Godot; один исполнитель сохраняет контекст и тратит меньше времени на передачу состояния. Независимое итоговое ревью всё равно обязательно.

- **Native:** загрузить `executing-plans`, затем выполнять задачи самостоятельно с TDD и контрольными точками; независимый ревьюер проверяет всю поставку в конце.
- **Subagent-driven:** загрузить `subagent-driven-development`; отдельный исполнитель и отдельная проверка на задачу, затем итоговое ревью. Это дороже по числу отдельных контекстов, но даёт независимую проверку каждого шага.

Git/worktree не создаются автоматически ни в одном режиме. Если источник данных либо условия лицензии не проходят Task 1, сообщить конкретный блокер, а не переходить к вымышленной модели.
