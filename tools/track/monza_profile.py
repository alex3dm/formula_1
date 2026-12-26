"""Fit the surveyed ground to continuous, estimated racing-surface heights."""

from bisect import bisect_right
import math

from tools.track.model import RoadPath


HEIGHT_SOURCE_ID = "monza-hr-dtm-5m-2026"
UNDERPASS_XY = (721.460, 1085.960)
PIT_SHARED_M = 9.75  # Half-widths of the widest road and pit plus mesh tolerance.
PIT_FREE_M = 16.0


def _lengths(points, *, planar=False):
    results = [0.0]
    for a, b in zip(points, points[1:]):
        length = math.dist(a[:2], b[:2]) if planar else math.dist(a, b)
        results.append(results[-1] + length)
    return results


def _section(distances, station):
    index = min(bisect_right(distances, station) - 1, len(distances) - 2)
    return index, (station - distances[index]) / (distances[index + 1] - distances[index])


def remap_planar_distances(path: RoadPath, distances_m: list[float]) -> list[float]:
    points = [station.position_enu for station in path.stations]
    horizontal, spatial = _lengths(points, planar=True), _lengths(points)
    result = []
    for distance in distances_m:
        if not 0 <= distance <= horizontal[-1]:
            raise ValueError(f"Planar infrastructure station outside the route: {distance}")
        index, fraction = _section(horizontal, distance)
        result.append(spatial[index] + fraction * (spatial[index + 1] - spatial[index]))
    return result


def _smooth(points, ground, *, closed):
    distances = _lengths(points, planar=True)
    count = math.ceil(distances[-1] / 5)
    step = distances[-1] / count
    heights = []
    for i in range(count if closed else count + 1):
        j, fraction = _section(distances, i * step)
        start, end = points[j:j + 2]
        x, y = (start[k] + fraction * (end[k] - start[k]) for k in (0, 1))
        heights.append(ground.sample(x, y))
    if closed:
        index = min(range(len(points)), key=lambda i: math.dist(points[i][:2], UNDERPASS_XY))
        if math.dist(points[index][:2], UNDERPASS_XY) < 3:
            # The raster sees the bank at the crossing. Interpolate through it
            # using the roadway on either approach, not the top of the oval.
            low = max(0, math.floor((distances[index] - 14) / step))
            high = min(len(heights) - 1, math.ceil((distances[index] + 14) / step))
            for i in range(low + 1, high):
                heights[i] = heights[low] + (heights[high] - heights[low]) * (i - low) / (high - low)
    weights = (1, 4, 6, 4, 1)
    smoothed = []
    for i in range(len(heights)):
        taps = range(i - 2, i + 3)
        indices = ((j % count for j in taps) if closed
                   else (max(0, min(count, j)) for j in taps))
        smoothed.append(sum(weight * heights[j] for weight, j in zip(weights, indices)) / sum(weights))
    if closed:
        smoothed.append(smoothed[0])

    result = []
    for distance in distances:
        index = min(math.floor(distance / step), count - 1)
        fraction = (distance - index * step) / step
        result.append(smoothed[index] + (smoothed[index + 1] - smoothed[index]) * fraction)
    return result


def _segments(points):
    for a, b in zip(points, points[1:]):
        dx, dy = b[0] - a[0], b[1] - a[1]
        yield a, b, dx, dy, dx * dx + dy * dy


def _nearest_elevation(segments, east_m, north_m):
    distance_squared, elevation = math.inf, 0.0
    for a, b, dx, dy, length_squared in segments:
        x, y = east_m - a[0], north_m - a[1]
        fraction = max(0, min(1, (x * dx + y * dy) / length_squared))
        candidate = (x - dx * fraction) ** 2 + (y - dy * fraction) ** 2
        if candidate < distance_squared:
            distance_squared = candidate
            elevation = a[2] + fraction * (b[2] - a[2])
    return math.sqrt(distance_squared), elevation


def elevation_near(points, east_m: float, north_m: float) -> float:
    """Interpolate the road height at the closest point in plan."""
    return _nearest_elevation(_segments(points), east_m, north_m)[1]


def build_route_profiles(main: list[tuple], pit: list[tuple], heightmap) -> tuple[list[tuple], list[tuple]]:
    main_heights = _smooth(main, heightmap, closed=True)
    pit_heights = _smooth(pit, heightmap, closed=False)
    datum = main_heights[0]
    elevated_main = [(x, y, z - datum) for (x, y, _), z in zip(main, main_heights)]
    # Include the entire overlap on either side of the control line. Clipping
    # by the pit bounds avoids searching the rest of the circuit for each row.
    xmin, ymin = (min(point[i] for point in pit) - PIT_FREE_M for i in (0, 1))
    xmax, ymax = (max(point[i] for point in pit) + PIT_FREE_M for i in (0, 1))
    nearby = [
        row for row in _segments(elevated_main)
        if (min(row[0][0], row[1][0]) <= xmax and max(row[0][0], row[1][0]) >= xmin
            and min(row[0][1], row[1][1]) <= ymax and max(row[0][1], row[1][1]) >= ymin)
    ]
    elevated_pit = []
    for (x, y, _), z in zip(pit, pit_heights):
        distance, main_z = _nearest_elevation(nearby, x, y)
        blend = max(0.0, min(1.0, (distance - PIT_SHARED_M) / (PIT_FREE_M - PIT_SHARED_M)))
        blend = blend * blend * (3 - 2 * blend)
        elevated_pit.append((x, y, main_z + blend * (z - datum - main_z)))
    return elevated_main, elevated_pit
