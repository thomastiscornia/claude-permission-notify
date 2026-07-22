#!/usr/bin/env bash
# claude-permission-notify — instalador base (Mac).
# Instala el listener local y el modulo de Hammerspoon.
# Si MODE=vps, ademas levanta el tunel SSH permanente hacia el servidor.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CPN_HOME="$HOME/.claude-permission-notify"
HS_DIR="$HOME/.hammerspoon"
AGENTS="$HOME/Library/LaunchAgents"

say() { printf "\033[1;32m==>\033[0m %s\n" "$*"; }
die() { printf "\033[1;31mERROR:\033[0m %s\n" "$*" >&2; exit 1; }

# ---------- config ----------
[ -f "$REPO/config.env" ] || die "Falta config.env. Corre:  cp config.example.env config.env  y editalo."
# shellcheck disable=SC1091
source "$REPO/config.env"
: "${MODE:=local}"
: "${PORT:=8787}"
: "${LABEL_PREFIX:=com.claudenotify}"

[ "$MODE" = "local" ] || [ "$MODE" = "vps" ] || die "MODE debe ser 'local' o 'vps' (esta: '$MODE')"

LISTENER_LABEL="${LABEL_PREFIX}.listener"
TUNNEL_LABEL="${LABEL_PREFIX}.tunnel"

say "Modo: $MODE"

# ---------- chequeos ----------
[ -d "/Applications/Hammerspoon.app" ] || die "Falta Hammerspoon. Instalalo con:  brew install hammerspoon"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  die "El puerto $PORT ya esta en uso en tu Mac. Cambia PORT en config.env."
fi
if [ "$MODE" = "vps" ]; then
  : "${VPS_SSH_HOST:?con MODE=vps necesitas VPS_SSH_HOST en config.env}"
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$VPS_SSH_HOST" true 2>/dev/null \
    || die "No puedo conectar por SSH a '$VPS_SSH_HOST' sin password. Revisa ~/.ssh/config y tu clave."
fi

# ---------- listener ----------
say "Instalando listener en $CPN_HOME"
mkdir -p "$CPN_HOME/sessions"
cp "$REPO/mac/listener.py" "$CPN_HOME/listener.py"

say "Creando servicio launchd: $LISTENER_LABEL"
sed -e "s|__LABEL__|$LISTENER_LABEL|g" -e "s|__HOME__|$CPN_HOME|g" -e "s|__PORT__|$PORT|g" \
    "$REPO/mac/templates/listener.plist.template" > "$AGENTS/$LISTENER_LABEL.plist"
launchctl unload "$AGENTS/$LISTENER_LABEL.plist" 2>/dev/null || true
launchctl load "$AGENTS/$LISTENER_LABEL.plist"

# ---------- tunel (solo modo vps) ----------
if [ "$MODE" = "vps" ]; then
  say "Creando tunel SSH permanente hacia '$VPS_SSH_HOST': $TUNNEL_LABEL"
  sed -e "s|__LABEL__|$TUNNEL_LABEL|g" -e "s|__HOME__|$CPN_HOME|g" \
      -e "s|__PORT__|$PORT|g" -e "s|__VPS_SSH_HOST__|$VPS_SSH_HOST|g" \
      "$REPO/mac/templates/tunnel.plist.template" > "$AGENTS/$TUNNEL_LABEL.plist"
  launchctl unload "$AGENTS/$TUNNEL_LABEL.plist" 2>/dev/null || true
  launchctl load "$AGENTS/$TUNNEL_LABEL.plist"
else
  # Por si venias de una instalacion en modo vps
  if [ -f "$AGENTS/$TUNNEL_LABEL.plist" ]; then
    say "Modo local: quitando el tunel que habia de una instalacion previa"
    launchctl unload "$AGENTS/$TUNNEL_LABEL.plist" 2>/dev/null || true
    rm -f "$AGENTS/$TUNNEL_LABEL.plist"
  fi
fi

# ---------- hammerspoon ----------
say "Instalando modulo de Hammerspoon"
mkdir -p "$HS_DIR"
cp "$REPO/mac/claude_notify.lua" "$HS_DIR/claude_notify.lua"
touch "$HS_DIR/init.lua"
if ! grep -q 'require("claude_notify")' "$HS_DIR/init.lua"; then
  printf '\n-- claude-permission-notify\nrequire("claude_notify")\n' >> "$HS_DIR/init.lua"
  say "Agregado require(\"claude_notify\") a init.lua"
else
  say "init.lua ya tenia el require (ok)"
fi

if ! osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null | grep -q Hammerspoon; then
  osascript -e 'tell application "System Events" to make login item at end with properties {path:"/Applications/Hammerspoon.app", hidden:true}' >/dev/null 2>&1 || true
  say "Hammerspoon agregado a los items de inicio"
fi

say "Reiniciando Hammerspoon"
osascript -e 'quit app "Hammerspoon"' 2>/dev/null || true
sleep 2
open -a Hammerspoon
sleep 3

# ---------- verificacion ----------
say "Verificando"
sleep 1
if curl -s -m 3 "http://127.0.0.1:$PORT/event?session=cpn-install&project=test&state=working" >/dev/null; then
  echo "   listener: OK"
  curl -s -m 3 "http://127.0.0.1:$PORT/event?session=cpn-install&state=end" >/dev/null || true
else
  echo "   listener: FALLA (revisa $CPN_HOME/listener.err)"
fi
if [ "$MODE" = "vps" ]; then
  if ssh -o ClearAllForwardings=yes -o ConnectTimeout=8 "$VPS_SSH_HOST" \
       "curl -s -m 3 http://127.0.0.1:$PORT/ >/dev/null 2>&1"; then
    echo "   tunel: OK"
  else
    echo "   tunel: aun levantando (dale unos segundos y reintenta)"
  fi
fi

cat <<EOF

Listo el lado Mac (modo: $MODE).

Siguientes pasos:
  1) Instala los hooks de Claude Code:   ./install-hooks.sh
  2) Da permiso de Notificaciones a Hammerspoon:
     Ajustes del Sistema > Notificaciones > Hammerspoon > Permitir
     (el sonido funciona sin esto; el banner visual no)
  3) Opcional, para que el click salte a la ventana exacta del editor:
     Ajustes > Privacidad y seguridad > Accesibilidad > Hammerspoon
  4) Inicia una sesion NUEVA de Claude (los hooks se cargan al arrancar)
EOF
