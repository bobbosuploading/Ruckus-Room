"""Renders Neon Party app icon layers, top shelf images and the iPhone icon as HTML pages."""
import sys, pathlib, json
sys.path.insert(0, str(pathlib.Path(__file__).parent))
from previews import icon_svg, THEMES  # noqa

OUT = pathlib.Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
t = THEMES["A-neon-party"]
jobs = []

def page(name, w, h, body, transparent=False):
    html = f"""<!doctype html><html><head><meta charset="utf-8"><style>
    *{{margin:0;padding:0}} html,body{{width:{w}px;height:{h}px;overflow:hidden;background:{'transparent' if transparent else '#000'}}}
    svg{{display:block}}
    .shelftxt {{ position:absolute; top:0; bottom:0; display:flex; align-items:center; justify-content:center; color:#fff;
      font-family:'Inter Display'; font-weight:900; letter-spacing:-0.01em; transform: rotate(-2deg);
      text-shadow: 0 0 0.12em #FF3EA5, 0 0 0.35em #FF3EA5, 0.04em 0.04em 0 #22E1FF; }}
    </style></head><body style="position:relative">{body}</body></html>"""
    (OUT / f"{name}.html").write_text(html)
    jobs.append({"name": name, "w": w, "h": h, "transparent": transparent})

# tvOS layered icon: small (400x240 @1x, @2x) and App Store (1280x768).
for label, (w, h) in {"small1x": (400, 240), "small2x": (800, 480), "store": (1280, 768)}.items():
    page(f"tv-{label}-back", w, h, icon_svg(t, w, h, layer="back"))
    page(f"tv-{label}-middle", w, h, icon_svg(t, w, h, layer="mid"), transparent=True)
    page(f"tv-{label}-front", w, h, icon_svg(t, w, h, layer="front"), transparent=True)
    page(f"tv-{label}-flat", w, h, icon_svg(t, w, h))

# Top shelf: burst on the left, name on the right.
for label, (w, h) in {"shelf1x": (1920, 720), "shelf2x": (3840, 1440), "wide1x": (2320, 720), "wide2x": (4640, 1440)}.items():
    cxf = 0.2 if w / h < 3 else 0.17
    left = w * (cxf + 0.17)
    body = icon_svg(t, w, h, cxf=cxf) + f'<div class="shelftxt" style="left:{left}px;right:{w*0.04}px;font-size:{h*0.2}px">Ruckus Room</div>'
    page(f"topshelf-{label}", w, h, body)

# iPhone icon: square, opaque.
page("phone-1024", 1024, 1024, icon_svg(t, 1024, 1024))

(OUT / "jobs.json").write_text(json.dumps(jobs))
print(len(jobs))
