# Multiplatform Builds and Android Touch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Подготовить пять экспортных профилей и команды Godot, реализовав Android touch-управление B и мобильные меню без выпуска готовых приложений.

**Architecture:** Один проект с режимами desktop/TV/touch; игра, физика и сохранения общие. Чистая модель касаний управляет источником ввода в RaceInputRouter, отдельные представления отвечают за touch HUD и меню. Mobile использует stock prebuilt Android template без Gradle, TV сохраняет свой Gradle-путь.

**Tech Stack:** Godot 4.7.2/GDScript, Python 3/unittest/stdlib, существующие Blender-проверки; только уже доступные инструменты. Новый build-wrapper, runtime framework и Android-плагин не нужны.

**Spec:** [Утверждённый дизайн](../specs/2026-11-16-multiplatform-builds-touch-design.md), утверждён ответом «да» 2026-11-16.

## Global Constraints

- Godot **4.7.2**, главная сцена `race_app.tscn`; официальные matching templates нужны будущему экспорту, не устанавливаются этим этапом.
- Ровно пять профилей: `Android TV`, `Android`, `macOS`, `Windows Desktop`, `Linux`.
- Android TV и Android: **ARMv7 + ARM64**, min/target API **24/36**, Compatibility/GLES 3, ETC2; desktop сохраняет Mobile renderer.
- TV остаётся в `preset.0`: `android_tv`, `com.race.timeattack.tv`, `0.1.0-tv1`, прежние Gradle/base path/баннер/подпись.
- Mobile: **`android_touch`**, **`com.race.timeattack.mobile`**, **`Race: Time Attack`**, не-Gradle APK; TV-overlay к mobile не применяется.
- macOS: Universal x86_64 + arm64, `com.race.timeattack.desktop`, встроенная ad-hoc подпись, notarization выключена.
- Windows/Linux: x86_64, executable + соседний `.pck`; Windows без signing/rcedit, Linux без нового packaging.
- Вариант B: горизонтальный стик `[-1,1]`, **12%** deadzone полухода и линейный остаток; газ `+1`, тормоз `-1`, без автогаза.
- Поворот и педали независимы по touch index; отпускание/canceled/меню/пауза/фон/resize снимают команды; старый drag не оживляет ввод.
- Телефоны/планшеты только landscape: **1280×720, 1600×720, 960×720** в проверках; touch targets минимум **96×96** при опорной короткой стороне **720**.
- Базовая геометрия **1920×1080** не меняется глобально; safe area и IME переводятся из screen pixels в canvas.
- Системная Android IME; встроенная клавиатура остаётся TV. Первое Back закрывает IME, не экран.
- Общие физика/ruleset/schema, подводка **75 м/120 км/ч**, **три круга**, лучший круг, отсутствие новых штрафов неизменны.
- Сохранить WASD/R/1/2/3/Tab/Esc, прямой `main.tscn`, global application name и desktop `user://`.
- Loopback lease **127.0.0.1** и Android INTERNET сохраняются; новых разрешений/онлайн нет.
- Не изменять GLB/Blender/машину/трассу, не откатывать пользовательский `godot/project.godot`, не добавлять `blender/cars/ferrary_red.blend`.
- Никаких SDK/template downloads, лицензий, ключей, общих Editor Settings, устройств и native APK/APP/EXE builds; допустимы только SDK-free тестовые resource ZIP.
- Не переходить на `all_resources`, не ослаблять TV-аудит; тестовые сохранения изолированы, артефакты/секреты не коммитятся.
- Нет CI/build-wrapper/магазинов/установщиков, дополнительных схем ввода, портрета и Windows/Linux ARM.

## Review Focus

1. Повторное использование touch index после canceled/resize: старый drag нейтрален, новое нажатие тем же index работает — `test_reset_then_reused_index_requires_new_down`, Task 3.
2. Safe area при HiDPI, масштабировании и смещении окна: экранные координаты не используются как canvas, кнопки остаются внутри области — `test_screen_canvas_transform_and_invalid_metrics`, Task 4.
3. Android сообщает нулевую высоту первой IME: Back всё равно снимает фокус/клавиатуру и сохраняет черновик, а не выходит — `test_zero_height_ime_back_preserves_draft`, Tasks 5/6.
4. IME Done и tap Create в одном dispatch/frame: один запрос/commit, после отказа записи следующий явный retry работает — `test_done_and_tap_are_one_commit_and_retry_is_fresh`, Task 5.
5. Новый общий preload отсутствует в пакете без class cache: cold-load TV/mobile проваливается на потерянной зависимости, а не подбирает её из checkout — `test_cold_resource_payload_modes_and_dependency_mutations`, Tasks 1/6.

---

## Порядок и карта файлов

**Статус:** план подготовлен для согласования; код не реализован. Это один связанный порт, поскольку новый runtime-код обязан одновременно пройти общий экспорт и TV-регрессию. Задачи исполняются последовательно: **1 → 2 → 3 → 4 → 5 → 6 → 7**. Не менять InputMap, Menu или общие allowlists параллельными исполнителями.

**Перед исполнением:** согласовать метод; вызвать using-git-worktrees, создать isolated execution worktree с утверждёнными документами и запустить baseline `python3 tools/verify.py --all`. Не переносить автоматически незакоммиченные пользовательские файлы, не удалять `.blend`; исходные правки остаются в исходном workspace. При baseline FAIL сначала systematic-debugging, не ослабление проверок.

