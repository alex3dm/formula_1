# Android TV Remote Port Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Выпустить полноценный устанавливаемый APK **Race: Time Attack** для Xiaomi TV A 50 2026, проходимый только телевизионным пультом.

**Architecture:** Оставить общие RaceApp/RaceMenu, физическую TimeAttackController-сессию и RaceStore; добавить централизованный маршрутизатор ввода и TV-представление с клавиатурой. TV включается export feature `android_tv`, а desktop-проверки получают явный preview/injection seam. Собирать штатным Android Gradle template Godot 4.7.2 и проверять именно содержимое полученного APK, отдельно от запуска Android.

**Tech Stack:** Godot 4.7.2/GDScript, Python 3/unittest/stdlib, OpenJDK 17, официальный Android SDK и Gradle wrapper из matching export template; без нового runtime framework/Android-плагина.

**Spec:** `docs/superpowers/specs/2026-11-12-android-tv-remote-design.md`; базовый игровой контракт — `docs/superpowers/specs/2026-11-10-time-attack-profiles-design.md`.

## Global Constraints

- Название **`Race: Time Attack`**, application ID **`com.race.timeattack.tv`**, цель — **Xiaomi TV A 50 2026 4K Ultra HD**.
- **↑ — газ, ↓ — тормоз, ←/→ — поворот** удержанием, без автоматического газа; ↓ сохраняет существующий задний ход после остановки.
- OK выбирает в меню/переключает три камеры в гонке; Back навигирует/ставит паузу; возврат машины доступен из паузы только после подводки.
- **Compatibility / OpenGL ES 3**, viewport **1920×1080** для единственного mobile export preset `Android TV`; обычная desktop-сборка остаётся Mobile. Другие mobile presets не добавлять.
- Правила прежние: подводка **75 м/120 км/ч**, **три круга**, результат — минимум; прежние физика, частота physics, schema/ruleset, мягкие срезки/возврат и отсутствие штрафа.
- Сохранить ПК WASD/R/1/2/3/Tab/Esc, прямой запуск `main.tscn`, существующее desktop `application/config/name` и путь `user://`.
- Один самодостаточный debug-подписанный APK **ARMv7 и ARM64** для ручной установки; не tester APK, не AAB/Play/release-keystore.
- Сохранить writer lease на **127.0.0.1** и permission **INTERNET**; нет онлайн-функций/передачи истории, запросов камеры/микрофона/геолокации/общей памяти.
- Не изменять GLB/Blender/трассу/машину, особенно пользовательский untracked `blender/cars/ferrary_red.blend`; не добавлять его в коммиты.
- SDK/templates, лицензии, Gradle/Maven downloads и общие Editor Settings — **только после отдельного разрешения**; установка на устройство — отдельное разрешение.
- APK, ключи и журналы не коммитить; артефакты — `.verification/android-tv/`; проверки не используют настоящие профили пользователя.
- Все старые suite остаются обязательными; новые suite включаются в `python3 tools/verify.py --all`; редактор/desktop smoke не объявлять Android/TV-проверкой или обещанием 30 FPS.

## Review Focus

1. Один Back приходит notification + key, затем echo: один переход, без немедленного продолжения/выхода; следующий настоящий Back работает — Task 4.
2. Фокус на динамическом/последнем элементе переживает rebuild, скрытие retry и длинные списки; выбранное видно, путь к действиям остаётся — Task 2.
3. Удерживаемый газ/поворот пересекает меню, Home или reconnect: нет залипания, echo не оживляет старую команду, новое нажатие не заблокировано навсегда — Tasks 1/4.
4. Unicode-имя на границе 24 символов, дубль и отказ записи: прежний валидатор, текст остаётся, профиль появляется только после commit — Task 3.
5. APK подписан, но потерял JSON/remap/материал или содержит QA/raw assets: аудит отклоняет его; соседний PCK/редакторский cache не заменяют доказательство — Tasks 6/7.

---

## Порядок, границы и карта файлов

**Статус:** пользователь запросил выполнение плана словом «выполнить»; начато Native-исполнение в изолированном worktree 2026-11-12. SDK/setup, лицензии, общие Editor Settings и установка на устройство всё ещё требуют отдельного разрешения. На момент планирования JDK 17.0.15 есть, SDK и matching 4.7.2 templates не найдены.

Это один связанный порт: ввод, фокус, lifecycle и экспорт нужны одному игровому APK. Зависимости: 1 → 2 → 3 → 4; 1 → 5; 2/3/5 → 6 → 7; все → 8. Не запускать изменяющие общий InputMap/UI задачи параллельно.

**До Task 1 при исполнении:** после выбора пользователем метода вызвать using-git-worktrees, подготовить изолированный execution worktree и запустить существующий baseline gate. Не откладывать изоляцию до сборки и не переносить/удалять пользовательский untracked `.blend`. Сейчас, при написании плана, worktree не создавать.

| Файлы | Ответственность |
|---|---|
| `godot/scripts/race_platform.gd` | Выбор TV по feature/явному preview; не определяет модель ТВ по разрешению. |
| `godot/scripts/race_input.gd`, `godot/project.godot` | Autoload `RaceInputRouter`: InputMap, свежие нажатия, очистка/изоляция удержания. |
| `godot/scripts/test_vehicle.gd`, `time_attack_controller.gd`, `camera_rig.gd` | Использовать общий ввод; физические формулы/QA control seam не менять. |
| `godot/scripts/race_tv_layout.gd`, `race_menu.gd` | TV-геометрия/фокус отдельно от общего текста, сигналов и данных меню. |
| `godot/scripts/race_name_keyboard.gd` | Только редактирование и фокус клавиш; не создаёт профиль/не пишет файлы. |
| `godot/scripts/race_app.gd`, `hud.gd` | Оркестрация Back/lifecycle/recovery и TV-подсказки; общий store/session. |
| `godot/scripts/main.gd` | Узкая TV-адаптация Environment, без изменения геометрии/движения. |
| `godot/assets/legal/third_party_notices.txt` | Офлайн-копия `THIRD_PARTY_NOTICES.md`, синхронность проверяется тестом. |
| `godot/assets/branding/{icon.svg,tv_banner.svg,tv_banner.png}` | Авторские launcher-изображения; PNG-баннер 320×180. |
| `godot/export_presets.cfg`, `tools/prepare_android_tv.py` | TV-pакет и воспроизводимый overlay официального generated Android template. |
| `tools/audit_android_apk.py`, `tools/android_payload_probe.gd` | Подпись/manifest/ABI/inventory и загрузка действительного APK payload. |
| `godot/tests/fixtures/tv_events.gd`, `godot/tests/test_tv_*.gd` | Изолированные behavioral TV suite; без mock-копий правил игры. |
| `tests/test_android_tv_export.py`, `tests/test_android_apk_audit.py` | SDK-free негативные проверки конфигурации, overlay и аудитора. |
| `docs/android-tv.md` | Setup/build/install/update/remote acceptance; фактические результаты в ignored report. |

