set -eu
cd "${0:A:h}"
bin="$HOME/.local/bin"
share="$HOME/.local/share/mergeapp"
rc="${ZDOTDIR:-$HOME}/.zshrc"
if [[ -e "$bin/mergeapp" && ! -f "$share/completion.zsh" ]]; then
  print -u2 "Another mergeapp command already exists at $bin/mergeapp"
  exit 1
fi
mkdir -p "$bin" "$share"
install -S -m 755 .build/mergeapp "$bin/mergeapp"
install -m 644 completion.zsh "$share/completion.zsh"
if ! grep -Fq '# mergeapp zsh' "$rc" 2>/dev/null; then
  cat >> "$rc" <<'CONFIG'

# mergeapp zsh
[[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || export PATH="$HOME/.local/bin:$PATH"
[[ -r "$HOME/.local/share/mergeapp/completion.zsh" ]] && source "$HOME/.local/share/mergeapp/completion.zsh"
CONFIG
fi
print "MergeApp installed. Open a new zsh tab and run mergeapp -list."
