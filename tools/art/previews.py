"""Theme preview sheets (HTML) for Ruckus Room, and the icon drawing used by icons.py. Render with shot-previews.js."""
import math, json, sys, pathlib

OUT = pathlib.Path(sys.argv[1])

def burst(cx, cy, r_out, r_in, n=12, rot=-90):
    pts = []
    for i in range(n * 2):
        r = r_out if i % 2 == 0 else r_in
        a = math.radians(rot + i * 180 / n)
        pts.append(f"{cx + r*math.cos(a):.1f},{cy + r*math.sin(a):.1f}")
    return " ".join(pts)

def icon_svg(t, w, h, layer="all", letter=True, cxf=0.5):
    """Ruckus burst icon: background, burst (middle), letter + confetti (front)."""
    cx, cy = w * cxf, h / 2
    s = min(w, h)
    back = f"""<defs><linearGradient id="bg{w}{h}{layer}" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="{t['icon_bg'][0]}"/><stop offset="1" stop-color="{t['icon_bg'][1]}"/></linearGradient></defs>
      <rect width="{w}" height="{h}" fill="url(#bg{w}{h}{layer})"/>"""
    # soft rays in the back layer
    rays = "".join(
        f'<polygon points="{cx},{cy} {cx + w*math.cos(math.radians(a-6)):.0f},{cy + w*math.sin(math.radians(a-6)):.0f} {cx + w*math.cos(math.radians(a+6)):.0f},{cy + w*math.sin(math.radians(a+6)):.0f}" fill="#fff" opacity="0.07"/>'
        for a in range(0, 360, 30))
    mid = f"""<polygon points="{burst(cx+s*0.02, cy+s*0.03, s*0.40, s*0.30, 11, -80)}" fill="{t['icon_shadow']}"/>
      <polygon points="{burst(cx, cy, s*0.40, s*0.30, 11, -80)}" fill="{t['icon_burst']}" stroke="{t['icon_stroke']}" stroke-width="{s*0.02 if t['icon_stroke']!='none' else 0}" stroke-linejoin="round"/>"""
    dots = t["dots"]
    conf = ""
    spots = [(-0.36, -0.30, 0.055), (0.38, -0.26, 0.045), (0.40, 0.30, 0.06), (-0.40, 0.28, 0.04)]
    for (dx, dy, r), c in zip(spots, dots):
        conf += f'<circle cx="{cx + dx*w*0.9:.0f}" cy="{cy + dy*h:.0f}" r="{s*r:.0f}" fill="{c}" stroke="{t["icon_stroke"] if t["icon_stroke"]!="none" else c}" stroke-width="{s*0.012:.1f}"/>'
    front = conf
    if letter:
        fs = s * 0.40
        front += f"""<text x="{cx+s*0.012}" y="{cy + fs*0.36 + s*0.012}" font-family="Inter Display" font-weight="900" font-size="{fs}" text-anchor="middle" fill="{t['icon_shadow']}" transform="rotate(-8 {cx} {cy})">R!</text>
        <text x="{cx}" y="{cy + fs*0.36}" font-family="Inter Display" font-weight="900" font-size="{fs}" text-anchor="middle" fill="{t['icon_letter']}" stroke="{t['icon_stroke']}" stroke-width="{s*0.012 if t['icon_stroke']!='none' else 0}" paint-order="stroke" transform="rotate(-8 {cx} {cy})">R!</text>"""
    parts = {"back": back + rays, "mid": mid, "front": front}
    body = parts[layer] if layer != "all" else parts["back"] + parts["mid"] + parts["front"]
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}">{body}</svg>'

PLAYERS = [("Robert", 0, True), ("Sam", 1, False), ("Jo", 2, False), ("Kit", 3, False)]

def avatar(t, name, i, size=120):
    c = t["players"][i]
    return f'<div class="av" style="width:{size}px;height:{size}px;background:{c};font-size:{size*0.45}px">{name[0]}</div>'