Существующие `godot/scenes/race_app.tscn`, `race_menu.tscn`, `main.tscn` остаются entry points: UI и сейчас строится кодом. Не создавать параллельные TV RaceStore/Session/App.

### Общие команды и тестовые соглашения

Из корня репозитория; перед первым запуском определить `GODOT`/`BLENDER` через PATH или существующие приложения, не устанавливая их автоматически. На этой машине Godot: `/Applications/Godot.app/Contents/MacOS/Godot`.

```bash
export GODOT="/Applications/Godot.app/Contents/MacOS/Godot"
"$GODOT" --version
"$GODOT" --headless --path godot --import
"$GODOT" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite tv_input
python3 tools/verify.py --all
```

Новая suite регистрируется в `godot/tests/run_all.gd:4` и `tools/verify.py:11-15` **вместе с первым тестом**, не пустым placeholder. Новые имена: `tv_input`, `tv_menu`, `tv_keyboard`, `tv_app`, `tv_rendering`; итог — 17 обязательных suite, старые 12 не удаляются. `SUITE <name>: PASSED (N checks)` с N>0 и отсутствие engine errors обязательны; нулевой exit сам по себе недостаточен.

В существующем формате `run(tree: SceneTree, t: RefCounted) -> void` выделять именованные тестовые методы. Snippet ниже — фрагмент такого метода; `t.expect` — настоящий TestHelpers, не голый `assert`, который исчезает в release. Каждый RED должен быть отсутствующим поведением, не опечаткой/сломавшимся fixture. Если feature ещё не создан, временный минимальный callable stub допустим лишь для наблюдения поведенческого RED.

## Task 1: Центральный ввод без утечки удержания, прежние ПК-управления

**Files:** Create `godot/scripts/race_platform.gd`, `godot/scripts/race_input.gd`, `godot/tests/fixtures/tv_events.gd`, `godot/tests/test_tv_input.gd`. Modify `godot/project.godot`, `godot/scripts/test_vehicle.gd:28-43,110-119`, `godot/scripts/time_attack_controller.gd:74-88,129-137`, `godot/scripts/camera_rig.gd:13-23,47-60`, `godot/tests/run_all.gd`, `tools/verify.py`, `tests/test_verification.py`.

**Interfaces:**
- `RacePlatform extends RefCounted`, static `is_tv() -> bool`: `OS.has_feature("android_tv")` или user arg `--tv-preview`; не подделывать OS features. Static `uses_android_back() -> bool`: настоящее `OS.has_feature("android")`, независимо от preview.
- Autoload **`RaceInputRouter`**, script class **`RaceInput`**: `install_actions(tv_mode: bool) -> void`, `set_driving_enabled(enabled: bool) -> void`, `is_driving_enabled() -> bool`, `clear_held() -> void`, `driving_axes() -> Vector2` (x=brake→gas, y=left→right), `accept_once(event: InputEvent, action: StringName) -> bool`. По умолчанию driving enabled для прямой QA-сцены без RaceApp.
- Fixture `tv_events.gd`: static `key(code: int, pressed: bool, echo: bool = false, physical: bool = false) -> InputEventKey`, `joy(button: int, pressed: bool, device: int = 0) -> InputEventJoypadButton`, `tap_key(tree: SceneTree, code: int) -> void`, `tap_joy(tree: SceneTree, button: int) -> void`; taps отправляют press/frame/release/frame через `Input.parse_input_event`.

- [ ] **Step 1 — тесты:** `test_tv_axes_release_and_opposites`, `test_fresh_edge_and_context_boundary`, `test_desktop_and_direct_world_controls`. Снимать/восстанавливать изменённые InputMap events и held state в fixture; вызывать также действительные `_physics_process`/input callbacks, не только inspect bindings.

```gdscript
Input.parse_input_event(Events.key(KEY_UP,true)) # logical-only, physical=0
Input.parse_input_event(Events.key(KEY_LEFT,true))
t.expect(RaceInputRouter.driving_axes() == Vector2(1,-1), "gas + turn")
Input.parse_input_event(Events.key(KEY_DOWN,true))
t.expect(RaceInputRouter.driving_axes().x == 0, "opposing gas/brake")
RaceInputRouter.clear_held()
Input.parse_input_event(Events.key(KEY_UP,true,true))
t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO, "echo cannot revive old gas")
Input.parse_input_event(Events.key(KEY_UP,false))
Input.parse_input_event(Events.key(KEY_UP,true))
t.expect(RaceInputRouter.driving_axes().x == 1, "fresh press works")
```

Проверить key и joy D-pad, left+right, отпускание, >120 physics frames нормального удержания без таймаута; физические W/S/A/D и `Input.action_press` остаются рабочими. OK press/repeat/release даёт ровно одну смену камеры, следующий press — следующую; меню не меняет камеру. Проверка UI accept должна отвергать echo до GUI, не только в обработчике камеры.

- [ ] **Step 2 — RED:** импорт и `--suite tv_input`; увидеть конкретные FAIL про neutral axes/edges. Не чинить это изменением физики или удалением старых input assertions.
- [ ] **Step 3 — реализация:** централизовать прежние action names `vehicle_accelerate`, `vehicle_brake_reverse`, `vehicle_left`, `vehicle_right`, `vehicle_reset`, `camera_top/chase/cockpit/cycle`; добавить `race_back`. TV добавляет logical arrows и `JOY_BUTTON_DPAD_*`, Enter/KP Enter/`JOY_BUTTON_A` к `camera_cycle` и UI accept, Escape/`JOY_BUTTON_B`/`JOY_BUTTON_BACK` к Back/cancel. Не использовать Android integer keycodes как Godot keycodes. Сохранять существующие events, добавлять идемпотентно, учитывать только собственные TV-добавления при отключении тестового режима.

Autoload устанавливает actions до main scene, включая прямую QA-сцену. Удалить распределённую регистрацию из vehicle/camera. Удержание/edge latch учитывает источник/device и release: release одного источника не стирает независимый действующий источник той же оси. `clear_held` нейтрализует все старые команды и не позволяет echo оживить их до нового настоящего press. `set_driving_enabled(false)` блокирует только гонку, не GUI; при включении очищает меню-нажатия. Сохранить тестовый `player_input_enabled=false`/`TestVehicle.set_controls` seam. Перевести камеру на общий key/joy callback; ПК `_unhandled_key_input` при необходимости оставить forwarding-compatible без двойного исполнения. В повторяющихся OK/cancel событиях ставить handled **до GUI**, направления не гасить; запись raw transition не должна заранее «съедать» fresh edge последующего consumer.

