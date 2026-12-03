" Atlas — dark matte terminal with warm parchment ink, burnt orange accents, matte black bars & menus
set background=dark
hi clear
if exists('syntax_on')
  syntax reset
endif
let g:colors_name = 'atlas'

" Dark matte canvas
hi Normal       guifg=#ede1cb guibg=#141312
hi CursorLine   guibg=#1f1d1b
hi Visual       guibg=#3d3833
hi LineNr       guifg=#8f8170 guibg=#141312
hi CursorLineNr guifg=#e85d1a guibg=#1f1d1b gui=bold
hi SignColumn   guibg=#141312
hi VertSplit    guifg=#2d2a27 guibg=#141312
hi WinSeparator guifg=#2d2a27 guibg=#141312

" Matte black bars & menus with burnt orange active items
hi StatusLine   guifg=#ede1cb guibg=#0d0c0b gui=bold
hi StatusLineNC guifg=#8f8170 guibg=#1f1d1b gui=NONE
hi TabLineFill  guibg=#0d0c0b
hi TabLine      guifg=#8f8170 guibg=#1f1d1b gui=NONE
hi TabLineSel   guifg=#141312 guibg=#e85d1a gui=bold
hi WinBar       guifg=#ede1cb guibg=#0d0c0b gui=bold
hi WinBarNC     guifg=#8f8170 guibg=#1f1d1b gui=NONE
hi Pmenu        guifg=#ede1cb guibg=#0d0c0b
hi PmenuSel     guifg=#141312 guibg=#e85d1a gui=bold
hi PmenuSbar    guibg=#1f1d1b
hi PmenuThumb   guibg=#e85d1a
hi NormalFloat  guifg=#ede1cb guibg=#0d0c0b
hi FloatBorder  guifg=#e85d1a guibg=#0d0c0b

" Warm parchment & burnt orange syntax highlights
hi Comment      guifg=#8f8170 gui=italic
hi Constant     guifg=#c28ab0
hi String       guifg=#8eb07c
hi Identifier   guifg=#ede1cb
hi Function     guifg=#6fa3b8 gui=bold
hi Statement    guifg=#e85d1a
hi Keyword      guifg=#e85d1a
hi Operator     guifg=#e85d1a
hi PreProc      guifg=#c28ab0
hi Type         guifg=#6bb3a8
hi Special      guifg=#dfa447
hi Title        guifg=#e85d1a gui=bold
hi Directory    guifg=#6fa3b8 gui=bold
hi Error        guifg=#141312 guibg=#e0644c
hi Todo         guifg=#141312 guibg=#dfa447 gui=bold
hi Search       guifg=#141312 guibg=#e85d1a
hi IncSearch    guifg=#141312 guibg=#dfa447 gui=bold
hi DiffAdd      guibg=#222b1e
hi DiffChange   guibg=#2b241b
hi DiffDelete   guifg=#e0644c guibg=#2e1c19
hi DiffText     guifg=#ede1cb guibg=#4d321c gui=bold
