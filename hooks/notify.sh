#!/usr/bin/env bash
# claude-permission-notify — hook de Claude Code.
#
# Sirve para los dos modos, sin cambios:
#   local → corre en la Mac y le pega al listener directamente.
#   vps   → corre en el servidor y le pega al listener de la Mac a traves del
#           tunel SSH inverso. Para el script es igual: siempre localhost:PORT.
#
# Lo invocan los hooks con un estado como argumento. Lee el JSON del hook por
# stdin y extrae session_id / proyecto / mensaje.
#
# Uso (desde settings.json):  notify.sh working|pretool|idle|attention|end
#
# Si el listener no responde, el curl falla en silencio y no rompe nada de Claude.

STATE="${1:-working}"
INPUT="$(cat)"
PORT=__PORT__

# Descomentar para diagnosticar que hooks se disparan y con que payload:
# echo "$(date "+%F %T") state=$STATE input=$INPUT" >> ~/.claude-permission-notify-hook.log

PARSED="$(printf "%s" "$INPUT" | python3 -c "
import sys, json, os
try: d = json.load(sys.stdin)
except Exception: d = {}
print(d.get(\"session_id\",\"unknown\"))
cwd = d.get(\"cwd\") or os.getcwd()
print(os.path.basename(cwd.rstrip(\"/\")) or \"sesion\")
print(d.get(\"message\",\"\") or d.get(\"tool_name\",\"\"))
")"

SID="$(printf "%s" "$PARSED" | sed -n 1p)"
PROJ="$(printf "%s" "$PARSED" | sed -n 2p)"
MSG="$(printf "%s" "$PARSED" | sed -n 3p)"

enc() { python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$1"; }

curl -s -m 2 "http://127.0.0.1:${PORT}/event?session=$(enc "$SID")&project=$(enc "$PROJ")&state=${STATE}&msg=$(enc "$MSG")" >/dev/null 2>&1 || true