Новые autoload dependencies добавить к копируемым файлам маленьких временных проектов в `tests/test_verification.py:115-154`; иначе characterization runner-тесты будут ломаться до выполнения своей suite. В autoload использовать явный preload платформенного helper, не зависимость от уже прогретого editor class cache.

- [ ] **Step 4 — GREEN:** `tv_input`, `vehicle`, `cameras`, `race_drive` тем же Godot command; `python3 -m unittest tests.test_verification -v`. После cleanup следующий desktop suite видит прежний InputMap/нейтральное состояние.
- [ ] **Step 5 — commit:** добавить только перечисленные source/test/gate файлы; `git commit -m "feat: centralize desktop and TV remote input"`.

## Task 2: TV-меню, видимый фокус и офлайн-авторство

**Files:** Create `godot/scripts/race_tv_layout.gd`, `godot/assets/legal/third_party_notices.txt`, `godot/tests/test_tv_menu.gd`. Modify `godot/scripts/race_menu.gd:55-89,90-169,176-265,278-335`, `godot/tests/run_all.gd`, `tools/verify.py`; extend `godot/tests/fixtures/tv_events.gd` только общими input helpers при необходимости.

**Interfaces:**
- `RaceMenu.configure_tv(enabled: bool) -> void` до `_ready`; без вызова использует `RacePlatform.is_tv()`.
- `RaceTvLayout extends RefCounted`, static `apply(menu: Control) -> void`, `focus_page(menu: Control, page: StringName, preferred: StringName = &"") -> void`: presentation/focus only, не Store/Session.
- `RaceMenu.close_top_layer() -> bool`: закрывает keyboard/credits, возвращает true при обработке; confirmation обрабатывает RaceApp. `show_pause(can_rescue: bool = false) -> void` совместим со старым вызовом.
- Существующие сигналы/`show_profiles`, `show_result`, `show_history`, `show_load_error` сохраняются. Новые кнопки `ProfilePage/CreditsButton`, `ProfilePage/QuitButton`, `PausePage/RescueButton`; `rescue_requested()` добавляется сейчас, подключается Task 4.

- [ ] **Step 1 — тесты:** `test_tv_focus_defaults_and_graph`, `test_long_lists_follow_visible_focus`, `test_rebuild_and_hidden_retry_focus`, `test_safe_confirmation_and_offline_credits`. Использовать реальные input taps/`Viewport.gui_get_focus_owner`, а не `pressed.emit()` вместо навигации.

```gdscript
menu.show_profiles([], "")
await tree.process_frame
t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/CreateButton"), "empty default")
menu.show_profiles(profiles, "ivan")
await tree.process_frame
t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/StartButton"), "selected default")
menu.show_confirmation("Проверка")
await tree.process_frame
t.expect(menu.get_node("ConfirmDialog").get_cancel_button().has_focus(), "stay is safe default")
```

Fixture создаёт 60 профилей и 80 действительных трёхкруговых history rows. После каждого D-pad шага проверять valid/visible focus активной страницы и пересечение **всего rect выбранной строки** с viewport ScrollContainer; дойти до последнего элемента и обратно к действиям. После выбора профильные строки пересоздаются: восстановить по `driver_id`, не по freed instance. После истории вернуть focus открывшей кнопке; после успешного retry скрытая кнопка теряет focus в пользу Repeat. Показать long error/24-character name при 1920×1080 и 1280×720, кнопки/подсказки не перекрыты. В credits доступны полный текст/скролл/Back, без вызова внешнего браузера.

- [ ] **Step 2 — RED:** `--suite tv_menu`; исходные labels истории не могут получить фокус, default focus/следящая прокрутка отсутствуют. Сохранить старый `race_menu` suite.
- [ ] **Step 3 — реализация:** TV layout с безопасными краями 5%, тёмными панелями, светлой рамкой минимум 3 px, бирюзовым выделением **выбранного** профиля, крупными временем/кнопками. Разделить `_layout` на существующий desktop и TV helper, не переписывать общий рендер данных. Удалить зависимость layout от `_pages.size()==5`, поскольку добавится credits page.

Явный focus graph: profiles rows ↑/↓, → к Start; колонка Create/Start/History/Credits/Quit ↑/↓, ← к выбранной/первой строке. History rows — focusable Control с не-focusable cells, ↑/↓ по строкам, на границе к Back; Back возвращает к последней строке. Results — Retry (если visible), Repeat, History, Profiles. Pause — Resume, Rescue (если enabled), Restart, Profiles, Quit. Ошибка загрузки — Retry/Quit. Все неактивные/декоративные Controls исключены; graph перестраивается после динамических изменений. Оба ScrollContainer включают `follow_focus`; deferred scroll ждёт layout frame перед `ensure_control_visible`. Focus origin хранить стабильным node key/driver_id, не Node reference; первый вход сохраняет утверждённый default.

Credits page получает текст из legal asset + `Engine.get_license_text()`, `get_license_info()` и `get_copyright_info()`; сделать текст читаемым по focusable разделам/страницам и добавить Back. Краткие OSM/dark_igorek/CC BY/ODbL строки остаются. TV-нажатие ссылок не запускает браузер; desktop поведение не менять. Копия legal asset должна точно совпадать с root notice, в том числе оговорки о неиспользуемых моделях.

- [ ] **Step 4 — GREEN:** `tv_menu`, `race_menu` и `race_app`; отдельно видимый desktop TV-preview через Task 8. Все focus assertions после ожидаемого frame; не добавлять arbitrary sleep.
- [ ] **Step 5 — commit:** только menu/layout/legal/tests/gate; `git commit -m "feat: add focus-safe Android TV menus and offline credits"`.

## Task 3: Полностью пультовая клавиатура и подтверждённое создание профиля

**Files:** Create `godot/scripts/race_name_keyboard.gd`, `godot/tests/test_tv_keyboard.gd`. Modify `godot/scripts/race_menu.gd` (Create/overlay), `godot/scripts/race_app.gd:74-79`, `godot/tests/run_all.gd`, `tools/verify.py`. Use existing `godot/scripts/race_records.gd`, `godot/scripts/race_store.gd`, `godot/tests/fixtures/race_memory_io.gd` unchanged.

**Interfaces:**
- `RaceNameKeyboard extends Control`: signals `submitted(raw_name: String)`, `cancelled()`; `open(initial_text: String = "") -> void`, `show_error(message: String) -> void`, `get_text() -> String`, `cancel() -> void`.
- `RaceMenu.profile_create_finished(result: Dictionary) -> void` consumes результат существующего `RaceStore.create_profile`; исходный `profile_create_requested(name: String)` остаётся единственным запросом к приложению.
- `RaceApp.create_profile(raw_name: String) -> Dictionary` возвращает прежний result; после `_render_profiles` передаёт его в `profile_create_finished`. Успех закрывает клавиатуру, ошибка сохраняет overlay/text и видимый путь к повтору/отмене.

