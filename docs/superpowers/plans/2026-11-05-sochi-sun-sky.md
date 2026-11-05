# Статичное небо с солнцем — план реализации

> **Для агентного исполнителя:** обязательный навык: `superpowers:executing-plans` (выбран Native). Шаги отмечать чекбоксами.

**Goal:** Добавить в существующую сухую дневную сцену видимый статичный диск солнца с мягким ореолом и тёплым направленным светом, не меняя трассу, машину и камеры.

**Architecture:** Использовать нативный `ProceduralSkyMaterial` и `DirectionalLight3D`; диск задаётся `sun_angle_max`/`sun_curve`, тёплый свет — цветом/энергией направленного источника, ореол — умеренным `Environment` glow. Направление солнца фиксируется базисом света относительно стартовой прямой.

**Tech Stack:** Godot 4.7.2, Mobile renderer, GDScript, существующий `main.gd`; без новых зависимостей и ассетов.

**Spec:** `docs/superpowers/specs/2026-11-05-sochi-sun-sky-design.md`

## Global Constraints

- Одна сухая дневная сцена; без времени суток, облаков, дождя и линзовых бликов.
- Внутреннее разрешение 1920×1080, Mobile renderer, цель 60 FPS; не менять renderer.
- Не менять геометрию трассы, физику машины, управление и камеры.
- Солнце должно быть видно из chase/cockpit вперёд/сбоку от стартовой прямой, итоговый угол 16° над горизонтом (ниже исходных 25–35° ради видимости в chase).
- Никаких новых внешних ассетов, шейдерных файлов или плагинов.
- Все изменения — в ветке `final-delivery`; коммиты после зелёных проверок.

## Review Focus

- Солнце может оказаться вне кадра или за спиной камеры — тест направления света и реальный рендер.
- Glow может пересветить трассу, HUD или стены — визуальная проверка и умеренные значения.
- Mobile renderer может не дать ожидаемого glow — fallback на нативный диск без постобработки.
- Тёплый свет не должен сделать тени/машину неестественно оранжевыми.
- Новые настройки не должны ломать существующие suites, импорт и 60 FPS.

---

### Task 1: Контракт неба, солнца и тёплого света

**Files:**
- Modify: `godot/scripts/main.gd` (`_setup_daylight`)
- Test: `godot/tests/test_cameras.gd`

**Interfaces:**
- Consumes: существующие `main.tscn`, `WorldEnvironment`, `Daylight`; `TestVehicle` уже стоит на стартовой позиции.
- Produces: `ProceduralSkyMaterial` с `sun_angle_max`/`sun_curve`; `DirectionalLight3D` с тёплым цветом/энергией и базисом, направленным на солнце; `Environment.glow_*` включён.

- [x] **Step 1: Написать падающий контракт неба и солнца.**

В `godot/tests/test_cameras.gd`, после проверок `main` (строки с `CameraRig` и `HudLayer/Hud`), добавить:

```gdscript
var environment := main.get_node("WorldEnvironment").environment
var sky_material := environment.sky.sky_material as ProceduralSkyMaterial
t.expect(sky_material != null, "daylight uses ProceduralSkyMaterial")
t.expect(sky_material.sun_angle_max >= 6.0 and sky_material.sun_angle_max <= 9.0,
    "sun disc has a readable angular size")
t.expect(sky_material.sun_curve >= 0.05 and sky_material.sun_curve <= 0.12,
    "sun disc has a soft edge")
t.expect(environment.glow_enabled, "sun halo glow is enabled")
t.expect(environment.glow_bloom >= 0.03 and environment.glow_bloom <= 0.20,
    "sun glow stays moderate")
var sun := main.get_node("Daylight") as DirectionalLight3D
t.expect(sun.light_color.r > sun.light_color.g and sun.light_color.g >= sun.light_color.b,
    "sunlight is warm")
t.expect(sun.light_energy >= 1.7 and sun.light_energy <= 2.2,
    "sunlight is bright but not blown out")
var sun_direction := sun.global_basis.z.normalized()
var car_forward := -main.get_node("TestVehicle").global_basis.z
car_forward.y = 0.0
car_forward = car_forward.normalized()
t.expect(sun_direction.y > 0.2, "sun is above the horizon")
t.expect(Vector2(sun_direction.x, sun_direction.z).dot(Vector2(car_forward.x, car_forward.z)) > 0.2,
    "sun is ahead of the start straight, not behind the chase camera")
```

