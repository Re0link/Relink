#!/bin/sh
set -eu
umask 077
export LC_ALL=C
base="$HOME/.relink/cloud"
cd "$base"
revision="$1"
case "$revision" in *[!a-f0-9]*|'') exit 2;; esac
case "$(uname -sm)" in
  "Linux x86_64") arch=x64; sum=bdebee276e58d0ef5448f3d5ac12c67daa963dd5e0a9bb621a53d1cefbc852fd ;;
  "Linux aarch64") arch=arm64; sum=a06d42807fb500f7459e5f3fa6cb431447352826ee6f07e14adfeec58a1b3210 ;;
  *) echo unsupported >&2; exit 20 ;;
esac
export PATH="$base/runtime/bin:$PATH"
if [ ! -x runtime/bin/node ]; then
  echo runtime
  file="node-v24.12.0-linux-$arch.tar.xz"
  curl -fsSL --proto '=https' --connect-timeout 12 --max-time 240 --retry 2 "https://nodejs.org/dist/v24.12.0/$file" -o runtime.xz
  echo "$sum  runtime.xz" | sha256sum -c - >/dev/null
  mkdir -p runtime
  tar -xJf runtime.xz --strip-components=1 -C runtime
  rm -f runtime.xz
fi
if [ ! -f pnpm/bin/pnpm.cjs ]; then
  curl -fsSL --proto '=https' --connect-timeout 12 --max-time 120 --retry 2 https://registry.npmjs.org/pnpm/-/pnpm-10.32.1.tgz -o pnpm.tgz
  node -e 'if(require("crypto").createHash("sha512").update(require("fs").readFileSync("pnpm.tgz")).digest("base64")!=="pwaTjw6JrBRWtlY+q07fHR+vM2jRGR/FxZeQ6W3JGORFarLmfWE94QQ9LoyB+HMD5rQNT/7KnfFe8a1Wc0jyvg==")process.exit(1)'
  mkdir -p pnpm
  tar -xzf pnpm.tgz --strip-components=1 -C pnpm
  rm -f pnpm.tgz
fi
cd "versions/$revision"
if [ ! -f .ready ]; then
  echo dependencies
  CI=true node "$base/pnpm/bin/pnpm.cjs" install --frozen-lockfile --prod --ignore-scripts --store-dir "$base/store" --registry https://registry.npmjs.org --reporter=append-only > "$base/install.log" 2>&1
  touch .ready
fi
echo start
exec node cloud-host.mjs connect "$revision"
