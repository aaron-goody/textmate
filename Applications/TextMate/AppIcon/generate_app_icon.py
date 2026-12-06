#!/usr/bin/env python3
"""Generate AppIcon.icon, TextMate’s app icon (an Icon Composer document).

The icon is a purple African daisy whose petals form a rounded square and
fill it edge to edge: each petal’s length depends on its angle so its tip
lands on a superellipse. The back petals’ superellipse lies just outside the
icon, so they run under its edge; the front petals’ tips stay inside. It is drawn as three SVG layers so Liquid Glass gives them depth: back petals, front
petals (with the dark throat) and the seed head, each with a dark mode
variant, on a light or dark background.

AppIcon.icon is checked in; change this script and run it again rather than
editing the SVGs:

    python3 Applications/TextMate/AppIcon/generate_app_icon.py

Preview with Icon Composer, or render a rendition (Default, Dark, …) with
    "$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" \
        AppIcon.icon --export-image --output-file out.png --platform macOS \
        --rendition Dark --width 512 --height 512 --scale 1

Note: icon.json uses only the *-specializations keys (fill-specializations,
image-name-specializations). A plain ‘fill’ or ‘image-name’ next to them
wins over the dark mode specialization.
"""
import json, math, os, random, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), 'AppIcon.icon')
SIZE = 1024
C = SIZE / 2  # flower center

PALETTES = {
    'light': {
        'back':  ('#6c1086', '#c535dc', '#f27cff'),   # base, middle, tip
        'front': ('#8c1aa6', '#e651f7', '#ff9dff'),
        'vein':  '#6a0a80',
        'vein_opacity': 0.22,
        'edge':  '#5a0870',
        'throat': '#3d0052',
        'disc':  ('#2a2f5c', '#0d0f24'),
        'seed':  '#3b4a8a',
        'pollen': ('#ffe14d', '#f4a100'),
    },
    'dark': {
        'back':  ('#3c0650', '#8a1fa6', '#c04fd8'),
        'front': ('#6a0f84', '#cf3fea', '#ff86fb'),
        'vein':  '#2a0038',
        'vein_opacity': 0.30,
        'edge':  '#24002e',
        'throat': '#1c0026',
        'disc':  ('#1d2147', '#06070f'),
        'seed':  '#5a6ad0',
        'pollen': ('#ffe873', '#ffb000'),
    },
}

def petal_path (length, width, base=26):
	"""A petal pointing up (negative y) from the origin: narrow base, widest at ~60%, rounded pointed tip."""
	w = width / 2
	L = length
	return (f'M {-base/2:.1f} 0 '
	        f'C {-w*0.55:.1f} {-L*0.18:.1f} {-w:.1f} {-L*0.45:.1f} {-w*0.98:.1f} {-L*0.68:.1f} '
	        f'C {-w*0.95:.1f} {-L*0.88:.1f} {-w*0.35:.1f} {-L*0.985:.1f} 0 {-L:.1f} '
	        f'C {w*0.35:.1f} {-L*0.985:.1f} {w*0.95:.1f} {-L*0.88:.1f} {w*0.98:.1f} {-L*0.68:.1f} '
	        f'C {w:.1f} {-L*0.45:.1f} {w*0.55:.1f} {-L*0.18:.1f} {base/2:.1f} 0 Z')

def veins (length, width, count=3):
	paths = []
	for i in range(count):
		t = (i - (count - 1) / 2) / ((count - 1) / 2)  # -1 … 1
		x_end = t * width * 0.30
		paths.append(f'M {t*4:.1f} {-length*0.12:.1f} Q {x_end*0.9:.1f} {-length*0.5:.1f} {x_end:.1f} {-length*0.86:.1f}')
	return paths

SQUIRCLE_N = 4  # exponent of the superellipse the petal tips follow (concentric with the icon’s rounded square)

def squircle_radius (angle_deg, half_size):
	"""Distance from the center to the superellipse |x|^n + |y|^n = half_size^n at the given angle."""
	a = math.radians(angle_deg)
	n = SQUIRCLE_N
	return half_size / (abs(math.cos(a)) ** n + abs(math.sin(a)) ** n) ** (1 / n)

def ring (pal, kind, count, half_size, width, offset_deg, jitter, seed):
	"""Petals whose tips lie on a superellipse with the given half size; corner petals are longer and a bit wider."""
	rnd = random.Random(seed)
	base, mid, tip = pal[kind]
	length = half_size  # gradients are laid out for the shortest petal; longer ones keep the tip color
	out = [f'<defs><linearGradient id="{kind}" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="{-length:.0f}">'
	       f'<stop offset="0" stop-color="{base}"/><stop offset="0.45" stop-color="{mid}"/><stop offset="1" stop-color="{tip}"/>'
	       f'</linearGradient>'
	       f'<linearGradient id="{kind}-side" gradientUnits="userSpaceOnUse" x1="{-width/2:.0f}" y1="0" x2="{width/2:.0f}" y2="0">'
	       f'<stop offset="0" stop-color="#000" stop-opacity="0.28"/><stop offset="0.45" stop-color="#000" stop-opacity="0"/>'
	       f'<stop offset="0.6" stop-color="#fff" stop-opacity="0.10"/><stop offset="1" stop-color="#000" stop-opacity="0.18"/>'
	       f'</linearGradient></defs>']
	for i in range(count):
		angle = offset_deg + i * 360 / count + rnd.uniform(-jitter, jitter)
		L = squircle_radius(angle, half_size) * rnd.uniform(0.985, 1.0)
		W = width * (L / half_size) ** 0.8 * rnd.uniform(0.95, 1.04)
		d = petal_path(L, W)
		out.append(f'<g transform="translate({C} {C}) rotate({angle:.2f})">')
		out.append(f'<path d="{d}" fill="url(#{kind})" stroke="{pal["edge"]}" stroke-opacity="0.35" stroke-width="2"/>')
		out.append(f'<path d="{d}" fill="url(#{kind}-side)"/>')
		if kind == 'front':
			for v in veins(L, W):
				out.append(f'<path d="{v}" fill="none" stroke="{pal["vein"]}" stroke-opacity="{pal["vein_opacity"]}" stroke-width="2.5" stroke-linecap="round"/>')
		out.append('</g>')
	return out