| Файлы | Ответственность |
|---|---|
| `godot/export_presets.cfg`, `godot/project.godot` | Пять конфигураций, feature overrides, явные runtime-зависимости. |
| `godot/scripts/race_platform.gd` | Чистый выбор desktop/TV/touch и preview, без эвристики разрешения. |
| `godot/scripts/race_input.gd` | Touch-канал, суммирование осей и сигнал общего сброса. |
| `godot/scripts/race_touch_state.gd` — новый | Владельцы пальцев, аналоговая математика, одноразовые команды; без SceneTree/Input singleton. |
| `godot/scripts/race_touch_layout.gd` — новый | Метрики screen→canvas, безопасные зоны, геометрия игровых touch-элементов/HUD. |
| `godot/scripts/race_touch_controls.gd` — новый | Отрисовка B и raw touch routing; не физика/Store/Session. |
| `godot/scripts/race_touch_menu_layout.gd` — новый | Scroll-aware размещение существующих страниц mobile, без бизнес-логики. |
| `godot/scripts/race_menu.gd` | Mobile presentation seam, общие данные/сигналы, системная IME и commit имени. |
| `godot/scripts/race_app.gd`, `godot/scripts/hud.gd` | Оркестрация контекста touch, Back/фон, камера/пауза и мобильный HUD. |
| `godot/scripts/main.gd` | Применение существующего Compatibility Environment к touch, без изменений света/коллизий/физики. |
| `godot/tests/fixtures/touch_events.gd` — новый | Настоящие touch/drag/text events для изолированных тестов. |
| `godot/tests/test_touch_{input,state,ui,menu,app}.gd` — новые | Пять behavioral suites с `run(tree,t)`. |
| `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py` | Регистрация и обязательность новых suites; защита smoke-инструмента. |
| `tests/support.py`, `tests/test_multiplatform_export.py` — новый тест | Общий ConfigFile-reader и точная export matrix/resource closure. |
| `tests/test_android_tv_export.py`, `tools/audit_android_apk.py`, `tests/test_android_apk_audit.py` | Прежние TV-инварианты и строго ограниченное расширение runtime allowlist. |
| `godot/tools/smoke_time_attack.gd` | Автоматический touch-preview в настоящем Godot, изолированные сохранения/снимки. |
| `docs/building.md` — новый, `README.md`, `docs/android-tv.md`, `docs/references/platforms.md` | Команды, prerequisites, границы и фактический уровень проверки. |

Сцены `race_app.tscn`, `race_menu.tscn`, `time_attack.tscn` остаются entry points; UI уже строится кодом, новой копии приложения/сессии не нужно. `test_vehicle.gd`, `time_attack_controller.gd`, `camera_rig.gd`, Store/Records и ассеты изменять не требуется.

### Команды и соглашения

Ниже `"$GODOT"` — уже установленный Godot 4.7.2, команды из корня execution worktree:

```bash
"$GODOT" --version
"$GODOT" --headless --path godot --import
"$GODOT" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite touch_input
python3 tools/verify.py --all
```

Для каждой команды suite подставлять указанное имя. Успех — `SUITE <name>: PASSED (N checks)`, N>0, общий `GODOT TESTS: PASSED` и отсутствие `SCRIPT ERROR`/parse/resource errors; одного exit 0 недостаточно. Python — unittest `OK`, N>0. При первом тесте регистрировать suite в `run_all.gd` и `REQUIRED_GODOT_SUITES`, расширять `test_required_racing_suites_cannot_be_omitted`; итог — **22** suite, старые 17 сохранены.

Тесты используют `t.expect`, MemoryIO, текущие fixtures и реальные input callbacks, а не UI `pressed.emit()` вместо касания. Тесты восстанавливают InputMap, Input emulation, root scale/size, pause и singleton state. У каждого RED должна быть содержательная причина; отсутствующий ресурс допускает первый missing-feature RED, но перед GREEN исключить опечатки/сломанные fixtures.

Для новых `.gd` сохранить создаваемые импортом соседние `.gd.uid`, как в текущем репозитории; UID не генерировать вручную и не пересоздавать у существующих скриптов.

## Task 1: Пять профилей, режим платформы и проверяемые команды

