# Mercedes W14 Test Car Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (Native chosen). Steps use checkbox (`- [x]`) syntax.

**Goal:** Заменить визуальную модель проверочной машины на очищенный от логотипов Mercedes W14, сохранив текущую физику, коллайдер и камеры; передние колёса должны поворачиваться, все колёса — вращаться.

**Architecture:** Исходный скачанный GLB проходит Blender-подготовку: удаление брендовых плоскостей/материалов, ориентация, масштаб 4,6 м, посадка на Z=0, создание иерархии `WheelFL/FR/RL/RR` + spin-узлов и `DriverEye`, экспорт чистого GLB и `.blend`. В Godot W14 становится дочерним `Visual` текущего `TestVehicle`; `CharacterBody3D`, коллайдер и управление не меняются. `CameraRig` берёт позицию кокпита из `DriverEye`.

**Tech Stack:** Blender 5.2.1, Godot 4.7.2 Mobile/GDScript, glTF 2.0, существующая тестовая инфраструктура.

**Spec:** `docs/superpowers/specs/2026-11-06-mercedes-w14-test-car-design.md`

## Global Constraints

- Текущий `TestVehicle` остаётся носителем физики; коллайдер/динамика/QA-круг не переделываются.
- W14 — визуальная тестовая модель 2023 года, не историческая машина 2021 и не симулятор F1.
- Все логотипы и брендовые плоскости удаляются из поставляемого варианта; исходный скачанный файл с логотипами не входит в Git.
- CC BY 4.0: сохранить автора `3dblender_1`, ссылку на модель и лицензию, отметить изменения (масштаб, ориентация, удаление логотипов, pivots).
- Модель масштабируется до длины **4,6 м**, ставится на Z=0, ориентируется передом в `-Z` Godot.
- Один метр = одна игровая единица; не менять масштаб трассы.
- Не уменьшать разрешение и не менять renderer без отдельного решения.
- Рабочая ветка `final-delivery`; коммиты после зелёных проверок.

## Review Focus

- Колёса могут быть отдельными мешами, но без правильных pivots — проверить, что поворот передних и вращение всех колёс реально видны.
- После масштабирования/ориентации кузов может висеть над землёй, проваливаться в коллайдер или смотреть назад.
- `DriverEye` может оказаться вне кокпита или внутри кузова — проверить камерой и реальным рендером.
- Логотипы могут остаться в текстурах/материалах/именах дочерних узлов, даже если плоскости удалены.
- 232k треугольников и десятки материалов могут ухудшить Mobile FPS; проверить, не скрывая просадку.
- CC BY-атрибуция и исключение исходного файла с логотипами из Git.

---

### Task 1: Очищенный W14 asset и Blender-контракт

**Files:**
- Create: `tools/blender/prepare_car.py`
- Create: `tests/blender/test_car_asset.py`
- Create: `blender/cars/mercedes_w14_clean.blend`
- Create: `godot/assets/cars/mercedes_w14.glb`
- Modify: `.gitignore`

**Interfaces:**
- Consumes: `assets/cars/mercedes-f1-w14-free/source/mercedesf1.glb` (локальный источник, не коммитится).
- Produces: `prepare_car(source_glb: Path, output_glb: Path, output_blend: Path) -> dict`; GLB с узлами `WheelFL`, `WheelFR`, `WheelRL`, `WheelRR`, `WheelFLSpin`, `WheelFRSpin`, `WheelRLSpin`, `WheelRRSpin`, `DriverEye`; очищенный `.blend`.

- [x] **Step 1: Написать падающий Blender-контракт.**

В `tests/blender/test_car_asset.py` тест должен:
- импортировать исходный GLB во временную сцену;
- вызвать `prepare_car.prepare_car(source, temp_glb, temp_blend)`;
- проверить, что в JSON GLB нет строк `Mercedes`, `Petronas`, `IWC`, `TeamViewer`, `CrowdStrike`, `INEOS`, `AMD`, `AMG`, `Pirelli`, `Lewis`, `akkodis`, `stynium`, `sndg`;
- проверить наличие всех восьми wheel/spin узлов и `DriverEye`;
- проверить длину кузова **4,6 м** с допуском 0,05 м и минимум Z в пределах 0,01 м;
- проверить, что исходный файл не изменился по SHA256.

