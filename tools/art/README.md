# Icon and preview art

Generated art for the app icons, top shelf images and the theme preview sheets. Needs Python 3,
Node with Playwright, and the Inter Display font (OFL) installed.

```sh
python3 tools/art/icons.py /tmp/art && node tools/art/shot-icons.js /tmp/art     # icon layers + top shelf + iPhone icon
python3 tools/art/previews.py /tmp/prev && node tools/art/shot-previews.js /tmp/prev 1 A-neon-party B-candy-pop C-game-show
```

Then copy the PNGs into the asset catalogs (file names match the existing ones). See `docs/THEME.md`.
