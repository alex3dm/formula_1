# Подготовка и команды сборки

Проект: **Godot 4.7.2**, один `godot/project.godot`. Команды ниже предназначены
для будущего экспорта после отдельной подготовки окружения. В текущем этапе
готовые APK/APP/EXE **не выпускаются**; resource ZIP в тестах — не приложение.

| Preset (имя точно, с учётом регистра) | CPU | Вывод | Ввод |
|---|---|---|---|
| `Android TV` | ARMv7 + ARM64 | APK, `com.race.timeattack.tv` | Пульт |
| `Android` | ARMv7 + ARM64 | APK, `com.race.timeattack.mobile` | Сенсорный |
| `macOS` | Universal Intel + Apple Silicon | ZIP с `.app` | Клавиатура/мышь |
| `Windows Desktop` | x86-64 | EXE + PCK | Клавиатура/мышь |
| `Linux` | x86-64 | executable + PCK | Клавиатура/мышь |

Android использует Compatibility/GLES 3, desktop — прежний Mobile renderer.
Не переименовывайте глобальное приложение: от имени зависит путь старых
desktop-сохранений. TV и mobile имеют разные package ID и локальные истории.

## Предпосылки — ничего не устанавливается автоматически

- Уже установленный Godot **4.7.2** и официальные export templates **той же
  версии**. Исходники движка и компиляция Godot не нужны.
- Для Android: OpenJDK 17, SDK API 36, Build-Tools 36.1.0, локально настроенная
  debug-подпись. Без неё сборка заблокирована: новый ключ не создаётся молча.
- Для TV дополнительно stock Android Gradle build template 4.7.2, его wrapper
  и TV-overlay. NDK 29.0.14206865 только при реальном требовании stock Gradle;
  CMake не устанавливать заранее. Полные версии и разрешения: [android-tv.md](android-tv.md).
- Обычный Android **не использует Gradle**, custom APK и `godot/android/build`.
  Наличие TV-дерева не делает его источником мобильного манифеста. Для mobile
  `minSdk`/`targetSdk` (24/36) берутся из stock prebuilt template: Godot
  запрещает явные override этих полей без Gradle.
- macOS preset использует встроенную ad-hoc подпись, без Developer ID и
  notarization. Для Windows выключены signing и PE-resource modification:
  rcedit не требуется.

Установка SDK/templates, лицензии, downloads Gradle/Maven, изменение общих
Editor Settings, создание ключей и подключение устройств требуют отдельного
разрешения. Эта инструкция такого разрешения не даёт. Пути SDK/JDK и ключи
задаются только локально; credentials, пароли и домашние пути не коммитятся.

## Bash / zsh

Выполнять из корня checkout. Укажите свой уже существующий executable
(например, на macOS `export GODOT="/Applications/Godot.app/Contents/MacOS/Godot"`).
`set -e` останавливает последовательность на ошибке; дополнительно читайте
логи Godot: некоторые resource/script errors возможны даже при exit 0.

```bash
set -eu
: "${GODOT:?Укажите путь к Godot 4.7.2}"
ROOT="$(pwd -P)"
test -f "$ROOT/godot/project.godot"
case "$("$GODOT" --version)" in
  4.7.2.*) ;;
  *) printf '%s\n' "Нужен Godot 4.7.2" >&2; exit 1 ;;
esac
OUT="$ROOT/.verification/builds/$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$ROOT/.verification/builds"
mkdir "$OUT"
mkdir "$OUT/android" "$OUT/android-tv" "$OUT/macos" "$OUT/windows" "$OUT/linux"

"$GODOT" --headless --path "$ROOT/godot" --import
python3 "$ROOT/tools/verify.py" --all

"$GODOT" --headless --path "$ROOT/godot" --export-debug "Android" "$OUT/android/race-time-attack-mobile-debug.apk"
"$GODOT" --headless --path "$ROOT/godot" --export-debug "macOS" "$OUT/macos/race-time-attack-debug.zip"
"$GODOT" --headless --path "$ROOT/godot" --export-debug "Windows Desktop" "$OUT/windows/race-time-attack-debug.exe"
"$GODOT" --headless --path "$ROOT/godot" --export-debug "Linux" "$OUT/linux/race-time-attack-debug.x86_64"
```

Каждая export-команда независима: выполняйте только нужную платформу.
`verify.py` также требует уже установленный Blender; `GODOT`/`BLENDER` —
абсолютные пути исполняемых файлов или доступные стандартные приложения.
Сначала перейдите в корень checkout, если запускали подготовку из другой папки.

### Только Android TV

После отдельно разрешённого setup штатного `godot/android/build`:

```bash
python3 "$ROOT/tools/prepare_android_tv.py" --build-dir "$ROOT/godot/android/build" --banner "$ROOT/godot/assets/branding/tv_banner.png"
"$GODOT" --headless --path "$ROOT/godot" --export-debug "Android TV" "$OUT/android-tv/race-time-attack-tv-debug.apk"
```