- [x] **Step 2: Запустить и увидеть падение.**

Run:
```sh
"/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_car_asset.py
```
Expected: FAIL/ERROR из-за отсутствующего `tools/blender/prepare_car.py`, не синтаксическая ошибка теста.

- [x] **Step 3: Реализовать `prepare_car`.**

Импортировать GLB во временную сцену; удалить объекты, материалы и изображения по брендовым именам; удалить технический `Cube` 2×2×2; заменить брендовую боковину шины однотонным резиновым материалом, если она осталась. Применить трансформации, повернуть перед в `+Y` Blender, отмасштабировать длину до 4,6 м, поставить минимум Z на 0, создать pivot-иерархию колёс и `DriverEye`. Экспортировать GLB с `export_yup=True`, extras, без камер/света; сохранить отдельный `.blend`.

- [x] **Step 4: Запустить контракт и увидеть зелёный результат.**

Run:
```sh
"/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_car_asset.py
```
Expected: PASS.

- [x] **Step 5: Сгенерировать реальные asset-файлы и проверить размер/содержимое.**

Run:
```sh
"/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/prepare_car.py -- --source assets/cars/mercedes-f1-w14-free/source/mercedesf1.glb --glb godot/assets/cars/mercedes_w14.glb --blend blender/cars/mercedes_w14_clean.blend
```
Expected: созданы оба файла, GLB содержит wheel-узлы и `DriverEye`, запрещённых имён нет.

- [x] **Step 6: Исключить исходную папку с логотипами из Git и закоммитить очищенный asset.**

В `.gitignore` добавить `assets/cars/mercedes-f1-w14-free/`. Закоммитить `prepare_car.py`, тест, `.gitignore`, чистый GLB и `.blend`.

---

### Task 2: Visual-only интеграция, колёса и кокпит

**Files:**
- Modify: `godot/scenes/test_vehicle.tscn`
- Modify: `godot/scripts/test_vehicle.gd`
- Modify: `godot/scripts/camera_rig.gd`
- Modify: `godot/tests/test_vehicle.gd`
- Modify: `godot/tests/test_cameras.gd`

**Interfaces:**
- Consumes: Task 1 GLB node names.
- Produces: `TestVehicle.get_driver_view() -> Transform3D`; `WheelFL/FR` pivot steering; `WheelFLSpin/...` rolling; `Visual` instance.

- [x] **Step 1: Написать падающие Godot-тесты.**

В `test_vehicle.gd` после загрузки машины:
```gdscript
var visual := car.get_node_or_null("Visual")
t.expect(visual != null, "W14 visual is instanced")
for node_name in ["WheelFL", "WheelFR", "WheelRL", "WheelRR", "DriverEye"]:
    t.expect(visual.get_node_or_null(node_name) != null, "W14 node exists: " + node_name)
```
После разгона проверить, что `WheelFLSpin.rotation.x` изменился; при `set_controls(0, 1)` проверить, что `WheelFL.rotation.y` изменился, а `WheelRL.rotation.y` остался нулевым. В `test_cameras.gd` проверить:
```gdscript
var eye: Transform3D = car.call("get_driver_view")
t.expect(camera.global_position.distance_to(eye.origin) < 0.01, "cockpit uses W14 DriverEye")
```
Ожидается FAIL: модель ещё не инстанцирована, узлов/метода нет.

- [x] **Step 2: Запустить и увидеть падения.**

Run:
```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite vehicle
```
Expected: FAIL на `Visual`/wheel nodes/`get_driver_view`, не parse error.

- [x] **Step 3: Подключить W14 как `Visual`.**

