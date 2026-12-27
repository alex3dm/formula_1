"""Trackside shells for Monza's September 2026 start straight, in ENU metres."""
import math

from mathutils import Vector

from tools.track.model import edge_points

UP = Vector((0, 0, 1))


def _edges(ring):
    return zip(ring, ring[1:] + ring[:1])


def _ccw(ring):
    area = sum(a.x*b.y - b.x*a.y for a, b in _edges(ring))
    return ring if area > 0 else list(reversed(ring))


def _wall(batch, material, a, b, top_b, top_a):
    # A canted facade and a soffit must retain their outward winding, even in metal.
    batch.add(material, [a, b, top_b, top_a], [(0, 1, 2, 3)])


def _slab(batch, ring, thickness, top, fascia=None, underside=None):
    ring = _ccw(ring)
    upper = [p + UP*thickness for p in ring]
    face = tuple(range(len(ring)))
    batch.add(underside or top, ring, [face[::-1]])
    batch.add(top, upper, [face])
    for (a, b), (c, d) in zip(_edges(ring), _edges(upper)):
        _wall(batch, fascia or top, a, b, d, c)


class _Front:
    """Local metres: x along the building towards north, depth away from the road."""
    def __init__(self, points, road):
        a, b = max(_edges(points), key=lambda ab: (ab[1]-ab[0]).length_squared)
        along = (b-a).normalized()
        self.along = along if along.y > 0 else -along
        self.back = Vector((-self.along.y, self.along.x, 0))
        center = sum(points, Vector()) / len(points)
        nearest = min(road, key=lambda s: (Vector(s.center)-center).length_squared)
        if (Vector(nearest.center)-center).dot(self.back) > 0:
            self.back.negate()
        xs = [p.dot(self.along) for p in points]
        ys = [p.dot(self.back) for p in points]
        self.origin = self.along*min(xs) + self.back*min(ys) + UP*center.z
        self.length = max(xs)-min(xs)
        self.depth = max(ys)-min(ys)

    def point(self, x, depth, z):
        return self.origin + self.along*x + self.back*depth + UP*z


def _projection(point, line):
    """Project in plan while retaining the height on the selected segment."""
    best = None
    for i, (a, b) in enumerate(zip(line, line[1:])):
        delta = b-a
        along = Vector((delta.x, delta.y))
        t = min(1, max(0, (point-a).xy.dot(along)/along.length_squared))
        q = a + delta*t
        distance = (point-q).xy.length_squared
        if best is None or distance < best[0]:
            best = distance, i+t, q
    return best[1:]


def _apron_rows(a, b, pit_edge):
    start, first = _projection(a, pit_edge)
    end, last = _projection(b, pit_edge)
    if start > end:
        start, end, first, last, a, b = end, start, last, first, b, a
    rows = [(a, first)]
    for i in range(math.floor(start)+1, math.ceil(end)):
        rows.append((a.lerp(b, (i-start)/(end-start)), pit_edge[i]))
    rows.append((b, last))
    return rows


def _door_bays(batch, a, b, height):
    count = max(1, round((b-a).length/5.45))
    for i in range(count):
        p, q = a.lerp(b, i/count), a.lerp(b, (i+1)/count)
        jamb = p.lerp(q, .09)
        _wall(batch, 'PitFacade', p, jamb, jamb+UP*height, p+UP*height)
        _wall(batch, 'PitDoor', jamb, q, q+UP*height, jamb+UP*height)


def _pit_front(item, pit):
    ring = _ccw([Vector(p) for p in item.footprint_enu])
    frame = _Front(ring, pit)
    front_edges = [i for i, (a, b) in enumerate(_edges(ring))
                   if (b-a).cross(UP).normalized().dot(-frame.back) > .9]
    return ring, frame, front_edges


def pit_apron_rows(item, pit):
    """Return the concrete apron strips from the same boundary as the garage shell."""
    ring, _, front_edges = _pit_front(item, pit)
    pit_edge = [Vector(edge_points(s)[1]) for s in pit]
    edges = list(_edges(ring))
    return [_apron_rows(*edges[i], pit_edge) for i in front_edges]


