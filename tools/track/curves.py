"""Bounded interpolating curves: keep each original node, never shortcut an apex.

Bezier control points stay in an envelope about each original segment. Convex
hull containment bounds the whole segment. This is a documented reconstruction
choice, not new survey information; raw coordinates remain available separately.
"""
import math


def _sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def _unit(v):
    n = math.sqrt(sum(x * x for x in v))
    return tuple(x / n for x in v) if n > 1e-12 else (0.0, 0.0, 0.0)


def refine_centerline(points, *, closed, spacing_m=1.0, envelope_m=0.5):
    if not math.isfinite(spacing_m) or spacing_m <= 0 or not math.isfinite(envelope_m) or envelope_m <= 0:
        raise ValueError("Spacing and envelope must be positive and finite")
    points = [tuple(p) for p in points]
    if len(points) < 2 or (closed and points[0] != points[-1]):
        raise ValueError("Invalid open/closed path")
    core = points[:-1] if closed else points
    offsets = []
    for i, p in enumerate(core):
        prev = core[(i - 1) % len(core)] if closed or i > 0 else p
        after = core[(i + 1) % len(core)] if closed or i + 1 < len(core) else p
        incoming, outgoing = _unit(_sub(p, prev)), _unit(_sub(after, p))
        if not closed and i == 0:
            incoming = outgoing
        if not closed and i == len(core) - 1:
            outgoing = incoming
        tangent = _unit(tuple(a + b for a, b in zip(incoming, outgoing)))
        lengths = [math.dist(p, q) for q in (prev, after) if q != p]
        if not lengths:
            raise ValueError("Degenerate path")
        length = min(lengths) / 3
        for direction in (incoming, outgoing):
            dot = sum(a * b for a, b in zip(tangent, direction))
            sine = math.sqrt(max(0.0, 1 - dot * dot))
            if sine > 1e-9:
                length = min(length, envelope_m / sine)
        offsets.append(tuple(v * length for v in tangent))
    refined = [points[0]]
    original_indices = [0]
    for i, (a, b) in enumerate(zip(points, points[1:])):
        oa, ob = offsets[i], offsets[(i + 1) % len(core)]
        c = tuple(x + v for x, v in zip(a, oa))
        d = tuple(x - v for x, v in zip(b, ob))
        # The derivative is bounded by three times the longest control edge.
        count = max(1, math.ceil(3 * max(math.dist(a, c), math.dist(c, d), math.dist(d, b)) / spacing_m))
        for j in range(1, count):
            t = j / count
            u = 1 - t
            refined.append(tuple(u**3 * x + 3*u*u*t*y + 3*u*t*t*z + t**3*w for x, y, z, w in zip(a, c, d, b)))
        refined.append(b)
        original_indices.append(len(refined) - 1)
    return refined, original_indices
