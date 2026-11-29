# Монца-2026 и несколько трасс Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Добавить Монцу-2026 на уровне реконструкции нынешнего Сочи, с отдельным экраном трасс, общими гонщиками и независимыми результатами.

**Architecture:** Статический каталог выбирает отдельные данные и модель до входа общего runtime в дерево Godot. Python/Blender используют проверяемые параметры каждой трассы вместо глобальных предположений о Сочи; режим гонки и хранилище остаются общими. Монца строится воспроизводимо из принятых открытых геоданных и собственного оформления.

**Tech Stack:** Godot 4.7.2 / GDScript; Blender 5.2.1 LTS / bpy; Python standard library / unittest; JSON, GLB и существующие пять экспортных профилей.

**Spec:** `docs/superpowers/specs/2026-11-29-monza-multitrack-design.md`, одобрено пользователем 2026-11-29.

## Global Constraints

- Монца: «актуальная конфигурация Формулы-1 сезона 2026»; официально «5793 м, 11 поворотов, направление по часовой стрелке».
- «На том же уровне игровой реконструкции, что нынешний Сочи»: натуральные метры, узнаваемое окружение, не лазерный скан и не обещание сантиметровой точности.
- «Отдельный экран трасс перед выбором гонщика»; Сочи сохраняется отдельной трассой.
- «Та же текущая машина и физика, автоматическая подводка за 75 м до контрольной линии при 120 км/ч, затем три круга и лучший круг как итог».
- `sochi-2021`, `monza-2026`, `ruleset_version = 1`; один `user://time_attack.json`, прежняя схема 1, резервирование и единственный писатель.
- «После нового запуска исходный выбор — Сочи»; выбор трассы хранится только в текущем запуске.
- Не менять `config/name`, путь пользовательских данных, идентификаторы пакетов или старые пути ассетов Сочи.
- Не растягивать исходную ось до официальной длины; измеренная и официальная длины различаются.
- Лицензии и хэши проверяются до использования источников; защищённые PDF/фото — только локальные референсы, не игровые ресурсы.
- Сохранить desktop, Android TV и touch; профили: `Android TV`, `Android`, `macOS`, `Windows Desktop`, `Linux`.
- Явное `export_filter="resources"`; не использовать `all_resources` или широкий экспорт геобазы.
- Сохранить ownership, резервирование и чужие ручные добавления; не устанавливать SDK и не публиковать сборки без отдельного разрешения.
- Цель производительности — 1920×1080, 60 FPS на MacBook Air M3; доказательство — реальная отрисовка, 60 с прогрева + 600 с замера, три камеры, не headless/fixed-fps.

## Review Focus

1. Поздний `finished` от прежнего runtime после смены трассы: не записать заезд повторно или под идентификатором новой трассы; тест задачи 8 `test_late_finish_keeps_original_track_and_is_ignored_after_leave`.
2. Неизвестный `track_id` в старом сохранении: сохранить запись и глобальную нумерацию, не смешать её с рекордом выбранной трассы; тест задачи 6 `test_unknown_track_history_survives_roundtrip`.
3. Отсутствующая/перепутанная модель или манифест Монцы, особенно в холодном экспорте: показать отказ, не запустить Сочи; тесты задач 5/9 `test_explicit_monza_failure_never_falls_back` и `test_missing_monza_export_resource_is_rejected`.
4. Back при открытой IME/подтверждении, повторные native/key-события и маленькая safe area: один переход, сохранённый черновик имени, доступный фокус; тест задачи 8 `test_track_navigation_preserves_back_layer_priority`.
5. Обновление геометрии/экспорта Монцы при присутствии Сочи и чужих объектов: сохранить чужие данные, очистить только нужный слой и не перегородить въезд/проезд под овалом; тесты задач 3/4 `test_cross_track_ownership_isolation` и `test_underpass_keeps_driving_clearance`.

---

## Организация выполнения

Это одна связанная функция: данные, генерация, runtime и меню имеют общие контракты, а не являются независимыми проектами. Задачи 1–4 готовят контент; 5–8 подключают его к игре; 9–10 подтверждают поставку и качество. Не объявлять промежуточный дорожный меш готовой Монцей.

Перед выполнением использовать `using-git-worktrees` и создать изолированную ветку от коммита с этим планом. Не переносить, не коммитить и не сбрасывать чужие изменения `godot/project.godot` и `blender/cars/ferrary_red.blend` в исходном рабочем каталоге. Проверить базовый `python3 tools/verify.py --all`; при отказе не исправлять постороннюю проблему молча.

Команды ниже выполняются из корня изолированного checkout. Примеры используют установленные macOS-приложения; на другой машине использовать существующие `GODOT`/`BLENDER`, не устанавливать инструменты автоматически.

Для команд с `--suite NAME` успех означает `SUITE NAME: PASSED (N checks)`, `N > 0`, итоговый `GODOT TESTS: PASSED` и код 0 без ошибок парсинга. Новую suite одновременно добавлять в `godot/tests/run_all.gd` и `tools/verify.py:REQUIRED_GODOT_SUITES`; не принимать неизвестную suite или ноль проверок за успешный red/green.

