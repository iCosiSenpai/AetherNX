#!/usr/bin/env python3
"""Builds the AetherNX website into a folder (GitHub Pages: .github/workflows/pages.yml): the static files of site/, and from the games table
(docs/images/gallery.tsv) and Studio's pages (docs/images/studio, studio/tools/snapshots.sh):
- a spine per game, drawn by site/style.css: the game's name on a colour of the shelf's own. No picture of a game: those belong to its publisher
- WebP copies of Studio's pages
- the shelves written into index.html (no script needed to see them; site/app.js only pulls the spines)
Needs Pillow. Usage: site/tools/build.py <output folder>"""
import html, json, shutil, sys
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SITE, IMAGES = ROOT / 'site', ROOT / 'docs' / 'images'
HUES = (285, 195, 340, 250, 165, 20, 225, 305, 60, 270, 180, 0, 235)   # OKLCH hues of the shelf, two neighbours never alike
TONES = (0.44, 0.36, 0.50, 0.40, 0.47)   # their lightness: dark enough for the white title


def games():
    out = []
    for line in (IMAGES / 'gallery.tsv').read_text(encoding='utf-8').splitlines():
        if not line.strip() or line.startswith('#'): continue
        name, note, tid = line.split('\t')
        n = len(out)
        out.append({'name': name, 'note': note, 'tid': tid, 'switch2': tid.startswith('04'), 'style': f'--hue:{HUES[n % len(HUES)]};--tone:{TONES[n % len(TONES)]}'})
    return out


def remark(g):
    return html.escape(g['note'] or ('Switch 2' if g['switch2'] else 'Switch'))


def spine_html(g, lead=False):
    name, note = html.escape(g['name']), remark(g)
    return (f'<li class="spine{" is-out" if lead else ""}" style="{g["style"]}" data-name="{name}" data-note="{note}" data-tid="{g["tid"]}"'
            f'{" data-switch2" if g["switch2"] else ""}><button type="button" aria-label="{name}: {note}"><span>{name}</span></button></li>')


def main(out):
    out = Path(out)
    if out.exists(): shutil.rmtree(out)
    shutil.copytree(SITE, out, ignore=shutil.ignore_patterns('tools', '*.md', '.DS_Store'))
    (out / 'shots').mkdir()
    shelf = games()
    for png in sorted((IMAGES / 'studio').glob('*.png')):
        img = Image.open(png).convert('RGB')
        if img.width > 2000: img = img.resize((2000, round(img.height * 2000 / img.width)), Image.LANCZOS)
        img.save(out / 'shots' / f'{png.stem}.webp', 'WEBP', quality=84, method=6)
    lead = next((g for g in shelf if g['tid'] == '04007EF01F8AE000'), shelf[0])
    # the hero's shelf: 44 games, the lead pulled out right of the middle, under its open case (the shelf is centred and cut at both edges)
    hero = [g for g in shelf if g is not lead][:43]
    hero.insert(29, lead)
    page = (out / 'index.html').read_text(encoding='utf-8')
    page = page.replace('<!--SHELF-HERO-->', '\n'.join(spine_html(g, lead=g is lead) for g in hero))
    page = page.replace('<!--SHELF-ALL-->', '\n'.join(spine_html(g) for g in shelf))
    page = page.replace('{{GAMES}}', str(len(shelf))).replace('{{SWITCH2}}', str(sum(g['switch2'] for g in shelf)))
    page = page.replace('{{LEAD_STYLE}}', lead['style']).replace('{{LEAD_NAME}}', html.escape(lead['name'])).replace('{{LEAD_TID}}', lead['tid'])
    page = page.replace('{{LEAD_NOTE}}', remark(lead)).replace('{{VERSION}}', (ROOT / 'VERSION').read_text().strip())
    (out / 'index.html').write_text(page, encoding='utf-8')
    (out / 'games.json').write_text(json.dumps([{k: g[k] for k in ('name', 'note', 'tid', 'switch2')} for g in shelf], ensure_ascii=False), encoding='utf-8')
    print(f'{len(shelf)} games, site in {out}')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else ROOT / '_site')
