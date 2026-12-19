# Writes the app icon as a layered Icon Composer file: the 24-hour line, and on it a task
# between the sun (Wake Up) and the moon (Bedtime). iOS makes the dark, clear and tinted looks
# from the layers. Run from the repository root:  python3 Support/Tools/make_app_icon.py Planner/AppIcon.icon
# Preview a look:  "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
#   Planner/AppIcon.icon --export-image --output-file icon.png --platform iOS --rendition Dark --width 1024 --height 1024 --scale 1
import math, json, os, sys
out = sys.argv[1]
os.makedirs(out + "/Assets", exist_ok=True)
C, R, TRACK, PILL, DISC = 512, 318, 58, 150, 158

def pt(h, r=R):
    a = math.radians(h / 24 * 360 - 90)
    return C + r * math.cos(a), C + r * math.sin(a)

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>\n'

def arc(h1, h2, width):
    """A thick arc with round ends, as a filled outline (strokes do not survive as layers)."""
    w = width / 2
    (ox1, oy1), (ox2, oy2) = pt(h1, R + w), pt(h2, R + w)
    (ix1, iy1), (ix2, iy2) = pt(h1, R - w), pt(h2, R - w)
    large = 1 if (h2 - h1) / 24 > 0.5 else 0
    return (f'<path d="M {ox1:.2f} {oy1:.2f} A {R + w} {R + w} 0 {large} 1 {ox2:.2f} {oy2:.2f} '
            f'A {w} {w} 0 0 1 {ix2:.2f} {iy2:.2f} '
            f'A {R - w} {R - w} 0 {large} 0 {ix1:.2f} {iy1:.2f} '
            f'A {w} {w} 0 0 1 {ox1:.2f} {oy1:.2f} Z" fill="#000"/>')

def ring(width):
    """The whole 24-hour line: a band between two circles."""
    a, b = R + width / 2, R - width / 2
    return (f'<path fill-rule="evenodd" fill="#000" d="M {C - a} {C} A {a} {a} 0 1 0 {C + a} {C} A {a} {a} 0 1 0 {C - a} {C} Z '
            f'M {C - b} {C} A {b} {b} 0 1 0 {C + b} {C} A {b} {b} 0 1 0 {C - b} {C} Z"/>')

def crescent(h, size):
    cx, cy = pt(h)
    r1 = size / 2
    # The bite: a circle 0.78 the size, its centre up and to the right.
    r2 = size * 0.39
    bx, by = cx - r1 + size * 0.39 + r2, cy - r1 - size * 0.09 + r2
    d = math.hypot(bx - cx, by - cy)
    a = (r1**2 - r2**2 + d**2) / (2 * d)
    hgt = math.sqrt(r1**2 - a**2)
    mx, my = cx + a * (bx - cx) / d, cy + a * (by - cy) / d
    p1 = (mx + hgt * (by - cy) / d, my - hgt * (bx - cx) / d)
    p2 = (mx - hgt * (by - cy) / d, my + hgt * (bx - cx) / d)
    # Round the disc the long way (away from the bite), back along the bite's edge inside the disc.
    return (f'<path d="M {p1[0]:.2f} {p1[1]:.2f} A {r1} {r1} 0 1 0 {p2[0]:.2f} {p2[1]:.2f} '
            f'A {r2} {r2} 0 0 1 {p1[0]:.2f} {p1[1]:.2f} Z" fill="#000"/>')

sx, sy = pt(7)
layers = {
    "track": svg(ring(TRACK)),
    "task": svg(arc(12.2, 16.6, PILL)),
    "sun": svg(f'<circle cx="{sx:.2f}" cy="{sy:.2f}" r="{DISC/2}" fill="#000"/>'),
    "moon": svg(crescent(21.6, DISC)),
}
for name, body in layers.items():
    open(f"{out}/Assets/{name}.svg", "w").write(body)

def rgb(h, a=1):
    v = int(h, 16)
    return f"extended-srgb:{((v>>16)&255)/255:.5f},{((v>>8)&255)/255:.5f},{(v&255)/255:.5f},{a:.5f}"

def layer(name, light, dark=None):
    l = {"image-name": f"{name}.svg", "name": name,
         "position": {"scale": 1, "translation-in-points": [0, 0]}}
    if dark:
        l["fill-specializations"] = [{"value": {"solid": rgb(light)}},
                                     {"appearance": "dark", "value": {"solid": rgb(dark)}}]
    else:
        l["fill"] = {"solid": rgb(light)}
    return l

icon = {
    "fill-specializations": [
        {"value": {"linear-gradient": [rgb("FCFAF7"), rgb("EFE8DF")]}},
        {"appearance": "dark", "value": {"linear-gradient": [rgb("2A2624"), rgb("141211")]}},
    ],
    "groups": [
        # The day, on top: the task between the sun and the moon.
        {"layers": [layer("moon", "9386CF"), layer("sun", "DFB054"), layer("task", "6EA986")],
         "shadow": {"kind": "neutral", "opacity": 0.5},
         "translucency": {"enabled": True, "value": 0.2}},
        # The 24-hour line beneath.
        {"layers": [layer("track", "D2C8BB", "4A4440")],
         "shadow": {"kind": "none", "opacity": 0.5},
         "translucency": {"enabled": False, "value": 0.5}},
    ],
    "supported-platforms": {"squares": ["iOS"]},
}
json.dump(icon, open(f"{out}/icon.json", "w"), indent=2)
print("wrote", out)
