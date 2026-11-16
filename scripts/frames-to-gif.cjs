// Quadros de texto (.build/canary/frames/*.txt) → GIF animado, sem ffmpeg: puppeteer renderiza cada quadro
// como terminal e o gifenc codifica. Dependências fora do repositório (dev tooling):
//   NODE_PATH=<dir com puppeteer, gifenc e pngjs> node scripts/frames-to-gif.cjs .build/canary/frames docs/img/canary-rollback.gif
const fs = require('fs'), path = require('path');
const puppeteer = require('puppeteer'); const { GIFEncoder, quantize, applyPalette } = require('gifenc'); const { PNG } = require('pngjs');
const [dir, out] = process.argv.slice(2);
const W = 1100, H = 720;
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;');
const color = (s) => esc(s)
  .replace(/(✖|Degraded|Error|Failed|ScaledDown|abort\w*|ABORT[^\n]*)/gi, '<b style="color:#ff6b6b">$1</b>')
  .replace(/(✔|Healthy|Successful|stable|Running)/g, '<b style="color:#69db7c">$1</b>')
  .replace(/(canary|Progressing|Paused|◌)/g, '<b style="color:#ffd43b">$1</b>')
  .replace(/(payment-service-canary=\d+)/g, '<b style="color:#ffd43b">$1</b>');
(async () => {
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.txt')).sort();
  const browser = await puppeteer.launch({ headless: true }); const page = await browser.newPage();
  await page.setViewport({ width: W, height: H });
  const gif = GIFEncoder();
  for (const f of files) {
    const txt = fs.readFileSync(path.join(dir, f), 'utf8');
    await page.setContent(`<body style="margin:0;background:#1e1e2e;color:#cdd6f4;font:13px/1.35 Menlo,monospace">
      <div style="padding:10px 14px;background:#313244;color:#a6adc8">PlatformOps · canary do payment-service · Argo Rollouts + Gateway API · rollback automático</div>
      <pre style="margin:0;padding:12px 14px;white-space:pre-wrap">${color(txt)}</pre></body>`);
    const png = PNG.sync.read(Buffer.from(await page.screenshot({ type: 'png' })));
    const palette = quantize(png.data, 256);
    gif.writeFrame(applyPalette(png.data, palette), W, H, { palette, delay: 700 });
  }
  gif.finish(); fs.writeFileSync(out, Buffer.from(gif.bytes())); await browser.close();
  console.log(`${files.length} quadros → ${out} (${Math.round(fs.statSync(out).size / 1024)} KiB)`);
})();
