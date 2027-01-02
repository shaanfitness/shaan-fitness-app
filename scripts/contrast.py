"""The contrast check used by audit-looks.py and e2e-client-looks.py: words under 4.5 (3 for large ones) against the worst of the given grounds."""
JS = r"""(grounds) => {
  const cv = document.createElement('canvas'); cv.width = cv.height = 1; const cx = cv.getContext('2d', { willReadFrequently: true }), memo = {};
  const rgba = (c) => { if (memo[c]) return memo[c]; cx.clearRect(0, 0, 1, 1); cx.fillStyle = c; cx.fillRect(0, 0, 1, 1); const d = cx.getImageData(0, 0, 1, 1).data; return memo[c] = [d[0], d[1], d[2], d[3] / 255] };
  const over = (a, b) => [0, 1, 2].map((i) => a[i] * a[3] + b[i] * (1 - a[3]));
  const lum = (c) => { const f = c.slice(0, 3).map((v) => { v /= 255; return v <= .03928 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4 }); return .2126 * f[0] + .7152 * f[1] + .0722 * f[2] };
  const out = {}; const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (w.nextNode()) {
    const t = w.currentNode.textContent.trim(); if (!t) continue; const el = w.currentNode.parentElement; if (el.closest('option,script,style,[data-look-page],[data-day-figure=orbit],.sr-only')) continue;
    const r = el.getBoundingClientRect(); if (!r.width || !r.height) continue; const s = getComputedStyle(el); if (s.visibility === 'hidden' || s.opacity === '0') continue;
    const stack = []; let e = el, skip = false, op = 1;
    while (e && e !== document.body) { const q = getComputedStyle(e); op *= Number(q.opacity); if (q.backgroundImage !== 'none' && e.tagName !== 'SELECT') skip = true; const b = rgba(q.backgroundColor); if (b[3] > 0) { stack.push(b); if (b[3] >= .99) break } e = e.parentElement }
    if (skip || op < .6) continue;
    let worst = 99;
    for (const g of grounds) { let bg = rgba(g).slice(0, 3); for (const b of [...stack].reverse()) bg = over(b, bg); const svg = el.namespaceURI.endsWith('svg'), fg = over(rgba(svg ? s.fill : s.color), bg), a = lum(fg), b = lum(bg); worst = Math.min(worst, (Math.max(a, b) + .05) / (Math.min(a, b) + .05)) }
    const px = parseFloat(s.fontSize), need = px >= 24 || (px >= 18.6 && Number(s.fontWeight) >= 700) ? 3 : 4.5;
    if (worst < need) { const k = (el.className.baseVal ?? el.className).toString().slice(0, 70) + '|' + s.color; out[k] ??= [worst.toFixed(1), t.slice(0, 40)] }
  }
  return Object.entries(out).map(([k, v]) => [...v, k]);
}"""