**Для preset `Android` этот overlay не выполнять.** TV сохраняет прежний
Gradle-манифест с leanback/баннером; mobile экспортирует stock prebuilt APK.
Аудит готового TV APK — отдельный будущий шаг из `android-tv.md`, не resource ZIP.

### Обе трассы: SDK-free проверка экспортных ресурсов

Все пять presets используют одинаковый **явный** набор ресурсов, не
`all_resources`. В нём, помимо прежних сцен, кода и McLaren:

- `res://scripts/race_tracks.gd`;
- `res://assets/track/sochi_2021.glb`;
- `res://assets/track/monza_2026/monza_2026.glb`.

Не-ресурсные JSON включены точными именами:
`assets/track/track_manifest.json` и
`assets/track/monza_2026/track_manifest.json`; offline notices остаются в
`assets/legal/third_party_notices.txt`. Текстуры приходят как зависимости GLB.
Конечный набор Монцы — один GLB и 21 PNG из
`data/monza_2026/runtime_assets.json`; аудит закрепляет эти имена независимо
от JSON. Новые файлы в папке Монцы **не получают автоматического разрешения**.
Референсы, Blender, тесты, инструменты и исходная геобаза в runtime не входят.

Из корня checkout:

```bash
python3 -m unittest tests.test_android_tv_export tests.test_multiplatform_export tests.test_android_apk_audit -v
```

Этот прогон реально вызывает `--export-pack` для каждого preset, извлекает
полученные ZIP в отдельные временные каталоги и холодно загружает обе
PackedScene, оба манифеста и каталог. Поочерёдное удаление import map,
импортированной модели, JSON Монцы или каталога должно давать отказ.
Редакторский проект, повторный импорт в извлечённом каталоге и запасной PCK
не используются. Проверки запрещённых файлов, разрешений и TV/touch features
также обязательны.

Для отдельного просмотра упаковки можно создать resource ZIP в новом `$OUT`:

```bash
"$GODOT" --headless --path "$ROOT/godot" --export-pack "Android TV" "$OUT/tv-resources.zip"
"$GODOT" --headless --path "$ROOT/godot" --export-pack "Android" "$OUT/touch-resources.zip"
"$GODOT" --headless --path "$ROOT/godot" --export-pack "macOS" "$OUT/macos-resources.zip"
"$GODOT" --headless --path "$ROOT/godot" --export-pack "Windows Desktop" "$OUT/windows-resources.zip"
"$GODOT" --headless --path "$ROOT/godot" --export-pack "Linux" "$OUT/linux-resources.zip"
```

ZIP не является APK/APP/EXE и не доказывает нативный запуск. Внешний
`tools/android_payload_probe.gd` дополнительно проверяет обе трассы и короткое
физическое начало заезда в извлечённом TV payload с одним изолированным
профилем, освобождая первый runtime перед вторым. Это не три круга, не
Android-устройство и не GPU benchmark. Аудит **настоящего подписанного APK**
остаётся отдельной командой из `android-tv.md`; без актуального APK и уже
подготовленных tools/template он отмечается как невыполненный, а SDK/Gradle
не скачиваются автоматически.

## Windows PowerShell

Рабочая папка — корень checkout. `$env:GODOT` — полный путь к Godot 4.7.2
(предпочтительно консольному executable). Оператор `&` необходим для пути с
пробелами; после каждого native процесса проверяется `$LASTEXITCODE`.

```powershell
$ErrorActionPreference = "Stop"
if (-not $env:GODOT) { throw "Укажите GODOT: путь к Godot 4.7.2" }
$Root = (Get-Location).Path
if (-not (Test-Path "$Root/godot/project.godot")) { throw "Нужен корень checkout" }
$Version = & $env:GODOT --version
if ($LASTEXITCODE -ne 0 -or $Version -notmatch '^4\.7\.2\.') { throw "Нужен Godot 4.7.2" }
$RunId = [DateTime]::UtcNow.ToString("yyyyMMddTHHmmssfffffffZ") + "-" + [Guid]::NewGuid().ToString("N")
$Out = Join-Path $Root ".verification/builds/$RunId"
New-Item -ItemType Directory -Path $Out | Out-Null
foreach ($Platform in @("android", "android-tv", "macos", "windows", "linux")) {
    New-Item -ItemType Directory -Path (Join-Path $Out $Platform) | Out-Null
}
& $env:GODOT --headless --path "$Root/godot" --import
if ($LASTEXITCODE -ne 0) { throw "Import failed" }
python "$Root/tools/verify.py" --all
if ($LASTEXITCODE -ne 0) { throw "Verification failed" }

& $env:GODOT --headless --path "$Root/godot" --export-debug "Android" "$Out/android/race-time-attack-mobile-debug.apk"
if ($LASTEXITCODE -ne 0) { throw "Android export failed" }
& $env:GODOT --headless --path "$Root/godot" --export-debug "macOS" "$Out/macos/race-time-attack-debug.zip"
if ($LASTEXITCODE -ne 0) { throw "macOS export failed" }
& $env:GODOT --headless --path "$Root/godot" --export-debug "Windows Desktop" "$Out/windows/race-time-attack-debug.exe"
if ($LASTEXITCODE -ne 0) { throw "Windows export failed" }
& $env:GODOT --headless --path "$Root/godot" --export-debug "Linux" "$Out/linux/race-time-attack-debug.x86_64"
if ($LASTEXITCODE -ne 0) { throw "Linux export failed" }
```

