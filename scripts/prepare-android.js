const fs = require('fs');
const path = require('path');
const root = process.cwd();
const out = path.join(root, 'www');
fs.rmSync(out, { recursive: true, force: true });
fs.mkdirSync(out, { recursive: true });
for (const name of fs.readdirSync(root)) {
  if (/\\.(html|js|css|webmanifest|svg|png|jpg|jpeg|webp|ico)$/.test(name)) {
    const src = path.join(root, name);
    if (fs.statSync(src).isFile()) fs.copyFileSync(src, path.join(out, name));
  }
}
for (const dir of ['assets']) {
  const src = path.join(root, dir);
  if (fs.existsSync(src)) fs.cpSync(src, path.join(out, dir), { recursive: true });
}
if (!fs.existsSync(path.join(out, 'index.html'))) throw new Error('index.html missing from Android web bundle');
console.log('Prepared BOWT web bundle in www/');