Документация сверена через Context7: [lifecycle Node](https://docs.godotengine.org/en/stable/classes/class_node.html), [экспорт ресурсов](https://docs.godotengine.org/en/stable/tutorials/export/exporting_projects.html), [Blender glTF exporter](https://docs.blender.org/api/current/bpy.ops.export_scene.html). Точные Godot 4.7.2 и Blender 5.2.1 в индексе отсутствуют, выданы текущие документы; поэтому совместимость окончательно проверяется установленными версиями. Существенное правило: parent `_enter_tree` идёт раньше child, но child `_ready` раньше parent `_ready`; конфигурация в родительском `_ready` уже опоздала.

## Карта файлов и ответственности

| Файлы | Ответственность |
|---|---|
| Новый `tools/track/circuits.py`; `tools/track/model.py`, `tools/fetch_sources.py` | Параметры идентичности и источников двух трасс, общая метрическая валидация |
| Новый `tools/prepare_monza.py`; `data/monza_2026/`, `data/raw/monza_2026/`, `data/queries/monza_2026.overpass` | Принятая геооснова, сборка упорядоченных путей и ориентиров |
| `tools/blender/scene_helpers.py`, `build_track.py`, `infrastructure.py`, `export_track.py`; `tools/export_contract.py` | Изолированная генерация дороги, инфраструктуры и парного GLB/манифеста |
| Новый `tools/blender/monza_environment.py`; `tools/blender/environment.py`, `materials.py` | Собственное окружение Монцы, параметризованная загрузка ориентиров, общие материалы |
| Новый `blender/monza_2026.blend`; `blender/textures/monza_2026/`; `godot/assets/track/monza_2026/` | Редактируемая и игровая поставки Монцы |
| Новый `godot/scripts/race_tracks.gd`; `track_loader.gd`, `time_attack_controller.gd` | Доверенный каталог, конфигурация до `_ready`, диагностика загрузки |
| `godot/scripts/race_store.gd`, `race_records.gd` | Явный контекст трассы без смены формата сохранения |
| `godot/scripts/race_menu.gd`, `race_tv_layout.gd`, `race_touch_menu_layout.gd` | Экран `TrackPage`, контекст и доступность на трёх типах управления |
| `godot/scripts/race_app.gd` | Навигация, неизменяемый контекст попытки и защита поздних сигналов |
| `godot/export_presets.cfg`, `tools/audit_android_apk.py`, `tools/android_payload_probe.gd` | Явная поставка обеих трасс и проверка фактического payload |
| `tools/benchmark.py`, `qa_evidence.py`; `godot/tools/benchmark_route.gd`, `capture_views.gd`, `smoke_time_attack.gd` | Выбираемая трасса в измерениях и доказательствах без доступа к сохранениям игрока |
| `tests/`, `tests/blender/`, `godot/tests/` | Изолированные тесты; точные новые файлы указаны в задачах |
| `docs/references/monza-2026-*.md`, `README.md`, `docs/building.md`, уведомления о лицензиях | Источники, ограничения, воспроизведение и честные результаты приёмки |

Существующие `.tscn` остаются общими; отдельную копию игрового мира Монцы не создавать. Для новых `.gd` сохранять созданные Godot `.uid` рядом со скриптами.

### Task 1: Проверяемые параметры двух трасс и источников

**Files:**
- Create: `tools/track/circuits.py`, `tests/test_circuit_specs.py`.
- Modify: `tools/track/model.py:96-163`, `tools/fetch_sources.py:37-92`, `tests/support.py`, `tests/test_track_data.py`, `tests/test_sources.py`.

**Interfaces:**
- Produces: неизменяемый `CircuitSpec` с `circuit_id`, `epoch` (дата), `official_length_m`, `turn_count`, `lon_bounds`, `lat_bounds`, `direction`, `owner`, `scene_name`, `asset_name`, `track_path`, `infrastructure_path`, `landmarks_path`, `sources_path`.
- Produces: `circuit_spec(circuit_id: str) -> CircuitSpec`, неизвестный ID даёт `ValueError`.
- Сочи: прежние значения, `2021-09-26`, 5848, 18, bounds `(39.942,39.975)/(43.398,43.417)`, owner `sochi_2021`, scene `SOCHI_2021`, старые пути.
- Монца: срез `2026-11-29`, 5793, 11, bounds `(9.26,9.31)/(45.60,45.65)`, owner `monza_2026`, scene `MONZA_2026`, `monza_2026.glb`, новые пути из спецификации.
- Preserve: `load_track(path) -> TrackData`, `validate_track(track) -> list[str]`.
- Extend: `audit_sources(catalog, root, *, circuit_id="sochi-2021") -> list[str]`; `fetch_snapshot(endpoint, query, cache_path, *, refresh=False, circuit_id="sochi-2021") -> dict`; CLI `--circuit`, `--catalog`.
- Test fixture: `tests.support.synthetic_track(circuit_id="sochi-2021") -> dict`; новая синтетическая Монца — явно тестовый прямоугольник 1600×1296,5 м, не поставляемая трасса.

- [ ] **Step 1: Написать `test_circuit_identity_is_not_weakened` и `test_sources_use_selected_epoch`, сохранив все старые отрицательные тесты.**
  ```python
  self.assertEqual((circuit_spec("monza-2026").official_length_m,
                    circuit_spec("monza-2026").turn_count), (5793, 11))
  self.assertEqual(circuit_spec("sochi-2021").epoch, "2021-09-26")
  self.assertEqual(validate_track(self.load_monza_fixture()), [])
  self.assertTrue(audit_sources(sochi_catalog, root, circuit_id="monza-2026"))
  ```
  Внутри тестового класса определить `load_monza_fixture()` через существующий temp-file шаблон `TrackTests.load`; также проверить чужой регион, неверные 11/18 поворотов, эпоху, направление и неизвестный ID.
- [ ] **Step 2: Запустить** `python3 -m unittest tests.test_circuit_specs tests.test_track_data tests.test_sources -v`; ожидать красный тест на отсутствующей новой поддержке, а не ошибку тестового fixture.
- [ ] **Step 3: Реализовать контракты выше.** Общие проверки конечности, замыкания, метра, положительных ширин, provenance и длины 5500–6200 м остаются; идентичность выбирается по доверенному `CircuitSpec`. Проверка запроса требует точного `[date:"<epoch>T00:00:00Z"]`; старый default сохраняется. Хэш, path-escape, symlink и лимит ответа 20 МБ не ослаблять.
- [ ] **Step 4: Повторить команду Step 2.** Ожидать все тесты `OK`; отдельно старый ложный короткий/современный Сочи остаётся отклонён.
- [ ] **Step 5: Commit** `refactor: parameterize circuit identity and source epochs`; добавить только перечисленные исходники и тесты.

### Task 2: Принятая геооснова и воспроизводимые данные Монцы

**Files:**
- Create: `tools/prepare_monza.py`, `tests/test_prepare_monza.py`, `tests/fixtures/monza_route_fragments.json`, `data/queries/monza_2026.overpass`.
- Create: `data/raw/monza_2026/osm-main.json`, `data/raw/monza_2026/osm-pit.json`, `data/raw/monza_2026/osm-environment.json`.
- Create: `data/monza_2026/track.json`, `data/monza_2026/reconstruction.json`, `data/monza_2026/infrastructure.json`, `data/monza_2026/landmarks.json`, `data/monza_2026/environment.json`, `data/monza_2026/sources.json`.
- Create: `docs/references/monza-2026-sources.md`, `docs/references/monza-2026-uncertainties.md`.
- Modify: `data/LICENSE.md`.

**Interfaces:**
- Consumes: `CircuitSpec`, `load_track`, `refine_centerline`, `to_enu`; существующий `tools.osm_history.fetch_osm_way_at(way_id, epoch, cache_dir)` как fallback.
- Produces: `ordered_route(raw: dict, way_sequence: list[dict], origin: tuple, *, closed: bool) -> list[tuple]`. Запись последовательности — `{"way_id": int, "reverse": bool}`; соединение только по общим принятым node ID, без угадывания ближайших концов.
- Produces: `prepare(root: Path = ROOT) -> dict` записывает `track.json` и `landmarks.json`, возвращает словарь трассы; CLI `python3 -m tools.prepare_monza` работает офлайн.
- `reconstruction.json` фиксирует начало ENU, последовательности путей, привязки поворотов, линий, ширин и source IDs. `environment.json` фиксирует лесные зоны, старый овал и проезд; `planting_seed=2026`. Неподтверждённые размеры имеют `confidence="estimated"`.

- [ ] **Step 1: Выполнить исследовательский gate источников.** Найти реальные OSM ID полного кольца, пит-пути и нужных объектов; получить way **и node** на `2026-11-29T00:00:00Z`. Сверить полный контур и линии с FIA PDF стр. 2–3, изменения T1/T4/T8 и асфальт у T5 — со свежими референсами. Записать ID, версии, хэши, права и снимки проверки в реестр. PDF уже локально изучен; адрес и хэш указаны в материалах обсуждения. При отсутствии пригодной основы остановить gate с конкретным пробелом; не заменять её выдуманным контуром.
- [ ] **Step 2: Написать `test_ordered_fragments_preserve_nodes`, `test_route_rejects_gap_or_stale_node`, `test_prepare_monza_is_offline_and_deterministic`, `test_start_and_control_annotations_follow_accepted_fia_markers`.** Fixture содержит явно маленькие фрагменты только для сборщика; проверка полного масштаба использует принятые данные.
  ```python
  self.assertEqual(ordered_route(raw, sequence, origin, closed=True)[0],
                   ordered_route(raw, sequence, origin, closed=True)[-1])
  with self.assertRaises(ValueError):
      ordered_route(raw_with_missing_join, sequence, origin, closed=True)
  self.assertEqual(first_bytes, second_bytes)
  self.assertEqual((prepared["circuit_id"], prepared["official_length_m"],
                    len(prepared["turns"])), ("monza-2026", 5793, 11))
  self.assertNotEqual(prepared["spawn"]["start_line_s_m"],
                      prepared["spawn"]["control_line_s_m"])
  ```
  Сеть во время двух `prepare` подменяется исключением; отдельно проверить сохранность всех исходных точек, открытый pit, привязку обоих маркеров к принятым станциям с FIA-референсом и независимый пересчёт длины без масштабирования. Свободные 75 м подводки подтверждаются также физическим тестом задачи 10, не одной декларацией в JSON.
- [ ] **Step 3: Запустить** `python3 -m unittest tests.test_prepare_monza -v`; ожидать FAIL на отсутствующей подготовке.
- [ ] **Step 4: Реализовать подготовку.** Использовать ограниченную интерполяцию существующего инструмента, сохранить исходные узлы, отдельно аннотировать старт и контроль. Подготовить интервалы поребриков/вылетов/стен и footprint ориентиров с provenance. Дата скачивания не заменяет дату среза; ориентацию и смысл флагов `reverse` проверить до интерполяции.
- [ ] **Step 5: Повторить тесты и выполнить** `python3 -m tools.prepare_monza`, `python3 -m tools.track.model --validate data/monza_2026/track.json`, `python3 -m tools.fetch_sources --audit-only --circuit monza-2026 --catalog data/monza_2026/sources.json`. Ожидать `OK`, `validation: "OK"`, `SOURCES: OK` и одинаковые выходные байты повторной подготовки.
- [ ] **Step 6: Commit** `feat: add licensed Monza 2026 reconstruction data`; включить только принятые ODbL-данные, подготовщик, тесты и документы, без закрытых референсов.

### Task 3: Изолированные Blender-слои, дорога, инфраструктура и экспорт

**Files:**
- Modify: `tools/blender/scene_helpers.py:7-84`, `tools/blender/build_track.py:56-101`, `tools/blender/infrastructure.py`, `tools/blender/environment.py:41-55`, `tools/blender/export_track.py:25-143`, `tools/export_contract.py:28-46`.
- Create: `tests/blender/test_multitrack_assets.py`.
- Modify: `tests/test_export_contract.py`, `tests/test_export_preservation.py`, `data/monza_2026/infrastructure.json`.
- Create: `blender/monza_2026.blend`, `godot/assets/track/monza_2026/monza_2026.glb`, `godot/assets/track/monza_2026/track_manifest.json`.

**Interfaces:**
- Consumes: принятые данные задачи 2 и `CircuitSpec`.
- Produces: `scene_owner(scene) -> str`, допускающий только owners каталога; `tag(obj, part, owner=OWNER)`, где `OWNER` по-прежнему `sochi_2021`. `mesh_object` берёт owner сцены; `replace_generated` и `save_owned_scene` работают в той же области.
- Produces: `owned_material(scene, name: str, color: tuple, roughness: float = 0.8, metallic: float = 0.0) -> bpy.types.Material` для новых материалов Монцы: поиск по owner/logical name, без присвоения чужого материала по одному совпавшему имени. Legacy-ветка материалов Сочи сохраняет свои имена и поведение.
- Preserve: `build_road(scene, track)`, `build_infrastructure(scene, track, config)`, `export_track(scene, track, landmarks, sources, output_dir) -> dict`.
- Extend: `load_landmarks(path, *, circuit_id="sochi-2021") -> list[Landmark]`; `_guard_output(output, *, asset_name="sochi_2021.glb", owner=OWNER)`.
- Extend: `InfrastructureSpan.surface: str = "legacy"` со значениями `legacy/asphalt/gravel/grass`; старый вид Сочи по умолчанию не меняется. Параметры новой CLI: `--infrastructure`, `--landmarks`, `--sources`; defaults берутся из выбранного `CircuitSpec`.
- `build_manifest(track, landmarks, sources)` сохраняет схему 1, назначает owner по трассе и не включает хэши чужого реестра.

- [ ] **Step 1: Написать `test_cross_track_ownership_isolation`, `test_monza_export_identity_and_foreign_output_guard`, `test_monza_pit_is_open_and_not_blocked`.**
  ```python
  self.assertEqual(manifest["generator_owner"], "monza_2026")
  self.assertEqual(manifest["circuit_id"], "monza-2026")
  self.assertTrue(output.joinpath("monza_2026.glb").is_file())
  self.assertEqual(foreign_object.as_pointer(), original_pointer)
  self.assertEqual(sochi_file.read_bytes(), sochi_bytes_before)
  self.assertEqual(foreign_material_state, material_state_before)
  ```
  Создать две owned-сцены, чужой shared-объект и чужие коллекцию/материал с конфликтующими именами; повторить замену одного слоя Монцы. Проверить отказ symlink/чужого output, backup собственного output, отсутствие final-to-first pit face и непрерывность дорожных коллизий. Поиск коллекции также учитывает owner: чужая коллекция с `logical_name="TRACK_VISUAL"` не присваивается генератору.
- [ ] **Step 2: Запустить** `"/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern "test_multitrack_*.py"` и `python3 -m unittest tests.test_export_contract -v`; ожидать красные проверки новых owners/выходов.
- [ ] **Step 3: Обобщить только перечисленные контракты.** Имена scene/asset берутся из `CircuitSpec`, не из произвольного output. Ветка Монцы в дороге/инфраструктуре использует `owned_material`; добавить материалы вылетов без изменения коэффициентов физики машины, T5 использует `surface="asphalt"`. Во всех shader-операциях искать узлы по типу, enum получать из RNA; настройки и выделение Blender восстанавливать.
- [ ] **Step 4: Повторить тесты Step 2 и весь Blender runner без `--pattern`.** Ожидать положительное число `BLENDER TESTS: PASSED`, сохранность старых тестов и исходников Сочи.
- [ ] **Step 5: Собрать owned-дорогу в отдельном процессе.**
  ```sh
  "/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/build_track.py -- --track data/monza_2026/track.json --output blender/monza_2026.blend --update road
  ```
- [ ] **Step 6: Добавить инфраструктуру к загруженному owned-исходнику.**
  ```sh
  "/Applications/Blender.app/Contents/MacOS/Blender" --background blender/monza_2026.blend --python-exit-code 1 --python tools/blender/build_track.py -- --track data/monza_2026/track.json --output blender/monza_2026.blend --update infrastructure --infrastructure data/monza_2026/infrastructure.json
  ```
- [ ] **Step 7: Экспортировать дорожную поставку.**
  ```sh
  "/Applications/Blender.app/Contents/MacOS/Blender" --background blender/monza_2026.blend --python-exit-code 1 --python tools/blender/export_track.py -- --track data/monza_2026/track.json --landmarks data/monza_2026/landmarks.json --sources data/monza_2026/sources.json --output-dir godot/assets/track/monza_2026
  ```
- [ ] **Step 8: Проверить импорт** `"/Applications/Godot.app/Contents/MacOS/Godot" --headless --path godot --import`; ожидать код 0 без import/engine errors. Background-процессы выше не трогают открытую пользовательскую Blender-сцену.
- [ ] **Step 9: Commit** `feat: build and export owned Monza road and pit geometry`; это ещё не окончательная визуальная приёмка трассы.

### Task 4: Собственное окружение и окончательная игровая модель Монцы

**Files:**
- Create: `tools/blender/monza_environment.py`, `tests/blender/test_monza_environment.py`, `blender/textures/monza_2026/`, `data/monza_2026/runtime_assets.json`.
- Modify: `tools/blender/build_track.py`, `tools/blender/materials.py`, `data/monza_2026/environment.json`, `data/monza_2026/landmarks.json`, `data/monza_2026/sources.json`.
- Modify: `blender/monza_2026.blend`, `godot/assets/track/monza_2026/` generated owned outputs.
- Modify: `docs/references/monza-2026-sources.md`, `docs/references/monza-2026-uncertainties.md`, `THIRD_PARTY_NOTICES.md`, `godot/assets/legal/third_party_notices.txt`.

**Interfaces:**
- Consumes: `Landmark`, `TrackData`, генерация/ownership задачи 3.
- Produces: `build_monza_environment(scene, track, landmarks, layout: dict) -> list[bpy.types.Object]`; диспетчер `--update environment` выбирает его для `monza-2026`, старую ветку Сочи не заменяет.
- Produces: стабильные scene metadata `landmark_id`: `monza_pit_building`, `monza_main_grandstand`, `monza_old_oval_north`, `monza_old_oval_south`, `monza_underpass`; лес и материалы имеют source IDs и фиксированную случайность.
- Produces: `runtime_assets.json` — `{"schema_version":1,"circuit_id":"monza-2026","files":[...]}` с конечным списком **реально экспортированных** `res://assets/track/monza_2026/` GLB/PNG. Это проверенный build inventory для тестов/задачи 9, не основание разрешать произвольный payload.

- [ ] **Step 1: Написать `test_monza_landmarks_and_planting_are_reproducible`, `test_underpass_keeps_driving_clearance`, `test_monza_materials_are_exportable_and_attributed`.**
  ```python
  self.assertTrue(required_landmark_ids <= actual_landmark_ids)
  self.assertEqual(first_planting_positions, second_planting_positions)
  self.assertFalse(driving_corridor_intersects_bridge_or_tree)
  self.assertTrue(all(p.startswith("res://assets/track/monza_2026/")
                      for p in inventory["files"]))
  ```
  В fixture задать оценочный свободный габарит проезда 4 м; проверить фактическую геометрию в коридоре машины, а не только наличие свойства. Лес не пересекает дорожные/пит-сечения; Олимпийские ориентиры Сочи отсутствуют.
- [ ] **Step 2: Запустить** Blender runner с `--pattern "test_monza_*.py"`; ожидать FAIL на отсутствующем окружении.
- [ ] **Step 3: Реализовать окружение и материалы.** Моделировать собственные оболочки боксов/трибун, видимые части овала и лесопарк; новые материалы/текстуры не содержат логотипов и используют изолированный owner задачи 3. Разбивать лес на видимые участки с повторным использованием мешей, не на один гигантский меш без отсечения. Все не измеренные размеры записать как оценки.
- [ ] **Step 4: Пересобрать environment и экспорт, затем повторить тесты и импорт.** Убедиться, что текстуры упакованы/относительны, GLB содержит нужные custom properties и не зависит от внешних абсолютных путей. Зафиксировать конечный inventory экспортированных sidecar-текстур.
- [ ] **Step 5: Выполнить первичную визуальную сверку по секторам и обновить источники/уведомления.** Не выдавать эту сверку за финальный трёхкруговый тест или GPU-замер; сохранить известные упрощения для задачи 10.
- [ ] **Step 6: Commit** `feat: add recognizable Monza park and circuit landmarks`.

### Task 5: Каталог и конфигурация общего runtime до `_ready`

**Files:**
- Create: `godot/scripts/race_tracks.gd`, `godot/tests/test_track_loading.gd`.
- Modify: `godot/scripts/track_loader.gd`, `godot/scripts/time_attack_controller.gd`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- Produces: `RaceTracks.DEFAULT_ID = "sochi-2021"`; `RaceTracks.all() -> Array[Dictionary]`, `RaceTracks.get_track(track_id: String) -> Dictionary`. Запись содержит `id`, `name`, `country`, `year`, `official_length_m`, `turn_count`, `scene_path`, `manifest_path`; функции возвращают копии, неизвестный ID — `{}`.
- Produces: `TrackLoader.configure_track(track_id: String) -> Dictionary` только до входа в дерево; `get_track_id() -> String`, `get_load_error() -> String`; существующие `get_manifest()` и `instantiate_track()` сохраняются.
- Test seams: `_read_manifest(path: String) -> Dictionary`, `_load_scene(path: String) -> PackedScene`, переопределяемые в test subclass для отказа без произвольного runtime-пути.
- Produces: `TimeAttackController.configure_track(track_id: String) -> Dictionary` до `add_child`, передающий конфигурацию `World/TrackRoot`. `snapshot()` и payload `finished` дополняются `track_id`; `start(driver_id)` остаётся прежним.
- Register suite: `track_loading`.

- [ ] **Step 1: Написать `test_tracks_match_metric_manifests`, `test_configure_before_tree_avoids_default_sochi_instance`, `test_explicit_monza_failure_never_falls_back`.**
  ```gdscript
  t.expect(Tracks.get_track("monza-2026").turn_count == 11, "Monza metadata")
  t.expect(runtime.configure_track("monza-2026").ok, "configure detached runtime")
  tree.root.add_child(runtime)
  t.expect(runtime.snapshot().track_id == "monza-2026", "selected track")
  t.expect(loader.get_manifest().circuit_id == "monza-2026", "matching manifest")
  ```
  Fixture неисправного loader возвращает чужой manifest или `null` PackedScene; `start` должен отказать, `_track` не должен быть Сочи. Проверить unknown ID, повторный getter и возврат копии каталога.
- [ ] **Step 2: Зарегистрировать suite и запустить** `"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite track_loading`; ожидать FAIL новой поддержки.
- [ ] **Step 3: Реализовать интерфейсы.** В `configure_track` настроить уже существующий child до добавления runtime в дерево. JSON читать через `FileAccess`; импортированный GLB проверять/загружать через `ResourceLoader`/`load`, не `FileAccess.file_exists` для исходного GLB. Контролируемый отказ отдаётся через `error`, без молчаливого fallback и без ожидаемого `push_error`, который скрывал бы настоящие ошибки в тестовом журнале.
- [ ] **Step 4: Повторить suite и выполнить `import`, `race_route`, `race_drive`.** Прямой `main.tscn` без явного выбора по-прежнему загружает Сочи; не менять `.tscn` на отдельный мир Монцы.
- [ ] **Step 5: Commit** `feat: configure shared race runtime from trusted track catalog`.

### Task 6: Раздельные результаты без миграции пользовательских данных

**Files:**
- Modify: `godot/scripts/race_store.gd:89-161`, `godot/scripts/race_records.gd:109-150`.
- Modify: `godot/tests/test_race_records.gd`, `godot/tests/test_race_store.gd`, `godot/tests/fixtures/race_fixtures.gd`.

**Interfaces:**
- Extend: `RaceStore.list_profiles(track_id: String = TRACK_ID) -> Array[Dictionary]`.
- Extend: `RaceStore.history(driver_id: String, track_id: String = TRACK_ID) -> Array[Dictionary]`.
- Extend: `RaceStore.make_run(driver_id: String, lap_times_ms: Array[int], track_id: String = TRACK_ID) -> Dictionary`.
- `TRACK_ID` остаётся legacy default `sochi-2021`; новый `make_run` принимает только ID каталога. Чтение старых записей с неизвестным ID не ограничивается каталогом.
- `RaceRecords.list_profiles` считает `run_count` по выбранным track/ruleset, а `profile_run_number` при создании остаётся общей последовательностью гонщика.
- Preserve: `save_run(run)`, `comparison(run)`, `schema_version=1`, атомарный IO и writer lease.

- [ ] **Step 1: Добавить `test_alternating_tracks_keep_independent_records_and_global_numbers` и `test_unknown_track_history_survives_roundtrip`.**
  ```gdscript
  t.expect(store.make_run(owner, sochi_times, "sochi-2021").run.track_id == "sochi-2021", "legacy track")
  t.expect(store.make_run(owner, monza_times, "monza-2026").run.track_id == "monza-2026", "new track")
  t.expect(store.history(owner, "monza-2026").size() == 1, "separate history")
  t.expect(reopened.snapshot().schema_version == 1, "no migration")
  t.expect(reopened.snapshot().runs == acknowledged_runs, "unknown records retained")
  ```
  Перед каждым следующим `make_run` сохранять предыдущий заезд. Проверить номера `[1,2,3]` при чередовании трасс, историю с пропуском номера, разный best/previous, нулевой рекорд новой трассы, duplicate ID, отказ записи и повтор после `.bak` recovery. Неизвестную запись добавить в валидный fixture с правильной глобальной нумерацией.
- [ ] **Step 2: Запустить suites** `race_records` и `race_store` существующей Godot-командой; ожидать FAIL отсутствующего параметра или смешанного счётчика.
- [ ] **Step 3: Реализовать optional-параметры и фильтрацию.** Не хранить выбранную трассу в самом store и не создавать второй writer. Переданный при создании `run.track_id` остаётся неизменным на retry; старые вызовы без параметра работают.
- [ ] **Step 4: Повторить обе suites.** Проверить, что реальные IO-тесты используют только свои изолированные каталоги и не обращаются к сохранению игрока.
- [ ] **Step 5: Commit** `feat: scope records by circuit without migrating saves`.

### Task 7: Отдельный экран трасс и раскладки desktop/TV/touch

**Files:**
- Modify: `godot/scripts/race_menu.gd`, `godot/scripts/race_tv_layout.gd`, `godot/scripts/race_touch_menu_layout.gd`.
- Create: `godot/tests/test_track_menu.gd`.
- Modify: `godot/tests/test_race_menu.gd`, `godot/tests/test_tv_menu.gd`, `godot/tests/test_touch_menu.gd`, `godot/tests/run_all.gd`, `tools/verify.py`.

**Interfaces:**
- Produces: `RaceMenu.show_tracks(tracks: Array[Dictionary], selected_id: String, error: String = "") -> void`; `set_track_context(track: Dictionary) -> void`.
- New signals: `track_selected(track_id: String)`, `track_continue_requested()`, `track_picker_requested()`.
- `TrackPage` children: `Title`, `Subtitle`, `TrackList/Rows`, `NextButton`, `ErrorLabel`, `ErrorDetailsButton`, `CreditsButton`, `QuitButton`; touch-обёртка создаётся существующим `_page`/`get_control`.
- Строки трасс — кнопки с metadata `track_id`; видны страна, год, длина, повороты и явная отметка выбора.
- `ProfilePage`, `ResultPage`, `HistoryPage`: новый `TrackLabel`; `ProfilePage`, `ResultPage`, `PausePage`: новый `TracksButton`. Существующие публичные `show_profiles/show_result/show_history` остаются совместимыми.
- Register suite: `track_menu`.

- [ ] **Step 1: Написать `test_track_page_signals_context_and_selection` и `test_track_page_is_reachable_in_all_layouts`.**
  ```gdscript
  menu.show_tracks(Tracks.all(), "monza-2026")
  t.expect(menu.get_node("TrackPage").visible, "separate track page")
  t.expect(menu.get_control("TrackPage/TrackList/Rows").get_child_count() == 2, "two circuits")
  t.expect(chosen_ids == ["monza-2026"] and continue_count[0] == 1, "distinct actions")
  t.expect(menu.get_control("ProfilePage/TrackLabel").text.contains("Монца"), "context label")
  ```
  В fixture подключить сигналы к массиву/счётчику, выбрать строку настоящим вводом и нажать Next. Проверить видимый фокус/выбор без зависимости только от цвета, 1280×720/1920×1080 и touch-safe-area с вырезом; все новые кнопки достижимы, длинная ошибка раскрывается полностью.
- [ ] **Step 2: Зарегистрировать suite и запустить** `track_menu`; ожидать FAIL отсутствующего экрана/сигналов.
- [ ] **Step 3: Добавить view и платформенные раскладки.** Сохранить тёмную палитру и мятный акцент макета Б; нейтральный `Race: Time Attack` только в заголовке меню, не в `project.godot`. Дополнить TV focus graph и touch scroll-списки всех изменённых страниц, не допуская выхода новых action-кнопок за panel.
- [ ] **Step 4: Выполнить suites** `track_menu`, `race_menu`, `tv_menu`, `touch_menu`, `tv_keyboard`; ожидать все PASS с прежними проверками контраста/IME/прокрутки.
- [ ] **Step 5: Commit** `feat: add accessible standalone circuit selection page`.

### Task 8: Навигация приложения и неизменяемый контекст попытки

**Files:**
- Modify: `godot/scripts/race_app.gd`.
- Create: `godot/tests/test_track_app.gd`.
- Modify: `godot/tests/test_race_app.gd`, `godot/tests/test_tv_app.gd`, `godot/tests/test_touch_app.gd`, `godot/tests/test_tv_keyboard.gd`, `godot/tests/test_race_flow.gd`, `godot/tests/run_all.gd`, `tools/verify.py`.
- Modify: `godot/tools/smoke_time_attack.gd`.

**Interfaces:**
- Produces: `RaceApp.select_track(track_id: String) -> Dictionary` и `continue_to_profiles() -> Dictionary`, только из загруженного состояния `tracks`.
- Extend: `get_state()` полями `selected_track_id`, `active_track_id`; существующие ключи сохраняются. `request_leave(action)` допускает `"tracks"`.
- Runtime factory остаётся `Callable() -> Node`; возвращённый runtime обязан иметь `configure_track(track_id) -> Dictionary` задачи 5. `StubRuntime` в `test_race_app.gd` получает тот же метод и `track_id` в snapshot/finished.
- Производимый контекст: `_selected_track_id` с default Сочи; `_active_track_id`, `_active_driver` и монотонный `_run_token` фиксируются на старте. Callback завершения — `_on_finished(result: Dictionary, run_token: int) -> void`, токен привязывается при connect; stale state callbacks фильтруются аналогично.
- Register suite: `track_app`.
- Smoke CLI: новый `--track` с default Сочи, сохранён обязательный абсолютный `--save-path` в отдельном каталоге.

- [ ] **Step 1: Написать `test_track_profile_race_results_navigation`, `test_late_finish_keeps_original_track_and_is_ignored_after_leave`, `test_track_navigation_preserves_back_layer_priority`.**
  ```gdscript
  t.expect(app.get_state().screen == "tracks", "startup chooses track")
  t.expect(app.select_track("monza-2026").ok and app.continue_to_profiles().ok, "Monza context")
  t.expect(app.start_race().ok and app.get_state().active_track_id == "monza-2026", "immutable active track")
  t.expect(store.snapshot().runs.size() == acknowledged_count, "late finish ignored")
  t.expect(store.snapshot().last_profile_id == original_driver, "track switch keeps driver")
  ```
  Проверить restart той же трассы, смену гонщика/трассы, отказ и принятие потери активной/несохранённой попытки, успешный retry старого результата с исходным ID, неизвестный ID, отказ runtime configure/start без записи. Native/key Back закрывает IME, dialog, history, profiles, tracks по одному уровню; последняя команда вызывает подтверждение выхода.
- [ ] **Step 2: Зарегистрировать suite и запустить** `track_app`; ожидать FAIL начального экрана/новых переходов.
- [ ] **Step 3: Реализовать переходы и callbacks.** `store.open()` предшествует экрану трасс; load recovery после успеха тоже ведёт к трассам. `start_race` конфигурирует detached runtime до `add_child`, берёт best/историю по выбранному ID и передаёт активный ID в `make_run`. Перед новым runtime освободить старый; токен меняется при отмене, дубликат finished не создаёт новый run. Не записывать выбор трассы на диск.
- [ ] **Step 4: Обновить вход существующих тестов и smoke через новый экран.** В общих fixtures явно вызвать `continue_to_profiles()` там, где проверяется прежний экран имён; отдельные проверки initial/recovery теперь ожидают `tracks`. Не удалять проверки Back-дедупликации, паузы или защиты данных ради новой навигации. Smoke-история использует выбранный ID, не жёсткое `sochi-2021`.
- [ ] **Step 5: Запустить suites** `track_app`, `race_app`, `tv_app`, `touch_app`, `tv_keyboard`, затем все быстрые menu/input/session suites через общий runner. Ожидать PASS; новый экземпляр приложения без сохранения настроек вновь выбирает Сочи.
- [ ] **Step 6: Commit** `feat: connect circuit navigation and immutable race context`.

### Task 9: Обе трассы в пяти экспортных профилях и строгом payload-аудите

**Files:**
- Modify: `godot/export_presets.cfg`, `tools/audit_android_apk.py`, `tools/android_payload_probe.gd`.
- Modify: `tests/test_android_tv_export.py`, `tests/test_multiplatform_export.py`, `tests/test_android_apk_audit.py`, `docs/building.md`.

**Interfaces:**
- Consumes: `RaceTracks`, новый runtime-код и **принятый конечный** `data/monza_2026/runtime_assets.json` задачи 4.
- Preserve: `payload_entry_errors(names: list[str]) -> list[str]`, `_approved_payload_entry(path)`, существующие CLI `audit` и платформенные параметры.
- Produces: одинаковый explicit resource closure всех пяти профилей: прежний набор + `res://scripts/race_tracks.gd` + GLB Монцы; exact `include_filter` дополнен `assets/track/monza_2026/track_manifest.json`.
- RUNTIME_ASSETS и RUNTIME_SCRIPTS расширяются конечными проверенными именами Монцы/каталога, а не wildcard на каталог.

- [ ] **Step 1: Добавить `test_missing_monza_export_resource_is_rejected`, `test_export_closure_contains_both_tracks`, `test_monza_payload_does_not_allow_unlisted_media`.**
  ```python
  self.assertTrue(required_monza_resources <= set(preset["export_files"]))
  self.assertIn("assets/track/monza_2026/track_manifest.json", includes)
  self.assertTrue(payload_entry_errors(payload_without_monza_scene))
  self.assertFalse(_approved_payload_entry("assets/track/monza_2026/private-reference.png"))
  ```
  `required_monza_resources` состоит из каталога и GLB с точными путями выше; мутации отдельно удаляют GLB, импортированный remap, manifest и каталог. Проверить прежние запрещённые ресурсы, разрешения, TV/touch features и отсутствие `all_resources`.
- [ ] **Step 2: Запустить** `python3 -m unittest tests.test_android_tv_export tests.test_multiplatform_export tests.test_android_apk_audit -v`; ожидать FAIL старого однострочного closure.
- [ ] **Step 3: Обновить presets и аудит.** Конечные PNG-имена взять из проверенного inventory задачи 4 и явно закрепить в allowlist. Cold probe загружает обе PackedScene и читает оба манифеста из извлечённого **этого** payload, без обращения к редакторскому проекту или свежему PCK.
- [ ] **Step 4: Повторить Step 2.** Существующая SDK-free проверка `--export-pack` проходит для всех пяти presets; удалённая зависимость даёт отказ холодного probe. Реальный APK-аудит запускать только при уже доступных нужных инструментах; иначе явно зафиксировать отсутствие, не скачивать SDK.
- [ ] **Step 5: Обновить команды воспроизведения в `docs/building.md`.** Указать точные новые ресурсы и различие SDK-free payload-проверки и реального платформенного запуска.
- [ ] **Step 6: Commit** `build: include both circuits in strict multiplatform exports`; секреты и готовые бинарники не коммитить.

### Task 10: Полный физический маршрут, графическая приёмка и актуальные замеры

**Files:**
- Modify: `godot/tests/test_race_flow.gd`, `godot/tests/qa_lap.gd`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.
- Create: `godot/tests/test_multitrack_routes.gd`.
- Modify: `tools/benchmark.py`, `tools/qa_evidence.py`, `tests/test_benchmark.py`, `tests/test_evidence.py`.
- Modify: `godot/tools/benchmark_route.gd`, `godot/tools/capture_views.gd`.
- Create: `docs/references/monza-2026-acceptance.md`, `docs/references/monza-2026-performance.md`, `docs/references/monza-2026-route-evidence.json`, `docs/references/monza-2026-performance.json`, `docs/references/sochi-mclaren-performance.json`.
- Modify: `README.md`, `docs/references/platforms.md`, `docs/references/monza-2026-uncertainties.md`.

**Interfaces:**
- Consumes: полный выбранный runtime, `RaceStore`, `Driver.run_lap/run_pit`.
- Extend: `Driver.run_lap/run_pit` сохраняют сигнатуры и возвращают `track_id` из манифеста в отчёте; старые условия проезда не ослабляются.
- `race_flow` выполняет существующий Сочи desktop/TV и новый Монца desktop; ожидание дистанции — `3 * manifest.measured_length_m`, не константа Сочи.
- Register suite: `multitrack_routes`, проверяющая pit, контрольную линию, разрешённое восстановление и проезд под овалом.
- Benchmark CLI: `--track {sochi-2021,monza-2026}`, default Сочи; `report_errors(report, *, expected_track_id="sochi-2021") -> list[str]`. Legacy-отчёт без track ID допустим только как Сочи; новый Монца-отчёт обязан совпадать с ожидаемым ID и owner.
- Evidence: `extract(log_text, *, track_id="sochi-2021") -> dict`; `build(log_text, glb, manifest) -> dict` выводит ID из проверенного манифеста и выбирает main/pit **одной** трассы. Старый лог без ID поддерживается только для Сочи.
- Capture CLI: `--track` и абсолютный `--output-dir`; benchmark/capture настраивают `TrackRoot` до добавления `main.tscn` в дерево, не открывают пользовательское хранилище.

- [ ] **Step 1: Написать `test_three_real_laps_keep_track_and_owner`, `test_pit_control_line_and_underpass_route`, `test_benchmark_and_evidence_cannot_mix_tracks`.**
  ```gdscript
  t.expect(final.completed and final.lap_times_ms.size() == 3, "three measured laps")
  t.expect(absf(audit.distance_m - 3.0 * manifest.measured_length_m)
      < 0.03 * 3.0 * manifest.measured_length_m, "independent body distance")
  t.expect(not audit.discontinuous and car.get_reset_count() == resets_before, "no hidden teleport")
  t.expect(reopened.history(owner, track_id)[0].lap_times_ms == final.lap_times_ms, "actual persisted times")
  ```
  Python-проверки передают смешанные main/pit logs и Монца-report с Sochi owner: ожидается `ValueError`/непустые errors. Тест короткого benchmark не получает `full_protocol_passed=true`. Отдельный route-тест контролирует отсутствие непрошенного rescue, pit-пересечение и физический габарит под сооружением.
- [ ] **Step 2: Зарегистрировать suite, запустить** `python3 -m unittest tests.test_benchmark tests.test_evidence -v`, затем `multitrack_routes` и `race_flow`; ожидать FAIL новой изоляции/проверок, не пропуск физического проезда через fixture finished.
- [ ] **Step 3: Параметризовать инструменты и физические проверки.** Использовать тот же TestVehicle и честные controls. Если QA-водителю нужна настройка под шиканы, изменить его стратегию в пределах существующей физики, не добавлять teleport/помощь в зачётный проезд. Benchmark пишет хэши выбранных GLB/манифеста **и текущей машины**, сохраняет диагностику timeout/can_draw=false и чужие отчёты не перезаписывает.
- [ ] **Step 4: Повторить tests Step 2 и полный** `python3 tools/verify.py --all`. Ограниченный timeout Godot при необходимости поднять с 600 до 900 wall seconds из-за добавленных маршрутов; тест `test_verification` проверяет положительные required suites и отказ на пропусках. Ожидать `VERIFICATION: PASSED` без engine errors, нулевых suites и скрытых skips.
- [ ] **Step 5: Снять графическую приёмку.** В реальной отрисовке просмотреть всё кольцо тремя камерами; сохранить представительные кадры всех секторов, pit, шикан и проезда. Сверить с FIA и свежими референсами, отдельно перечислить упрощения покрытия/поребриков/лесопарка/ориентиров. Проверить экран трасс, profile/history/result и смену трасс с настоящим вводом; smoke использует только новый абсолютный тестовый save-path.
- [ ] **Step 6: Измерить Сочи и Монцу последовательно на текущем кузове.**
  ```sh
  python3 -m tools.benchmark --track sochi-2021 --seconds 600 --warmup 60 --report "$PWD/docs/references/sochi-mclaren-performance.json"
  python3 -m tools.benchmark --track monza-2026 --seconds 600 --warmup 60 --report "$PWD/docs/references/monza-2026-performance.json"
  ```
  Ожидать `full_protocol_passed: true` для действительного протокола, отдельно оценить фактические median/p95/stalls/RSS против цели 60 FPS. Не запускать другие тяжёлые задачи одновременно. Недоступная графика/устройство означает незавершённую соответствующую приёмку, не успешный результат; не публиковать старые цифры как новые.
- [ ] **Step 7: Обновить документацию.** Записать хэши, версии, фактические результаты и недоступные платформы; не писать «нативно проверено» по одному наличию export preset.
- [ ] **Step 8: Выполнить свежую итоговую проверку.** Повторить `python3 tools/verify.py --all` после последних изменений и проверить diff всей ветки; отчёты привязаны к текущим хэшам. Способ независимого итогового обзора определяется выбранным пользователем методом исполнения.
- [ ] **Step 9: Commit** `test: verify complete Monza driving and rendered performance`.

## Самопроверка плана

- [x] Покрытие: геометрия/источники — 1–2; ownership/контент — 3–4; общий loader — 5; сохранения — 6; макет Б и платформенные layouts — 7; переходы/результаты — 8; поставка — 9; физика, визуальная приёмка, производительность — 10.
- [x] Все пять Review Focus привязаны к конкретным отрицательным тестам.
- [x] Контракты соседних задач согласованы: `configure_track`, `get_track`, явный аргумент store, `track_id` в payload, отдельные selected/active IDs.
- [x] Старые вызовы store/инструментов имеют default Сочи; неизвестный явный выбор не использует default; legacy source guards сохранены.
- [x] Новые suites перечислены и в Godot, и в verification runner; проверка не сводится к exit code.
- [x] Исследование источников — настоящий gate, а не обещание уже принятых OSM ID; недоступная графическая приёмка остаётся незавершённой.
- [x] Исправлены найденные при самопроверке разрывы: конфликт имён Blender-материалов/коллекций, явный тест двух FIA-линий и пометка об отсутствии точных версий в индексе документации.
- [x] План не содержит реализации и не требует от пользователя инженерных микрорешений; каждое изменение заканчивается проверяемым deliverable и отдельным коммитом.

## Передача исполнения

Рекомендуемый для этого плана вариант — **Native**: задачи связаны общими данными, ownership и lifecycle, поэтому один исполнитель в этом сеансе уменьшает потери контекста и стоимость. После выполнения — один независимый обзор всей ветки. Более строгий вариант — **Subagent-driven**, с новым исполнителем и рецензентом для каждой задачи.

До реализации пользователь должен просмотреть план и выбрать способ исполнения. Одобрение проекта решения не заменяет этот выбор.
