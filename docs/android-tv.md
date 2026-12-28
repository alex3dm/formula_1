# Race: Time Attack — Android TV

Общая матрица пяти платформ: [building.md](building.md). Этот документ
описывает **только TV**. Его Gradle-overlay не применяется к обычному
`Android` preset, использующему stock prebuilt template без Gradle.

Цель: Xiaomi TV A 50 2026; пакет `com.race.timeattack.tv`, один
debug-подписанный APK ARMv7 + ARM64. Не AAB, не отдельный tester.
Игра автономна: INTERNET нужен только существующей блокировке файла через
сокет **127.0.0.1**, история никуда не передаётся. Сенсорный экран и геймпад
не требуются; камера, микрофон, геолокация и общая память не используются.

## Управление

- Удерживать **↑** — газ, **↓** — тормоз / после остановки задний ход,
  **←/→** — поворот. Автогаза нет. Отпускание снимает команду.
- **OK** — выбрать пункт / следующая из трёх камер в гонке.
- **Назад** — закрыть верхний слой, вернуться, пауза / продолжение.
- «Вернуть на трассу» в паузе доступно после подводки; таймер и готовые
  круги не сбрасываются, штрафа нет.
- Имя вводится встроенной RU/EN-клавиатурой: Ё/ё, регистр, цифры,
  пробел, удаление, «Готово» / «Отмена». Ошибка записи сохраняет черновик.
- После Home/сна/потери пульта гонка остаётся на паузе до явного продолжения.

ПК WASD/R/1/2/3/Tab/Esc, Mobile renderer, имя приложения и сохранения ПК
не меняются. TV работает на Compatibility/GLES 3 при 1920×1080, не 4K.
Одновременность ↑+←/→ и производительность подтверждаются только на самом
пульте/телевизоре; до этого 30 FPS не гарантируются.

## Уровни проверки

1. **A — проект:** `python3 tools/verify.py --all`, 17 обязательных Godot
   suite, Python/Blender, две физические трёхкруговые гонки. GPU-снимки —
   отдельный desktop smoke, не запуск Android. Результат в его снимках
   явно воспроизводится из записанного физического flow, не измеряется заново.
2. **B — APK:** подпись, manifest/ABI/баннер и загрузка фактического payload
   APK на desktop без исходников/cache. Не доказывает Android runtime.
3. **C — устройство:** реальный игровой APK на Xiaomi, Bluetooth-пульт,
   сохранения, жизненный цикл и минимум 60 секунд измеренного движения.

Фактический статус каждого уровня и пути evidence хранятся в
`.verification/android-tv/<run-id>/delivery-report.json` (`passed`, `failed`
или `not_run` с причиной). Unit fixtures не являются проверенным APK.

## Инструменты и отдельные разрешения

Ни команды ниже, ни одобрение игрового дизайна сами по себе **не разрешают**
установку SDK/templates, принятие лицензий, Gradle/Maven downloads, создание
ключа, изменение общих Godot Editor Settings или подключение/установку на TV.
Перед каждым соответствующим gate получить явное разрешение. Сначала
проверить уже установленные инструменты и предоставленные нестандартные пути.

| Компонент | Версия stock Godot 4.7.2-stable |
|---|---|
| Godot / matching export templates | 4.7.2-stable (не 4.1.3) |
| Java | OpenJDK 17 |
| SDK compile/target / min | API 36 / 24 |
| SDK Build-Tools | 36.1.0 |
| NDK, **только если stock Gradle требует** | 29.0.14206865 |
| CMake | Не устанавливать без фактического требования |
| Gradle/AGP | Wrapper/template versions, не обновлять самостоятельно |