- [x] **Step 2: Запустить тест и увидеть ожидаемые падения.**

Run:
```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite cameras
```
Expected: FAIL на размере/мягкости диска, glow, тёплом цвете/энергии и/или направлении; не parse error.

- [x] **Step 3: Реализовать настройки в `_setup_daylight`.**

В `godot/scripts/main.gd`:

```gdscript
const SUN_DIRECTION := Vector3(-0.124, 0.469, -0.874).normalized()
```

Для `sky_material` задать:
```gdscript
sky_material.sun_angle_max = 7.0
sky_material.sun_curve = 0.08
```

Для `environment`:
```gdscript
environment.glow_enabled = true
environment.glow_intensity = 0.5
environment.glow_strength = 1.0
environment.glow_bloom = 0.08
environment.glow_hdr_threshold = 1.0
environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
```

Для `sun`:
```gdscript
sun.light_color = Color(1.0, 0.88, 0.72)
sun.light_energy = 1.9
sun.basis = Basis.looking_at(-SUN_DIRECTION, Vector3.UP)
```
`SUN_DIRECTION` — направление от сцены к солнцу: вперёд/вправо от стартовой прямой, ~16° над горизонтом (итоговая правка по реальному рендеру). Если базис даёт солнце за спиной, инвертировать знак `SUN_DIRECTION` и повторить тест; не менять камеры.

- [x] **Step 4: Запустить тест и увидеть зелёный результат.**

Run:
```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite cameras
```
Expected: `GODOT TESTS: PASSED`, без SCRIPT ERROR.

- [x] **Step 5: Коммит.**

```sh
git add godot/scripts/main.gd godot/tests/test_cameras.gd
git commit -m "feat: add visible warm sun to daylight sky"
```

---

### Task 2: Реальный рендер, визуальная доводка и документация

**Files:**
- Modify: `godot/scripts/main.gd` (только углы/интенсивность при необходимости)
- Modify: `docs/references/visual-audit.md`
- Test: `docs/references/screenshots/*.png` (12 owned captures)

**Interfaces:**
- Consumes: Task 1 sky/light/glow.
- Produces: подтверждённые реальные ракурсы с видимым солнцем; обновлённый визуальный аудит.

- [x] **Step 1: Сделать 12 реальных снимков.**

Run:
```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --path godot --script res://tools/capture_views.gd -- --output /Users/alexeymatveev/AI-Projects/f1/docs/references/screenshots
```
Expected: `CAPTURES: PASSED (12 actual rendered images)` на Metal/Mobile, 1920×1080.

- [x] **Step 2: Просмотреть start-cockpit, start-chase, turn3-chase, final-chase.**

Ожидается: яркий диск солнца с мягким ореолом в небе, тёплый свет на трассе/машине, HUD и стены не пересвечены. Если диск вне кадра или ореол слишком слабый/сильный — изменить только `SUN_DIRECTION`/`sun_angle_max`/`glow_*` в `main.gd` и повторить Step 1. Не менять камеры, машину или трассу.

- [x] **Step 3: Короткий smoke-замер производительности.**

Run:
```sh
python3 -m tools.benchmark --seconds 10 --warmup 2 --report /Users/alexeymatveev/AI-Projects/f1/.superpowers/sdd/2026-10-28-sochi-autodrom-implementation/research/sun-smoke.json
```
Expected: отчёт содержит реальные кадры, `stalls_over_100ms == 0`, нет `can_draw=false`. Короткий прогон не считать подтверждением 60 FPS.

- [x] **Step 4: Полная автоматическая проверка.**

Run:
```sh
python3 tools/verify.py --all
```
Expected: Python, Blender, import и все Godot suites PASSED; без SCRIPT ERROR.

- [x] **Step 5: Обновить визуальный аудит и закоммитить.**

Добавить в `docs/references/visual-audit.md` раздел «Солнце и небо»: какие снимки просмотрены, виден ли диск/ореол, тёплый ли свет, какие ограничения (статичное небо, без облаков/времени суток). Указать, что короткий smoke — не 600-секундная приёмка.

```sh
git add godot/scripts/main.gd docs/references/visual-audit.md docs/references/screenshots
git commit -m "feat: verify sun and sky in real render"
```
