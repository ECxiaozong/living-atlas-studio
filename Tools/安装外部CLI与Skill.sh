#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
app="$project/dist/Living Atlas.app"
if (( $# > 0 )); then app="$1"; fi
app="$(cd "$app" && pwd)"
helper="$app/Contents/Helpers/atlas"
source_skill="$app/Contents/Resources/Skills/living-atlas-board/SKILL.md"
[[ -x "$helper" && -r "$source_skill" ]] || { printf '%s\n' '请先构建 Living Atlas.app。' >&2; exit 1; }

bin="$HOME/.local/bin"
target="$bin/atlas"
skill="$HOME/.agents/skills/living-atlas-board"
if [[ -L "$target" ]]; then
  old="$(readlink "$target")"
  [[ "$old" == */Contents/Helpers/atlas ]] || { printf '%s\n' '已有其他 atlas 命令，请先移开 ~/.local/bin/atlas。' >&2; exit 1; }
elif [[ -e "$target" ]]; then
  printf '%s\n' '已有其他 atlas 命令，请先移开 ~/.local/bin/atlas。' >&2
  exit 1
fi
mkdir -p "$bin"
ln -sfn "$helper" "$target"
printf '%s\n' "$target"
for directory in "$skill" "$HOME/.codex/skills/living-atlas-board"; do
  mkdir -p "$directory"
  if ! cmp -s "$source_skill" "$directory/SKILL.md"; then
    staged="$(mktemp "$directory/.SKILL.XXXXXXXX")"
    trap 'rm -f "$staged"' EXIT
    install -m 0644 "$source_skill" "$staged"
    mv -f "$staged" "$directory/SKILL.md"
    trap - EXIT
  fi
  printf '%s\n' "$directory/SKILL.md"
done
case ":$PATH:" in
  *":$bin:"*) ;;
  *) printf '%s\n' '当前 PATH 未包含 ~/.local/bin。可用 ~/.local/bin/atlas，或把该目录加入 shell 的 PATH。' ;;
esac
