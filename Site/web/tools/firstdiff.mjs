// Prints the first rows where two renders differ (top-aligned). Usage: node tools/firstdiff.mjs a.png b.png
import sharp from "sharp";
const [a, b] = await Promise.all(process.argv.slice(2, 4).map((p) => sharp(p).removeAlpha().raw().toBuffer({ resolveWithObject: true })));
const w = a.info.width, h = Math.min(a.info.height, b.info.height); let shown = 0, run = null;
for (let y = 0; y < h; y++) {
  let n = 0, x0 = -1, x1 = -1;
  for (let x = 0; x < w; x++) { const i = (y * w + x) * 3; if (Math.abs(a.data[i] - b.data[i]) + Math.abs(a.data[i + 1] - b.data[i + 1]) + Math.abs(a.data[i + 2] - b.data[i + 2]) > 24) { n++; if (x0 < 0) x0 = x; x1 = x; } }
  if (n) { if (!run) run = { y, x0, x1 }; else { run.x0 = Math.min(run.x0, x0); run.x1 = Math.max(run.x1, x1); } run.end = y; }
  else if (run) { console.log(`rows ${run.y}-${run.end} x ${run.x0}-${run.x1}`); run = null; if (++shown > 12) break; }
}
if (run) console.log(`rows ${run.y}-${run.end} x ${run.x0}-${run.x1}`);
