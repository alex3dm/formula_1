# Монца-2026: принятые источники

Целевая редакция — актуальная конфигурация ГП Италии 2026. Геоданные
получены 29.11.2026 из Overpass со срезом **2026-11-29T00:00:00Z**,
а не из недатированного GeoJSON сторонней игры. Время среза не является
временем создания каждого объекта: сохранены отдельные версии и timestamps
каждого way/node. Хэши принятых файлов — `data/monza_2026/sources.json`.

## Геометрическая основа

© OpenStreetMap contributors, ODbL-1.0:
https://www.openstreetmap.org/copyright

Полное автомобильное кольцо собрано из 20 направленных путей:

`19842206, 179968242, 179968264, 179968220, 179968262, 179968245,
179968263, 179968229, 179968251, 179968230, 179968252, 179968228,
1443867792, 1443867793, 179968254, 179968226, 179968249, 179968239,
179968257, 179968234`.

294 записи, включая замыкание. Каждый стык подтверждён общим node ID.
Путь **38168756 — мотоциклетная первая шикана, он исключён**; для машин
используется 179968242. Исторический овал, Junior и karting не входят
в зачётное кольцо. Исходная горизонтальная длина оси около **5797,915 м**,
официальная — **5793 м**; ось не масштабировалась ради совпадения.
После ограниченной интерполяции длина измеряется заново.

Пит-лейн — **38168747**, открытый путь из 22 исходных узлов, оба конца
соединены с принятым кольцом. Боксы — footprint **34404652**, центральная
трибуна — **193647796**; ещё 15 настоящих footprint трибун, podium,
hospitality и медицинского здания сохранены в отдельном наборе окружения.
Старый овал также имеет отдельные OSM-пути; он не становится ветвью гонки.

`data/queries/monza_2026.overpass` задаёт конкретные принятые way ID.
В трёх локальных извлечениях сохранены необходимые исходные узлы и
неизменённые записи этих путей; контрольная сумма полного полученного
ответа указана как `response_sha256`. Посторонние здания соседних
городов из широкого поискового запроса не включены в базу.

## Проверочные референсы — не игровые ассеты

