# Geometry database

Contains information from **OpenStreetMap**, © OpenStreetMap contributors,
available under the **Open Database License (ODbL) 1.0**:

- https://www.openstreetmap.org/copyright
- https://opendatacommons.org/licenses/odbl/1-0/

The historical OSM extracts and the derived geometry database in this directory
are supplied under ODbL-1.0. Project-authored additions to that database are
supplied under the same terms. Preserve the notices and provide the database
or its complete alterations/construction method with public produced works
(ODbL §§4.2–4.6). A closed-source game does not remove these database obligations.

The raw snapshots, reconstruction parameters, `tools/prepare_track.py` and
`tools/prepare_landmarks.py` and `tools/prepare_monza.py`
provide the machine-readable source and alterations. No proprietary reference
images, FIA PDF artwork or video frames are part of the game assets.

This notice does not grant rights to third-party trademarks, buildings,
photographs or videos, or choose a blanket license for the user's game/code.

The Monza 2026 OSM extracts (`raw/monza_2026/osm-*.json`), derived OSM data and authored
geographic annotations in `monza_2026/` are included under the same ODbL
terms. See `monza_2026/sources.json`, `queries/monza_2026.overpass` and
`docs/references/monza-2026-sources.md` for versions, hashes and method.

The separately licensed elevation grid `raw/monza_2026/terrain-grid.json.gz`
is derived from HR-DTM-5m v1.3, © Panza, Muto, Rossi, Alvioli, Iovine and
Marchesini, https://doi.org/10.5281/zenodo.24009736, under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It was cropped,
resampled to the local grid and expressed relative to the control line.