- [ ] **Step 1 — тесты:** `test_remote_cyrillic_latin_digits_and_edit`, `test_unicode_name_limits_use_store`, `test_failed_create_preserves_text_and_retry`, `test_cancel_and_repeat_do_not_create`. Реальные D-pad/OK, не присваивание text в обход клавиатуры для happy path.

```gdscript
# Имя набрано пультом; IO fixture отклоняет следующую транзакцию создания.
var before: int = store.snapshot().profiles.size()
await Events.tap_key(tree, KEY_ENTER) # сфокусированное «Готово»
t.expect(store.snapshot().profiles.size() == before, "no optimistic profile")
t.expect(keyboard.visible and keyboard.get_text() == "Ёж7", "keep failed draft")
await Events.tap_key(tree, KEY_ENTER) # следующий commit разрешён
t.expect(store.snapshot().profiles.size() == before+1 and not keyboard.visible, "one saved profile")
```

Дополнительно `"А".repeat(24)` допустимо, 25-й символ кнопкой не добавляется; pre-existing Unicode/emoji-имя не переписывается. Пробелы нормализует только existing store/records; blank/control-char/duplicate `ИВАН` против `Иван` отклоняются там. Программно переданное 25-character имя всё ещё отвергается store. Back/cancel не создаёт профиль; hold OK/echo не печатает много символов и не закрывает следующий экран. В меню/keyboard driving axes равны ZERO.

- [ ] **Step 2 — RED:** `--suite tv_keyboard`; отсутствие overlay/сохранённого draft после IO-error должно наблюдаться как FAIL. Для IO-error использовать существующий `race_memory_io.gd`, не реальный диск.
- [ ] **Step 3 — реализация:** небольшая grid-клавиатура: русские буквы включая Ё/ё, латиница, цифры; layout toggle RU/EN, регистр, Space, Delete, Done, Cancel. На открытии focus на первой букве; служебные клавиши доступны из всех рядов, Back отменяет верхний слой и возвращает Create focus. Не вызывать системную IME; desktop LineEdit оставить без изменения. Единственный ограничитель ввода — 24 Unicode codepoints, валидация/дубли/commit — прежний store. Не закрывать клавиатуру при `submitted` до результата приложения, не пересоздавать её при profile-list rebuild.
- [ ] **Step 4 — GREEN:** `tv_keyboard`, `tv_menu`, `race_app`, `race_records`, `race_store`; errors/retry не добавляют два профиля или чужую историю.
- [ ] **Step 5 — commit:** keyboard/menu/app/tests/gate; `git commit -m "feat: add remote-only driver name entry"`.

## Task 4: Back, Home/сон/reconnect, пауза и локальное спасение

**Files:** Create `godot/tests/test_tv_app.gd`. Modify `godot/scripts/race_app.gd:23-47,112-114,158-257`, `godot/scripts/time_attack_controller.gd:129-137`, `godot/scripts/race_menu.gd` (pause/close overlay), `godot/scripts/hud.gd`, `godot/tests/test_race_app.gd` (compatible StubRuntime), `godot/tests/test_race_drive.gd`, `godot/tests/test_race_flow.gd`, `godot/tools/smoke_time_attack.gd`, `tests/test_verification.py`, `godot/tests/run_all.gd`, `tools/verify.py`.

**Interfaces:**
- Сохранить `RaceApp.configure(store: RefCounted, runtime_factory: Callable = Callable()) -> void`. Добавить отдельный pre-tree `configure_platform(tv_mode: bool, android_back_notifications: bool) -> void`; default от RacePlatform. Menu конфигурировать в `_enter_tree`, **до** готовности дочернего Menu.
- `RaceApp.handle_back() -> void`, `rescue_from_pause() -> Dictionary`; `get_state()` сохраняет существующие keys. `_unhandled_key_input` совместим с прежними тестами и делегирует общий route, не является вторым исполнителем события.
- Общий private `_route_back_event(event: InputEvent, source_viewport: Viewport) -> void` используется и основным viewport, и `ConfirmDialog.window_input`; handled выставляется на viewport, действительно получившем event.
- `Hud.set_tv_mode(enabled: bool) -> void`; `TimeAttackController.set_paused(paused: bool) -> void` сохраняет интерфейс и при паузе нейтрализует car controls без сброса скорости/кругов.
- StubRuntime дополнить `request_rescue() -> void`, счётчиком спасений и восстановлением исходной running/roll_in фазы после pause; не заменять им реальные physics-тесты.

- [ ] **Step 1 — тесты:** `test_android_back_pair_echo_and_next_press`, `test_back_top_layer_and_safe_root_exit`, `test_background_and_reconnect_clear_controls`, `test_pause_rescue_eligibility_and_progress`. С notification/key парой проверить оба порядка в одной обработке, несколько echo/notification, release и следующий press; отдельно notification-only без key.

```gdscript
app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
Input.parse_input_event(Events.key(KEY_ESCAPE,true))
await tree.process_frame
t.expect(app.get_state().screen == "pause", "one physical Back, not pause then resume")
app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
Input.parse_input_event(Events.key(KEY_ESCAPE,true,true))
await tree.process_frame
t.expect(app.get_state().screen == "pause", "held Back cannot resume")
Input.parse_input_event(Events.key(KEY_ESCAPE,false))
await Events.tap_key(tree, KEY_ESCAPE)
t.expect(app.get_state().screen == "race", "next real press resumes")
```

Реальный runtime: запомнить running snapshot, пауза, 90 physics frames без изменения elapsed/position, Home/focus loss/resume оставляет pause, не продолжает автоматически. В roll_in Rescue disabled и вызов возвращает `{ok:false,error:...}`. В running-паузе OK Rescue возобновляет и вызывает ровно одно существующее `request_rescue`; owner/lap/times не меняются, elapsed не уменьшается. Pending save/error/history/confirmation переживают background без discard. Native notification не должна обходить safe Cancel в ConfirmationDialog: тестировать действительный focused subwindow, не только прямой вызов функции. В `tests/test_verification.py` добавить `test_tv_smoke_requires_isolated_save`: вызов smoke с `--tv-preview` и отсутствующим/относительным save-path nonzero, с исходным diagnostic, до открытия store.

- [ ] **Step 2 — RED:** `tv_app`, затем новые случаи `race_drive`/`race_flow`. Сначала увидеть двойной/необработанный Back и отсутствие rescue; не сокращать гонку до mock finish.
- [ ] **Step 3 — реализация:** сохранить/восстановить на exit оба `SceneTree.auto_accept_quit` и `quit_on_go_back`, отключив автоматический Back exit. Верхний route: confirm→Cancel; keyboard/credits→close; race→pause; pause→resume; history→исходные profiles/results; results→прежняя защита pending; profiles/load_error→подтверждение выхода. На TV root и кнопка Quit всегда требуют safe confirmation. Window close на ПК сохраняет существующий контракт. Power/Home/volume/mic не маппить.

