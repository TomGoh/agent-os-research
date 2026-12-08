#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
inputs="$repo/artifacts/xkernel-dsh-npvm-20261208/rootfs"
output=$(realpath -m -- "${1:?Usage: package-dsh-release.sh NEW_OUTPUT_DIR DSH_CHECKOUT TAG [PACKAGE_JSON] [PACKAGE_LOCK_JSON]}")
source_checkout=$(realpath -- "${2:?DSH Git checkout is required}")
tag=${3:?DSH release tag is required}
package=$(realpath -- "${4:-$inputs/dsh-package/package.json}")
lock=$(realpath -- "${5:-$inputs/runtime-dependencies/package-lock.json}")
asset=agentos-dsh-linux-arm64.tar.gz

[[ "$tag" =~ ^[[:alnum:]][[:alnum:]._-]{0,127}$ ]]
[[ ! -e "$output" && ! -L "$output" ]]
commit=$(git -C "$source_checkout" rev-parse --verify "refs/tags/$tag^{commit}")
version=$(git -C "$source_checkout" show "$commit:apps/cli/package.json" |
    node -e 'let data=""; for await (const part of process.stdin) data+=part; process.stdout.write(JSON.parse(data).version);' --input-type=module)

stage=$(mktemp -d -- "$output.partial.XXXXXXXX")
trap 'if [[ -d "$stage" ]]; then rm -rf -- "$stage"; fi' EXIT
mkdir -- "$stage/runtime"
cp -- "$package" "$stage/runtime/package.json"
cp -- "$lock" "$stage/runtime/package-lock.json"
if [[ -n ${AGENT_OS_RELEASE_NODE_MODULES:-} ]]; then
    modules=$(realpath -- "$AGENT_OS_RELEASE_NODE_MODULES")
    cp -a -- "$modules" "$stage/runtime/node_modules"
else
    npm --prefix "$stage/runtime" ci --omit=dev --include=optional --ignore-scripts \
        --os=linux --cpu=arm64 --libc=glibc --no-audit --no-fund
fi

cli="$stage/runtime/node_modules/@deepseek-ai/dsh"
test -s "$cli/lib/bin.js"
node - "$cli/package.json" "$version" "$commit" "$tag" > "$stage/runtime/agentos-release.json" <<'JS'
const [packageFile, expectedVersion, commit, tag] = process.argv.slice(2);
const packageJson = JSON.parse(require('node:fs').readFileSync(packageFile, 'utf8'));
if (packageJson.name !== '@deepseek-ai/dsh' || packageJson.version !== expectedVersion) {
  throw new Error('The staged DSH version differs from the release tag source');
}
console.log(JSON.stringify({ schema: 1, platform: 'linux-arm64-glibc', commit, tag }));
JS

find "$stage/runtime/node_modules" -name .bin -type d -prune -exec rm -rf -- {} +
if [[ -n $(find "$stage/runtime" ! -type f ! -type d -print -quit) ]]; then
    printf '%s\n' 'The DSH release contains a symlink or special file outside npm .bin.' >&2
    exit 1
fi
tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner --hard-dereference \
    -C "$stage/runtime" -czf "$stage/$asset" agentos-release.json package.json package-lock.json node_modules
rm -rf -- "$stage/runtime"
(cd -- "$stage" && sha256sum "$asset" > SHA256SUMS)
mv -nT -- "$stage" "$output"
test ! -e "$stage"
printf '%s\n' "$output/$asset"
