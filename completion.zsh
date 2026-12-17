#compdef mergeapp

# Only initialize zsh completion if the shell hasn't already done so.
if (( ! $+functions[compdef] )); then
  autoload -Uz compinit
  compinit -i
fi

_mergeapp() {
  local -a apps flags
  local -i count=0 stacked=0 check=0 ratio=0 fullscreen=0 i
  for (( i=2; i<CURRENT; i++ )); do
    case $words[i] in
      --horizontal) stacked=1 ;;
      -f|--fullscreen) fullscreen=1 ;;
      -check|--check) check=1 ;;
      --*:* ) ratio=1 ;;
      *) (( ++count )) ;;
    esac
  done
  if [[ $PREFIX == -* ]]; then
    if (( CURRENT == 2 )); then
      flags=(-list -check -status -break -help --version)
      compadd -- "$flags[@]"
    fi
    if (( ! stacked )); then
      compadd -- --horizontal
    fi
    if (( ! check && ! fullscreen )); then
      compadd -- -f --fullscreen
    fi
  fi
  if (( count < 2 )); then
    apps=("${(@f)$(command mergeapp --names)}")
    [[ $PREFIX == -* ]] && apps=("${(@)^apps/#/-}")
    compadd -M 'm:{a-zA-Z}={A-Za-z}' -- "$apps[@]"
  elif (( ! check && ! ratio )); then
    compadd -- --50:50 --40:60 --60:40
  fi
  if (( compstate[nmatches] > 1 )); then
    compstate[list]=list
    compstate[insert]=menu:1
  fi
}
# Homebrew autoloads this file on the first Tab. The source installer sources it at startup.
if [[ $funcstack[1] == _mergeapp ]]; then
  _mergeapp "$@"
else
  compdef _mergeapp mergeapp
fi