В `test_vehicle.tscn` добавить `ExtResource` на `res://assets/cars/mercedes_w14.glb` и дочерний узел `Visual` (`instance=...`). В `test_vehicle.gd` заменить процедурное построение на поиск `Visual`, `DriverEye`, `Wheel*` и `Wheel*Spin`; добавить:
```gdscript
func get_driver_view() -> Transform3D:
    return _driver_eye.global_transform if is_instance_valid(_driver_eye) else global_transform * Transform3D(Basis(), Vector3(0, 1.08, -0.15))
```
В `_update_visual` вращать `WheelFL/FR` по Y, все spin-узлы по X с `wheel_radius_m`; в `CameraRig` ставить кокпит в `_vehicle.get_driver_view().origin` и смотреть вперёд с прежним небольшим наклоном.

- [x] **Step 4: Запустить vehicle и cameras, увидеть зелёный результат.**

Run:
```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite vehicle
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite cameras
```
Expected: оба `GODOT TESTS: PASSED`, wheel-узлы вращаются, кокпит совпадает с `DriverEye`.

- [x] **Step 5: Реальный рендер и коммит.**

Сделать 12 снимков через `capture_views.gd`; просмотреть start/chase/cockpit и T3. Ожидается W14 без логотипов, колёса на земле, кокпит внутри машины. Если `DriverEye`/масштаб неверны — поправить только подготовку/визуальный слой, не физику. Закоммитить.

---

### Task 3: Атрибуция, производительность и финальная проверка

**Files:**
- Modify: `THIRD_PARTY_NOTICES.md`
- Modify: `docs/references/sources.md`
- Modify: `docs/references/vehicle.md`
- Modify: `docs/references/visual-audit.md`
- Modify: `README.md`
- Test: `docs/references/screenshots/*.png`

**Interfaces:**
- Consumes: Task 1 asset, Task 2 integration.
- Produces: документированная CC BY-атрибуция, очищенный визуальный результат и проверенный performance smoke.

- [x] **Step 1: Добавить CC BY-атрибуцию.**

Указать автора `3dblender_1`, название «Mercedes F1 W14 [FREE!!]», ссылку `https://sketchfab.com/3d-models/mercedes-f1-w14-free-26fda66f3e8a48d5a636056f8a64e299`, лицензию CC BY 4.0 и изменения: масштаб, ориентация, удаление логотипов, wheel pivots/DriverEye. Добавить вторую строку в HUD `Attribution`: `W14: 3dblender_1 · CC BY 4.0` со ссылкой; обновить тест HUD и `sources.md`, `vehicle.md`, `THIRD_PARTY_NOTICES.md`, README.

- [x] **Step 2: Проверить отсутствие логотипов в реальном рендере.**

Просмотреть 12 PNG; на кузове/крыльях/шинах не должно быть Mercedes, Petronas, IWC, TeamViewer, CrowdStrike, INEOS, AMD, AMG, Pirelli. Если найден бренд — удалить/заменить соответствующий материал и повторить экспорт/рендер.

- [x] **Step 3: Short performance smoke.**

Run:
```sh
python3 -m tools.benchmark --seconds 10 --warmup 2 --report /Users/alexeymatveev/AI-Projects/f1/.superpowers/sdd/2026-11-06-mercedes-w14-test-car/smoke.json
```
Expected: drawable window, 0 остановок >100 мс; сравнить медиану с прежним 16,6695 мс. Если 232k/материалы дают заметную просадку — упростить только кузов, сохранив колёса и коллайдер; не скрывать результат.

- [x] **Step 4: Полный `verify.py --all`.**

Run:
```sh
python3 tools/verify.py --all
```
Expected: Python, Blender, import и все Godot suites PASSED; без SCRIPT ERROR.

- [x] **Step 5: Финальный коммит.**

Закоммитить очищенный asset, интеграцию, тесты, документацию и снимки. Не добавлять исходную папку с логотипами и не менять `blender/cars/ferrary_red.blend`.
