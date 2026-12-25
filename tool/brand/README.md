# Cresta Ossidiana

These SVGs are unchanged from ARET-Logo-Kit v1. Only the small transparent crest PNG
is bundled by Flutter. The app tints its alpha mask, preserving the original canvas.
Native launch screens follow system brightness before Flutter reads local preferences.

From the repo root, with Node 22 and the original archive available, run

```sh
tmp=$(mktemp -d)
unzip -q /path/to/ARET-Logo-Kit.zip -d "$tmp"
npm install --prefix "$tmp" --no-save sharp@0.34.5
export NODE_PATH="$tmp/node_modules"
node tool/brand.cjs "$tmp/ARET-Logo-Kit"
node tool/check_brand.cjs
git diff --exit-code
```

The generator copies the kit's native XML and PNGs and rasterizes source SVGs for
launch, Flutter and Web. The checks measure the visible mark against circular masks,
including Android's 33 dp safe radius and the PWA 40% safe radius.

Open `ios/Runner/AppIcon.icon` in Icon Composer to inspect the single white SVG
layer with appearance-specific fills. Xcode compiles it alongside the same-named
AppIcon fallback. Leave the mask, glass and user tint to the system.

## Watch coordination with #62

Only after the AretWatch target and its catalog are present, run the generator with
`--watch` after the kit path to replace that target's existing Watch.png with
`03-watchos/Watch.png`. The default run leaves the Watch target alone. No Watch
project files or catalog metadata are generated.
