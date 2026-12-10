"""서울시 주요 121장소 영역(shp)에서 '요즘 뜨는 곳' 첫 동네 10곳을 functions/hot_areas.json으로 뽑는다.

- 좌표는 (경도, 위도) WGS84 그대로. 소수 6자리로 줄이고, 5m 안으로 붙은 점은 빼고, RDP(4m)로 단순하게 만든다.
- 가운데 점은 영역의 무게중심.
실행: analysis/.venv/Scripts/python -I export_hot_areas.py <shp 폴더> <출력 json>
"""
import json
import math
import sys
from pathlib import Path

import shapefile  # pyshp

AREAS = [
    # (파일 속 이름, 짧은 이름, 구, 동네 낱말)
    ('성수카페거리', '성수', '성동구', ['성수']),
    ('연남동', '연남동', '마포구', ['연남', '연트럴']),
    ('익선동', '익선동', '종로구', ['익선']),
    ('용리단길', '용리단길', '용산구', ['용리단길', '삼각지', '신용산']),
    ('서촌', '서촌', '종로구', ['서촌', '통인', '체부', '효자동', '경복궁역']),
    ('북촌한옥마을', '북촌', '종로구', ['북촌', '안국', '가회', '삼청']),
    ('송리단길·호수단길', '송리단길', '송파구', ['송리단길', '호수단길', '석촌', '송파']),
    ('해방촌·경리단길', '해방촌', '용산구', ['해방촌', '경리단', '녹사평']),
    ('가로수길', '가로수길', '강남구', ['가로수길', '신사']),
    ('압구정로데오거리', '압구정로데오', '강남구', ['압구정', '로데오']),
]
MIN_GAP_M = 5.0
RDP_EPS_M = 4.0


def to_xy(lng, lat, lat0):
    return (lng * 111320.0 * math.cos(math.radians(lat0)), lat * 110574.0)


def seg_dist(p, a, b):
    (px, py), (ax, ay), (bx, by) = p, a, b
    dx, dy = bx - ax, by - ay
    if dx == 0 and dy == 0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def rdp(idx, xy, eps):
    if len(idx) < 3:
        return idx
    a, b = xy[idx[0]], xy[idx[-1]]
    far, best = 0.0, 0
    for k in range(1, len(idx) - 1):
        d = seg_dist(xy[idx[k]], a, b)
        if d > far:
            far, best = d, k
    if far <= eps:
        return [idx[0], idx[-1]]
    left = rdp(idx[:best + 1], xy, eps)
    right = rdp(idx[best:], xy, eps)
    return left[:-1] + right


def simplify(ring, lat0):
    pts = [(round(x, 6), round(y, 6)) for x, y in ring]
    if pts[0] != pts[-1]:
        pts.append(pts[0])
    xy = [to_xy(x, y, lat0) for x, y in pts]
    keep = [0]
    for i in range(1, len(pts) - 1):
        if math.dist(xy[i], xy[keep[-1]]) >= MIN_GAP_M:
            keep.append(i)
    keep.append(len(pts) - 1)
    # 닫힌 고리는 한 줄로 RDP를 돌리면 시작점 근처가 뭉개질 수 있어 가장 먼 점에서 둘로 나눠 돌린다.
    far = max(range(len(keep)), key=lambda k: math.dist(xy[keep[0]], xy[keep[k]]))
    out = rdp(keep[:far + 1], xy, RDP_EPS_M)[:-1] + rdp(keep[far:], xy, RDP_EPS_M)
    ring2 = [list(pts[i]) for i in out]
    if len(ring2) < 4:
        ring2 = [list(p) for p in pts]
    return ring2


def inside(rings, x, y):
    hit = False
    for ring in rings:
        for (x1, y1), (x2, y2) in zip(ring, ring[1:]):
            if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
                hit = not hit
    return hit


def edge_m(rings, x, y, lat0):
    p = to_xy(x, y, lat0)
    return min(seg_dist(p, to_xy(*a, lat0), to_xy(*b, lat0)) for ring in rings for a, b in zip(ring, ring[1:]))


def nearest_inside(rings, cx, cy, lat0, margin=30.0, step=0.0001):
    xs = [p[0] for r in rings for p in r]
    ys = [p[1] for r in rings for p in r]
    best = None
    x = min(xs)
    while x <= max(xs):
        y = min(ys)
        while y <= max(ys):
            if inside(rings, x, y) and edge_m(rings, x, y, lat0) >= margin:
                d = math.dist(to_xy(x, y, lat0), to_xy(cx, cy, lat0))
                if best is None or d < best[0]:
                    best = (d, x, y)
            y += step
        x += step
    return (best[1], best[2]) if best else (cx, cy)