def tv_lobby(t):
    tiles = "".join(
        f'<div class="ptile" style="--d:{k*0.15}s">{avatar(t, n, i, 150)}<div class="pname">{n}</div>'
        + ('<div class="crown">★ Leader</div>' if lead else '<div class="crown" style="visibility:hidden">.</div>') + '</div>'
        for k, (n, i, lead) in enumerate(PLAYERS))
    games = [("Trivia", "Everyone answers on their phone. Faster right answers score more.", "?"),
             ("Buzzer Trivia", "First to buzz gets to answer. Wrong answers cost points.", "!"),
             ("Draw & Guess", "Take turns drawing a secret word. Everyone races to guess it.", "✎")]
    cards = "".join(
        f'<div class="gcard {"focus" if k==0 else ""}" style="--gc:{t["games"][k]}"><div class="gbadge">{g}</div><div class="gname">{n}</div><div class="gtag">{tag}</div></div>'
        for k, (n, tag, g) in enumerate(games))
    return f"""<div class="tv"><div class="tvin">{t['decor']}
      <div class="title">Ruckus Room</div>
      <div class="pill">● Ready for players: Living Room</div>
      <div class="players">{tiles}</div>
      <div class="sub">Robert picks a game on their phone, or use the remote.</div>
      <div class="games">{cards}</div></div></div>"""

def tv_trivia(t):
    ans = ["Jupiter", "Saturn", "Neptune", "Uranus"]
    shapes = ["▲", "◆", "●", "■"]
    grid = "".join(
        f'<div class="ans {"right" if k==1 else "dim"}" style="--ac:{t["answers"][k]}"><span class="shape">{shapes[k]}</span>{a}'
        + (f'<span class="who">{avatar(t,"Sam",1,54)}{avatar(t,"Kit",3,54)}</span>' if k == 1 else "") + '</div>'
        for k, a in enumerate(ans))
    strip = "".join(
        f'<div class="chip">{avatar(t, n, i, 56)}<b>{n}</b><span>{s}</span>{"<em>+"+str(g)+"</em>" if g else ""}</div>'
        for (n, i, _), s, g in zip(PLAYERS, [1250, 2100, 800, 1730], [0, 940, 0, 710]))
    return f"""<div class="tv"><div class="tvin q">{t['decor']}
      <div class="qhead"><span>Question 4 of 10 · Space</span><span class="clock">✓</span></div>
      <div class="bar"><div></div></div>
      <div class="prompt">Which planet has the most known moons?</div>
      <div class="grid">{grid}</div>
      <div class="banner">The answer is Saturn!</div>
      <div class="strip">{strip}</div></div></div>"""

def phone(t):
    btn = "".join(
        f'<div class="pbtn" style="--ac:{t["answers"][k]}"><span class="shape">{s}</span>{a}</div>'
        for k, (s, a) in enumerate(zip(["▲", "◆", "●", "■"], ["Jupiter", "Saturn", "Neptune", "Uranus"])))
    return f"""<div class="phone"><div class="pin">{t['pdecor']}
      <div class="pstatus">{avatar(t,"Robert",0,40)}<b>Robert</b><span class="lead">★</span><span class="pts">1,250 pts</span></div>
      <div class="ptimer"><div></div></div>
      <div class="pprompt">Which planet has the most known moons?</div>
      {btn}</div></div>"""

def phone_buzz(t):
    return f"""<div class="phone"><div class="pin">{t['pdecor']}
      <div class="pstatus">{avatar(t,"Jo",2,40)}<b>Jo</b><span class="pts">800 pts</span></div>
      <div class="bigbuzz" style="--ac:{t['players'][2]}">BUZZ!</div></div></div>"""

def icons(t):
    return f"""<div class="icons">
      <div><div class="tvicon">{icon_svg(t, 400, 240)}</div><div class="cap">Apple TV icon (3 layers, tilts with parallax)</div></div>
      <div><div class="phicon">{icon_svg(t, 1024, 1024)}</div><div class="cap">iPhone icon</div></div>
      <div><div class="shelf">{icon_svg(t, 1920, 720, cxf=0.2)}<div class="shelftxt">Ruckus Room</div></div><div class="cap">Top shelf banner</div></div></div>"""