def pit_apron(batch, item, pit):
    for rows in pit_apron_rows(item, pit):
        for (p, q), (r, s) in zip(rows, rows[1:]):
            batch.add('BarrierConcrete', _ccw([p, q, s, r]), [(0, 1, 2, 3)])


def pit_building(batch, item, pit, ground):
    ring, frame, front_edges = _pit_front(item, pit)
    front_corners = {j for i in front_edges for j in (i, (i+1) % len(ring))}
    shifted = [p-frame.back if i in front_corners else p for i, p in enumerate(ring)]
    batch.foundation(ring, ground.height_m)
    pit_apron(batch, item, pit)
    for i, ((a, b), (upper_a, upper_b)) in enumerate(zip(_edges(ring), _edges(shifted))):
        if i not in front_edges:
            _wall(batch, 'PitFacade', a, b, b+UP*4.2, a+UP*4.2)
            _wall(batch, 'PitFacade', a+UP*4.2, b+UP*4.2, upper_b+UP*9, upper_a+UP*9)
            continue
        _door_bays(batch, a, b, 3.8)
        _wall(batch, 'RoofMetal', a+UP*3.8, b+UP*3.8, b+UP*4.2, a+UP*4.2)
        panels = max(1, round((b-a).length/2.7))
        for panel in range(panels):
            p, q = a.lerp(b, panel/panels), a.lerp(b, (panel+1)/panels)
            jamb = p.lerp(q, .045)
            low, high = UP*4.2, UP*9 - frame.back
            _wall(batch, 'RoofMetal', p+low, jamb+low, jamb+high, p+high)
            for z0, z1, material in ((0,.45,'PitGlass'), (.45,.473,'RoofMetal'),
                                     (.473,.77,'PitGlass'), (.77,.79,'RoofMetal'), (.79,1,'PitGlass')):
                d0, d1 = low.lerp(high,z0), low.lerp(high,z1)
                _wall(batch, material, jamb+d0, q+d0, q+d1, jamb+d1)
    _slab(batch, [p+UP*9 for p in shifted], item.height_m-9, 'RoofMetal', 'PitFacade')


def _club_outline(frame, near, z):
    # South corner facing the straight is rounded; the paddock side stays square.
    r = 6.0
    outline = [(r,near), (frame.length,near), (frame.length,frame.depth), (0,frame.depth)]
    for i in range(10):
        angle = math.pi + i*math.pi/20
        outline.append((r+r*math.cos(angle), near+r+r*math.sin(angle)))
    return _ccw([frame.point(x,y,z) for x,y in outline])


def _railing(batch, a, b, height=1.05):
    for z in (.48, height):
        batch.bar('FenceSteel', a+UP*z, b+UP*z, .07, .065)
    count = max(1, math.ceil((b-a).length/2.8))
    for i in range(count):
        p = a.lerp(b, i/count)
        batch.bar('FenceSteel', p, p+(b-a).normalized()*.075, .075, height)


def _glazed_walls(batch, ring, height):
    for a, b in _edges(_ccw(ring)):
        count = max(1, round((b-a).length/2.6))
        for i in range(count):
            p, q = a.lerp(b, i/count), a.lerp(b, (i+1)/count)
            jamb = p.lerp(q,.05)
            _wall(batch, 'PitFacade', p, jamb, jamb+UP*height, p+UP*height)
            _wall(batch, 'PitGlass', jamb, q, q+UP*height, jamb+UP*height)


