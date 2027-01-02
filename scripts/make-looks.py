"""Writes src/looks/styles.css and src/looks/styles.ts: the colours, type and shape of each style. Every style is checked
first: each kind of word against every surface it can sit on (4.5 and up), and the button's words on the button. A style
that is hard to read stops the build of these files. Change a style here, then run: python3 scripts/make-looks.py"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
F = {"instrument": '"Instrument Sans Variable"', "nunito": '"Nunito Variable"', "urbanist": '"Urbanist Variable"', "fraunces": '"Fraunces Variable"', "outfit": '"Outfit Variable"', "sora": '"Sora Variable"', "manrope": '"Manrope Variable", "Manrope"'}

# id, name, one line, light or dark, then: ground, nav, surface, field, line, ink, soft, muted, faint, accent (buttons and
# links), on (words on the accent), tint, red, amber, green, info, second (charts, stripes), fresh (the newest line), display
# font, text font, corner radius, backdrop (css), swatch (css)
S = [
  dict(id="forest", name="Forest", about="Pale sage with fresh green, like a garden board.", tone="light", ground="#E6EEE7", nav="#FFFFFF", surface="#FFFFFF", s2="#F1F6F1", s3="#DDE8DE", field="#FFFFFF", line="#D3DFD4", strong="#9DB3A1",
       ink="#08261F", soft="#22423A", muted="#466057", faint="#4E675E", accent="#0B4A3A", on="#DFFFC2", tint="#D9F3C4", red="#A83020", amber="#7A4B00", green="#1B6B2F", info="#1F5585", second="#84D84F", fresh="#4FA61E", d="instrument", t="instrument", r=24,
       bg="linear-gradient(160deg,#EAF3EA 0,#DCEBDD 55%,#CFE8C2 100%)", sw="linear-gradient(135deg,#E6EEE7 45%,#9BE36A 46% 72%,#06352B 73%)"),
  dict(id="clay", name="Clay", about="Soft, rounded and friendly, in lilac and cream.", tone="light", ground="#E4DAF4", nav="#FBF6F4", surface="#FBF5F2", s2="#F3EAF0", s3="#E9DDF0", field="#FFFFFF", line="#DDCFE8", strong="#A994C6",
       ink="#2C2050", soft="#43356A", muted="#5B4D7C", faint="#605282", accent="#6242B8", on="#FFFFFF", tint="#E6DBFA", red="#A92C3C", amber="#84480A", green="#2A6540", info="#2B5490", second="#F2A48F", fresh="#E2694F", d="nunito", t="nunito", r=30,
       bg="linear-gradient(180deg,#DDD0F3,#EADFF2)", sw="radial-gradient(circle at 32% 30%,#F4B5A3 0 20%,transparent 21%),radial-gradient(circle at 68% 66%,#6F4FC4 0 26%,transparent 27%),#DDD0F3"),
  dict(id="relief", name="Relief", about="Cool white with raised and pressed shapes.", tone="light", ground="#E4EAF3", nav="#E9EEF6", surface="#E9EEF6", s2="#DFE6F1", s3="#D5DEEC", field="#F3F6FB", line="#D3DCEA", strong="#9FB0CB",
       ink="#0C1A38", soft="#2A3A5C", muted="#465776", faint="#4A5B7A", accent="#1C4FD0", on="#FFFFFF", tint="#D3E0FA", red="#A82B2B", amber="#7B4A00", green="#1A6143", info="#1C4FD0", second="#6EA0FF", fresh="#1C4FD0", d="sora", t="manrope", r=26,
       bg="#E4EAF3", sw="radial-gradient(circle at 50% 50%,#1C4FD0 0 22%,#F3F6FB 23% 40%,#CDD8E9 41%)"),
  dict(id="coast", name="Coast", about="Cut paper: Kakinada’s sunrise, sea and palms.", tone="light", ground="#F6EADB", nav="#FDF7EE", surface="#FDF8F0", s2="#F5EBDD", s3="#EBDDCA", field="#FFFFFF", line="#E4D4BE", strong="#B79E7E",
       ink="#123540", soft="#2C4B54", muted="#4A5F62", faint="#526568", accent="#17535F", on="#FFF6E6", tint="#DCEBE8", red="#A5361C", amber="#854700", green="#2B6446", info="#1D5A7A", second="#EE8A5B", fresh="#D95F33", d="fraunces", t="instrument", r=18,
       bg="linear-gradient(180deg,#FADCC6 0,#F9E3CD 34%,#F6EADB 70%)", sw="radial-gradient(circle at 50% 46%,#FBE3A0 0 20%,transparent 21%),linear-gradient(180deg,#F5B895 0 56%,#3E8C93 57% 76%,#17535F 77%)"),
  dict(id="bloom", name="Bloom", about="White, with orange, pink and purple cards.", tone="light", ground="#F6F3F7", nav="#FFFFFF", surface="#FFFFFF", s2="#FAF1F7", s3="#F1E3EF", field="#FFFFFF", line="#EADDE8", strong="#BFA3BC",
       ink="#26102E", soft="#45284E", muted="#634A6B", faint="#6A5172", accent="#A3236F", on="#FFFFFF", tint="#FBDDEC", red="#AE2A22", amber="#8A4600", green="#2A6540", info="#4A45B0", second="#F58A4B", fresh="#E4572E", d="urbanist", t="urbanist", r=26,
       bg="radial-gradient(70vmax 46vmax at 100% 0,#FAD0DF 0,rgba(250,208,223,0) 70%),radial-gradient(60vmax 46vmax at 0 100%,#E2D3F6 0,rgba(226,211,246,0) 70%),#F6F3F7", sw="linear-gradient(135deg,#F58A4B,#D63A86 52%,#6A45C4)"),
  dict(id="clinic", name="Clear", about="Calm teal and white, for reading quickly.", tone="light", ground="#EAF2F3", nav="#FFFFFF", surface="#FFFFFF", s2="#F2F8F8", s3="#DDEBEC", field="#FFFFFF", line="#D2E2E4", strong="#93B2B6",
       ink="#0B2A31", soft="#24444B", muted="#45626A", faint="#4B6870", accent="#0E5C6B", on="#FFFFFF", tint="#D5EBED", red="#AB2B22", amber="#7C4A00", green="#1B6443", info="#1C578F", second="#45A7AE", fresh="#E0693A", d="manrope", t="manrope", r=20,
       bg="linear-gradient(180deg,#C9E5E7 0,#DCECEE 300px,#EAF2F3 620px)", sw="linear-gradient(180deg,#2F7D88,#9CCBD0 55%,#FFFFFF 56%)"),
  dict(id="volt", name="Volt", about="Light grey, black buttons, neon words.", tone="light", ground="#E5E6E4", nav="#F4F5F3", surface="#FFFFFF", s2="#F1F2EF", s3="#DFE1DB", field="#FFFFFF", line="#D5D7D1", strong="#A2A69B",
       ink="#0D0F0C", soft="#2B2E28", muted="#50544B", faint="#555950", accent="#12150F", on="#C4FF3D", tint="#E9FBC0", red="#AD2A1C", amber="#7C4900", green="#2C6418", info="#1E5485", second="#A6E516", fresh="#6FA800", d="outfit", t="outfit", r=24,
       bg="linear-gradient(180deg,#EDEEEB,#DEE0DB)", sw="linear-gradient(135deg,#12150F 50%,#C4FF3D 51%)"),
  dict(id="aurora", name="Aurora", about="Silver glass with a soft rainbow edge.", tone="light", ground="#DCDDE8", nav="#F0F0F7", surface="rgba(255,255,255,.72)", s2="rgba(255,255,255,.6)", s3="rgba(72,62,190,.13)", field="#FFFFFF", line="rgba(50,46,110,.17)", strong="rgba(50,46,110,.38)",
       ink="#17163A", soft="#322F5A", muted="#474570", faint="#4A4872", accent="#4138C2", on="#FFFFFF", tint="#E2E0FB", red="#98203D", amber="#743E04", green="#155643", info="#33469F", second="#4FC3E0", fresh="#C23B93", d="sora", t="instrument", r=24,
       bg="linear-gradient(125deg,#D2E6F3 0,#DCDDE8 32%,#F0D8EA 62%,#DAD8F4 82%,#D4EEE7 100%)", sw="conic-gradient(from 40deg,#9FE3F0,#C5B6FF,#FFC1E3,#FFE3B5,#9FE3F0)"),
  dict(id="ember", name="Ember", about="Dark brown with a burnt orange glow.", tone="dark", ground="#130C08", nav="#1A110B", surface="#21160F", s2="#2A1C13", s3="#372519", field="#170F0A", line="#3E2A1C", strong="#6E4B32",
       ink="#FFF4EA", soft="#F0DDCB", muted="#CDB29B", faint="#B89B83", accent="#FF9148", on="#271102", tint="#33200F", red="#FF9C86", amber="#FFC163", green="#7FE3A8", info="#A9CFF0", second="#7FE3A8", fresh="#7FE3A8", d="urbanist", t="urbanist", r=24,
       bg="radial-gradient(80vmax 56vmax at 92% -6%,#5A2A0E 0,rgba(90,42,14,0) 66%),#130C08", sw="radial-gradient(circle at 78% 20%,#FF9148,#6B3110 46%,#130C08 78%)"),
  dict(id="orbit", name="Orbit", about="Mission control: black, thin letters, signal colours.", tone="dark", ground="#08090B", nav="#0E1013", surface="#15181C", s2="#1C2025", s3="#272C33", field="#0E1013", line="#2A3037", strong="#4C555F",
       ink="#F4F6F8", soft="#DADFE4", muted="#A6AFB8", faint="#929CA6", accent="#FF8552", on="#260C00", tint="#261A14", red="#FF9385", amber="#FFC062", green="#93EE75", info="#9CCBF5", second="#93EE75", fresh="#93EE75", d="urbanist", t="urbanist", r=28,
       bg="radial-gradient(60vmax 40vmax at 0 100%,#12283A 0,rgba(18,40,58,0) 70%),#08090B", sw="radial-gradient(circle,#FF8552 0 9%,#08090B 10% 24%,#4C555F 25% 27%,#08090B 28% 44%,#4C555F 45% 47%,#08090B 48%)"),
  dict(id="ocean", name="Ocean", about="Deep navy and violet glass with sea green.", tone="dark", ground="#0A1A33", nav="#0D2140", surface="#132A4A", s2="#193457", s3="#234268", field="#0D2140", line="#28476E", strong="#4B6F9C",
       ink="#F1F8FF", soft="#D5E4F5", muted="#AEC4DD", faint="#9AB3CF", accent="#46EDB9", on="#02261B", tint="#123C44", red="#FFA095", amber="#FFCB72", green="#6EEBB0", info="#A6CEFF", second="#B79BFF", fresh="#B79BFF", d="instrument", t="instrument", r=24,
       bg="radial-gradient(70vmax 50vmax at 100% 20%,#34246B 0,rgba(52,36,107,0) 66%),radial-gradient(70vmax 50vmax at 0 90%,#0B4745 0,rgba(11,71,69,0) 64%),#0A1A33", sw="linear-gradient(135deg,#0E5A55,#0A1A33 48%,#4A2F92)"),
  dict(id="violet", name="Violet", about="Deep purple dusk with a soft lit line.", tone="dark", ground="#130A33", nav="#1A0F42", surface="#21154F", s2="#2A1D60", s3="#372877", field="#180E3E", line="#3C2C7E", strong="#6853B4",
       ink="#F8F4FF", soft="#E3DAFA", muted="#C2B5E6", faint="#B0A1DA", accent="#CDB5FF", on="#1C0B4A", tint="#2E1F68", red="#FFA3B4", amber="#FFCC7C", green="#8BE8C6", info="#A5CDFF", second="#FF9EDB", fresh="#FF9EDB", d="instrument", t="instrument", r=28,
       bg="radial-gradient(80vmax 54vmax at 88% 0,#43269A 0,rgba(67,38,154,0) 64%),radial-gradient(60vmax 50vmax at 4% 96%,#3A1670 0,rgba(58,22,112,0) 66%),#130A33", sw="linear-gradient(140deg,#8B63F2,#34188A 55%,#130A33)"),
]

def rgb(c):
    if c.startswith("rgba"):
        a = [float(x) for x in c[5:-1].split(",")]
        return a[:3], a[3]
    return [int(c[i:i + 2], 16) for i in (1, 3, 5)], 1.0
def on(c, g):
    (f, a), (b, _) = rgb(c), rgb(g)
    return "#" + "".join(f"{round(f[i] * a + b[i] * (1 - a)):02X}" for i in range(3))
def lum(c):
    v = [x / 255 for x in rgb(c)[0]]
    v = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in v]
    return .2126 * v[0] + .7152 * v[1] + .0722 * v[2]
def ratio(a, b):
    x, y = sorted((lum(a), lum(b)), reverse=True)
    return (x + .05) / (y + .05)

import re
bad = []
for s in S:
    grounds = [s["ground"]] + [c for c in re.findall(r"#[0-9A-Fa-f]{6}", s["bg"])]
    faces = [on(s[k], g) for g in grounds for k in ("surface", "s2", "s3")] + [s["nav"], s["field"], s["tint"]]
    for k in ("ink", "soft", "muted", "faint", "accent", "red", "amber", "green", "info"):
        need = 4.5
        w = min((ratio(s[k], f), f) for f in dict.fromkeys(faces + grounds))
        if w[0] < need:
            bad.append(f"{s['id']}: {k} {s[k]} on {w[1]} is {w[0]:.1f}")
    if ratio(s["on"], s["accent"]) < 4.5:
        bad.append(f"{s['id']}: words on the button {ratio(s['on'], s['accent']):.1f}")
if bad:
    print("\n".join(bad)); sys.exit(1)

css = ["/* Written by scripts/make-looks.py: change a style there, not here. */"]
for s in S:
    i = s["id"]; light = s["tone"] == "light"
    av = [s["amber"], s["info"], s["red"], s["green"], s["accent"]]
    fam = lambda k: f'{F[k]}, "Noto Sans Telugu", system-ui, sans-serif'
    css.append(f''':root[data-look][data-look="{i}"] {{
  --color-ground: {s["ground"]}; --color-nav: {s["nav"]}; --color-surface: {s["surface"]}; --color-surface-2: {s["s2"]}; --color-surface-3: {s["s3"]}; --color-field: {s["field"]}; --color-chip: {s["s2"]};
  --color-line: {s["line"]}; --color-line-soft: {s["line"]}; --color-line-strong: {s["strong"]};
  --color-ink: {s["ink"]}; --color-ink-soft: {s["soft"]}; --color-muted: {s["muted"]}; --color-faint: {s["faint"]};
  --color-gold: {s["accent"]}; --color-gold-hover: {s["accent"]}; --color-gold-light: {s["accent"]}; --color-link: {s["accent"]}; --color-on-gold: {s["on"]}; --color-accent-tint: {s["tint"]}; --color-accent-line: {s["strong"]};
  --color-red: {s["red"]}; --color-amber: {s["amber"]}; --color-green: {s["green"]}; --color-info: {s["info"]}; --color-stripe: {s["second"]};
  {" ".join(f"--color-av{n + 1}: {c};" for n, c in enumerate(av))} --color-series-1: {s["accent"]}; --color-series-2: {s["second"]};
  --font-display: {fam(s["d"])}; --font-sans: {fam(s["t"])};
  --print-line: {s["accent"]}; --print-new: {s["fresh"]}; --print-rest: {s["strong"]}; --look-r: {s["r"]}px; --look-bg: {s["bg"]}; color-scheme: {s["tone"]};
}}''')
    if s["surface"].startswith("rgba"):
        css.append(f'[data-look="{i}"] :is(dialog, .menu, [role="menu"], [role="listbox"], .sticky, .fixed, .absolute[role="status"]) {{ --color-surface: #FFFFFF; --color-surface-2: #F3F3FA; --color-surface-3: #E6E5F3; --color-chip: #E6E5F3; }}')
ids = ", ".join(f'[data-look="{s["id"]}"]' for s in S)
css.append(f''':is({ids}) :is(.card, .kpi) {{ border-radius: var(--look-r); }}
:is({ids}) :is(.btn, .btn-gold, .input-sm) {{ border-radius: 999px; }}
:is({ids}) :is(.title, .headline) {{ font-weight: 600; font-style: normal; text-transform: none; letter-spacing: -.022em; line-height: 1.1; }}
:is({ids}) .eyebrow {{ font-size: 14px; font-weight: 600; letter-spacing: 0; text-transform: none; color: var(--color-muted); }}
:is({ids}) .tab-label {{ font-size: 11px; letter-spacing: -.01em; }}
:is({ids}) .tab.active .tab-icon {{ width: 54px; border-radius: 999px; background: var(--color-accent-tint); }}
:is({ids}) .chip-gold {{ color: var(--color-gold) !important; }}
:is({ids}) .tbl th {{ background: var(--color-surface-2); }}''')
(ROOT / "src/looks/styles.css").write_text("\n".join(css) + "\n")
rows = [dict(id=s["id"], name=s["name"], about=s["about"], swatch=s["sw"], tone=s["tone"]) for s in S]
fonts = {s["id"]: sorted({s["d"], s["t"]} - {"manrope"}) for s in S}
ids_ts = " | ".join(f"'{s['id']}'" for s in S)
(ROOT / "src/looks/styles.ts").write_text(f"""// Written by scripts/make-looks.py: change a style there, not here.
export type StyleId = {ids_ts}
export const STYLES: {{ id: StyleId; name: string; about: string; swatch: string; tone: 'light' | 'dark' }}[] = {json.dumps(rows, ensure_ascii=False, indent=2)}
export const STYLE_FONTS: Record<StyleId, string[]> = {json.dumps(fonts)}
""")
print(len(S), "styles written")