**Files:** Modify `godot/export_presets.cfg`, `godot/project.godot`, `godot/scripts/race_platform.gd`, `tests/support.py`, `tests/test_android_tv_export.py`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`, `README.md`, `docs/android-tv.md`. Create `tests/test_multiplatform_export.py`, `godot/tests/test_touch_input.gd`, `docs/building.md`.

**Interfaces:**
- `RacePlatform.resolve_mode(tv_feature: bool, touch_feature: bool, args: PackedStringArray) -> StringName`: `&"tv"`, `&"touch"` или `&"desktop"`; TV приоритетнее touch.
- Существующие `is_tv() -> bool`, `uses_android_back() -> bool` сохраняются; новый `is_touch() -> bool` использует feature `android_touch`/`--touch-preview` и `resolve_mode`.
- Test helper `tests.support.read_godot_config(root: Path, path: Path) -> dict`: перенести нынешний ConfigFile subprocess-reader из TV-теста; соблюдать env `GODOT`, проверять engine errors, не читать cfg через configparser.
- `tests.test_multiplatform_export.multiplatform_errors(config: dict) -> list[str]`: точная матрица/архитектуры/ID/filters/no secrets; это test oracle, не новый production build-tool.

- [ ] **Step 1 — написать RED-тесты** `test_export_matrix_and_platform_options`, `test_runtime_filters_match_all_presets`, `test_invalid_matrix_and_mobile_tv_mix_are_rejected`, `test_documented_commands_use_all_preset_names`, `test_cold_resource_payload_modes_and_dependency_mutations`. В `touch_input` добавить `test_platform_mode_priority`:

```gdscript
t.expect(Platform.resolve_mode(false,false,[]) == &"desktop","default desktop")
t.expect(Platform.resolve_mode(false,true,[]) == &"touch","mobile feature")
t.expect(Platform.resolve_mode(false,false,["--touch-preview"]) == &"touch","explicit preview")
t.expect(Platform.resolve_mode(true,true,["--touch-preview"]) == &"tv","TV wins")
```

Python assertions: имена ровно из Global Constraints; mobile `use_gradle_build=false`, TV `true`; только TV имеет `android_tv`; mobile обе ARM ABI, `show_in_app_library=true`, TV/Home-launcher flags false; desktop architecture `universal`/`x86_64`, Windows/Linux `embed_pck=false`, signing/PE modification выключены. Для каждого неверного поля сделать mutation и ожидать непустые errors. Сохранить все прежние TV mutations, заменив «sole mobile» на «ровно один TV профиль» и отрицательный дубликат TV.

- [ ] **Step 2 — запустить RED:** `python3 -m unittest tests.test_multiplatform_export tests.test_android_tv_export tests.test_verification -v`; импорт и `--suite touch_input`. Ожидаются конкретные FAIL отсутствующей матрицы/режима/документа, не Python import typo.
- [ ] **Step 3 — реализовать конфигурацию и интерфейсы.** Сохранить preset.0; добавить четыре следующих, общие runtime `export_files/include_filter/exclude_filter` копировать без генератора. Mobile version `0.1.0-mobile1`, code 1; desktop version `0.1.0`, никакие release secrets не задавать. Числовые значения macOS signing/notarization и имена export platform сверить с metadata установленного 4.7.2, не переносить enum из иной версии.

Добавить только `.android_touch` overrides для имени, fullscreen/landscape, Compatibility и `window/stretch/aspect="expand"`; сохранить `"viewport"` и базу 1920×1080. Глобальное имя/TV overrides и пользовательские строки не заменять. Feature tags не работают в editor-run — preview-геометрия настраивается Task 6.

`docs/building.md`: Bash/zsh и PowerShell с абсолютным ROOT, явно выбранным GODOT, новым `.verification/builds/<run-id>`, проверкой версии/exit codes и созданием подкаталогов. Документировать import, `verify.py --all`, пять `--export-debug`, отдельную TV-overlay команду только в TV-разделе, необходимые уже подготовленные SDK/templates/key. APK/native команды **описать, не выполнять**. Объяснить `.exe/.pck`, Linux permissions, macOS zip/ad-hoc/Gatekeeper, release credentials и отсутствие native runtime гарантий.

- [ ] **Step 4 — GREEN и SDK-free characterization:** предыдущие Python-тесты и `touch_input` проходят. Cold-payload тест из Step 1 использует только временный resource ZIP `--export-pack` для TV и Android, распаковку в новую пустую папку и внешний probe main scene, `RacePlatform.is_tv/is_touch`, JSON/legal/GLB без `--import`/checkout-cache. Удаление runtime-зависимости даёт FAIL. Это fixture pack, не приложение.
- [ ] **Step 5 — commit:** staged diff только перечисленных source/test/docs; `git diff --cached --check`; `git commit -m "feat: configure five platform exports and build commands"`.

## Task 2: Независимый touch-канал общего маршрутизатора

**Files:** Modify `godot/scripts/race_input.gd`, `godot/tests/test_touch_input.gd`.

**Interfaces:**
- Существующий `driving_axes() -> Vector2`: x=газ/тормоз, y=поворот.
- Новые `set_touch_axes(axes: Vector2) -> void`, `clear_touch_axes() -> void`, signal `controls_cleared()`.
- `clear_held()` нейтрализует touch, затем уведомляет владельцев через `controls_cleared`. `clear_touch_axes` не испускает этот сигнал, чтобы не образовать цикл reset→axes_changed→reset.

- [ ] **Step 1 — написать RED-тесты** `test_touch_axes_sum_clamp_and_independent_release`, `test_disabled_touch_and_non_finite_axes_are_neutral`, `test_clear_boundary_notifies_without_reentrancy`.

```gdscript
router.set_driving_enabled(true)
Input.action_press("vehicle_accelerate",0.9)
router.set_touch_axes(Vector2(0.25,0.5))
t.expect(router.driving_axes().is_equal_approx(Vector2(1,0.5)),"sum and clamp")
router.clear_touch_axes()
t.expect(router.driving_axes().is_equal_approx(Vector2(0.9,0)),"keyboard still held")
Input.action_release("vehicle_accelerate")
router.set_driving_enabled(false)
router.set_touch_axes(Vector2.ONE)
t.expect(router.driving_axes() == Vector2.ZERO,"menu gate")
```

Дополнительно touch+противоположная клавиша, сырой key release не стирает touch, NaN/INF дают нейтральный touch-вектор без повреждения raw input, callback общего сброса может безопасно отправить ZERO. Последний fixture оставляет все команды нейтральными.

- [ ] **Step 2 — RED:** `--suite touch_input`, ожидаемые FAIL новой touch-композиции, затем `tv_input` как неизменённый characterization.
- [ ] **Step 3 — реализовать методы/сигнал** в `race_input.gd`: отдельный Vector2-канал, конечные значения, per-axis clamp суммарного вектора. Сохранить `_strength`, raw-source blocking/edges и `Input.action_press`; не эмулировать касание через `action_release`, который мог бы стереть другой источник.
- [ ] **Step 4 — GREEN:** suites `touch_input`, `tv_input`, `vehicle`, `cameras`, `race_drive`, плюс `python3 -m unittest tests.test_verification -v`. Пустой isolated runner по-прежнему требует только прежних autoload dependencies.
- [ ] **Step 5 — commit:** `git commit -m "feat: merge independent touch driving axes safely"` с двумя перечисленными файлами.

## Task 3: Чистая модель многопальцевого B без залипания

**Files:** Create `godot/scripts/race_touch_state.gd`, `godot/tests/fixtures/touch_events.gd`, `godot/tests/test_touch_state.gd`. Modify `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- `RaceTouchState extends RefCounted`: `configure(zones: Dictionary, stick_center: Vector2, stick_half_travel: float) -> void`, `set_driving_enabled(enabled: bool) -> void`, `reset() -> void`, `axes() -> Vector2`, `owner(role: StringName) -> int` (-1 если свободно), `process_event(event: InputEvent) -> Dictionary`.
- `zones`: Rect2 по ролям `&"steer"`, `&"accelerate"`, `&"brake"`, `&"camera"`, `&"pause"`. `process_event` всегда возвращает `{handled: bool, axes: Vector2, command: StringName}`; команда пустая или `&"camera_cycle"`/`&"race_back"`.
- Touch fixture: static `touch(index: int, position: Vector2, pressed: bool, canceled: bool = false) -> InputEventScreenTouch`, `drag(index: int, position: Vector2) -> InputEventScreenDrag`, `send(event: InputEvent) -> void`, `tap(tree: SceneTree, position: Vector2, index: int = 0) -> void`, `type_text(tree: SceneTree, text: String) -> void`. send использует Input.parse/flush; type_text отправляет Unicode key events в сфокусированный LineEdit, не притворяется настоящей Android IME.

