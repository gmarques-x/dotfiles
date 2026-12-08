import { makeColors } from './make-colors.js'

/** The 20 positional args `bin/theme` hands its hooks, keyed by name (see bin/claude-theme.py). */
export type Palette = {
  name: string
  mode: string
  bg: string
  bg_dim: string
  fg: string
  red: string
  yellow: string
  green: string
  purple: string
  accent: string
} & Record<string, string>

/** Blends `a` toward `b` by `t` (0..1). */
const mix = (a: string, b: string, t: number): string =>
  '#' +
  [1, 3, 5]
    .map(i => {
      const x = parseInt(a.slice(i, i + 2), 16)
      const y = parseInt(b.slice(i, i + 2), 16)
      return Math.round(x + (y - x) * t).toString(16).padStart(2, '0')
    })
    .join('')

const isFatal = (line: string): boolean => line.startsWith("Desktop won't paint")

/**
 * Maps a dotfiles theme onto Claude's gray anchors and color roles.
 *
 * Desktop refuses a whole theme when text on any derived surface falls under contrast, so a
 * theme that trips that is retried with its surfaces pushed further from the text, a step at a
 * time, until it passes (or the steps run out, and the last try is returned with its problems).
 */
export const buildTheme = (p: Palette) => {
  const isDark = p.mode === 'dark'
  const away = isDark ? '#000000' : '#ffffff'
  let result = build(p, isDark, 0)

  for (let step = 1; step <= 6 && result.problems.some(isFatal); step++) {
    result = build(p, isDark, step * 0.04, away)
  }

  return result
}

const build = (p: Palette, isDark: boolean, push: number, away = '#000000') => {
  // Claude wants surface-0 darkest and each later surface as light or lighter. Keep the steps
  // small: a lifted surface is where text contrast runs out first.
  const base = isDark ? p.bg_dim : p.bg
  const s = mix(base, away, push)
  const mode = {
    gray: {
      anchors: {
        'surface-0': s,
        'surface-1': s,
        'surface-2': s,
        'surface-3': s,
        'text-primary': p.fg,
        'text-secondary': mix(p.fg, s, 0.06),
        'text-muted': mix(p.fg, s, 0.14),
      },
    },
  }

  return makeColors({
    label: p.name,
    roles: { accent: p.accent, danger: p.red, success: p.green, warning: p.yellow, pro: p.purple },
    [isDark ? 'dark' : 'light']: mode,
    only: isDark ? 'dark' : 'light',
  })
}
