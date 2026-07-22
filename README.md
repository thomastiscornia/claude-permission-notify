# claude-permission-notify

Enterate cuando **Claude Code te necesita**, aunque estés en otra ventana.

Lo ponés a trabajar, te vas a hacer otra cosa, y no te enterás de que quedó esperándote hace diez minutos. Este proyecto te avisa con un **circulito en la barra de menú**, un **sonido** y una **notificación**.

```
🟡 titileo lento   trabajando
🟢 fijo            terminó, te espera        + sonido suave
🔴 titileo rápido  te necesita (permiso)     + sonido fuerte
```

Al hacer click en el circulito ves cada sesión y saltás a la ventana de ese proyecto. Si tenés **varias sesiones a la vez**, el circulito muestra la más urgente.

---

## Dos modos

El proyecto funciona igual en los dos casos. Elegís uno en `config.env`:

### 🖥️ `MODE=local` — Claude corre en tu Mac

El caso más común y **el más simple**: no necesita SSH, ni túnel, ni servidor.

```
Claude Code (en tu Mac)
  hooks → notify.sh → localhost:8787 → listener.py
                                          escribe sessions/<id>.json
                                                   ↓
                                        Hammerspoon: circulito + sonido + notificación
```

### ☁️ `MODE=vps` — Claude corre en un servidor (VSCode Remote-SSH)

Claude está en el VPS pero tu pantalla está acá. El puente es un **túnel SSH inverso permanente**:

```
VPS (donde corre Claude)              Mac (donde estás vos)
────────────────────────              ─────────────────────
hooks → notify.sh
   → curl localhost:8787 ──┐
                           │  túnel SSH inverso (launchd)
                           └──→ listener.py → Hammerspoon
```

En ambos modos, **`listener.py` solo escribe archivos de estado** y **Hammerspoon** hace todo lo visible y audible. Así una sola app le pide permisos a macOS.

## Requisitos

