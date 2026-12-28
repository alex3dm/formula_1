# Монца: реализация гибридного газона

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Сделать непрерывную фактуру газона Монцы и лёгкий ветер на объёмных пучках у кромки.

**Architecture:** Blender добавляет вес ветра в UV2 существующих пучков. После проверки принадлежности сцены `TrackLoader` переопределяет материалы только на видимых тайлах грунта и пучках Монцы. Шейдер газона использует мировые координаты, вершинный шейдер пучков отклоняет только вершины с ненулевым весом.

**Tech Stack:** Blender, glTF/GLB, Godot 4.7.2 spatial shaders, Mobile/Metal и Compatibility, существующие Python- и GDScript-проверки.

**Spec:** [Согласованный проект](../specs/2026-12-27-monza-grass-shader-design.md).

## Global Constraints

- База сравнения — `ea38e6d`. Рельеф, покрытия, коллизии, деревья, Сочи и сохранённые результаты трасс не меняются.
- Пучки `grass_patch` сохраняют принятую расстановку и плотность; 0 у корня, 1 у кончика. Горизонтальное отклонение ограничено 4 см.
- Фактура не сбрасывается на стыках `terrain_tile`. Освещение и тени от деревьев сохраняются.
- Использовать существующие текстуры и штатную пересборку; ресурсы должны входить во все пять экспортных профилей.
- Проверка рендера в Lesmo 2 и Serraglio; производительность Apple M3, 1920×1080, цель около 60 FPS. Тяжёлые рендеры и замеры запускать последовательно.
- Команды из корня проекта. `BLENDER` и `GODOT` — установленные приложения, `OUT` — новый абсолютный каталог под `.verification/monza-grass-shader/`.

## Review Focus

1. Вес проходит Blender → GLB → Godot без инверсии: корни остаются на грунте, верхушки движутся не более 4 см (задачи 1–2).
2. Старая трава без весов остаётся видимой и неподвижной (задача 2).
3. Общий материал `ParkGrass` или `ForestLeaf` не меняется у дороги, деревьев или Сочи из-за переопределения на пучке (задача 2).
4. Фактура непрерывна в общих мировых точках соседних тайлов, а движение не выносит травинки на покрытие (задачи 1 и 3).
5. Оба шейдера открываются из холодной поставки всех профилей; отсутствие ресурса и подстановка произвольного шейдера обнаруживаются (задача 2).

## Task 1: Передать веса ветра через штатный экспорт

**Files:** `tools/blender/monza_vegetation.py`, `tests/blender/test_monza_vegetation.py`, `blender/monza_2026.blend`, `godot/assets/track/monza_2026/monza_2026.glb`, `docs/references/monza-2026-route-evidence.json`.

**Interfaces:** `_tuft(batch: Batch, wind_uv: list[tuple[float, float]], rng, x, y, z, height, material) -> None` дописывает UV параллельно вершинам. На объектах `grass_patch` второй UV-слой `WindWeights` содержит вес по U; метка `grass_wind_uv=true` сообщает об этом загрузчику.