**Конкретный алгоритм Back:** в stock 4.7.2 native handler посылает GO_BACK notification **до** raw key, включая repeated pressed events. Notification ставит pending request на deferred flush; matching raw Back (key/joy, также echo/release) снимает этот pending. Свежий raw press выполняет `handle_back` через общий edge latch ровно один раз, echo/repeat/held — нет. Notification-only flush выполняет одно действие только если нет уже удерживаемого/обработанного raw Back; несколько pending notifications объединяются. Raw Back обрабатывать до GUI и помечать handled, иначе встроенный ui_cancel диалога выполнит второе действие. Подключить также `ConfirmDialog.window_input`: subwindow имеет отдельный viewport, одного root `_input` недостаточно. Нельзя решать это произвольным миллисекундным cooldown, который теряет следующий настоящий tap. Сохранить поведение при key-first/notification-second; source-order тест не должен зависеть от реального Android для воспроизведения.

При `NOTIFICATION_APPLICATION_FOCUS_OUT`/`NOTIFICATION_APPLICATION_PAUSED` и disconnect joy device очистить Router и команды машины, активную гонку/подводку поставить на паузу. Reconnect/focus-in/resumed не включают гонку. Запоминать фазу **до первой паузы**, не перетирать её повторным уведомлением: Rescue доступен только если она running. `rescue_from_pause` проверяет eligibility, делает resume, затем существующий runtime rescue, а не наоборот. Все profile/results/pause transitions закрывают driving gate; race transition открывает его с очисткой меню-нажатий. App сохраняет исходный driving gate и восстанавливает при exit с очищенным held state; тесты восстанавливают также bindings. `Hud` показывает TV-раскладку и «Вернуть на трассу — в паузе», RaceMenu — «Сохранено на этом устройстве», не R/Esc/«компьютере» в TV.

Для физического доказательства параметризовать существующий полный flow так, чтобы **старый strict continuous вариант остался неизменным**, а второй TV-вариант сделал реальную паузу/Home/Resume/Rescue после подводки и затем физически проехал три круга. Снимать distance/teleport audit после единственного разрешённого rescue; больше reset/rescue запрещены. Артефакт второго варианта `.verification/android-tv/tv-race-flow.json`; те же проверки >0 времени, ровно один finish, три полных физических круга, original owner и восстановленные actual times. Не добавлять fabricated measured laps; не ослаблять существующий race_flow gate/timeout без измеренного основания.

Расширить существующий `godot/tools/smoke_time_attack.gd` TV-веткой: `--tv-preview`, тот же обязательный isolated `--save-path` и `--capture-dir`. ТВ-сценарий использует реальные input events для профилей/клавиатуры/истории/confirmation, не desktop-only LineEdit paths; новый draft/IO failure и credits тоже захватываются. Общие camera/capture/report helpers переиспользовать. Desktop auto-capture не менять; result replay остаётся явно помеченным replay. Этот инструмент остаётся исключённым из APK.

- [ ] **Step 4 — GREEN:** `tv_app`, `race_app`, `race_drive`, `race_flow`; `python3 -m unittest tests.test_verification -v`. Старая гонка без спасения и новый TV-flow обе проходят; graphical smoke запускается в Task 8. В конце каждого теста отключить сигналы, очистить held и `tree.paused`, освободить isolated store.
- [ ] **Step 5 — commit:** app/runtime/HUD/menu/test/gate файлы; `git commit -m "feat: handle TV Back lifecycle and pause recovery"`.

## Task 5: TV-only Compatibility, сохранение desktop и внешнего вида сцены

**Files:** Create `godot/tests/test_tv_rendering.gd`. Modify `godot/project.godot:11-28`, `godot/scripts/main.gd:133-173`, `godot/tests/run_all.gd`, `tools/verify.py`.

**Interfaces:** `main.gd.apply_environment_profile(environment: Environment, tv_mode: bool) -> void` вызывается из `_setup_daylight`; только renderer-specific Environment properties. RacePlatform из Task 1 выбирает TV; для unit test функция принимает bool явно.

- [ ] **Step 1 — тесты:** `test_tv_environment_avoids_unsupported_effects`, `test_desktop_profile_and_save_name_unchanged`. Проверить реальные `WorldEnvironment`/viewport и исходные project settings; export-profile факт затем дополнительно проверит Task 7.

```gdscript
world.apply_environment_profile(environment,true)
t.expect(not environment.glow_enabled and not environment.fog_enabled, "TV profile")
t.expect(environment.tonemap_mode == Environment.TONE_MAPPER_LINEAR, "compatible tonemap")
t.expect(ProjectSettings.get_setting("application/config/name") == "Сочи Автодром — реконструкция 2021", "desktop save identity")
t.expect(ProjectSettings.get_setting("rendering/renderer/rendering_method") == "mobile", "desktop renderer")
```

Desktop остаётся filmic/glow/fog с прежними значениями и теми же светом/sky. В обоих вариантах те же imported track, car, collision bodies и физические параметры. Тест не должен считать headless renderer доказательством GLES-вывода.

- [ ] **Step 2 — RED:** `--suite tv_rendering`; новая функция/override ещё не задаёт TV-профиль. Старые daylight/camera assertions не удалять.
- [ ] **Step 3 — реализация:** добавить `config/name.android_tv="Race: Time Attack"`, fullscreen/landscape overrides только с `android_tv`; viewport 1920×1080/stretch viewport оставить. Задать `renderer/rendering_method.android_tv="gl_compatibility"` для exported runtime и `renderer/rendering_method.mobile="gl_compatibility"` для native Android exporter, который читает именно mobile setting; основной `renderer/rendering_method="mobile"` не менять. Это platform override для единственного mobile preset — Android TV, не смена desktop renderer. **Не** использовать `.mobile.android_tv`: Godot разбирает feature suffixes как альтернативы, а не вложенную AND-ветку. Проверить через matching exporter/manifest metadata в Tasks 6/7, что TV требует GLES, desktop остаётся Mobile и нет другого mobile preset, который неявно получит эти настройки. В TV отключить glow/fog и использовать linear tonemap; не менять mesh/material assets, sun/collision/физику. Никаких новых LOD/понижения разрешения без отдельного согласования.
- [ ] **Step 4 — GREEN:** `tv_rendering`, `integration`, `cameras`; в Task 8 выполнить видимый GPU smoke `--rendering-method gl_compatibility -- --tv-preview`, desktop Mobile smoke отдельно.
- [ ] **Step 5 — commit:** project/main/tests/gate; `git commit -m "feat: add isolated Android TV graphics profile"`.

## Task 6: Экспортный профиль, TV launcher/banner и воспроизводимый template overlay

