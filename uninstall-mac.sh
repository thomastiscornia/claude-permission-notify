#!/usr/bin/env bash
# claude-permission-notify — desinstalador del lado Mac.
# No toca el VPS: para eso edita ~/.claude/settings.json alla y borra la clave "hooks".
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CPN_HOME="$HOME/.claude-permission-notify"
AGENTS="$HOME/Library/LaunchAgents"

say() { printf "\033[1;32m==>\033[0m %s\n" "$*"; }

LABEL_PREFIX=com.claudenotify
[ -f "$REPO/config.env" ] && { source "$REPO/config.env"; } || true
: "${LABEL_PREFIX:=com.claudenotify}"

for label in "${LABEL_PREFIX}.listener" "${LABEL_PREFIX}.tunnel"; do
  if [ -f "$AGENTS/$label.plist" ]; then
    say "Quitando servicio $label"
    launchctl unload "$AGENTS/$label.plist" 2>/dev/null || true
    rm -f "$AGENTS/$label.plist"
  fi
done

say "Quitando el require de Hammerspoon"
if [ -f "$HOME/.hammerspoon/init.lua" ]; then
  grep -v 'require("claude_notify")' "$HOME/.hammerspoon/init.lua" \
    | grep -v '^-- claude-permission-notify$' > "$HOME/.hammerspoon/init.lua.tmp" || true
  mv "$HOME/.hammerspoon/init.lua.tmp" "$HOME/.hammerspoon/init.lua"
fi
rm -f "$HOME/.hammerspoon/claude_notify.lua"

say "Borrando estado en $CPN_HOME"
rm -rf "$CPN_HOME"

osascript -e 'quit app "Hammerspoon"' 2>/dev/null || true
sleep 1
open -a Hammerspoon 2>/dev/null || true

echo ""
echo "Desinstalado del lado Mac."
echo "En el VPS: edita ~/.claude/settings.json y quita las entradas de 'hooks' que apuntan a notify.sh"