def throat (pal):
	return [f'<defs><radialGradient id="throat" cx="{C}" cy="{C}" r="300" gradientUnits="userSpaceOnUse">'
	        f'<stop offset="0.30" stop-color="{pal["throat"]}" stop-opacity="0.95"/>'
	        f'<stop offset="0.55" stop-color="{pal["throat"]}" stop-opacity="0.35"/>'
	        f'<stop offset="1" stop-color="{pal["throat"]}" stop-opacity="0"/></radialGradient></defs>',
	        f'<circle cx="{C}" cy="{C}" r="300" fill="url(#throat)"/>']

def svg (body):
	return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">\n'
	        + '\n'.join(body) + '\n</svg>\n')

def disc (pal):
	rnd = random.Random(7)
	R = 100
	d0, d1 = pal['disc']
	p0, p1 = pal['pollen']
	body = [f'<defs><radialGradient id="disc" cx="{C}" cy="{C}" r="{R}" gradientUnits="userSpaceOnUse">'
	        f'<stop offset="0" stop-color="{d0}"/><stop offset="1" stop-color="{d1}"/></radialGradient>'
	        f'<radialGradient id="pollen" cx="0.4" cy="0.35" r="0.7"><stop offset="0" stop-color="{p0}"/><stop offset="1" stop-color="{p1}"/></radialGradient></defs>',
	        f'<circle cx="{C}" cy="{C}" r="{R}" fill="url(#disc)"/>']
	# seeds: golden-angle spiral of small dots
	n = 150
	for k in range(n):
		r = (R - 22) * math.sqrt((k + 0.5) / n)
		a = k * 137.508 * math.pi / 180
		x, y = C + r * math.cos(a), C + r * math.sin(a)
		body.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{3.2 + 2.2*(r/R):.1f}" fill="{pal["seed"]}" fill-opacity="{0.35 + 0.45*(r/R):.2f}"/>')
	# pollen: a ring of anthers just inside the edge
	for k in range(18):
		a = (k + rnd.uniform(-0.15, 0.15)) * 2 * math.pi / 18
		r = R - 8 + rnd.uniform(-3, 3)
		x, y = C + r * math.cos(a), C + r * math.sin(a)
		body.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{rnd.uniform(7.5, 9.5):.1f}" fill="url(#pollen)"/>')
	return svg(body)

os.makedirs(os.path.join(OUT, 'Assets'), exist_ok=True)
for name, pal in PALETTES.items():
	suffix = '' if name == 'light' else '-dark'
	files = {
		f'back{suffix}.svg':  svg(ring(pal, 'back', 20, 560, 165, 360 / 40, 1.0, 1)),
		f'front{suffix}.svg': svg(ring(pal, 'front', 20, 468, 124, 0, 1.0, 2) + throat(pal)),
		f'disc{suffix}.svg':  disc(pal),
	}
	for fname, content in files.items():
		with open(os.path.join(OUT, 'Assets', fname), 'w') as f:
			f.write(content)

def layer (name, glass):
	return {
		'name': name,
		'glass': glass,
		'image-name-specializations': [ { 'value': f'{name}.svg' }, { 'appearance': 'dark', 'value': f'{name}-dark.svg' } ],
	}

icon = {
	'fill-specializations': [
		{ 'value': { 'linear-gradient': [ 'display-p3:0.55,0.16,0.68,1.00', 'display-p3:0.40,0.08,0.52,1.00' ] } },
		{ 'appearance': 'dark', 'value': { 'linear-gradient': [ 'display-p3:0.24,0.04,0.32,1.00', 'display-p3:0.12,0.01,0.17,1.00' ] } },
	],
	'groups': [
		{ 'name': 'Seed head',    'layers': [ layer('disc', True) ],  'shadow': { 'kind': 'neutral', 'opacity': 0.5 }, 'translucency': { 'enabled': False, 'value': 0.5 }, 'specular': True },
		{ 'name': 'Front petals', 'layers': [ layer('front', True) ], 'shadow': { 'kind': 'neutral', 'opacity': 0.4 }, 'translucency': { 'enabled': False, 'value': 0.15 }, 'specular': True },
		{ 'name': 'Back petals',  'layers': [ layer('back', False) ], 'shadow': { 'kind': 'neutral', 'opacity': 0.3 }, 'translucency': { 'enabled': False, 'value': 0.5 }, 'specular': False },
	],
	'supported-platforms': { 'squares': [ 'macOS' ] },
}
with open(os.path.join(OUT, 'icon.json'), 'w') as f:
	json.dump(icon, f, indent=2)
