# Guardrail Collision Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prevent the car entering exported guardrails and allow reversing away after a real collision.

**Architecture:** Correct inward winding at the shared wall-box generator, rebuild owned infrastructure in the existing source scene and export/import the track. Preserve the vehicle controller and dimensions. Regression tests exercise real Blender geometry and actual Godot track collisions, not only synthetic solid boxes.

**Tech Stack:** Blender 5.2.1/Python, Godot 4.7.2/GDScript.

**Spec:** `docs/superpowers/specs/2026-11-10-guardrail-collision-design.md`

## Global Constraints

- No vehicle resizing, new rescue/teleport behavior, or unrelated driving changes.
- Preserve manually authored/unowned objects; use existing ownership and backup helpers.
- Do not modify `blender/cars/ferrary_red.blend`.

## Review Focus

- Both sides of a barrier and all six box faces must have outward normals; cover axis-aligned and sloped segments.
- Actual imported pitwall must stop a ray at its near surface, not its far surface.
- Real concrete and Armco impacts must permit reverse and subsequent forward driving, including continued steering during contact.
- Tests must observe displacement, overlap, road contact and unchanged reset/rescue counters, not trust requested speed.
- Rebuilding infrastructure must retain existing road, environment, materials and manual content; full project verification must pass.

### Task 1: Correct exported barrier collisions and prove escape

**Files:** Modify `tools/blender/infrastructure.py`, `tests/blender/test_infrastructure.py`, `godot/tests/test_vehicle.gd`, `blender/sochi_2021.blend`, `godot/assets/track/sochi_2021.glb`; add focused vehicle-suite checks in `godot/tests/test_guardrail.gd`; update `docs/references/vehicle.md` with evidence/limits.

**Interfaces:** Preserve `_wall_box(a, b, width, height) -> (vertices, faces)`, track manifest and existing vehicle public methods. Tests use actual physics ticks and `reset_to()` only for setup, never during escape.

- [x] Add outward-face Blender regression and real-track Godot near-face/impact/reverse/forward regressions.
- [x] Run Blender infrastructure tests and Godot vehicle suite against old code/assets; require failures for inward normals and inability to reverse.
- [x] Reverse the six generated wall-box faces, leaving vertex positions/dimensions unchanged.
- [x] Rebuild owned infrastructure in the loaded track source with existing backup helpers; save and export, then run Godot import.
- [x] Run focused Blender/Godot regressions; require no wall penetration, nonzero reverse/forward progress, floor contact and no reset/rescue.
- [x] Regenerate `docs/references/qa-physical-routes.json` from fresh main/pit driving logs for the changed GLB; do not update its hash without rerunning routes.
- [x] Run `python3 tools/verify.py --all`; inspect complete logs for every suite and engine errors.
- [x] Review the complete diff and asset changes, document measured results and outstanding visual/performance limits. After verification, the user requested a local commit only; no merge or push.