- [ ] **Step 1 — написать RED-тесты** `test_analog_deadzone_linear_clamp_and_vertical_independence`, `test_multitouch_roles_and_release`, `test_command_release_inside_once`, `test_reset_then_reused_index_requires_new_down`. Pure fixture создаёт непересекающиеся zones, центр (120,180), полуход 100 и включает driving:

```gdscript
state.process_event(Events.touch(3,Vector2(120,180),true))
state.process_event(Events.drag(3,Vector2(132,220)))
t.expect(is_zero_approx(state.axes().y),"12 percent is neutral")
state.process_event(Events.drag(3,Vector2(176,220)))
t.expect(is_equal_approx(state.axes().y,0.5),"remaining travel is linear")
state.process_event(Events.drag(3,Vector2(400,220)))
t.expect(state.axes().y == 1.0,"outside clamps")
state.reset()
state.process_event(Events.drag(3,Vector2(176,180)))
t.expect(state.axes() == Vector2.ZERO,"old drag cannot revive")
```

Отдельные assertions: gas+steer+brake, canceled только владельца, второй палец на занятой педали без handoff, down вне зон/drag внутрь игнорируется, drag с газа на тормоз остаётся газом, reset→новый down тем же index работает. Камера/пауза срабатывают только на release внутри; выход с кнопки отменяет жест даже после возвращения. Невалидная geometry/нефинитная position не создаёт газ/NaN.

- [ ] **Step 2 — RED:** импорт и `--suite touch_state`; отсутствующая модель/неверная математика должны давать видимый FAIL.
- [ ] **Step 3 — реализовать указанный класс.** Два отображения index→role и role→index, позиции активного стика, latch отмены command-жеста. Настройка geometry/смена driving-контекста очищает владельцев. Нет Input singleton, физики, таймаутов удержания или скрытого переноса владельца. Камера/пауза допустимы при driving=false; педали/стик — нет.
- [ ] **Step 4 — GREEN:** `touch_state` и `touch_input`; каждый failure mode Review Focus 1 имеет собственное утверждение, не только число владельцев.
- [ ] **Step 5 — commit:** добавить state/fixture/tests/gate; `git commit -m "feat: model multitouch steering and gesture ownership"`.

## Task 4: Touch HUD-компонент, safe-area математика и визуальные зоны B

