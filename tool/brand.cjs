// Node 22 + sharp 0.34.5. Run from the repository root with the extracted kit.
const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');
const kit = process.argv[2];
const android = 'android/app/src/main/res';
const catalog = 'ios/Runner/Assets.xcassets';
const app = catalog + '/AppIcon.appiconset';
const launch = catalog + '/LaunchImage.imageset';
const info = {author: 'xcode', version: 1};

function copy(source, destination) {
  fs.mkdirSync(path.dirname(destination), {recursive: true});
  fs.copyFileSync(path.join(kit, source), destination);
}

function contents(dir, images) {
  fs.writeFileSync(dir + '/Contents.json', JSON.stringify({images, info}, null, 2) + '\n');
}

function image(filename, luminosity) {
  const item = {idiom: 'universal', filename};
  if (luminosity) item.appearances = [{appearance: 'luminosity', value: luminosity}];
  return item;
}

async function generate() {
  for (const file of fs.readdirSync(kit, {recursive: true})) {
    if (file.endsWith('.svg')) copy(file, 'tool/brand/' + file);
  }
  copy('02-ios/layers/aret-foreground-mono-white.svg',
    'ios/Runner/AppIcon.icon/Assets/aret-foreground-mono-white.svg');
  const icons = [];
  for (const [name, mode] of [['light'], ['dark-transparent', 'dark'], ['tinted', 'tinted']]) {
    const file = 'aret-' + name + '-1024.png';
    copy('02-ios/png/' + file, app + '/' + file);
    icons.push({...image(file, mode), platform: 'ios', size: '1024x1024'});
  }
  contents(app, icons);

  // #62 owns the target and catalog. Only populate an existing Watch slot on explicit request.
  const watch = 'tool/brand/03-watchos/Watch.png';
  copy('03-watchos/png/aret-watch-1024.png', watch);
  if (process.argv.includes('--watch')) {
    const target = 'ios/AretWatch/Assets.xcassets/AppIcon.appiconset/Watch.png';
    fs.accessSync(target);
    fs.copyFileSync(watch, target);
  }

  fs.cpSync(kit + '/04-android/example-res', android, {recursive: true});
  const densities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];
  for (const density of densities) {
    for (const icon of ['ic_launcher', 'ic_launcher_round']) {
      const file = 'mipmap-' + density + '/' + icon + '.png';
      copy('04-android/png/' + file, android + '/' + file);
    }
  }

  fs.mkdirSync('assets/brand', {recursive: true});
  const mark = color => sharp('tool/brand/01-logo/aret-mark-' + color + '.svg');
  await mark('white').resize(256).png().toFile('assets/brand/crest.png');
  const images = [];
  for (const dark of [false, true]) {
    const color = dark ? 'orange' : 'burnt-orange';
    for (const scale of [1, 2, 3]) {
      const file = color + '-' + scale + 'x.png';
      await mark(color).resize(96 * scale).png().toFile(launch + '/' + file);
      images.push({...image(file, dark ? 'dark' : undefined), scale: scale + 'x'});
    }
    for (const [i, density] of densities.entries()) {
      const dir = android + '/drawable-' + (dark ? 'night-' : '') + density;
      fs.mkdirSync(dir, {recursive: true});
      await mark(color).resize([96,144,192,288,384][i]).png().toFile(dir + '/crest.png');
    }
  }
  contents(launch, images);
  const icon = size => sharp('tool/brand/02-ios/aret-icon-dark.svg').resize(size).removeAlpha().png();
  await icon(32).toFile('web/favicon.png');
  for (const item of JSON.parse(fs.readFileSync('web/manifest.json')).icons) {
    await icon(parseInt(item.sizes, 10)).toFile('web/' + item.src);
  }
}

generate().catch(error => { console.error(error); process.exitCode = 1; });