def page(t):
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
    * {{ box-sizing: border-box; margin: 0; }}
    body {{ width: 2600px; background: #15151c; color: #fff; font-family: 'Inter Display', Inter, sans-serif; padding: 50px; }}
    h1 {{ font-size: 64px; font-weight: 900; }} .lede {{ font-size: 28px; color: #b9b9c9; margin: 8px 0 34px; max-width: 2000px; }}
    .row {{ display: flex; gap: 40px; align-items: flex-start; margin-bottom: 40px; }}
    .cap {{ font-size: 22px; color: #9a9aac; margin-top: 12px; text-align: center; }}
    .swatches {{ display:flex; gap:14px; margin-bottom: 30px; }} .sw {{ width:120px; height:60px; border-radius:14px; font-size:15px; display:flex; align-items:flex-end; padding:6px 10px; color:#0008; font-weight:700 }}
    .tv {{ width: 1280px; height: 720px; border-radius: 18px; overflow: hidden; border: 10px solid #000; box-shadow: 0 20px 60px #0008; position: relative; flex: none; }}
    .tvin {{ position:absolute; left:0; top:0; width:1920px; height:1080px; transform: scale(.6542); transform-origin: 0 0; background: {t['bg']}; color: {t['ink']};
      display:flex; flex-direction:column; align-items:center; justify-content:center; gap: 34px; overflow:hidden; }}
    .deco {{ position:absolute; pointer-events:none; }}
    .title {{ font-size: 120px; font-weight: 900; letter-spacing: -2px; {t['title_css']} transform: rotate(-2deg); position:relative; }}
    .pill {{ font-size: 30px; font-weight: 700; padding: 10px 26px; border-radius: 99px; background: {t['pill_bg']}; color: {t['pill_ink']}; position:relative; }}
    .players {{ display:flex; gap: 46px; position:relative; }} .ptile {{ display:flex; flex-direction:column; align-items:center; gap: 10px; }}
    .av {{ border-radius: 50%; display:flex; align-items:center; justify-content:center; font-weight:900; color:#fff; flex:none; {t['av_css']} }}
    .pname {{ font-size: 36px; font-weight: 800; }} .crown {{ font-size: 24px; font-weight: 800; color: {t['gold']}; }}
    .sub {{ font-size: 30px; color: {t['sub']}; position:relative; }}
    .games {{ display:flex; gap: 40px; position:relative; }}
    .gcard {{ width: 500px; height: 210px; border-radius: 34px; padding: 24px 30px; background: {t['card']}; {t['card_css']} display:flex; flex-direction:column; gap: 8px; position:relative; }}
    .gcard.focus {{ transform: scale(1.08); {t['focus_css']} }}
    .gbadge {{ position:absolute; right: 22px; top: 18px; width: 64px; height: 64px; border-radius: 20px; background: var(--gc); color:#fff; font-size: 40px; font-weight: 900; display:flex; align-items:center; justify-content:center; transform: rotate(8deg); {t['badge_css']} }}
    .gname {{ font-size: 44px; font-weight: 900; color: {t['card_ink']}; }} .gtag {{ font-size: 24px; color: {t['card_sub']}; padding-right: 60px; }}
    .q {{ justify-content:flex-start; padding: 60px 100px; gap: 30px; }}
    .qhead {{ width:100%; display:flex; justify-content:space-between; font-size: 30px; font-weight:700; color:{t['sub']}; position:relative; }}
    .clock {{ width: 70px; height: 70px; border-radius: 50%; background: {t['pill_bg']}; color:{t['pill_ink']}; display:flex; align-items:center; justify-content:center; font-size: 38px; font-weight:900; margin-top:-14px }}
    .bar {{ width:100%; height: 22px; border-radius: 99px; background: {t['track']}; position:relative; }} .bar div {{ width: 3%; height:100%; border-radius:99px; background: {t['answers'][0]}; }}
    .prompt {{ font-size: 72px; font-weight: 900; text-align:center; min-height: 190px; display:flex; align-items:center; position:relative; {t['prompt_css']} }}
    .grid {{ display:grid; grid-template-columns: 1fr 1fr; gap: 26px; width: 100%; position:relative; }}
    .ans {{ height: 128px; border-radius: 30px; background: var(--ac); color:#fff; font-size: 50px; font-weight: 900; display:flex; align-items:center; gap: 24px; padding: 0 34px; {t['ans_css']} }}
    .ans.dim {{ opacity: .28; transform: scale(.97); }} .ans.right {{ transform: scale(1.04); {t['right_css']} }}
    .shape {{ font-size: 38px; opacity: .85; }} .who {{ margin-left:auto; display:flex; gap: 8px; }} .who .av {{ font-size: 24px !important; border: 4px solid #fff; }}
    .banner {{ font-size: 50px; font-weight: 900; color: {t['gold']}; position:relative; {t['banner_css']} }}
    .strip {{ display:flex; gap: 24px; position:relative; }} .chip {{ display:flex; align-items:center; gap: 14px; padding: 10px 26px 10px 10px; border-radius: 99px; background: {t['card']}; color:{t['card_ink']}; font-size: 28px; {t['chip_css']} }}
    .chip span {{ color: {t['card_sub']}; font-weight:700 }} .chip em {{ font-style:normal; font-weight:900; color: #fff; background: {t['plus']}; padding: 2px 12px; border-radius: 99px; }}
    .phone {{ width: 390px; height: 800px; border-radius: 56px; border: 12px solid #000; overflow:hidden; position:relative; flex:none; box-shadow: 0 20px 60px #0008; }}
    .pin {{ position:absolute; inset:0; background: {t['pbg']}; color:{t['ink']}; padding: 60px 22px 26px; display:flex; flex-direction:column; gap: 16px; overflow:hidden }}
    .pstatus {{ display:flex; align-items:center; gap: 10px; font-size: 20px; position:relative; }} .pstatus .av {{ font-size: 18px !important; }} .lead {{ color: {t['gold']}; }} .pts {{ margin-left:auto; font-weight: 800; background:{t['pill_bg']}; color:{t['pill_ink']}; padding: 4px 12px; border-radius: 99px; }}
    .ptimer {{ height: 12px; border-radius: 99px; background: {t['track']}; position:relative }} .ptimer div {{ width: 64%; height: 100%; border-radius: 99px; background: {t['answers'][2]}; }}
    .pprompt {{ font-size: 25px; font-weight: 800; text-align:center; margin: 10px 0; position:relative; }}
    .pbtn {{ flex: 1; border-radius: 26px; background: var(--ac); color: #fff; font-size: 32px; font-weight: 900; display:flex; align-items:center; gap: 16px; padding: 0 24px; position:relative; {t['ans_css']} }}
    .pbtn .shape {{ font-size: 26px }}
    .bigbuzz {{ flex:1; margin: 30px 0 10px; border-radius: 50%; aspect-ratio: 1; align-self:center; width: 330px; flex: none; background: var(--ac); color:#fff; font-size: 76px; font-weight: 900; display:flex; align-items:center; justify-content:center; position:relative; {t['buzz_css']} }}
    .icons {{ display:flex; flex-wrap:wrap; gap: 40px; max-width: 1300px; align-items:flex-start; }}
    .tvicon svg {{ width: 400px; height: 240px; border-radius: 22px; box-shadow: 0 30px 50px #000a; display:block; transform: perspective(800px) rotateY(-8deg) rotateX(4deg); }}
    .phicon svg {{ width: 240px; height: 240px; border-radius: 54px; display:block; box-shadow: 0 20px 40px #0008 }}
    .shelf {{ position:relative; width: 720px; height: 270px; border-radius: 12px; overflow:hidden }} .shelf svg {{ width:100%; height:100%; display:block }}
    .shelftxt {{ position:absolute; inset:0 0 0 34%; display:flex; align-items:center; justify-content:center; font-size: 60px; font-weight: 900; transform: rotate(-2deg); {t['title_css']} }}
    </style></head><body>
    <h1>{t['name']}</h1><div class="lede">{t['blurb']}</div>
    <div class="swatches">{''.join(f'<div class="sw" style="background:{c}">{c}</div>' for c in t['swatch'])}</div>
    <div class="row">{tv_lobby(t)}<div>{phone(t)}<div class="cap">Phone: answering</div></div><div>{phone_buzz(t)}<div class="cap">Phone: buzzer</div></div></div>
    <div class="row">{tv_trivia(t)}<div style="display:flex;flex-direction:column;gap:30px">{icons(t)}</div></div>
    </body></html>"""

def confetti(colors, n=34, seed=3, w=1920, h=1080, size=(14, 30)):
    import random
    r = random.Random(seed)
    out = []
    for k in range(n):
        x, y = r.uniform(0, w), r.uniform(0, h)
        if 0.06*w < x < 0.94*w and 0.08*h < y < 0.95*h:
            continue
        c = colors[k % len(colors)]
        s = r.uniform(*size)
        shape = k % 3
        rad = "50%" if shape == 0 else ("4px" if shape == 1 else "99px")
        ww, hh = (s, s) if shape < 2 else (s*2.2, s*0.7)
        out.append(f'<div class="deco" style="left:{x:.0f}px;top:{y:.0f}px;width:{ww:.0f}px;height:{hh:.0f}px;background:{c};border-radius:{rad};transform:rotate({r.uniform(0,90):.0f}deg);opacity:.9"></div>')
    return "".join(out)

PLAYER_BRIGHT = ["#FF4D6D", "#3D8BFF", "#2ED47A", "#FFC23D", "#B45CFF", "#FF8A3D", "#22D3EE", "#FF5CC8"]

THEMES = {
 "A-neon-party": dict(
    name="A · Neon Party",
    blurb="Night-club party: deep purple sky, glowing hot pink, cyan and lemon accents, light confetti drifting in the corners. Big rounded type with a glow. Feels like a party at night and is easy on the eyes in a dark living room.",
    swatch=["#1B0B3A", "#FF3EA5", "#22E1FF", "#FFE14D", "#8B5CFF"],
    bg="radial-gradient(1200px 700px at 50% 0%, #4B1D9E 0%, #24104F 45%, #12072B 100%)",
    pbg="radial-gradient(500px 400px at 50% 0%, #4B1D9E 0%, #1E0D45 60%, #12072B 100%)",
    ink="#FFFFFF", sub="#C9B8F5", gold="#FFE14D",
    title_css="color:#fff; text-shadow: 0 0 18px #FF3EA5, 0 0 46px #FF3EA5, 5px 5px 0 #22E1FF;",
    pill_bg="#22E1FF22", pill_ink="#7DF0FF",
    av_css="box-shadow: 0 0 0 5px #ffffff30, 0 0 34px currentColor;",
    card="#2A1560", card_css="border: 3px solid #5B3BB0;", card_ink="#fff", card_sub="#C9B8F5",
    focus_css="border-color:#FF3EA5; box-shadow: 0 0 0 4px #FF3EA5, 0 0 60px #FF3EA5aa;",
    badge_css="box-shadow: 0 0 24px var(--gc);",
    games=["#FF3EA5", "#22B8FF", "#FFB020"],
    answers=["#FF3EA5", "#22B8FF", "#8B5CFF", "#FF9F1C"],
    track="#ffffff22", prompt_css="text-shadow: 0 4px 30px #8B5CFF;",
    ans_css="box-shadow: inset 0 -8px 0 #0003;", right_css="box-shadow: 0 0 0 6px #fff, 0 0 60px #22B8FF;",
    banner_css="text-shadow: 0 0 24px #FFE14D88;", chip_css="border: 2px solid #5B3BB0;", plus="#2ED47A",
    buzz_css="box-shadow: inset 0 -16px 0 #0004, 0 0 0 14px #ffffff18, 0 0 80px var(--ac);",
    players=PLAYER_BRIGHT,
    decor=confetti(["#FF3EA5", "#22E1FF", "#FFE14D", "#8B5CFF"], n=60, size=(10, 22)),
    pdecor=confetti(["#FF3EA5", "#22E1FF", "#FFE14D"], n=18, w=390, h=800, size=(6, 12), seed=5),
    icon_bg=["#5B21D6", "#1B0B3A"], icon_burst="#FF3EA5", icon_shadow="#22E1FF", icon_stroke="none", icon_letter="#FFFFFF",
    dots=["#FFE14D", "#22E1FF", "#FFE14D", "#22E1FF"]),
 "B-candy-pop": dict(
    name="B · Candy Pop",
    blurb="Bright daytime cartoon: warm sunset-orange to pink background, chunky white sticker cards with thick dark outlines and hard drop shadows, bouncy shapes. Loud, playful and very readable from the couch.",
    swatch=["#FF6B4A", "#FF3D7F", "#FFD23F", "#3DDC97", "#2B1B3D"],
    bg="linear-gradient(160deg, #FFB23F 0%, #FF6B4A 45%, #FF3D7F 100%)",
    pbg="linear-gradient(170deg, #FFB23F 0%, #FF6B4A 55%, #FF3D7F 100%)",
    ink="#2B1B3D", sub="#5A2A3A", gold="#2B1B3D",
    title_css="color:#fff; -webkit-text-stroke: 6px #2B1B3D; paint-order: stroke fill; text-shadow: 8px 8px 0 #2B1B3D;",
    pill_bg="#2B1B3D", pill_ink="#FFD23F",
    av_css="border: 6px solid #2B1B3D; box-shadow: 5px 5px 0 #2B1B3D;",
    card="#FFFFFF", card_css="border: 5px solid #2B1B3D; box-shadow: 8px 8px 0 #2B1B3D;", card_ink="#2B1B3D", card_sub="#6B5A78",
    focus_css="box-shadow: 14px 14px 0 #2B1B3D; background:#FFF6D6;",
    badge_css="border: 4px solid #2B1B3D; box-shadow: 4px 4px 0 #2B1B3D;",
    games=["#3D8BFF", "#FF3D7F", "#3DDC97"],
    answers=["#3D8BFF", "#2EC27E", "#B45CFF", "#FF8A1F"],
    track="#ffffff66", prompt_css="color:#fff; -webkit-text-stroke: 3px #2B1B3D; paint-order: stroke fill; text-shadow: 5px 5px 0 #2B1B3D;",
    ans_css="border: 5px solid #2B1B3D; box-shadow: 6px 6px 0 #2B1B3D;", right_css="box-shadow: 10px 10px 0 #2B1B3D; outline: 6px solid #FFD23F; outline-offset: 4px;",
    banner_css="color:#FFD23F; -webkit-text-stroke: 3px #2B1B3D; paint-order: stroke fill; text-shadow: 4px 4px 0 #2B1B3D;",
    chip_css="border: 4px solid #2B1B3D; box-shadow: 4px 4px 0 #2B1B3D;", plus="#2EC27E",
    buzz_css="border: 8px solid #2B1B3D; box-shadow: inset 0 -18px 0 #0003, 10px 10px 0 #2B1B3D;",
    players=PLAYER_BRIGHT,
    decor=confetti(["#FFFFFF", "#FFD23F", "#2B1B3D", "#3D8BFF"], n=40, size=(14, 30), seed=7),
    pdecor=confetti(["#FFFFFF", "#FFD23F", "#2B1B3D"], n=14, w=390, h=800, size=(8, 14), seed=9),
    icon_bg=["#FFB23F", "#FF3D7F"], icon_burst="#FFFFFF", icon_shadow="#2B1B3D", icon_stroke="#2B1B3D", icon_letter="#FF3D7F",
    dots=["#3D8BFF", "#FFD23F", "#3DDC97", "#FFFFFF"]),
 "C-game-show": dict(
    name="C · Game Show",
    blurb="TV quiz-show stage: midnight navy with spotlight beams, gold marquee title, glossy jewel-tone answer tiles. Feels like a big Saturday-night show; a bit classier than the other two.",
    swatch=["#0B1640", "#FFC83D", "#E8384F", "#1FA2FF", "#12C48B"],
    bg="radial-gradient(900px 600px at 50% 110%, #1E3A8A 0%, transparent 70%), conic-gradient(from 180deg at 50% -10%, #0B1640 0deg, #16246A 12deg, #0B1640 24deg, #16246A 36deg, #0B1640 48deg, #16246A 60deg, #0B1640 72deg, #16246A 84deg, #0B1640 96deg, #16246A 108deg, #0B1640 120deg, #16246A 132deg, #0B1640 144deg, #16246A 156deg, #0B1640 168deg, #16246A 180deg, #0B1640 360deg)",
    pbg="linear-gradient(180deg, #16246A 0%, #0B1640 70%)",
    ink="#FFFFFF", sub="#A9B6E8", gold="#FFC83D",
    title_css="background: linear-gradient(180deg, #FFF1B8 0%, #FFC83D 50%, #E08A00 100%); -webkit-background-clip: text; color: transparent; filter: drop-shadow(0 6px 0 #7A3E00) drop-shadow(0 0 30px #FFC83D66);",
    pill_bg="#FFC83D", pill_ink="#0B1640",
    av_css="border: 6px solid #FFC83D; box-shadow: 0 8px 20px #0008;",
    card="linear-gradient(180deg, #24358A, #16246A)", card_css="border: 3px solid #3B53B8; box-shadow: 0 10px 30px #0007;", card_ink="#fff", card_sub="#A9B6E8",
    focus_css="border-color:#FFC83D; box-shadow: 0 0 0 4px #FFC83D, 0 20px 40px #000a;",
    badge_css="box-shadow: 0 6px 14px #0007;",
    games=["#E8384F", "#1FA2FF", "#12C48B"],
    answers=["#E8384F", "#1FA2FF", "#F5A623", "#12C48B"],
    track="#ffffff1f", prompt_css="",
    ans_css="background: linear-gradient(180deg, color-mix(in srgb, var(--ac) 80%, white), var(--ac) 55%, color-mix(in srgb, var(--ac) 75%, black)); border: 3px solid #ffffff55; box-shadow: 0 10px 24px #0008;", right_css="box-shadow: 0 0 0 6px #FFC83D, 0 0 50px #FFC83Daa;",
    banner_css="", chip_css="border: 2px solid #3B53B8;", plus="#12C48B",
    buzz_css="background: radial-gradient(circle at 40% 30%, color-mix(in srgb, var(--ac) 60%, white), var(--ac) 55%, color-mix(in srgb, var(--ac) 70%, black)); border: 10px solid #FFC83D; box-shadow: 0 20px 40px #000a;",
    players=PLAYER_BRIGHT,
    decor="".join(f'<div class="deco" style="left:{x}px;top:{y}px;width:16px;height:16px;border-radius:50%;background:#FFE7A0;box-shadow:0 0 14px #FFC83D"></div>' for x in range(30, 1920, 70) for y in (24, 1040)),
    pdecor="",
    icon_bg=["#1E3A8A", "#0B1640"], icon_burst="#FFC83D", icon_shadow="#7A3E00", icon_stroke="none", icon_letter="#E8384F",
    dots=["#E8384F", "#1FA2FF", "#12C48B", "#FFFFFF"]),
}

for key, t in THEMES.items():
    (OUT / f"{key}.html").write_text(page(t))
print("ok")
