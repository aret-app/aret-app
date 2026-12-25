// Run from the repository root after generation. See tool/brand/README.md.
const sharp = require('sharp');
const fs = require('node:fs');
const assert = require('node:assert/strict');

async function check(file, size, alpha, safeRadius = 0.5) {
  const img = sharp(file);
  const label = typeof file === 'string' ? file : 'adaptive layer';
  const meta = await img.metadata();
  assert(meta.width === size && meta.height === size && meta.hasAlpha === alpha, label);
  const raw = await img.ensureAlpha().raw().toBuffer();
  let radius = 0;
  let count = 0;
  // Detect the mark by alpha or by contrast with the flat background at the corner.
  // Ignore near-invisible antialiasing and measure from the centre of each pixel.
  for (let i = 0; i < raw.length; i += 4) {
    if (alpha ? raw[i + 3] < 8 : Math.abs(raw[i] - raw[0]) < 8) continue;
    const x = (i / 4) % size + 0.5;
    const y = Math.floor(i / 4 / size) + 0.5;
    radius = Math.max(radius, Math.hypot(x - size / 2, y - size / 2) / size);
    count++;
  }
  assert(count > size * size * 0.02 && radius <= safeRadius, label + ' radius ' + radius);
}

async function verify() {
  const manifest = JSON.parse(fs.readFileSync('web/manifest.json'));
  for (const item of manifest.icons) {
    await check('web/' + item.src, parseInt(item.sizes, 10), false, 0.4);
  }
  await check('web/favicon.png', 32, false);
  await check('tool/brand/03-watchos/Watch.png', 1024, false);
  await check('assets/brand/crest.png', 256, true);
  for (const dir of ['AppIcon.appiconset', 'LaunchImage.imageset']) {
    const base = 'ios/Runner/Assets.xcassets/' + dir + '/';
    for (const item of JSON.parse(fs.readFileSync(base + 'Contents.json')).images) {
      const size = item.scale ? parseInt(item.scale, 10) * 96 : 1024;
      await check(base + item.filename, size, !!item.scale || item.filename.includes('transparent'));
    }
  }

  const base = 'android/app/src/main/res/';
  for (const [i, density] of ['mdpi','hdpi','xhdpi','xxhdpi','xxxhdpi'].entries()) {
    const size = [48,72,96,144,192][i];
    for (const suffix of ['', '_round']) {
      await check(base + 'mipmap-' + density + '/ic_launcher' + suffix + '.png', size, false);
    }
    for (const mode of ['', 'night-']) {
      await check(base + 'drawable-' + mode + density + '/crest.png', size * 2, true);
    }
  }
  for (const variant of ['foreground', 'monochrome']) {
    const svg = 'tool/brand/04-android/aret-adaptive-' + variant + '.svg';
    const layer = await sharp(svg).resize(1080).png().toBuffer();
    await check(layer, 1080, true, 33 / 108);
  }
}

verify().catch(error => { console.error(error); process.exitCode = 1; });
