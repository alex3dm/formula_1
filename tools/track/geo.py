"""WGS84 geographic coordinates to a local east/north/up frame, in meters."""
import math

A = 6378137.0
F = 1.0 / 298.257223563
E2 = F * (2.0 - F)


def _ecef(lon, lat, height):
    if not all(math.isfinite(v) for v in (lon, lat, height)):
        raise ValueError("Geographic coordinates must be finite")
    if not -180 <= lon <= 180 or not -90 <= lat <= 90:
        raise ValueError("Longitude/latitude outside WGS84 ranges")
    lon, lat = math.radians(lon), math.radians(lat)
    n = A / math.sqrt(1.0 - E2 * math.sin(lat) ** 2)
    return ((n + height) * math.cos(lat) * math.cos(lon),
            (n + height) * math.cos(lat) * math.sin(lon),
            (n * (1.0 - E2) + height) * math.sin(lat))


def to_enu(lon_deg: float, lat_deg: float, height_m: float,
           origin_wgs84: tuple[float, float, float]) -> tuple[float, float, float]:
    point = _ecef(lon_deg, lat_deg, height_m)
    origin = _ecef(*origin_wgs84)
    dx, dy, dz = (p - o for p, o in zip(point, origin))
    lon, lat = map(math.radians, origin_wgs84[:2])
    return (-math.sin(lon) * dx + math.cos(lon) * dy,
            -math.sin(lat) * math.cos(lon) * dx - math.sin(lat) * math.sin(lon) * dy + math.cos(lat) * dz,
            math.cos(lat) * math.cos(lon) * dx + math.cos(lat) * math.sin(lon) * dy + math.sin(lat) * dz)