- macOS con [Homebrew](https://brew.sh)
- **Hammerspoon**: `brew install hammerspoon`
- `python3` (viene con macOS; en modo vps, también en el servidor)
- **Solo para `MODE=vps`**: acceso SSH **con clave** (sin password) y una entrada en tu `~/.ssh/config`

## Instalación

```bash
git clone https://github.com/thomastiscornia/claude-permission-notify.git
cd claude-permission-notify
cp config.example.env config.env
$EDITOR config.env          # elegí MODE=local o MODE=vps

./install-mac.sh            # listener + Hammerspoon (+ túnel si MODE=vps)
./install-hooks.sh          # hooks de Claude Code (en la Mac o en el VPS según el modo)
```

Después:

1. **Ajustes del Sistema → Notificaciones → Hammerspoon → Permitir**
   (el sonido anda sin esto; el banner visual no)
2. Opcional, para que el click salte a la ventana exacta:
   **Ajustes → Privacidad y seguridad → Accesibilidad → Hammerspoon**
3. **Iniciá una sesión NUEVA de Claude** — los hooks se cargan al arrancar la sesión.

Para desinstalar: `./uninstall-mac.sh`

## Configuración

**`config.env`** (instalación):

| Variable | Modo | Qué es |
|---|---|---|
| `MODE` | ambos | `local` o `vps` |
| `PORT` | ambos | Puerto del listener (default `8787`) |
| `VPS_SSH_HOST` | vps | Alias del VPS en tu `~/.ssh/config` (no la IP) |
| `VPS_REMOTE_HOME` | vps | Home remoto donde vive `~/.claude` (normalmente `/root`) |

**`~/.hammerspoon/claude_notify.lua`** (comportamiento) — editá el bloque `CONFIG` de arriba:

| Opción | Default | Qué hace |
|---|---|---|
| `alertOnIdle` | `true` | Avisar cuando Claude termina un turno. `false` si te resulta muy seguido |
| `stuckSeconds` | `5` | Segundos que una herramienta debe estar trabada para avisarte |
| `soundStrong` / `soundGentle` | Glass / Bottle | Cualquier archivo de `/System/Library/Sounds/` |
| `icons` | 🔴🟡🟢 | Los colores del circulito |

Después de editar: reiniciá Hammerspoon (o `Reload config` desde su menú).

---

## Tres cosas que te van a ahorrar horas

Esto es lo que costó descubrir. Si vas a modificar el proyecto, leelo.

### 1. El hook `Notification` casi nunca se dispara

*(Aplica a los dos modos.)*

La documentación sugiere que `Notification` salta cuando Claude pide permiso. En la práctica, con `permission_mode: acceptEdits`, **casi nunca se dispara** (medido con logging: 0 de 6+ eventos reales) porque los permisos se auto-aprueban.

Por eso **no dependemos de él**. Usamos señales que sí disparan siempre:

| Señal | Hook | Significa |
|---|---|---|
| `working` | `UserPromptSubmit` | Empezó a trabajar |
| `pretool` | `PreToolUse` | Ejecutando una herramienta |
| `working` | `PostToolUse` | La herramienta terminó |
| `idle` | `Stop` | Terminó el turno, te espera |
| `attention` | `Notification` | Pidió permiso (si llega, mejor) |

**"Te necesita" se detecta así**: si una sesión queda en `pretool` más de `stuckSeconds` sin que llegue `PostToolUse`, está esperando algo (típicamente tu autorización). Un proceso genuinamente largo también dispara el aviso — es a propósito: si Claude lleva rato en una sola herramienta, probablemente quieras saberlo.

### 2. VSCode Remote-SSH ignora `RemoteForward`

*(Solo `MODE=vps`.)*

Lo intuitivo es poner `RemoteForward 127.0.0.1:8787 127.0.0.1:8787` en `~/.ssh/config` y que el túnel viaje por la conexión que ya abrió VSCode. **No funciona**: VSCode usa su propia conexión y no aplica esa directiva. Los eventos se pierden en silencio.

Por eso el proyecto levanta un **túnel propio y permanente** vía launchd (`ssh -N -R`), independiente de VSCode. Bonus: funciona aunque VSCode esté cerrado.

### 3. Hammerspoon y el garbage collector

En Hammerspoon, si creás un `hs.timer` o un `hs.pathwatcher` y **no guardás la referencia en algo que sobreviva**, el GC de Lua los elimina a los minutos y dejan de dispararse. El síntoma es desconcertante: todo anda al recargar y después el circulito solo se actualiza si tocás "Refrescar" a mano.

Por eso van en una tabla global:

```lua
ClaudeNotify.timer   = hs.timer.doEvery(...)
ClaudeNotify.watcher = hs.pathwatcher.new(...)
```

## Troubleshooting

**No llega ningún aviso**

```bash
# ¿corren los servicios?
launchctl list | grep claudenotify

# ¿el listener responde? (debe sonar)
curl "http://127.0.0.1:8787/event?session=t&project=test&state=idle"

# solo MODE=vps: ¿el túnel llega al servidor?
ssh -o ClearAllForwardings=yes MI_VPS 'curl -s -m 3 http://127.0.0.1:8787/ && echo TUNEL_OK'

# errores
cat ~/.claude-permission-notify/listener.err
cat ~/.claude-permission-notify/tunnel.err   # solo MODE=vps
```

**Suena pero no aparece la notificación** → falta el permiso de Notificaciones para Hammerspoon.

**El circulito solo se actualiza al tocar "Refrescar"** → ver el punto 3 (timer recolectado por el GC).

**Los hooks no se disparan** → ¿iniciaste una sesión *nueva* de Claude? Para ver qué llega, descomentá la línea de log en `notify.sh` y mirá `~/.claude-permission-notify-hook.log`.

**El click no salta a la ventana correcta** → se matchea por título de ventana; dos proyectos con el mismo nombre se confunden. Necesita permiso de Accesibilidad.

## Limitaciones conocidas

- Detectar "esperando permiso" es **heurístico** (ver punto 1): una herramienta lenta también avisa.
- `MODE=vps` está pensado para **un servidor**. Para varios harían falta puertos y túneles distintos.
- Saltar a la ventana exacta depende del **título** de la ventana del editor.
- Solo macOS (usa Hammerspoon y launchd).

## Licencia

MIT