**Files:** Create `godot/export_presets.cfg`, `godot/assets/branding/icon.svg`, `godot/assets/branding/tv_banner.svg`, `godot/assets/branding/tv_banner.png`, `tools/prepare_android_tv.py`, `tests/test_android_tv_export.py`, `docs/android-tv.md`. Modify `.gitignore`, `tests/test_verification.py` только для обязательных новых suite assertions.

**Interfaces:**
- `prepare_android_tv.apply_tv_overlay(build_dir: Path, banner: Path) -> None`: изменяет только generated `src/main/AndroidManifest.xml` и копирует `src/main/res/drawable/tv_banner.png`; идемпотентно, сохраняет остальные nodes/attributes. CLI: `python3 tools/prepare_android_tv.py --build-dir godot/android/build --banner godot/assets/branding/tv_banner.png`.
- Preset name **`Android TV`**, custom features **`android_tv`**; обычная команда Godot `--export-debug "Android TV" <absolute.apk>`. Не создавать собственный APK signer/движок.

- [ ] **Step 1 — тесты:** `test_tv_preset_identity_abi_features_and_filters`, `test_overlay_preserves_template_and_is_idempotent`, `test_no_private_paths_keys_or_raw_assets`, `test_legal_asset_matches_root`. Загружать preset настоящим Godot ConfigFile либо строгим совместимым parser fixture; не принимать comments за значения. XML overlay проверять на временной копии минимального **реального** manifest release 4.7.2.

```python
self.assertEqual(options['package/unique_name'], 'com.race.timeattack.tv')
self.assertEqual(options['package/name'], 'Race: Time Attack')
self.assertTrue(options['gradle_build/use_gradle_build'])
self.assertTrue(options['package/show_in_android_tv'])
self.assertTrue(options['architectures/armeabi-v7a'])
self.assertTrue(options['architectures/arm64-v8a'])
# Повтор overlay не удаляет activity/intent-filter и не дублирует uses-feature.
```

В отрицательных fixtures выключить нужный ABI, убрать JSON include, добавить permissions камеры, посторонний non-TV mobile preset или абсолютный private path: должен быть конкретный FAIL. Проверить `tools.verify.REQUIRED_GODOT_SUITES` содержит все пять новых suite и отклоняет пропуск каждой.

- [ ] **Step 2 — RED:** `python3 -m unittest tests.test_android_tv_export -v`; ожидаемые провалы отсутствующего preset/overlay, не попытка скачать SDK.
- [ ] **Step 3 — реализация:** Android APK, `package/signed=true`, `gradle_build/use_gradle_build=true`, APK export format, `gradle_build/min_sdk="24"`, `gradle_build/target_sdk="36"`, version code 1/name `0.1.0-tv1`; ARM32/64 true, x86 variants false. `package/show_in_android_tv=true`, `package/show_as_launcher_app=false`, `screen/immersive_mode=true`. Значения/option names сверить по 4.7.2 exporter; root project config/name не переименовывать. Иконка без чужих логотипов; banner PNG 320×180 содержит читаемое **Race: Time Attack**, дизайн тёмный/бирюзовый.

Overlay добавляет application `android:banner="@drawable/tv_banner"`, `android.hardware.touchscreen required=false`, `android.hardware.gamepad required=false`, `android.software.leanback required=true`; не правит generated debug/release manifest, перезаписываемый exporter. Launcher category штатно добавляет Godot preset. INTERNET включён, sensitive permissions выключены; loopback lease не заменяется обходом. Переключение GLES должно исключить required Vulkan из итогового manifest.

Ресурсы выбирать dependency closure игровых сцен + явно динамический TrackLoader GLB, McLaren и его используемые текстуры; JSON/legal txt включать non-resource filter. Не экспортировать все assets без разбора: исключить `tests/`, `tools/`, backups, QA-отчёты, raw Mercedes/unused Mercedes GLB/textures, SDK/template/build/cache/ключи. Exclude-фильтр не должен отрезать `.godot/imported` используемых ресурсов. В preset хранить только относительные project paths, не secrets. Добавить игнорирование `godot/android/`, `.gradle/`, export credentials и keystore-файлов; `.verification/` уже ignored.

В `docs/android-tv.md` зафиксировать official setup/template/overlay/build команды и version manifest: точный **4.7.2-stable** `config.gradle` задаёт Java17/API36/Build-Tools36.1.0/NDK29.0.14206865. NDK устанавливать лишь если stock Gradle path требует его; CMake не добавлять по старой справке. Подготовка vendor template и Gradle downloads относятся к gate Task 8, сейчас их не выполнять. Generated vendor/build файлы не коммитить: воспроизводимость через matching template + маленький overlay, не vendoring движка.

- [ ] **Step 4 — GREEN:** `python3 -m unittest tests.test_android_tv_export tests.test_verification -v`, import и `resource_path_errors` через обычный gate. SDK-free tests не объявляют настоящий Android export успешным.
- [ ] **Step 5 — commit:** preset/branding/prepare/tests/guide/gitignore; `git commit -m "build: define Android TV APK export and launcher assets"`.

## Task 7: Fail-closed аудит именно APK и загрузка его ресурсов

**Files:** Create `tools/audit_android_apk.py`, `tools/android_payload_probe.gd`, `tests/test_android_apk_audit.py`. Modify `docs/android-tv.md`. Probe вне `godot/`, в APK не входит.

**Interfaces:**
- `manifest_errors(badging: str, xmltree: str, permissions: str) -> list[str]`, `payload_entry_errors(names: list[str]) -> list[str]`, `extract_payload(apk: Path, destination: Path) -> None` в `tools/audit_android_apk.py`.
- `audit(apk: Path, *, sdk: Path, godot: Path, out: Path) -> dict`: failure — nonzero CLI + сохранённые причины/logs; success report ниже. CLI `python3 tools/audit_android_apk.py --apk <absolute.apk> --sdk <sdk-root> --godot <godot-executable> --out <new-report-directory>`.
- Payload probe CLI: `<godot> --headless --rendering-method gl_compatibility --path <extracted-assets> --script <absolute tools/android_payload_probe.gd> -- --save-path <isolated-absolute.json> --report <absolute-report.json>`; success marker `ANDROID PAYLOAD: PASSED`, exit 0, содержательный report.

- [ ] **Step 1 — тесты:** `test_rejects_wrong_manifest_signature_or_abi`, `test_rejects_missing_manifest_remap_and_forbidden_entries`, `test_extract_rejects_traversal_duplicates_and_nonempty_destination`, `test_zero_exit_without_payload_marker_is_failure`. Мини-APK создаются stdlib zipfile; SDK subprocesses подменяются только в unit tests, не в поставочном аудите.

