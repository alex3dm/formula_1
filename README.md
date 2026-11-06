# Сочи Автодром 2021

**Первая поставка.** Полная историческая трасса, GLB-импорт, проверочный
автомобиль, три камеры, полный физический круг, пит-путь и длительный
GPU-замер выполнены. Окружение принято как игровая реконструкция с
документированными ограничениями, **не** как фотореализм или «1 в 1».
Это не лазерный скан и не симулятор Ф1.

- Исходная модель: `blender/sochi_2021.blend`.
- Новый Godot-проект: `godot/project.godot`, Godot **4.7.2**, renderer Mobile.
- Проверочная машина: очищенный кузов Mercedes W14 (2023) автора
  `3dblender_1`, CC BY 4.0; физика — прежний `CharacterBody3D`. Атрибуция и
  изменения: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Blender: **5.2.1 LTS**. Один метр равен одной игровой единице.
- Локальный Git: ветка `final-delivery` от `main`; remote не настроен,
  публикация не выполнялась.
- Официально 5848 м / 18 поворотов; измеренная реконструированная ось
  **5850,911647 м**, без растягивания ради официальной длины.
- W/S — газ / торможение, затем задний ход; A/D — поворот; R — ручной сброс.
  За пределами трассы машина остаётся на физическом полу парка, без
  автоматического перезапуска заезда.
- 1/2/3 — сверху / сзади / из машины; Tab — цикл камер во время движения.
- Измерено на MacBook Air M3: 1920×1080, Metal/Mobile, медиана **16,669 мс
  (59,992 FPS)**, p95 **17,464 мс**, 0 остановок >100 мс за 600 с. Это
  результат в пределах 60 Гц VSync, не запас выше 60 FPS.
  600-секундный отчёт снят до добавления солнца и пола парка; текущий
  10-секундный smoke — те же 60 Гц без остановок >100 мс.
- Динамика и ограничения: [vehicle.md](docs/references/vehicle.md).
- Источники, оценки и права: [sources.md](docs/references/sources.md),
  [uncertainties.md](docs/references/uncertainties.md),
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Запуск на текущем Mac из корня проекта:

```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --path godot
```

Импорт/автоматические проверки:

```sh
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --path godot --import
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --fixed-fps 60 --path godot --script res://tests/run_all.gd -- --suite all
python3 tools/verify.py --all
```

`verify.py` отдельно запускает обычный Python, Blender-tests, импорт и все
четыре Godot-suite. `BLENDER` и `GODOT` позволяют указать свои исполняемые
файлы; иначе ищутся PATH и стандартные приложения macOS. Ничего не устанавливается.

## Повторный экспорт

Ручные игровые узлы добавляйте в `godot/scenes/track_root.tscn/CustomNodes`,
не в импортированный GLB. Из корня проекта:

```sh
"/Applications/Blender.app/Contents/MacOS/Blender" --background blender/sochi_2021.blend --python-exit-code 1 --python tools/blender/export_track.py -- --track data/sochi_2021.json --landmarks data/landmarks_2021.json --sources data/sources.json --output-dir godot/assets/track
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --path godot --import
python3 tools/verify.py --all
```

Экспортёр сохраняет резервную копию собственных прежних ассетов; чужой
выходной файл без ownership-маркера не перезаписывается. Изменения геометрии
должны согласовываться с данными в `data/` и реестром оценок.

## Состав

- `blender/` — редактируемый исходник и оригинальные PNG.
- `godot/` — сцены, контроллер, камеры, явный GLB и метрический манифест.
- `data/` — исторические исходные/производные геоданные и их лицензии.
- `tools/`, `tests/` — воспроизводимая подготовка и проверки.
- `docs/references/` — измерения, источники, ограничения, снимки и отчёты.
- `.superpowers/`, `.verification/` и `.backups/` — рабочие материалы,
  не игровые ресурсы. Частные видео-референсы не входят в игровые ассеты.

Результаты и ограничения: [platforms.md](docs/references/platforms.md),
[performance.md](docs/references/performance.md),
[visual-audit.md](docs/references/visual-audit.md). Windows/Linux пока
не проверены. Подписанные приложения не поставляются.