- [ ] Написать `test_grass_wind_uv_pins_roots_and_preserves_placement`: для реальных пучков проверить `len(mesh.uv_layers) == 2`, `obj.get("grass_wind_uv") == True` и `tuple(round(weight, 5) for weight in blade_weights) == (0, 0, .59, .59, 1)` в порядке высоты вершин. В существующей проверке покрытий дополнительно провести лучи от верхушек после максимального горизонтального отклонения 4 см по осям и диагоналям; `assertIsNone(hit)` для покрытия и площадки боксов.
- [ ] Запустить `"$BLENDER" --background --factory-startup --python-exit-code 1 --python tools/blender/run_tests.py -- --pattern test_monza_vegetation.py` → RED: отсутствуют `WindWeights` и метка.
- [ ] В `_grass` хранить веса рядом с мешем каждого участка; создать второй слой после `Batch.finish`, сохранив первый и позиции всех вершин. Формировать вес из положения вершины на травинке, не из абсолютной высоты. Случайные числа, размещение, группы, материалы и `ground.can_plant` остаются прежними.
- [ ] Повторить Blender-тесты → PASS. Собрать слой `environment`, экспортировать и импортировать GLB командами из [источников Монцы](../../references/monza-2026-sources.md#воспроизведение-без-сети). Проверить `TEXCOORD_1` у помеченных примитивов и побайтовое равенство манифеста, PNG и буферов позиций/индексов дорог и коллизий относительно `ea38e6d`.
- [ ] Запустить `multitrack_routes` на новом импорте → `GODOT TESTS: PASSED`, ноль сбросов и провалов. Из свежего журнала обновить `monza-2026-route-evidence.json` через `python3 -m tools.qa_evidence` с текущими GLB/манифестом. `python3 -m unittest -v tests.test_evidence` → `OK`. Закоммитить задачу.

## Task 2: Применить материалы только к траве Монцы и поставить их в игру

**Files:** `godot/shaders/monza_grass_ground.gdshader`, `godot/shaders/monza_grass_wind.gdshader`, `godot/scripts/track_loader.gd`, `godot/tests/test_track_loading.gd`, `godot/export_presets.cfg`, `tools/audit_android_apk.py`, `tests/test_multiplatform_export.py`, `tests/test_android_apk_audit.py`.

**Interfaces:** `TrackLoader._apply_monza_grass(model: Node3D) -> void`, вызывается только после проверки сцены `monza-2026`. Оба шейдера используют `base_texture`, `base_color`, `roughness` исходного материала. Ветер читает `UV2.x` и использует `wind_amplitude_m=0.04`.

- [ ] Добавить Godot-тест `test_monza_grass_materials_are_scoped`: фактический `TrackLoader` назначает шейдер грунта только узлам `terrain_tile`, шейдер ветра — `grass_patch` с `grass_wind_uv`. У каждой импортированной поверхности пучка проверить `uv2.size() == vertices.size()`, минимум U равен 0, максимум U равен 1, `material.get_shader_parameter("wind_amplitude_m") == 0.04` с `is_equal_approx`. Для дерева, дороги, Сочи и старого пучка без метки проверить `get_surface_override_material(0) == null`.
- [ ] В `test_export_closure_contains_both_tracks` включить оба точных пути и проверить, что удаление каждого отвергается. В холодном ZIP-пробнике `test_cold_resource_payload_modes_and_dependency_mutations` проверить загрузку обоих шейдеров и отказ после удаления каждого. В `test_android_apk_audit.py` проверить разрешение только двух предусмотренных ресурсов и отказ для произвольного `.gdshader`.
- [ ] Запустить `"$GODOT" --headless --path godot --script res://tests/run_all.gd -- --suite track_loading` и указанные Python-тесты → RED по отсутствующим назначению и ресурсам.
- [ ] Написать два непрозрачных spatial-шейдера. Грунт: два масштаба выборки текущей травяной текстуры и слабая вариация тона, все координаты из `MODEL_MATRIX * VERTEX`, без смещения грунта. Пучки: исходная фактура по `UV`, плавные порывы в мировом XZ по `TIME`; вес `clamp(UV2.x, 0, 1)` сглаживает изгиб. Максимальная длина результирующего смещения — `wind_amplitude_m`, у нулевого веса смещение строго ноль.
- [ ] Накладывать материал через `MeshInstance3D.set_surface_override_material` на поверхности с исходным `StandardMaterial3D`, сохраняя текстуру, цвет и шероховатость и кешируя переопределение на исходный материал. Старые пучки без метки остаются неизменными. Включить два `.gdshader` во все пять явных списков ресурсов и в точный APK allowlist (без расширения на произвольные шейдеры). Обновить предусловия существующих проверок поставки.
- [ ] Импортировать Godot. Повторить `track_loading` и `python3 -m unittest -v tests.test_multiplatform_export tests.test_android_tv_export tests.test_android_apk_audit` → PASS, включая холодное открытие пяти ZIP и удалённый ресурс. Закоммитить задачу.

## Task 3: Сравнить игру и зафиксировать результат

**Files:** `docs/references/monza-2026-visual/game/grass/`, `docs/references/monza-2026-visual/index.html`, `docs/references/monza-2026-acceptance.md`, `docs/references/monza-2026-performance.md`.

**Interfaces:** `capture_views.gd --track monza-2026 --cameras <JSON> --output-dir <каталог>`; обычные настройки игры с шейдерами задачи 2, фиксированные камеры из `game/terrain/after/cameras.json`.

- [ ] На реальном рендере снять Lesmo 2 и оба вида Serraglio с прежних позиций; сопоставить с кадрами `ea38e6d`. С той же камеры посмотреть несколько фаз порыва: верхушки двигаются, корни и разметка неподвижны. Проверить широкий газон на швах тайлов и обочины на заход травы на покрытие. В атласе старые сравнения остаются в своей редакции.
- [ ] Подтвердить рендер в Mobile/Metal; отдельно снять тот же Lesmo 2 с `--rendering-method gl_compatibility` без `--headless`, если доступен реальный драйвер. Если он недоступен, отметить это и опираться на холодную загрузку Compatibility из задачи 2.
- [ ] Запустить `python3 -m tools.benchmark --track monza-2026 --seconds 600 --warmup 60 --report "$OUT/monza-performance.json"` без других тяжёлых задач. Сравнить с `ea38e6d` на той же машине по средней частоте, медиане, p95, пиковому RSS и кадрам >100 мс; проверить `full_protocol_passed=true`. При заметном снижении сначала упростить выборки грунта или ветер, не убирая объём у кромки.
- [ ] Запустить `caffeinate -i python3 tools/verify.py --all` → `VERIFICATION: PASSED`, затем `python3 -m unittest -v tests.render.test_capture_views` → `OK`. `race_flow` подтверждает три зачётных круга Монцы и заезды Сочи.
- [ ] Опубликовать сравнения с протоколом камеры, хэшами GLB/манифеста и двух шейдеров; записать реальные измерения. `git diff --cached --check` → без ошибок; закоммитить результаты и завершить проверку ветки выбранным способом.