**Files:** Create `godot/scripts/race_touch_layout.gd`, `godot/scripts/race_touch_controls.gd`, `godot/tests/test_touch_ui.gd`. Modify `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- `RaceTouchLayout extends RefCounted`, static:
  - `screen_rect_to_canvas(rect: Rect2, canvas_to_screen: Transform2D, viewport_rect: Rect2) -> Rect2`.
  - `make_metrics(viewport_rect: Rect2, safe_rect: Rect2, keyboard_height: float = 0.0) -> Dictionary`.
  - `canvas_metrics(control: Control) -> Dictionary`: adapter к DisplayServer и настоящему canvas/screen transform.
  - `zones(safe_rect: Rect2) -> Dictionary`, `apply_hud(hud: Control, metrics: Dictionary) -> void`.
- Metrics содержат `viewport_rect: Rect2`, `safe_rect: Rect2`, `content_rect: Rect2`, `keyboard_height: float`, `scale: float`. content исключает IME; scale = безопасная короткая сторона/720 **до** вычитания IME. Нулевая/внешняя safe area заменяется viewport, не отрицательными размерами.
- `RaceTouchControls extends Control`: signals `axes_changed(axes: Vector2)`, `command_requested(command: StringName)`; `configure(metrics_provider: Callable = Callable()) -> void` до ready; `set_context(active: bool, drive_enabled: bool) -> void`; `set_layout_metrics(metrics: Dictionary) -> void`; `reset() -> void`; `get_zones() -> Dictionary`.
- По умолчанию provider вызывает `RaceTouchLayout.canvas_metrics(self)`. Смена действительных metrics сбрасывает ввод; повтор той же geometry/context каждый кадр не сбрасывает удержание.

- [ ] **Step 1 — написать RED-тесты** `test_screen_canvas_transform_and_invalid_metrics`, `test_ime_resize_does_not_subtract_twice`, `test_controls_fit_three_aspects_and_cutouts`, `test_controls_emit_independent_axes_and_reset`, `test_emulated_mouse_cannot_duplicate_or_click_through`.

```gdscript
var viewport_rect := Rect2(0,0,1280,720)
var transform := Transform2D(Vector2(2,0),Vector2(0,2),Vector2(40,60))
var safe := Layout.screen_rect_to_canvas(Rect2(104,92,2432,1376),transform,viewport_rect)
t.expect(safe.is_equal_approx(Rect2(32,16,1216,688)),"inverse screen transform")
var metrics := Layout.make_metrics(viewport_rect,Rect2(),0)
t.expect(metrics.safe_rect == viewport_rect,"invalid safe area falls back")
```

Для 1280×720/1600×720/960×720 и inset-safe области проверить все zones внутри, без взаимного перекрытия, минимум 96×96 после деления на scale. IME 0/240 не уменьшает scale текста/кнопок. UI получает настоящие Events.send с index 0/1/2; axes и command signals проверяются отдельно. После camera/pause release послать эмулированный MouseButton в этот же/следующий frame поверх видимой тестовой кнопки: ни второй команды, ни `pressed`. Обычная мышь не блокируется глобально.

В IME-resize fixture viewport уже укорочен и не пересекается с физическим keyboard rect: content не вычитает высоту клавиатуры второй раз. При обычном перекрытии вычитается только реальная часть пересечения, не полный screen-pixel height.

- [ ] **Step 2 — RED:** импорт и `--suite touch_ui`, ожидаемые FAIL geometry/новых компонентов; `touch_state` остаётся GREEN.
- [ ] **Step 3 — реализовать layout и controls** с контрактами выше. Геометрия в 720-reference: margin 24, gap 16; стик 260×140 с knob 96; тормоз 128×144, газ 144×192, камера/пауза 96×96, lower inset 48. Все размеры умножаются на metrics.scale и привязаны к safe edges; полуход стика вычисляется по зоне и knob.

В `canvas_metrics` использовать полный canvas→screen transform и его inverse; screen-safe/keyboard rectangles пересекать с фактическим экранным прямоугольником viewport. В `make_metrics` высота IME уже в canvas units; не смешивать её с DisplayServer pixels и не вычитать повторно после системного adjustResize. Для сингулярного transform/пустой safe area возвращать безопасный viewport fallback, без NaN.

Controls рисует полупрозрачный B, хранит State, обрабатывает raw ScreenTouch/ScreenDrag до GUI и помечает owned events handled. Кнопки HUD — визуальные Controls, не дополнительный `Button.pressed` путь. Подавлять только synthesized mouse от захваченного жеста до завершения его release и одного следующего process frame, даже после скрытия слоя; не отключать все input callbacks в этот момент. Меню без захваченного жеста продолжает получать обычную touch→mouse эмуляцию.

`apply_hud` размещает существующие скорость/круг/таймер/статистику/атрибуцию вне игровых zones; не создаёт вторую HUD-модель. Пока компонент тестируется отдельно и не preloaded из общих App/Menu: экспортную closure это не меняет.

- [ ] **Step 4 — GREEN:** `touch_ui`, `touch_state`, `touch_input`; размер, transform, reset и click-through проверены настоящим dispatch. Не заменять assertions screenshot-похожестью.
- [ ] **Step 5 — commit:** только component/layout/tests/gate; `git commit -m "feat: add safe-area-aware analog touch controls"`.

## Task 5: Прокручиваемые мобильные страницы и системная IME

**Files:** Create `godot/scripts/race_touch_menu_layout.gd`, `godot/tests/test_touch_menu.gd`. Modify `godot/scripts/race_menu.gd`, `godot/export_presets.cfg`, `tools/audit_android_apk.py`, `tests/test_android_apk_audit.py`, `tests/test_multiplatform_export.py`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- `RaceMenu.configure_touch(enabled: bool, metrics_provider: Callable = Callable()) -> void` до ready; `get_control(path: String) -> Control`; `refresh_touch_layout() -> void`; `dismiss_touch_keyboard() -> bool`.
- `get_control` принимает нынешний канонический путь, например `ProfilePage/StartButton`; desktop/TV возвращают прежний node, touch разрешает его внутри `TouchScroll/Content`. Корневые ConfirmDialog/Brand/Credits остаются на месте.
- Новый `RaceTouchMenuLayout.apply(menu: Control, metrics: Dictionary) -> void` использует этот accessor и общие данные, но не Store/Session.
- Существующие show_*/сигналы, `configure_tv`, `profile_create_finished(result)` сохраняются. `_submit_touch_name() -> void` — единственный mobile-путь submit/Create; `close_top_layer()` учитывает mobile IME.

- [ ] **Step 1 — написать RED-тесты** `test_all_mobile_pages_fit_scroll_and_keep_actions`, `test_scroll_does_not_select_or_start`, `test_zero_height_ime_back_preserves_draft`, `test_done_and_tap_are_one_commit_and_retry_is_fresh`, `test_unicode_validation_and_failed_create_draft`.

```gdscript
var field := menu.get_control("ProfilePage/NameInput") as LineEdit
field.text = "Ёж7"
field.grab_focus()
t.expect(menu.dismiss_touch_keyboard(),"focused zero-height IME consumes Back")
t.expect(field.text == "Ёж7" and not field.has_focus(),"draft kept, focus released")
t.expect(not menu.dismiss_touch_keyboard(),"next Back may navigate")
```

Fixtures используют 60 профилей/80 записей, `"А".repeat(24)`, 25 символов, дубль имени в другом регистре, MemoryIO отказ записи. Реальные touch taps/drag прокручивают список: сигнал выбора/старта не испускается от скролла. Для Done+Create одного frame счётчик profile_create_requested ровно 1; ошибка не закрывает/не очищает draft, явный retry следующего frame даёт ровно один успешный профиль. Проверить paused rescue, error details, offline credits и кнопки подтверждения.

- [ ] **Step 2 — RED:** импорт, `--suite touch_menu`; FAIL недоступного mobile layout/IME/dedup. Suites `tv_menu`, `tv_keyboard`, `race_menu` остаются characterization.
- [ ] **Step 3 — реализовать mobile presentation.** В touch-ветке `_page` создаёт прежний корневой Panel с `TouchScroll/Content`, возвращает Content для построения общих controls, но в `_pages` хранит Panel. Заменить внутренние lookups страниц на `get_control`, чтобы общий show_*/_place код обслуживал обе иерархии. Не перемещать desktop/TV nodes и не ломать их прежние пути.

Mobile layout использует одну вертикальную прокручиваемую страницу с content minimum height, существующие внутренние списки; history rows на узком экране складывают время/дату в читаемый блок вместо широкой неумещающейся таблицы. Кнопки/строки/диалоги удовлетворяют target size, ошибки имеют доступ к полному тексту; root labels/credits не накрывают действия.

LineEdit включает штатную virtual keyboard; provider метрик позволяет моделировать IME/safe area. Не менять минимум targets при IME: content уменьшается, поле/кнопка прокручиваются в видимую область. Zero-height IME Back определяется также по фокусу LineEdit. `dismiss_touch_keyboard` вызывает штатное скрытие, release_focus и сохраняет текст. Перед стартом/сменой страницы клавиатура закрывается. Для submit хранить draft и frame/id guard, пока `profile_create_finished` не подтвердит результат; не заводить второй валидатор имён.

Поскольку Menu теперь preload'ит layout, добавить **ровно** `race_touch_layout.gd` и `race_touch_menu_layout.gd` во все пять resource списков, соответствующие audit RUNTIME_SCRIPTS и expected fixture inventory. Негативный тест отвергает похожий, но не утверждённый `scripts/race_touch_debugger.gd`; никаких prefix allowlists.

- [ ] **Step 4 — GREEN:** suites `touch_menu`, `tv_menu`, `tv_keyboard`, `race_menu`, `race_app`; Python `tests.test_multiplatform_export`, `tests.test_android_tv_export`, `tests.test_android_apk_audit`, `tests.test_verification`. Cold payload снова загружается без source cache.
- [ ] **Step 5 — commit:** только перечисленные UI/test/export-contract изменения; `git commit -m "feat: adapt Android menus and native keyboard input"`.

## Task 6: Подключение B к настоящей гонке, паузе и сохранениям

**Files:** Create `godot/tests/test_touch_app.gd`. Modify `godot/scripts/race_app.gd`, `godot/scripts/hud.gd`, `godot/scripts/main.gd`, `godot/export_presets.cfg`, `tools/audit_android_apk.py`, `tests/test_android_apk_audit.py`, `tests/test_multiplatform_export.py`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- Расширить совместимо `RaceApp.configure_platform(tv_mode: bool, android_back_notifications: bool, touch_mode: bool = false) -> void`; старые двухаргументные callers работают.
- `RaceApp.get_touch_controls() -> Control`: null вне touch; `_sync_touch_context() -> void`; `_on_touch_command(command: StringName) -> void`.
- `Hud.set_touch_mode(enabled: bool) -> void`, mobile hint/layout поверх текущего TV/desktop seam; повтор применения того же режима не портит geometry.
- `RaceApp._configure_runtime_presentation() -> void`: после добавления runtime настраивает HUD и существующий `World.apply_environment_profile(environment, true)` для touch/TV; StubRuntime без World допускается.
- App в touch создаёт один `RaceTouchControls`, `axes_changed` соединяется с `RaceInputRouter.set_touch_axes`, `controls_cleared` с `controls.reset`, команды — с приложением. Бизнес-правила/сохранения не копируются.

- [ ] **Step 1 — написать RED-тесты** `test_touch_roll_in_running_and_camera_once`, `test_touch_pause_click_through_and_background`, `test_mobile_back_ime_confirmation_priority`, `test_touch_rescue_and_result_retry_preserve_owner`, `test_non_touch_modes_have_no_overlay`, `test_touch_compatibility_environment_preserves_scene`.

```gdscript
app.configure_platform(false,true,true) # до добавления в дерево
# Fixture начинает настоящую сессию и ждёт running не более 300 physics frames.
var runtime: Node = app.get_runtime()
Events.send(Events.touch(0,controls.get_zones()[&"accelerate"].get_center(),true))
Events.send(Events.touch(1,controls.get_zones()[&"steer"].get_center(),true))
Events.send(Events.drag(1,controls.get_zones()[&"steer"].get_center()+Vector2(60,0)))
t.expect(RaceInputRouter.driving_axes().x == 1,"real race gas")
t.expect(RaceInputRouter.driving_axes().y > 0 and RaceInputRouter.driving_axes().y < 1,"fractional steering")
app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
t.expect(app.get_state().screen == "pause" and RaceInputRouter.driving_axes() == Vector2.ZERO,"background reset")
```

Проверить реальное изменение позиции/heading, а не только осей. На roll-in held touch не влияет на автоматический газ и не переносится через стартовую линию. Tap camera с synthesized mouse даёт одно mode_changed, hold/release не дают второго. Pause третьим пальцем не прокликивает Resume; после foreground остаётся pause, физика/elapsed_ms за 90 frames не меняются; старые drag не оживают, новый down тем же index работает.

Back notification+key в обоих порядках с echo закрывает только IME/диалог/историю, root exit безопасен; второй Back работает. MemoryIO result-save failure сохраняет pending run/владельца, retry не дублирует; реальный rescue после running не меняет заработанные круги/таймер, на roll-in запрещён. StubRuntime допустим только для orchestration отказов; движение/камера/rescue — настоящий runtime.

Environment assertion: настоящая touch-сцена использует LINEAR tonemap, `glow_enabled=false`, `fog_enabled=false`; применение профиля не двигает солнце/машину и не меняет число collision shapes. Desktop по-прежнему FILMIC/glow/fog с прежними коэффициентами.

- [ ] **Step 2 — RED:** импорт и `--suite touch_app`; конкретные FAIL отсутствия wiring/phase reset. Выполнить неизменённые `tv_app` и `race_app` для регрессии.
- [ ] **Step 3 — реализовать App/Hud интерфейсы.** Touch active только при `_screen=="race"` и phase roll_in/running; drive_enabled только running. При изменении контекста reset; не вызывать destructive `set_context`/clear на каждом неизменённом snapshot. Меню/результат/диалог скрывают и нейтрализуют слой. Камера вызывает существующий `World/CameraRig.cycle_mode`, Back — общую pause/navigation логику.

Первым touch Back проверить `dismiss_touch_keyboard`, затем нынешние верхние слои и coalescing native/raw Back. Root подтверждение применять к TV **или** touch. Расширить suspend condition на touch-preview, сохранив desktop Alt-Tab без новой автопаузы.

Для `--touch-preview` сохранить и временно настроить `Input.emulate_touch_from_mouse=true`, mouse-from-touch для меню и root content_scale_aspect EXPAND; при exit восстановить прежние значения. Android preset уже имеет свои overrides. Не переключать renderer в рантайме: графический preview запускается с `--rendering-method gl_compatibility`.

HUD размещается `RaceTouchLayout.apply_hud` и меняет подсказки только в touch. Обработка resize/safe area/IME снимает оси и меняет layout без потери состояния заезда. Прежний TV focus/desktop controls остаются неизменны.

В `main.gd:_setup_daylight` передавать в нынешний `apply_environment_profile` `Platform.is_tv() or Platform.is_touch()`. В App применить такой же профиль для программно инжектированного touch-режима: preview/test seam не меняет OS features. Не менять SUN_DIRECTION, light values, geometry или body physics.

Добавить **ровно** `race_touch_state.gd`, `race_touch_controls.gd` к пяти presets, TV allowlist и SDK-free fixtures; явно проверить cold payload импорт новых helpers без разогретого class cache. Mobile payload должен сам определять touch без `--touch-preview`.

- [ ] **Step 4 — GREEN:** suites `touch_app`, `touch_ui`, `touch_menu`, `touch_state`, `touch_input`, `tv_app`, `tv_rendering`, `race_app`, `race_drive`, `race_flow`; Python export/audit/verification suites. Старые физические three-lap тесты и восстановление реальных времён не ослаблять.
- [ ] **Step 5 — commit:** только перечисленные app/HUD/Environment/test/contract файлы; `git commit -m "feat: integrate touch controls with race lifecycle"`.

## Task 7: Настоящий Godot touch-preview и честная итоговая приёмка

**Files:** Modify `godot/tools/smoke_time_attack.gd`, `tests/test_verification.py`, `docs/building.md`, `README.md`, `docs/references/platforms.md`. Снимки/логи/отчёт только в ignored `.verification/`.

**Interfaces:**
- Smoke сохраняет `--save-path`, `--capture-dir`, `--source-report`, `--auto-capture`; добавляет ветку `--touch-preview` с приоритетом TV как у RacePlatform.
- Новые `_automated_touch() -> void`, `_capture_touch(label: String) -> void`; текущие desktop/TV flows и `_capture` не меняют своих ожидаемых размеров.
- Новый static `touch_capture_report(captures: Array[String], source_report: String, raw: Variant) -> Dictionary`: использует нынешний `canonical_report`; возвращает `{ok:false,error:String}` при неверном replay или `{ok:true,report:Dictionary}` с явными desktop/native статусами. Чистый контракт можно тестировать временным GDScript probe без GUI/открытия сохранений.
- Touch-снимки для 1280×720, 1600×720, 960×720. Источник результатов — существующий валидируемый `.verification/race-flow.json` или явный source-report; поздние result/HUD снимки помечены replay, не новым физическим полным заездом.

- [ ] **Step 1 — написать RED-тесты** `test_touch_smoke_requires_isolated_save`, `test_touch_auto_capture_rejects_headless_or_reused_paths`, `test_touch_smoke_requires_valid_replay_report` в `tests/test_verification.py`. Missing/relative save отвергается до открытия игры/профилей; графический capture без display/со старым save завершается nonzero с явной причиной, без скрытых engine errors. Неверный replay и статусы проверить через чистый `touch_capture_report`, а не требовать позднего result screenshot от headless запуска.

```python
def test_touch_smoke_requires_isolated_save(self):
    self._assert_smoke_requires_explicit_save_path(['--touch-preview'])
