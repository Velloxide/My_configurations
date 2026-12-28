# Neovim AppImage
fish_add_path ~/.local/bin

# OpenAI key for pyc.lua
set -gx OPENAI_API_KEY vaaya_sk_qX_SuBUpUPWfOe-TICvKcgXJwkPJf4w-vAR8XZyQaM4

if status is-interactive
    starship init fish | source
    zoxide init fish | source

    # Aliases dyal eza (l-alwan jayin mn ~/.config/eza/theme.yml)
    alias ls="eza --icons --group-directories-first"
    alias ll="eza --icons --long --git --group-directories-first"
    alias tree="eza --icons --tree --group-directories-first"
end

set -gx FZF_DEFAULT_OPTS '--bind=j:down,k:up'
set -gx LD_LIBRARY_PATH "$HOME/.local/lib" $LD_LIBRARY_PATH
