"""Road cameras for the radar warnings -> assets/radars/radars.csv.

  python3 convert.py mvd_cameras.csv mapatlas_UZ.geojson ../../assets/radars/radars.csv

Sources
  mvd_cameras.csv      official MVD (YHXX) list, 3373 rows: coordinates and type, no limit/direction
  mapatlas_UZ.geojson  MapAtlas Camera Index (CC BY 4.0, snapshot 2024-05-21), 257 points with
                       speed limit and facing direction for most of them

Output columns: lat,lon,type,highway,limit,facing,label
  type    0 = radar, 1 = intelligent + radar (both measure speed), 2 = camera (red light, lanes)
  highway 1 = outside towns (highway limit applies), 0 = town
  limit   km/h, 0 = unknown (the user's city/highway limit is used)
  facing  direction the camera looks, degrees; -1 = unknown
MVD points on the same coordinates (several directions on one crossing) are merged. A MapAtlas
point within 100 m of an MVD point gives it its limit and direction; the rest are added.
"""
import csv
import json
import math
import re
import sys

TYPES = {"statsionar radar": 0, "intellektual + radar": 1, "statsionar kamera": 2}
MATCH_M = 100


def dist(a, b):
    dlat, dlon = math.radians(b[0] - a[0]), math.radians(b[1] - a[1])
    x = math.sin(dlat / 2) ** 2 + math.cos(math.radians(a[0])) * math.cos(math.radians(b[0])) * math.sin(dlon / 2) ** 2
    return 6371000 * 2 * math.asin(math.sqrt(x))


def short(text):
    label = text.lower().replace("‘", "'").replace("ʻ", "'").replace("ʼ", "'").replace("`", "'")
    label = label[:1].upper() + label[1:]
    label = label.replace(",", " ").replace('"', "").replace("“", "").replace("”", "")
    label = " ".join(label.split())
    return label if len(label) <= 70 else label[:69].rstrip() + "…"


mvd_path, atlas_path, out_path = sys.argv[1:4]

# ---- MVD
rows = list(csv.reader(open(mvd_path, encoding="utf-8-sig")))[2:]
points = {}
for r in rows:
    district, loc, kind = r[2].strip().upper(), " ".join(r[3].split()), r[4].strip().lower()
    lat, lon = float(r[5]), float(r[6])
    t = TYPES[kind]
    town = "SHAHRI" in district or "SHAHAR" in loc.upper() or "Toshkent shahri" in r[1]
    road_km = re.search(r"\d+(?:[.,]\d+)?\s*-?\s*KM\b", loc.upper()) is not None
    highway = int("TASHQARI" in loc.upper() or (road_km and not town))
    key = (round(lat, 5), round(lon, 5))
    old = points.get(key)
    if old is None or (old["type"] == 2 and t != 2):
        points[key] = {"lat": lat, "lon": lon, "type": t, "highway": highway, "limit": 0, "facing": -1, "label": short(loc)}
mvd_count = len(points)

# ---- MapAtlas
atlas = json.load(open(atlas_path, encoding="utf-8"))["features"]
cells = {}
for p in points.values():
    cells.setdefault((int(p["lat"] * 100), int(p["lon"] * 100)), []).append(p)
matched = added = 0
for f in atlas:
    lon, lat = f["geometry"]["coordinates"]
    props = f["properties"]
    limit = int(props.get("limitKph") or 0)
    facing = int(props["facingDeg"]) if props.get("facingDeg") is not None else -1
    ci, cj = int(lat * 100), int(lon * 100)
    best, best_d = None, MATCH_M
    for di in (-1, 0, 1):
        for dj in (-1, 0, 1):
            for p in cells.get((ci + di, cj + dj), []):
                d = dist((lat, lon), (p["lat"], p["lon"]))
                if d < best_d:
                    best, best_d = p, d
    if best is not None:
        best["limit"] = best["limit"] or limit
        if best["facing"] < 0:
            best["facing"] = facing
        matched += 1
    else:
        kind = 2 if props.get("class") == "signal" else 0
        points[(round(lat, 5), round(lon, 5))] = {
            "lat": lat, "lon": lon, "type": kind, "highway": int(limit >= 90), "limit": limit, "facing": facing,
            "label": "Камера (MapAtlas)" if kind == 2 else "Радар (MapAtlas)",
        }
        added += 1

with open(out_path, "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    for p in sorted(points.values(), key=lambda p: (p["lat"], p["lon"])):
        w.writerow([f"{p['lat']:.6f}", f"{p['lon']:.6f}", p["type"], p["highway"], p["limit"], p["facing"], p["label"]])

speed = sum(1 for p in points.values() if p["type"] != 2)
with_limit = sum(1 for p in points.values() if p["limit"] > 0)
print(f"MVD {len(rows)} rows -> {mvd_count} points; MapAtlas {len(atlas)}: {matched} matched, {added} added")
print(f"total {len(points)} points, {speed} measure speed, {with_limit} with a known limit")