```

Временный GDScript probe вызывает `touch_capture_report([], "", {})` и ожидает `ok=false`; с валидным unit replay fixture ожидает `report.android_runtime == "not_run"`, `report.native_ime == "not_run"`, `report.desktop_touch_preview == true`. Фикстура проверяет schema, не является evidence физического проезда. В графическом flow нет валидного report — FAIL, не подстановка выдуманных времён.
- [ ] **Step 2 — RED:** `python3 -m unittest tests.test_verification -v`, увидеть конкретный FAIL отсутствующего touch flow/защиты, не сбой GUI environment.
- [ ] **Step 3 — реализовать smoke ветку.** Реальными touch events пройти пустой/выбранный профиль, ввод текста (моделируемый Unicode, не native IME), список/историю/credits, настоящий roll-in/дробный поворот, camera/pause/rescue, background/resume. Снять B HUD, pause, replay результатов/отказа записи/retry и повторную загрузку из изолированного файла. Создать `touch-preview-report.json` с capture paths, source-report и явными `desktop_touch_preview=true`, `android_runtime="not_run"`, `native_ime="not_run"`, `multitouch_source="synthetic_indices"`, без FPS-обещаний.

Не использовать `pressed.emit()` вместо touch в новом happy path; для проигрывания finish допустим нынешний StubRuntime с явной меткой. На headless проверяется отказ capture, а не утверждается существование снимков. Файл сохранения игрока никогда не открывается.

- [ ] **Step 4 — полный автоматический GREEN:** `python3 tools/verify.py --all`, подтверждены Python/Blender/import/все **22** Godot suites без engine errors. Проверить cold ZIP TV/mobile и негативные inventory mutations, все остальные результаты из реальных stdout/logs.
- [ ] **Step 5 — графическая проверка** в новом абсолютном OUT (папки создать заранее, не перезаписывать прошлые):

```bash
"$GODOT" --path godot --rendering-method gl_compatibility --script res://tools/smoke_time_attack.gd -- --touch-preview --save-path "$OUT/save.json" --capture-dir "$OUT/images" --source-report "$ROOT/.verification/race-flow.json" --auto-capture
```

Прочитать весь log, exit и report; просмотреть реальные PNG трёх aspect, минимум профили/гонка/пауза/результаты. Отдельно снять TV и desktop regression smoke их прежними командами с **другими** изолированными путями. Это не native Android и не производительность телефона.

- [ ] **Step 6 — зафиксировать фактический результат в документации.** README объясняет B, mobile preview, путь к building.md; platform report различает проверенные config/resource/headless/desktop-preview и **непроведённые в этой ревизии** native exports/runtimes. Не удалять предыдущие исторические evidence TV/macOS и не переносить их успешный статус на новую ревизию. Установки/пакетные сборки по-прежнему не выполняются.
- [ ] **Step 7 — commit и handoff:** `git diff --check`, полный review изменений/Global Constraints, выборочная staging только своих source/docs/tests, `git commit -m "test: verify touch preview and platform preparation"`. Перед завершением — verification-before-completion и требуемый выбранным workflow whole-branch review; интеграцию/push не выполнять автоматически.

## Самопроверка плана

- [x] Spec §§1–5,9–10: Task 1 обеспечивает матрицу/команды; Tasks 5/6 актуализируют общие зависимости без ослабления TV.
- [x] Spec §6: Tasks 2/3/4/6 покрывают дробные оси, ownership, cancel/границы/one-shot и интеграцию с автомобилем.
- [x] Spec §§7–8: Tasks 4/5/6 покрывают safe area/aspect, прокрутку/IME/черновик, Back/жизненный цикл/rescue/сохранения.
- [x] Spec §11: обязательные suites, cold ZIP и native not_run находятся в Tasks 1/6/7; полноценная физика остаётся существующим gate.
- [x] Каждый этап имеет явные interfaces, именованные тесты с assertions, RED/GREEN и отдельный commit; setup/docs включены в отвечающие за них deliverables.
- [x] Вектор везде x=продольная команда, y=поворот; роли/команды/metrics и сигнатуры одинаковы у производителя/потребителя.
- [x] Все пять Review Focus привязаны к собственным тестам; сценарий отсутствующей/нулевой IME не выдаётся за native IME test.
- [x] План не содержит реализации тел функций; production-код, SDK и native build команды при планировании не запускались.

## Передача на исполнение

Прочитать этот план и spec вместе. После проверки плана пользователь выбирает **Subagent-driven** или **Native**; выбор подхода «1» означал presets/команды вместо build-wrapper, **не** способ исполнения. До этого выбора реализация не начинается.
