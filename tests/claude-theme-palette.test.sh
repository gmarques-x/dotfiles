#!/usr/bin/env bash
# Every theme must map to a Claude palette that Desktop will paint (no "Desktop won't paint" lines).
# Needs a Node that runs TypeScript directly (>= 22.6); skipped otherwise.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v node >/dev/null 2>&1; then
  echo "SKIP: node not installed"; exit 0
fi
NODE_MAJOR=$(node -p 'process.versions.node.split(".")[0]')
if [ "$NODE_MAJOR" -lt 22 ]; then
  echo "SKIP: node $NODE_MAJOR cannot strip types"; exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/check.mjs" <<'JS'
import { execFileSync } from 'node:child_process'
import { readdirSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const repo = process.env.REPO
const { buildTheme } = await import(pathToFileURL(`${repo}/claude/dotfiles-palette/hooks/palette.ts`).href)
const dir = `${repo}/themes`
const vars = 'name mode accent bg bg_dim bg1 bg2 bg3 fg grey grey2 red orange yellow green aqua blue purple'
let bad = 0
let n = 0

for (const f of readdirSync(dir).filter(f => f.endsWith('.sh'))) {
  const script = `source "${dir}/${f}"; for v in ${vars}; do printf '%s=%s\\n' "$v" "\${!v}"; done`
  const out = execFileSync('bash', ['-c', script]).toString()
  const p = Object.fromEntries(out.trim().split('\n').map(l => [l.slice(0, l.indexOf('=')), l.slice(l.indexOf('=') + 1)]))
  p.accent = p[p.accent] ?? p.blue
  const fatal = buildTheme(p).problems.filter(l => l.startsWith("Desktop won't paint"))
  n++
  if (fatal.length) {
    bad++
    console.log(`FAIL ${f}: ${fatal[0]}`)
  }
}
console.log(`${n} themes checked, ${bad} unpaintable`)
process.exit(bad ? 1 : 0)
JS
REPO="$REPO" node "$TMP/check.mjs"
