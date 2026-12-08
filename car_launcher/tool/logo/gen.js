// Renders mark.svg into Android launcher icons (legacy square/round + adaptive foreground/monochrome).
// Run: node tool/logo/gen.js   (uses the preinstalled Playwright Chromium)
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const here = __dirname;
const res = path.join(here, '..', '..', 'android', 'app', 'src', 'main', 'res');
const mark = fs.readFileSync(path.join(here, 'mark.svg'), 'utf8').replace(/<!--.*?-->\s*/s, '');
const BG = 'radial-gradient(circle at 50% 30%, #16233A 0%, #0B1220 55%, #05070C 100%)';
const densities = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };

// kind: square | round | foreground | monochrome | preview
function page(kind, px) {
  const mono = kind === 'monochrome' ? mark.replace(/url\(#arc\)|#[0-9A-Fa-f]{6}/g, '#FFFFFF') : mark;
  const adaptive = kind === 'foreground' || kind === 'monochrome';
  // Adaptive: 108dp canvas, safe zone 66dp -> mark at 60% of the canvas. Legacy: mark at 80%.
  const scale = adaptive ? 0.6 : 0.8;
  const radius = kind === 'round' ? '50%' : kind === 'square' || kind === 'preview' ? '18%' : '0';
  const bg = adaptive ? 'transparent' : BG;
  return `<html><body style="margin:0;background:transparent">
    <div style="width:${px}px;height:${px}px;border-radius:${radius};background:${bg};display:flex;align-items:center;justify-content:center;overflow:hidden">
      <div style="width:${px * scale}px;height:${px * scale}px">${mono.replace('<svg ', '<svg width="100%" height="100%" ')}</div>
    </div></body></html>`;
}

(async () => {
  const browser = await chromium.launch();
  const p = await browser.newPage();
  async function shot(kind, px, file) {
    await p.setViewportSize({ width: px, height: px });
    await p.setContent(page(kind, px));
    fs.mkdirSync(path.dirname(file), { recursive: true });
    await p.screenshot({ path: file, omitBackground: true, clip: { x: 0, y: 0, width: px, height: px } });
  }
  for (const [d, k] of Object.entries(densities)) {
    const dir = path.join(res, `mipmap-${d}`);
    await shot('square', 48 * k, path.join(dir, 'ic_launcher.png'));
    await shot('round', 48 * k, path.join(dir, 'ic_launcher_round.png'));
    await shot('foreground', 108 * k, path.join(dir, 'ic_launcher_foreground.png'));
    await shot('monochrome', 108 * k, path.join(dir, 'ic_launcher_monochrome.png'));
  }
  await shot('preview', 512, path.join(here, 'incar_512.png'));
  await browser.close();

  const adaptive = `<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />
</adaptive-icon>
`;
  const any = path.join(res, 'mipmap-anydpi-v26');
  fs.mkdirSync(any, { recursive: true });
  fs.writeFileSync(path.join(any, 'ic_launcher.xml'), adaptive);
  fs.writeFileSync(path.join(any, 'ic_launcher_round.xml'), adaptive);
  fs.mkdirSync(path.join(res, 'values'), { recursive: true });
  fs.writeFileSync(
    path.join(res, 'values', 'ic_launcher_background.xml'),
    `<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">#0B1220</color>\n</resources>\n`,
  );
  console.log('icons written to', res);
})();
