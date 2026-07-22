#!/usr/bin/env bash
# claude-permission-notify — instala los hooks de Claude Code.
#
#   MODE=local → los instala en esta Mac (~/.claude/)
#   MODE=vps   → los instala en el servidor por SSH
#
# En ambos casos hace un MERGE de settings.json: no pisa el resto de tu config.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say() { printf "\033[1;32m==>\033[0m %s\n" "$*"; }
die() { printf "\033[1;31mERROR:\033[0m %s\n" "$*" >&2; exit 1; }

[ -f "$REPO/config.env" ] || die "Falta config.env. Corre:  cp config.example.env config.env  y editalo."
# shellcheck disable=SC1091
source "$REPO/config.env"
: "${MODE:=local}"
: "${PORT:=8787}"

# Script de merge, identico en ambos modos (se ejecuta local o por ssh)
MERGE_PY='
import json, os
p = os.path.expanduser("~/.claude/settings.json")
os.makedirs(os.path.dirname(p), exist_ok=True)
try:
    with open(p) as f: cfg = json.load(f)
except Exception:
    cfg = {}
H = os.environ["HOOK"]
hooks = cfg.setdefault("hooks", {})
def setev(ev, state):
    hooks[ev] = [{"hooks": [{"type": "command", "command": f"{H} {state}"}]}]
setev("UserPromptSubmit", "working")   # arranco a trabajar
setev("PreToolUse",       "pretool")   # ejecutando herramienta (si se traba -> te necesita)
setev("PostToolUse",      "working")   # la herramienta termino
setev("Stop",             "idle")      # termino el turno, te espera
setev("Notification",     "attention") # pidio permiso (no siempre dispara, ver README)
setev("SessionEnd",       "end")       # cerro la sesion
with open(p, "w") as f: json.dump(cfg, f, indent=2)
print("settings.json actualizado:", p)
'

if [ "$MODE" = "local" ]; then
  # ─────────────── MODO LOCAL ───────────────
  say "Modo local: instalando hooks en esta Mac"
  HOOK="$HOME/.claude/hooks/notify.sh"
  mkdir -p "$HOME/.claude/hooks"
  sed "s|__PORT__|$PORT|g" "$REPO/hooks/notify.sh" > "$HOOK"
  chmod +x "$HOOK"
  say "Hook instalado en $HOOK"

  say "Registrando los hooks en settings.json (merge)"
  HOOK="$HOOK" python3 -c "$MERGE_PY"

  say "Probando de punta a punta"
  printf '%s' '{"session_id":"cpn-test","cwd":"/tmp/prueba"}' | "$HOOK" idle
  sleep 1
  if [ -f "$HOME/.claude-permission-notify/sessions/cpn-test.json" ]; then
    echo "   OK: el evento llego (deberias haber escuchado el sonido)"
    rm -f "$HOME/.claude-permission-notify/sessions/cpn-test.json"
  else
    echo "   El hook corrio pero el evento NO llego. Corriste ./install-mac.sh?"
  fi

else
  # ─────────────── MODO VPS ───────────────
  : "${VPS_SSH_HOST:?con MODE=vps necesitas VPS_SSH_HOST en config.env}"
  : "${VPS_REMOTE_HOME:=/root}"
  HOOK="$VPS_REMOTE_HOME/.claude/hooks/notify.sh"

  ssh -o BatchMode=yes -o ConnectTimeout=8 "$VPS_SSH_HOST" true 2>/dev/null \
    || die "No puedo conectar por SSH a '$VPS_SSH_HOST'."

  say "Modo vps: copiando el hook a $VPS_SSH_HOST:$HOOK"
  sed "s|__PORT__|$PORT|g" "$REPO/hooks/notify.sh" | \
    ssh "$VPS_SSH_HOST" "mkdir -p '$VPS_REMOTE_HOME/.claude/hooks' && cat > '$HOOK' && chmod +x '$HOOK'"

  say "Registrando los hooks en settings.json del VPS (merge)"
  ssh "$VPS_SSH_HOST" "HOOK='$HOOK' python3 -c '$MERGE_PY'"

  say "Probando de punta a punta (VPS -> tunel -> Mac)"
  ssh -o ClearAllForwardings=yes "$VPS_SSH_HOST" \
    "printf '%s' '{\"session_id\":\"cpn-test\",\"cwd\":\"/tmp/prueba\"}' | '$HOOK' idle" || true
  sleep 1
  if [ -f "$HOME/.claude-permission-notify/sessions/cpn-test.json" ]; then
    echo "   OK: el evento llego a la Mac (deberias haber escuchado el sonido)"
    rm -f "$HOME/.claude-permission-notify/sessions/cpn-test.json"
  else
    echo "   El hook corrio pero el evento NO llego. Revisa el tunel:"
    echo "   launchctl list | grep tunnel   y   ~/.claude-permission-notify/tunnel.err"
  fi
fi

cat <<EOF

Listo.

IMPORTANTE: inicia una sesion NUEVA de Claude Code.
El set de hooks se carga al arrancar la sesion, asi que las que ya estaban
abiertas no los van a usar.
EOF
