#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
app="$project/dist/Living Atlas.app"
if (( $# > 0 )); then app="$1"; fi
app="$(cd "$app" && pwd)"
helper="$app/Contents/Helpers/atlas"
skills=(living-atlas-board living-atlas-lecture)
for skill in "${skills[@]}"; do
  manifest="$app/Contents/Resources/Skills/$skill/SKILL.md"
  [[ -x "$helper" && -f "$manifest" && -r "$manifest" && -s "$manifest" ]] || {
    printf '%s\n' '请先构建 Living Atlas.app。' >&2
    exit 1
  }
done

bin="$HOME/.local/bin"
target="$bin/atlas"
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
for skill in "${skills[@]}"; do
  source_skill="$app/Contents/Resources/Skills/$skill"
  for directory in "$HOME/.agents/skills/$skill" "$HOME/.codex/skills/$skill"; do
    mkdir -p "$(dirname "$directory")"
    staged="$(mktemp -d "$directory.stage.XXXXXXXX")"
    trap 'rm -rf "$staged"' EXIT
    rsync -a --delete "$source_skill/" "$staged/"
    cmp "$source_skill/SKILL.md" "$staged/SKILL.md"
    # Publish a complete directory in one macOS rename. A failed swap leaves the old skill intact.
    python3 - "$staged" "$directory" "$HOME/.agents/skills/$skill" <<'PYTHON'
import ctypes
import os
import sys

source, target, sibling = sys.argv[1:]
if os.path.islink(target):
    if os.path.realpath(target) == os.path.realpath(sibling) and os.path.isdir(target):
        sys.exit(0)
    sys.exit(f"Expected a skill directory at {target}")
if os.path.exists(target) and not os.path.isdir(target):
    sys.exit(f"Expected a skill directory at {target}")
if os.path.exists(target):
    swap = ctypes.CDLL(None, use_errno=True).renamex_np
    if swap(os.fsencode(source), os.fsencode(target), 0x00000002):  # RENAME_SWAP
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err), target)
else:
    os.rename(source, target)
PYTHON
    rm -rf "$staged"
    trap - EXIT
    cmp "$source_skill/SKILL.md" "$directory/SKILL.md"
    printf '%s\n' "$directory/SKILL.md"
  done
done
case ":$PATH:" in
  *":$bin:"*) ;;
  *) printf '%s\n' '当前 PATH 未包含 ~/.local/bin。可用 ~/.local/bin/atlas，或把该目录加入 shell 的 PATH。' ;;
esac