[Фотоатлас окружения и зданий Монцы](monza-2026-visual/index.html): встречные
виды стартовой прямой, пит-комплекс, лесопарк, исторический овал и таймкоды
официального онборда по всему кругу. У снимков указаны дата и источник.
Для [Race Club и Centrale](monza-2026-visual/index.html#straight),
[гаражей](monza-2026-visual/index.html#palazzina-box) и [подиума](monza-2026-visual/index.html#podio)
рядом с фотографиями приведены кадры до и после детализации. Для четырёх видов сохранены
[исходные позиции камер, углы обзора и хэш старого GLB](monza-2026-visual/game/cameras.json);
[новый протокол](monza-2026-visual/game/after/capture_manifest.json) связывает эти ракурсы и
кадр из кокпита с фактическими GLB, манифестом и машиной.
[Хронология строительства](monza-2026-visual/index.html#works) отделяет видимую
в день гонки террасу Race Club от будущей постоянной крыши Paddock Club над боксами.

- [FIA, ГП Италии 2026, документ 6 от 03.09.2026](https://www.fia.com/system/files/decision-document/2026_italian_grand_prix_-_competition_notes_-_circuit_map_pit_lane_drawing_emergency_exits_map_and_red_zone.pdf):
  просмотрены все 5 страниц. Стр. 2: 11 поворотов, 5,793 км, стартовая
  и контрольная линии различаются; стр. 3: схема и фотографии пит-пути.
  SHA-256 локального PDF:
  `799756ca8cd77b376f7c0dc24aabb00b2535fc5ce4c6ad4e70f66ec244e0f4f7`.
- [Оператор автодрома](https://www.monzanet.it/en/circuit/):
  длина 5793 м, ширина 10–12 м, направление по часовой стрелке.
  Это не поучастковый геодезический профиль.
- [Официальные материалы F1 перед гонкой 2026](https://www.formula1.com/en/latest/article/facts-stats-and-trivia-ahead-of-the-2026-italian-grand-prix.3R2slU8oSHdeOc5lidJDGy):
  текст сообщает о переделке поребриков T1/T4/T8 и замене части гравия
  асфальтом у T5. Точные интервалы, размеры и профили не измерены.

FIA/F1 сохраняют права на схемы, фотографии и видео. Они остаются
локальными референсами; пиксели схем, рекламные логотипы и кадры
не переносятся в модели или текстуры.

## Воспроизведение без сети

```sh
python3 -m tools.prepare_monza
python3 -m tools.track.model --validate data/monza_2026/track.json
python3 -m tools.fetch_sources --audit-only --circuit monza-2026 --catalog data/monza_2026/sources.json
```

Принятие геоосновы не означает, что дорожные коллизии, визуальное
окружение или производительность уже приняты: у них отдельные проверки.

Окружение читает принятые OSM-footprint и пути овала через
`tools.blender.monza_environment.load_layout`; сеть при построении не нужна.
Оболочки и высоты — оригинальные оценки: оконные/гаражные ленты пит-комплекса,
открытые ступенчатые трибуны с навесами, небольшие повторяемые группы деревьев,
банкинг и опоры старого овала. Из материалов Сочи не переносятся олимпийские
сооружения, пальмы или синие зоны вылета. Все PNG создаются локальным
растровым генератором, а не извлекаются из референсов.

### Повторное построение игровых ассетов

В отдельных процессах Blender, без изменения открытой пользовательской сцены:

```sh
"/Applications/Blender.app/Contents/MacOS/Blender" --background --factory-startup --python-exit-code 1 --python tools/blender/build_track.py -- --track data/monza_2026/track.json --output blender/monza_2026.blend --update road
"/Applications/Blender.app/Contents/MacOS/Blender" --background blender/monza_2026.blend --python-exit-code 1 --python tools/blender/build_track.py -- --track data/monza_2026/track.json --output blender/monza_2026.blend --update infrastructure
"/Applications/Blender.app/Contents/MacOS/Blender" --background blender/monza_2026.blend --python-exit-code 1 --python tools/blender/build_track.py -- --track data/monza_2026/track.json --output blender/monza_2026.blend --update environment
"/Applications/Blender.app/Contents/MacOS/Blender" --background blender/monza_2026.blend --python-exit-code 1 --python tools/blender/export_track.py -- --track data/monza_2026/track.json --landmarks data/monza_2026/landmarks.json --sources data/monza_2026/sources.json --output-dir godot/assets/track/monza_2026
"/Applications/Godot.app/Contents/MacOS/Godot" --headless --path godot --import
```

Первая команда предназначена для нового output. При повторной сборке уже
существующий owned `.blend` обязательно загрузить аргументом после
`--background`, как в следующих командах. Обновления сохраняют резервные копии.
При повторной сборке дороги/инфраструктуры затем обновить environment: этот
проход назначает окончательные растровые материалы, разметку и окружение.

`blender/textures/monza_2026/` содержит 21 оригинальный PNG. Они упакованы
в `.blend`, экспортируются внутри GLB, затем Godot сохраняет sidecar PNG
при импорте. Конечный проверенный список GLB/PNG —
`data/monza_2026/runtime_assets.json`; он не разрешает произвольные новые
ресурсы при упаковке.

Четыре сравнения можно переснять после импорта, из корня проекта, в новый
каталог. Для обычных кадров из машины выполнить ту же команду без
`--cameras` и его аргумента, указав другой выходной каталог:

```sh
"$GODOT" --path godot --script res://tools/capture_views.gd -- --track monza-2026 --cameras "$PWD/docs/references/monza-2026-visual/game/cameras.json" --output-dir "$PWD/.verification/monza-fixed-views"
```

В новом `capture_manifest.json` поле `complete` отмечает завершённую съёмку.
После прерывания можно повторить её в том же каталоге. Если старый незавершённый
отчёт содержит только запланированные имена и не подтверждает, какие файлы успели
записаться, для пересъёмки нужен новый каталог.

`python3 -m unittest tests.render.test_capture_views` проверяет на реальном рендере
повторную съёмку, размеры в протоколе, сохранность посторонних PNG/JPEG и положение
машины на трёх видах пит-лейна Монцы и Сочи.