def race_club(batch, item, pit, ground):
    points = [Vector(p) for p in item.footprint_enu]
    frame = _Front(points, pit)
    lower_walls = _club_outline(frame, 1.3, 0)
    batch.foundation(lower_walls, ground.height_m)
    for a, b in _edges(lower_walls):
        _door_bays(batch, a, b, 3.65)
    for floor in (4.0, 7.8, 11.6):
        _slab(batch, _club_outline(frame, 0, floor-.35), .35, 'PitFacade', 'RoofMetal')
        for a, b in _edges(_club_outline(frame, 0, floor)):
            _railing(batch, a, b)
        if floor < 11:
            _glazed_walls(batch, _club_outline(frame, 2.45, floor), 3.45)
    roof_base = item.height_m-.30
    for i in range(10):
        x = 1.5 + (frame.length-3)*i/9
        for depth in (3.4 if i else 5.2, frame.depth-1):
            p = frame.point(x,depth,11.6)
            batch.bar('FenceSteel', p, p+frame.along*.18, .18, roof_base-11.6)
        batch.bar('FenceSteel', frame.point(x,-.7,roof_base-.22),
                  frame.point(x,frame.depth,roof_base-.22), .16, .22)
    _slab(batch, _club_outline(frame, -.85, roof_base), .30, 'RoofMetal', underside='FenceSteel')


def podium(batch, item, pit, garage, ground):
    center = Vector(item.position_enu)
    pit_axis = [Vector(s.center) for s in pit]
    station, _ = _projection(center, pit_axis)
    a, b = pit_axis[int(station):int(station)+2]
    left = UP.cross(b-a).normalized()
    pier = center + left*.4
    deck_z = max(s.center[2] for s in pit if (Vector(s.center)-center).xy.length < 20) + 5.025
    shaft = [pier + Vector((.5*math.cos(i*math.tau/24), .5*math.sin(i*math.tau/24), -.20))
             for i in range(24)]
    batch.foundation(shaft, ground.height_m)
    _slab(batch, shaft, deck_z - shaft[0].z, 'FenceSteel')

    deck = _ccw([Vector((p[0], p[1], deck_z)) for p in item.footprint_enu])
    _slab(batch, deck, .5, 'PitFacade', 'KerbRed', 'FenceSteel')
    toward_boxes = -left
    openings = set()
    if garage:
        footprint = [Vector(p) for p in garage.footprint_enu]
        _, landing = _projection(center, footprint + footprint[:1])
        toward_boxes = Vector(((landing-center).x, (landing-center).y, 0)).normalized()
        landing.z = deck_z
        across = UP.cross(toward_boxes)
        # Carry each edge of the doorway right up to the garage. Adjacent spans
        # share their end points, so no floor overlays the round deck or the pit.
        for i, (a, b) in enumerate(_edges(deck)):
            mid = (a+b)/2-center
            if mid.dot(toward_boxes) > 0 and abs(mid.dot(across)) < 1:
                openings.add(i)
        for i in sorted(openings):
            a, b = deck[i], deck[(i+1) % len(deck)]
            end_a = landing + across*(a-center).dot(across)
            end_b = landing + across*(b-center).dot(across)
            _slab(batch, [a,b,end_b,end_a], .5, 'PitFacade', 'FenceSteel')
            if (i-1) % len(deck) not in openings:
                _railing(batch, a+UP*.5, end_a+UP*.5)
            if (i+1) % len(deck) not in openings:
                _railing(batch, b+UP*.5, end_b+UP*.5)
    for i, (a, b) in enumerate(_edges(deck)):
        if i not in openings:
            _railing(batch, a+UP*.5, b+UP*.5)
    along = UP.cross(toward_boxes)
    floor = Vector((center.x, center.y, deck_z + .5))
    backdrop = floor + toward_boxes*1.65
    batch.bar('BoardBlack', backdrop-along*2.85, backdrop+along*2.85, .14, item.height_m-5.5)
    for i, height in ((-1,.32), (0,.52), (1,.22)):
        step = floor + along*1.18*i
        batch.bar('PitFacade', step-along*.57, step+along*.57, 1.05, height)


def _rectangle(frame, x0, x1, y0, y1, z):
    return [frame.point(x,y,z) for x,y in ((x0,y0),(x1,y0),(x1,y1),(x0,y1))]


