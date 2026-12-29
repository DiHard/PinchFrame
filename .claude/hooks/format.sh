#!/bin/bash
file=$(jq -r '.tool_input.file_path // empty')
[ -z "$file" ] && exit 0
# Переходит в ближайшую к файлу папку, где лежит $1; выше корня проекта не ищет
up_to() {
  dir=$(dirname "$file")
  while [ ! -e "$dir/$1" ]; do
    [ "$dir" = "$CLAUDE_PROJECT_DIR" ] || [ "$dir" = "/" ] || [ "$dir" = "." ] && return 1
    dir=$(dirname "$dir")
  done
  cd "$dir"
}
case "$file" in
  *.py) up_to pyproject.toml && uv run ruff format --force-exclude "$file" && uv run ruff check --force-exclude --fix --unfixable F401 "$file" ;;
  *.ts|*.tsx|*.mts|*.cts|*.js|*.jsx|*.mjs|*.cjs|*.json|*.css|*.md|*.yml|*.yaml) up_to package.json && pnpm exec prettier --write "$file" ;;
  *.go) gofmt -w "$file" ;;
  *.kt|*.kts) ktlint -F "$file" ;;
  *.swift) swift format format --in-place "$file" ;;
esac
exit 0