def ring_area_centroid(ring):
    a = cx = cy = 0.0
    for (x1, y1), (x2, y2) in zip(ring, ring[1:]):
        c = x1 * y2 - x2 * y1
        a += c
        cx += (x1 + x2) * c
        cy += (y1 + y2) * c
    a /= 2
    return a, (cx / (6 * a), cy / (6 * a)) if a else (ring[0][0], ring[0][1])


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    folder, out = Path(sys.argv[1]), Path(sys.argv[2])
    shp = next(folder.glob('*.shp'))
    cpg = shp.with_suffix('.cpg')
    enc = cpg.read_text(encoding='ascii').strip() if cpg.exists() else 'cp949'
    reader = shapefile.Reader(str(shp), encoding=enc)
    fields = [f[0] for f in reader.fields[1:]]
    nm_field = next(f for f in fields if 'NM' in f.upper())
    cd_field = next(f for f in fields if 'AREA_CD' in f.upper())
    shapes = {}
    for sr in reader.shapeRecords():
        rec = dict(zip(fields, sr.record))
        shapes[str(rec[nm_field]).strip()] = (str(rec[cd_field]).strip(), sr.shape)

    areas, missing = [], []
    before = after = 0
    for name, short, gu, words in AREAS:
        if name not in shapes:
            missing.append(name)
            continue
        code, shape = shapes[name]
        pts = shape.points
        parts = list(shape.parts) + [len(pts)]
        rings = [pts[parts[i]:parts[i + 1]] for i in range(len(parts) - 1)]
        lat0 = sum(p[1] for p in pts) / len(pts)
        simple = [simplify(r, lat0) for r in rings]
        before += len(pts)
        after += sum(len(r) for r in simple)
        # 무게중심 (넓이로 가중; 시계방향 고리는 넓이가 음수라 절댓값으로)
        tot = sx = sy = 0.0
        for r in simple:
            a, (cx, cy) = ring_area_centroid(r)
            tot += abs(a)
            sx += cx * abs(a)
            sy += cy * abs(a)
        cx, cy = sx / tot, sy / tot
        if not inside(simple, cx, cy):
            # 오목한 영역(송리단길·호수단길)은 무게중심이 밖에 떨어진다 → 경계에서 30m 이상 안쪽 점 중 무게중심에 가장 가까운 점
            cx, cy = nearest_inside(simple, cx, cy, lat0)
        center = {'lat': round(cy, 6), 'lng': round(cx, 6)}
        areas.append({'code': code, 'name': name, 'short': short, 'gu': gu, 'words': words,
                      'center': center, 'polygons': simple})

    doc = {
        'source': '서울시 주요 121장소 영역 (서울 열린데이터광장, 2026-04 파일)',
        'note': '좌표는 [경도, 위도] WGS84. 소수 6자리, 5m 안 점 빼고 RDP 4m로 단순화. center는 무게중심(영역 밖에 떨어지면 경계에서 30m 안쪽의 가장 가까운 점).',
        'areas': areas,
    }
    # 동네 하나에 여러 줄, 고리는 한 줄
    lines = ['{']
    lines.append(f'  "source": {json.dumps(doc["source"], ensure_ascii=False)},')
    lines.append(f'  "note": {json.dumps(doc["note"], ensure_ascii=False)},')
    lines.append('  "areas": [')
    for i, a in enumerate(areas):
        head = {k: a[k] for k in ('code', 'name', 'short', 'gu', 'words', 'center')}
        body = json.dumps(head, ensure_ascii=False, separators=(', ', ': '))[1:-1]
        rings = ',\n'.join('      ' + json.dumps(r, separators=(',', ':')) for r in a['polygons'])
        lines.append('    {' + body + ', "polygons": [\n' + rings + '\n    ]}' + (',' if i < len(areas) - 1 else ''))
    lines.append('  ]')
    lines.append('}')
    out.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    json.loads(out.read_text(encoding='utf-8'))  # 읽히는지 확인
    print(f'동네 {len(areas)}곳, 점 {before} → {after}, 못 찾은 이름: {missing or "없음"}, {out.stat().st_size} bytes')


if __name__ == '__main__':
    main()