```python
self.assertTrue(payload_entry_errors(['assets/project.binary']))
self.assertTrue(payload_entry_errors(valid_names + ['assets/tests/test_race_app.gd']))
self.assertTrue(manifest_errors(wrong_id_badging, valid_xmltree, valid_permissions))
# No apksigner, invalid signature, absent ARM32, missing probe marker, SCRIPT ERROR
# — каждый случай обязан вернуть nonzero, без PASS/поддельного пустого отчёта.
```

В integration fixtures пробовать потерянный track JSON и отсутствующую цель imported-resource remap. Проверка zip-name наличия исходного `.glb` не заменяет реальную загрузку экспортированного ресурса. Запретить fallback к `godot/assets` и соседнему `--export-pack`.

- [ ] **Step 2 — RED:** `python3 -m unittest tests.test_android_apk_audit -v`; ожидаемые FAIL missing validator/fail-open. Не добавлять успешные canned logs в реальную ветку CLI.
- [ ] **Step 3 — реализация:** использовать SDK Build-Tools matching template: `apksigner verify --verbose --print-certs`, `aapt2 dump badging`, `aapt2 dump xmltree <apk> --file AndroidManifest.xml`, `aapt2 dump permissions`. Сохранить stdout/stderr/exit, проверять также `tools.verify.check_process`; не делать pipeline, скрывающий export/tool exit. `zipalign -c -P 16 -v 4 <apk>` — дополнительная проверка native alignment.

Manifest: package/name, min24/target36, MAIN + LEANBACK_LAUNCHER на корректном activity/alias, banner существует, landscape/fullscreen, touchscreen/gamepad не required, GLES3 required, Vulkan не required, разрешения без sensitive extras. Интернет ожидаем для loopback, не диагностировать его как онлайн-телеметрию. Native libraries присутствуют только в `lib/armeabi-v7a/` и `lib/arm64-v8a/`; проверять непустые libgodot_android.so, а не одно имя directory.

**Формат 4.7.2:** stock exporter пишет loose payload под `assets/` и `assets/assets.sparsepck` index, не обычный отдельный `game.pck`. Нужные ZIP paths включают `assets/project.binary`, `assets/assets/track/track_manifest.json`, `assets/assets/legal/third_party_notices.txt`; импортированные scenes/scripts/textures могут идти через remap. Безопасно извлечь **только фактический payload этого APK** в новый ignored directory; сохранить его sparse metadata. Probe использует matching Godot для resource remaps/index, не самодельный PCK parser и не editor import. Никакого `--import` extracted payload или копирования `.godot` из checkout, которое маскирует недостающие зависимости.

Probe проверяет экспортированный `android_tv` feature без `--tv-preview`, effective graphics settings, JSON/зависимости TrackLoader, PackedScene приложения/машины/трассы, материалы и legal text. Динамически load/store/app, без source-tree preload; конфигурирует явный isolated save до добавления App в tree, создаёт test driver, запускает настоящий roll_in и делает несколько physics frames, затем освобождает lease/app. Проверить load failure/engine errors и отсутствие forbidden inventory. Проход desktop-процесса обозначать **payload load on desktop**, не Android runtime.

Success JSON содержит `apk_sha256`, `certificate_sha256`, `package_id`, `abis`, `payload_loaded=true`, пути к tool/probe logs, engine/tool versions и `android_runtime="not_run"` по умолчанию. SHA вычислять по финальному неизменённому APK. Ошибочный/усечённый APK не оставляет success marker; повторный audit не перезаписывает чужой directory или данные.

- [ ] **Step 4 — GREEN:** `python3 -m unittest tests.test_android_apk_audit tests.test_android_tv_export -v`. Реальную audit-команду выполнить в Task 8 после build; unit fixtures не являются APK-доказательством.
- [ ] **Step 5 — commit:** auditor/probe/tests/guide; `git commit -m "test: audit Android APK metadata and exported resource payload"`.

## Task 8: Полный gate, разрешённая сборка и честная поставка

**Files:** Modify `docs/android-tv.md` финальными воспроизводимыми командами/границами проверки. Generated only: `.verification/android-tv/<run-id>/` с APK, hashes, logs, report; `godot/android/build/` и локальные SDK/templates/Gradle cache. Не коммитить generated/ключи.

**Interfaces:** Использовать готовые Task 6/7 CLIs и существующий `tools/verify.py --all`. Итог `delivery-report.json` с уровнями `A_project`, `B_apk`, `C_device` и evidence paths, у каждого `passed`/`failed`/`not_run` + причина. Unknown не превращать в passed.

До команд этой задачи определить `$ROOT` как абсолютный execution worktree, `$GODOT` как проверенный executable и создать новый `$OUT=$ROOT/.verification/android-tv/<run-id>` с пустым подкаталогом `preview/`. После разрешённого setup определить `$SDK` как абсолютный SDK root. Один run directory объединяет pre-SDK screenshots и последующий APK; `audit/` до вызова аудитора не создавать.

- [ ] **Step 1 — project gate до SDK:** в execution worktree, созданном **до Task 1**, выполнить `python3 tools/verify.py --all`: старые и новые Python/Blender/Godot checks, 17 ненулевых suite, физический strict flow и TV recovery flow. Проверить `git diff --check`, отсутствие asset/physics/store regressions. При failure сначала systematic-debugging, не ослабление gate.

- [ ] **Step 2 — видимый GPU smoke, отдельный от Android:** запустить TV-сценарий Task 4 с явным isolated save. Проверить 1080p/720p screenshots: меню/клавиатура/ошибка записи/три камеры/пауза/credits на desktop Compatibility; отдельно исходный desktop Mobile сценарий. Пример команды после подготовки свежего каталога:

```bash
"$GODOT" --path godot --rendering-method gl_compatibility --script res://tools/smoke_time_attack.gd -- --tv-preview --save-path "$OUT/preview/save.json" --capture-dir "$OUT/preview/images" --auto-capture
```

Проверить изображения и process diagnostics, не только существование PNG. Не выдавать replay результатов из recorded flow за три физически проеханных GPU-круга; в отчёт записать именно desktop GPU smoke. Если графический запуск недоступен, явно отметить этот уровень not_run, не подменять headless-запуском.

- [ ] **Step 3 — STOP/setup permission:** показать пользователю точные найденные/отсутствующие инструменты, пути и официальные источники, включая Gradle/Maven downloads. Запросить разрешение отдельно на download/install SDK/templates, принятие Android SDK licenses, создание/использование стабильного локального debug key и изменение глобальных Godot Editor Settings. Без разрешения остановиться на готовых исходниках/проверках и назвать blocker; APK ещё нет. Сначала проверить предоставленные пользователем нестандартные пути.

