set -eu
zmodload zsh/zpty
mkdir -p .build/mock
cat > .build/mock/mergeapp <<'MOCK'
#!/bin/zsh
if [[ $1 == --names ]]; then
  print -l 'Charles' 'ChatGPT' 'Sample One' 'Second'
else
  print -r -- "ARGS=${(j:,:)@}!"
fi
MOCK
chmod +x .build/mock/mergeapp
path=("$PWD/.build/mock" $path)
zpty -b shell zsh -f -i
trap 'zpty -d shell' EXIT
if [[ ${1:-} == --autoload ]]; then
  mkdir -p .build/mock/site-functions
  cp completion.zsh .build/mock/site-functions/_mergeapp
  zpty -w shell 'fpath=("$PWD/.build/mock/site-functions" $fpath); autoload -Uz compinit; compinit -i -D; PS1="> "'
else
  zpty -w shell 'autoload -Uz compinit; compinit -i -D; source ./completion.zsh; PS1="> "'
fi

check_completion() {
  local chunk output=''
  zpty -w shell "$1"
  for i in {1..250}; do
    while zpty -r shell chunk; do
      output+=$chunk
    done
    if [[ $output == *"ARGS=$2!"* ]]; then
      [[ -z ${3:-} || $output == *"$3"* ]] && return 0
    fi
    sleep 0.01
  done
  print -u2 -r -- "Expected $2, received $output"
  exit 1
}

check_completion $'mergeapp cha\t' 'Charles' 'ChatGPT'
check_completion $'mergeapp -cha\t\t -sec\t' '-ChatGPT,-Second'
check_completion $'mergeapp Char\tsam\t' 'Charles,Sample One'
check_completion $'mergeapp -check sam\tsec\t' '-check,Sample One,Second'
check_completion $'mergeapp --ver\t' '--version'
check_completion $'mergeapp -br\t' '-break'
check_completion $'mergeapp --hor\t' '--horizontal'
check_completion $'mergeapp --hor\tchar\tsec\t--40\t' '--horizontal,Charles,Second,--40:60'
check_completion $'mergeapp char\tsec\t--ho\t' 'Charles,Second,--horizontal'
check_completion $'mergeapp char\tsec\t-f\t' 'Charles,Second,-f'
check_completion $'mergeapp --ful\tchar\tsec\t' '--fullscreen,Charles,Second'
check_completion $'mergeapp -f char\tsec\t' '-f,Charles,Second'
print 'Interactive zsh completion tests passed'