Источники: [официальный Godot release и checksums](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable),
[Android Command-line Tools](https://developer.android.com/studio#command-tools),
[SDK manager/licenses](https://developer.android.com/tools/sdkmanager),
[точный config.gradle](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/java/app/config.gradle),
[Android export options](https://docs.godotengine.org/en/4.7/classes/class_editorexportplatformandroid.html).
Сверять checksum официального скачанного template и читать его config.gradle:
старая справка API35/Build-Tools35/NDKr28b этому релизу не соответствует.

После разрешения распаковать официальные Command-line Tools в выбранный
локальный `$SDK/cmdline-tools/latest`. Список лицензий показать пользователю
до их отдельно разрешённого принятия; не применять скрытый `yes | ...`.
После этого необходимы пакеты (с уже настроенным `$JAVA_HOME` JDK17):

```bash
"$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" "platform-tools" "platforms;android-36" "build-tools;36.1.0"
```

Прежние SDK/JDK не удалять и не заменять. NDK/CMake не включать в эту команду
заранее. Первый Gradle запуск скачивает wrapper и Google/Maven зависимости —
тоже часть разрешения на setup. Записать фактические версии в private report.

## Шаблон, баннер и ключ

После разрешения установить **matching** export templates через Godot Export
Template Manager, затем Project → Install Android Build Template. Проверить
`godot/android/.build_version` и `godot/android/build/config.gradle`.
В preset `gradle_build/gradle_build_directory="res://android"` — это **база**,
экспортёр сам добавляет `build`; указание `res://android/build` даёт лишний
`build/build`. Generated vendor/build файлы не коммитятся. Проверка путей
исходников учитывает `.gdignore`, как редактор: vendor instrumentation и
Gradle reports внутри build не считаются игровыми ресурсами. Проверки
действительного APK payload и его import/remap targets при этом не ослабляются.

```bash
python3 tools/prepare_android_tv.py --build-dir godot/android/build --banner godot/assets/branding/tv_banner.png
```

Overlay меняет только stock `src/main/AndroidManifest.xml` и копирует баннер
в `src/main/res/drawable/tv_banner.png`. Не правит генерируемые экспортёром
debug/release manifests. TV launcher category добавляет штатный preset.
Повторное применение безопасно; после переустановки template применить заново.
`tv_banner.svg` — векторный оригинал PNG 320×180, все буквы контурами без
внешнего шрифта. PNG растрируется встроенным Godot
`Image.load_svg_from_string` → `Image.save_png`, не требует Pillow.

Пути `export/android/java_sdk_path` и `export/android/android_sdk_path` в
Editor Settings менять только после разрешения, сохранив прежние значения
в private report, не в Git. Использовать один стабильный debug keystore
для всех обновлений; сохранить certificate SHA-256. Смена ключа лишит
возможности обновить установленный пакет без удаления данных. Ключ/пароли
хранить локально: Editor Settings или `GODOT_ANDROID_KEYSTORE_DEBUG_*`,
не export preset, Git или публичный отчёт. Production/release key не нужен.

## Сборка после setup gate

Из корня execution worktree определить абсолютные `$ROOT`, `$GODOT`, `$SDK`.
Создать **новый** `$OUT="$ROOT/.verification/android-tv/<run-id>"`; для smoke —
пустой `preview/`. Не создавать `audit/` до запуска аудитора и не перезаписывать
предыдущие отчёты. Каждый процесс сохранять с exit/stdout/stderr через
`tools.verify.run_logged_process` или эквивалент; не скрывать ошибку pipeline.

```bash
python3 tools/verify.py --all
"$GODOT" --path godot --rendering-method gl_compatibility --script res://tools/smoke_time_attack.gd -- --tv-preview --save-path "$OUT/preview/save.json" --capture-dir "$OUT/preview/images" --auto-capture
python3 tools/prepare_android_tv.py --build-dir godot/android/build --banner godot/assets/branding/tv_banner.png
"$GODOT" --headless --path godot --import
"$GODOT" --headless --path godot --export-debug "Android TV" "$OUT/race-time-attack-tv-debug.apk"
```

Preset явно перечисляет небольшой runtime-набор scripts/scenes (selected-resource
export не обходит все GDScript preload/load) и динамический GLB трассы,
McLaren с их ресурсными зависимостями; JSON трассы и legal txt — точные non-resource includes. Tests/tools,
raw/unused Mercedes, backup/cache/ключи не поставляются. Не исключать runtime
`.godot/imported`: remap должен разрешаться в реальном экспортированном payload.
Root application name не переименовывать: это изменило бы ПК `user://`.

Car texture imports генерируются в двух вариантах: прежний S3TC для ПК и
дополнительный ETC2 для Android (`import_etc2_astc=true`). Не изменяются
оригинальные изображения, материалы/GLB или параметры компрессии. Без этого
Godot может экспортировать VRAM `.import` без Android-цели, даже с exit 0.
SDK-free resource ZIP в Python-тестах проверяет холодную загрузку зависимости;
он **не** заменяет проверку APK и никогда не используется как fallback аудита.

## Аудит готового APK

После успешной сборки, до передачи APK:

```bash
python3 tools/audit_android_apk.py --apk "$OUT/race-time-attack-tv-debug.apk" --sdk "$SDK" --godot "$GODOT" --out "$OUT/audit"
```

Аудитор ничего не подписывает и не меняет. Использует строго Build-Tools
36.1.0: `apksigner verify --verbose --print-certs`, `aapt2 dump`
(`badging`, `xmltree --file AndroidManifest.xml`, `permissions`, `resources`),
`zipalign -c -P 16 -v 4`. stdout/stderr/exit каждого процесса сохраняются
отдельно. Нет инструмента/подписи/fingerprint, одной ABI, JSON/remap/текстуры,
баннера, TV-launcher/GLES3, маркера probe или содержательного отчёта — FAIL,
включая Godot errors при exit 0. Required Vulkan и неожиданные permissions
тоже отклоняются. Stock immersive mode доказывается `--fullscreen` в `assets/_cl_`
и экспортированными настройками, а не выдуманным manifest-атрибутом fullscreen.

Godot 4.7.2 Android payload — loose `assets/` + `assets/assets.sparsepck`,
не обычный `game.pck`. Извлекается только фактическое содержимое этого APK,
с проверкой traversal/duplicates/symlinks и новым каталогом. Внутри есть
экспортированные `.godot/imported`/remap/кэш глобальных классов; это игровые
зависимости **из APK**, не копия editor cache. Никакого `--import` payload,
копирования файлов checkout или соседнего `--export-pack`.
Inventory ограничен утверждёнными runtime scripts/scenes, конкретными моделями
и текстурами и их штатными import/export remaps. Лишние raw-модели, screenshots,
QA-код и неутверждённые imported-файлы отклоняются даже если игра их не загружает.
Оба шейдера газона Монцы обязательны. Аудитор сравнивает их байты с файлами
текущей рабочей копии и записывает SHA-256 в `shader_sha256` отчёта.
Запускайте аудит из той же версии проекта, из которой собран APK.

Внешний `tools/android_payload_probe.gd` загружает actual binary project,
штатный sparse index и remaps matching Godot, проверяет `android_tv` без
`--tv-preview`, настройки/трассу/машину/материалы/текстуры/legal, коммитит
изолированный профиль и двигает настоящий roll_in несколько physics frames.
Он разрешает и запускает именно экспортированный `application/run/main_scene`,
который должен указывать на полное приложение `race_app.tscn`; отдельное меню
вместо игры не может пройти проверку. Entry point записывается в probe report.
Это **payload load on desktop**, не Android runtime. Он выполняет код из APK:
запускать только для доверенной собственной сборки, не как malware sandbox.

`audit/report.json` связывает APK SHA-256, certificate SHA-256, ID, обе ABI,
tool versions и probe/log paths; по умолчанию `android_runtime="not_run"`.
Хэш проверяется повторно после аудита. Повторный аудит требует нового `out`,
не перезаписывает чужие отчёты. После source-исправлений APK пересобрать и
проверить заново; старый hash/отчёт не переносить на новый файл.
Парсер поддерживает фактический вывод Build-Tools 36.1.0 с полными namespace
URI, decimal/hex/boolean значениями и `minSdkVersion`, а также прежний typed
формат AAPT2. Фрагмент реального manifest dump хранится в SDK-free regression
fixture; сообщения версии инструмента из stderr тоже сохраняются в отчёте.

## Установка и обновление — отдельный device gate

Пользователь может установить проверенный APK самостоятельно. Не включать
developer mode, не сканировать сеть и не вызывать ADB/install без разрешения.
Выбрать **конкретный разрешённый** `$SERIAL`; не первое из нескольких устройств.

```bash
"$SDK/platform-tools/adb" -s "$SERIAL" shell getprop ro.build.version.sdk
"$SDK/platform-tools/adb" -s "$SERIAL" shell getprop ro.product.cpu.abilist
"$SDK/platform-tools/adb" -s "$SERIAL" install -r "$OUT/race-time-attack-tv-debug.apk"
"$SDK/platform-tools/adb" -s "$SERIAL" shell am start -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER -p com.race.timeattack.tv
```

`install -r` с тем же ID и подписью сохраняет данные. **Uninstall удаляет
профили/историю**; это не штатный путь обновления. При другом signer остановиться,
не удалять приложение. Сохранения Android приватные, ПК-профили автоматически
не переносятся. Offline проверять без внешней сети, не обходя loopback lease.

## Приёмка на Xiaomi

Заполнить actual/evidence реальными результатами, не ожидаемыми значениями.
ADB-инъекция кнопок не доказывает работоспособность Bluetooth-пульта.

| Действие | Ожидание | Actual | Evidence |
|---|---|---|---|
| Чистый старт → имя RU/EN/Ё/цифры | Пульт, новый профиль только после commit | — | — |
| ↑/↓/←/→, отпускание, ↑+←/→ | Нет залипания/автогаза; записать реальные events и ограничения сочетаний | — | — |
| OK, удержание OK | Три камеры, одна смена на новое нажатие | — | — |
| Back + repeat, безопасные диалоги | Один переход, «Остаться» по умолчанию | — | — |
| Пауза → возврат на трассу | Тот же владелец/круг/таймер; нет штрафа | — | — |
| Home/сон/reconnect → resume | Пауза, нет газа/поворота и времени фона | — | — |
| Три физических круга → результат/история | Три настоящих времени, минимум, один finish | — | — |
| Перезапуск приложения | Тот же владелец и все actual times сохранены | — | — |
| Обновление install -r | Профили/история сохранены | — | — |
| Offline и безопасный root exit | Игра без внешней сети, выход только после подтверждения | — | — |
| ≥60 секунд реального движения в 1080p | Записать wall-time, actual frames/frame-time/длинные кадры и метод | — | — |

Также записать firmware/API/ABI, фактические events пульта, logcat конкретного
процесса. Godot profiler/монитор должен измерять реальные кадры движения.
`dumpsys gfxinfo` сам по себе не доказывает GLES SurfaceView FPS. Mac/эмулятор
не измеряют Xiaomi. При проблемах сначала измерить причину; физику, ассеты
или разрешение без согласования не упрощать. Если устройства нет, C=`not_run`.
