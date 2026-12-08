import type { Register } from 'claude-code'

import { buildTheme, type Palette } from './palette.js'

const POLL_MS = 3000

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const file = `${$.plugin.root}/palette.json`
    let applied = ''

    const apply = async () => {
      let raw: string

      try {
        raw = await $.fs.read(file)
      } catch {
        return // no palette yet: `theme` has not run its claude-theme.py hook
      }

      if (raw === applied) {
        return
      }
      applied = raw

      try {
        const { theme, problems } = buildTheme(JSON.parse(raw) as Palette)
        const unpainted = problems.find(line => line.startsWith("Desktop won't paint"))

        if (unpainted !== undefined) {
          $.ui.toast(unpainted)
        }
        const set = await $.theme.set({ colors: theme })

        if (!set.isDrawn) {
          $.ui.status(set.reason)
        }
      } catch (err) {
        $.ui.toast(`dotfiles-palette: ${err instanceof Error ? err.message : String(err)}`)
      }
    }

    await apply()
    $.clock.every(POLL_MS, apply) // pick up a later `theme` switch without a restart

    return next(e)
  })
}