После разрешения взять именно official 4.7.2 templates, проверить доступную официальную checksum, прочитать его `config.gradle`; не доверять устаревшей индексированной справке API35. Официальные Command-line Tools + platform-tools + `platforms;android-36` + `build-tools;36.1.0`; Java17 уже есть. `ndk;29.0.14206865` только при требовании шаблона; CMake только при реальном запросе. Показать SDK licenses перед их разрешённым принятием, не `yes | ...` без отдельного согласия. Не обновлять/сносить существующий SDK/JDK. Пути `export/android/java_sdk_path`/`android_sdk_path` и прежние значения Editor Settings записать только в private local report.

Установить штатный Android build template через Godot Project → Install Android Build Template (или документированный CLI matching version), проверить `.build_version`, затем `tools/prepare_android_tv.py`. Первый Gradle запуск скачивает wrapper/dependencies — это часть согласованного setup, не скрытая фоновая установка. Без необходимости не менять vendor Gradle/config версии. Использовать один debug key между обновлениями; путь/пароль через локальные Editor Settings или `GODOT_ANDROID_KEYSTORE_DEBUG_*`, не preset/git. Сохранить fingerprint, предупредить о потере совместимости обновлений при смене key.

- [ ] **Step 4 — build + фактический пакетный audit:** использовать `$OUT` текущего run, не переиспользовать APK/отчёт предыдущей сборки; `$ROOT`, `$SDK`, `$GODOT` — абсолютные проверенные local paths. Запустить по отдельности, сохранять оба output streams и return code через `tools.verify.run_logged_process` либо эквивалент без потери статуса:

```bash
python3 tools/prepare_android_tv.py --build-dir godot/android/build --banner godot/assets/branding/tv_banner.png
"$GODOT" --headless --path godot --import
"$GODOT" --headless --path godot --export-debug "Android TV" "$OUT/race-time-attack-tv-debug.apk"
python3 tools/audit_android_apk.py --apk "$OUT/race-time-attack-tv-debug.apk" --sdk "$SDK" --godot "$GODOT" --out "$OUT/audit"
```

Expected: непустой APK, valid Android signature, обе ARM ABI, верные manifest/launcher/banner/GLES/permissions, actual payload load PASS, нет parse/missing-resource/native tool errors, SHA-256 и certificate fingerprint записаны. Не передавать непроверенный/unsigned файл как готовый APK. После финальных source-изменений ещё раз полный `verify.py --all`; зафиксировать branch commit и точные tool versions. При blocker оставить честный failed/not_run report, без выдуманного APK-размера/выхода.

- [ ] **Step 5 — STOP/device permission и приёмка:** спросить отдельно про подключение/ADB/install; пользователь может установить сам. Не включать developer mode, не сканировать сеть, не устанавливать и не запускать на чужом TV без разрешения. После разрешения определить `$SERIAL` из разрешённого устройства; никогда автоматически не выбирать первое из нескольких.

```bash
"$SDK/platform-tools/adb" -s "$SERIAL" shell getprop ro.build.version.sdk
"$SDK/platform-tools/adb" -s "$SERIAL" shell getprop ro.product.cpu.abilist
"$SDK/platform-tools/adb" -s "$SERIAL" install -r "$OUT/race-time-attack-tv-debug.apk"
"$SDK/platform-tools/adb" -s "$SERIAL" shell am start -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER -p com.race.timeattack.tv
```

В `docs/android-tv.md` поместить checklist с колонками action/expected/actual/evidence: clean launch→имя RU/EN/digits→профиль→газ/release/↑+←/→→OK три камеры→Back/repeat→rescue→Home/сон/reconnect→resume→три физических круга→result/history→перезапуск приложения→тот же owner/три actual times→обновление `install -r` сохраняет данные→safe root exit. Записать реальные events пульта/ограничение сочетаний, firmware API/ABI и logcat конкретного процесса; ADB key injection не называется проверкой Bluetooth-пульта. Offline launch проверить без внешней сети, loopback writer lease не обходить.

Замерить минимум **60 секунд реального движения** при 1080p: wall-time, actual frames и frame-time/длинные кадры доступным Godot profiler/монитором с описанием метода. Не считать `dumpsys gfxinfo` достаточным FPS GLES SurfaceView без подтверждения; не переносить Mac/эмулятор FPS на Xiaomi. При нехватке производительности сначала report/профилирование, не менять физику/ассеты/разрешение самовольно. Uninstall очищает данные — не предлагать его как штатный upgrade; при другом signer остановиться, не удалять приложение.

Нет TV/эмулятора — `C_device=not_run`, передать успешно проверенный A/B APK с точным абсолютным путём, SHA-256, инструкцией ручной установки/обновления и перечисленными непроверенными пунктами. Эмулятор без ARM32/64 поддержки не требует менять универсальный delivery APK на x86; его результат отмечать отдельно. Не обещать remote combinations/30 FPS без устройства.

- [ ] **Step 6 — итоговый review/поставка:** выбранный execution workflow определяет независимый review; не назначать его во время написания плана. Проверить spec coverage, полный gate и финальный APK hash после любых исправлений. Коммитить только финальную документацию/source/test изменения; артефакты оставить ignored. В handoff назвать путь APK и отчёта, подпись/ABI, что проверено на A/B/C, конкретный blocker если остался; не объявлять C завершённым без evidence.

## Ссылки для исполнителя и разрешение расхождений

- [Godot 4.7 feature tags](https://docs.godotengine.org/en/4.7/tutorials/export/feature_tags.html): custom features работают в экспортированном проекте, не editor-run; preview требует явного seam.
- [Control focus](https://docs.godotengine.org/en/4.7/classes/class_control.html), [ScrollContainer](https://docs.godotengine.org/en/4.7/classes/class_scrollcontainer.html): follow_focus/deferred visibility, не только stylebox.
- [Quit/Android lifecycle](https://docs.godotengine.org/en/4.7/tutorials/inputs/handling_quit_requests.html), [SceneTree](https://docs.godotengine.org/en/4.7/classes/class_scenetree.html): quit_on_go_back и notification handling.
- [Точный 4.7.2 Android input handler](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/android_input_handler.cpp): notification до key parse, включая pressed echo; основание Task 4.
- [4.7.2 exporter](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/export/export_plugin.cpp), [Gradle manifest generation](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/export/gradle_export_util.cpp), [template versions](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/java/app/config.gradle): TV требует Gradle, payload sparse-index + loose assets; compile/target36/min24/build-tools36.1.0/NDK29.0.14206865. Точная downloaded template версия важнее общей индексированной инструкции API35.
- [AAPT2 dump](https://developer.android.com/tools/aapt2), [apksigner verify](https://developer.android.com/tools/apksigner): audit-команды из официальных Android docs.

Если matching официальный template расходится с зафиксированными source/options, сначала сохранить evidence и обновить тест/инструкцию подготовки, не понижать версию Godot и не принимать лицензии/скачивать новые пакеты без разрешения. При изменении пользовательского контракта вернуться к согласованию дизайна; исправление точного tool option не разрешает менять управление/правила.
