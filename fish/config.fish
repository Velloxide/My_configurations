fish_add_path ~/.local/bin

if status is-interactive
    starship init fish | source
    zoxide init fish | source

    # Alwan dyal l-extensions (C, Header, Makefile, Markdown, etc.)
    set -gx LS_COLORS "di=1;34:ln=1;36:so=1;35:pi=1;33:ex=1;32:*.c=1;32:*.h=1;35:*.md=1;36:Makefile=1;31:*.a=1;33"

    # Aliases dyal eza mjam3in m3a --color-scale
    alias ls="eza --icons --color-scale --group-directories-first"
    alias ll="eza --icons --color-scale --long --git --group-directories-first"
    alias tree="eza --icons --color-scale --tree"
end