Только для подготовленного TV Gradle template:

```powershell
python "$Root/tools/prepare_android_tv.py" --build-dir "$Root/godot/android/build" --banner "$Root/godot/assets/branding/tv_banner.png"
if ($LASTEXITCODE -ne 0) { throw "TV overlay failed" }
& $env:GODOT --headless --path "$Root/godot" --export-debug "Android TV" "$Out/android-tv/race-time-attack-tv-debug.apk"
if ($LASTEXITCODE -ne 0) { throw "TV export failed" }
```

## Что передавать и чего эти команды не доказывают

- Windows/Linux: весь каталог результата, включая PCK и вспомогательные файлы
  экспортёра, а не только EXE. Linux: при необходимости `chmod +x` конкретному
  полученному `.x86_64`, затем запуск из этого же каталога.
- macOS: ZIP с целым `.app`. Ad-hoc не равнозначна доверенной Developer ID
  подписи: возможны предупреждения Gatekeeper. Инструкция не отключает защиту ОС.
- Android: проверенный APK; обновлять тем же package ID и ключом без uninstall.
  Удаление приложения удаляет его приватные профили/историю.
- Для release используется `--export-release` вместо `--export-debug`.
  Android требует собственные локальные release credentials; нельзя молча
  подписывать другим ключом. Production signing/publishing — отдельный объём.
- Путь вывода Godot относителен **проекту**, не cwd: поэтому выше он абсолютный.
  Не перезаписывайте предыдущие отчёты и чужие файлы.
- Resource ZIP/cold-load на Mac не подтверждает APK manifest/подпись/ABI,
  Universal Intel runtime, Windows/Linux runtime, native IME или FPS телефона.
  При выпуске приложений потребуется отдельная проверка артефактов и устройств.

## Проверка touch на desktop без SDK

Для preview нужны только уже установленный Godot и импортированные ресурсы.
Команды ниже **не экспортируют приложение** и не читают профили игрока.
Мышь моделирует один палец; `--auto-capture` отправляет независимые touch
indices и Unicode в настоящий UI. Системная Android IME этим не проверяется.
`--rendering-method gl_compatibility` выбирается при запуске, не в рантайме.

Из корня checkout, с уже заданным абсолютным `GODOT`:

```bash
set -eu
: "${GODOT:?Укажите путь к Godot 4.7.2}"
ROOT="$(pwd -P)"
"$GODOT" --headless --path "$ROOT/godot" --import
python3 "$ROOT/tools/verify.py" --all
OUT="$ROOT/.verification/touch-preview-$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir "$OUT" "$OUT/images"
"$GODOT" --path "$ROOT/godot" --rendering-method gl_compatibility \
  --script res://tools/smoke_time_attack.gd -- \
  --touch-preview --track sochi-2021 --save-path "$OUT/save.json" --capture-dir "$OUT/images" \
  --source-report "$ROOT/godot/.verification/race-flow.json" --auto-capture
```

Не переиспользуйте каталог/файл предыдущего запуска. Без `--auto-capture`
тот же smoke открывает интерактивный touch-preview с изолированным
`--save-path`; автоматические снимки и replay тогда не выполняются.

Снимки: **1280×720, 1600×720, 960×720**. Мир, начало движения, камера, пауза
и rescue настоящие. Поздние HUD/результат — явно помеченный replay реальных
времён из предыдущего успешного физического `race_flow`, не новый полный
графический заезд. Неверный source-report не заменяется выдуманными временами.
`touch-preview-report.json` перечисляет снимки, источник и native `not_run`.
`--tv-preview` имеет приоритет над `--touch-preview`; старые desktop/TV
smoke используют отдельные новые `--save-path` и `--capture-dir`.
Для Монцы передайте `--track monza-2026` и успешный физический source-report
**этой же трассы**: времена Сочи не допускаются как подтверждение Монцы.
Без `--track` выбирается Сочи. Выбор действует только в текущем запуске,
не записывается в save и не меняет общие профили гонщиков.