def _chairs(batch, frame, start, end, depth, z):
    count = max(1, round((end-start)/.53))
    for i in range(count):
        x0 = start + (end-start)*i/count + .035
        x1 = start + (end-start)*(i+1)/count - .035
        pan = _rectangle(frame, x0,x1,depth+.34,depth+1.00,z+.17)
        batch.add('SeatPale', _ccw(pan), [(0,1,2,3)])
        # Light moulded backs with clipped shoulders, visible from pit level.
        back = [frame.point(x,depth+dy,z+h) for x,dy,h in
                ((x0,.98,.15),(x1,.98,.15),(x1,1.04,.43),(x1-.06,1.05,.50),
                 (x0+.06,1.05,.50),(x0,1.04,.43))]
        batch.add('PitFacade', back, [tuple(range(6))])


def centrale(batch, item, main, ground):
    frame = _Front([Vector(p) for p in item.footprint_enu], main)
    length, middle = frame.length, frame.length/2
    front_row, run, rise = 2.2, 1.10, .34
    aisles = [(length*.25-.80, length*.25+.80), (middle-2.1, middle+2.1),
              (length*.75-.80, length*.75+.80)]
    blocks = list(zip([.45] + [b for _,b in aisles], [a for a,_ in aisles] + [length-.45]))
    for row in range(12):
        depth, z = front_row + row*run, 2.7 + row*rise
        for a,b in blocks:
            _slab(batch, _rectangle(frame,a,b,depth,depth+run,z-rise), rise, 'BarrierConcrete')
            _chairs(batch, frame, a,b,depth,z)
        for a,b in aisles:
            for half in range(2):
                y = depth + half*run/2
                _slab(batch, _rectangle(frame,a,b,y,y+run/2,z-rise+half*rise/2),
                      rise/2, 'RunoffGravel', 'PitFacade')

    # Elevated front concourse and mirrored flights up to the middle entrance.
    _slab(batch, _rectangle(frame,0,length,.65,front_row,2.14), .39, 'PitFacade')
    for a,b in ((0,middle-2.4), (middle+2.4,length)):
        _railing(batch, frame.point(a,.7,2.53), frame.point(b,.7,2.53))
    for direction in (-1,1):
        for step in range(13):
            x = middle + direction*(2.3+(12-step)*.36)
            tread = _rectangle(frame,x-.18,x+.18,-.9,.65,.195*step)
            if not step:
                batch.foundation(tread, ground.height_m)
            _slab(batch, tread, .195, 'BarrierConcrete')
    _slab(batch, _rectangle(frame,middle-2.48,middle+2.48,-.9,.65,2.14), .39, 'PitFacade')
    for i in range(9):
        x = .5 + (length-1)*i/8
        p = frame.point(x,1.8,0)
        batch.foundation(_rectangle(frame,x,x+.40,1.525,2.075,0), ground.height_m)
        batch.bar('PitFacade', p, p+frame.along*.40, .55, 2.14)
    gallery = _rectangle(frame,0,length,15.4,frame.depth,0)
    batch.foundation(gallery, ground.height_m)
    _slab(batch, gallery, 7.25, 'PitFacade')
    _glazed_walls(batch, [p+UP*7.25 for p in gallery], 1.86)
    _slab(batch, _rectangle(frame,0,length,.8,frame.depth,9.11), .39, 'RoofMetal', 'PitFacade')
    for i in range(9):
        x = .3 + (length-.6)*i/8
        batch.bar('PitFacade', frame.point(x,.85,8.92), frame.point(x,15.45,8.92), .16, .19)

    # The control booth extends through the straight front edge of the canopy.
    profile = [(middle+3.5*math.cos(i*math.pi/12), .8-3.0*math.sin(i*math.pi/12))
               for i in range(13)]
    profile.extend(((middle-3.5,7.8),(middle+3.5,7.8)))
    lower = [frame.point(x,y,9.00) for x,y in profile]
    _slab(batch, lower, .61, 'PitFacade')
    _glazed_walls(batch, [p+UP*.61 for p in lower], item.height_m-9.61-.20)
    _slab(batch, [frame.point(x,y,item.height_m-.20) for x,y in profile], .20, 'RoofMetal')
