<p align="center">
  <img src="Assets/AppIcon.png" width="160" alt="Icono de Ghost: un fantasma con los ojos cerrados">
</p>

<h1 align="center">Ghost</h1>

<p align="center"><strong>Tu Mac sigue trabajando. La pantalla, no.</strong></p>

Ghost es una app minimalista para la barra de menú de macOS que mantiene el Mac despierto
(descargas, servidores, compilaciones, backups, renders…) mientras te deja **apagar la
pantalla al instante** con un atajo. Ahorras energía y proteges los paneles OLED / Mini-LED
cuando el equipo trabaja en segundo plano todo el día.

Como Caffeine o Amphetamine, pero con "modo fantasma": sistema despierto + pantalla apagada.

- 🪶 100 % nativa (Swift, SwiftUI, AppKit, IOKit). Sin dependencias, sin telemetría, sin red.
- 🔓 No pide permisos de Accesibilidad.
- 🛠️ Se instala sin Xcode: solo hacen falta las Command Line Tools gratuitas de Apple.

---

## Descargar

1. Baja **`Ghost-X.Y.Z.dmg`** de la [última versión](https://github.com/MagdaIG/ghost/releases/latest).
2. Ábrelo y arrastra **Ghost** a **Aplicaciones**. (Si la abres desde otro sitio, Ghost se
   ofrece a moverse sola.)
3. Ábrela. Busca el fantasma en la barra de menú.

> **La primera vez macOS puede avisar** de que no puede comprobar la app, porque todavía
> no está firmada con una cuenta de Apple Developer. Ve a **Ajustes del Sistema →
> Privacidad y seguridad**, baja hasta el aviso de Ghost y pulsa **«Abrir igualmente»**.
> Solo hace falta una vez.

El comando `ghost` para la terminal se instala desde **Ajustes → Terminal y Atajos →
Instalar comando**.

### Publicar una versión (mantenedores)

```bash
git tag v1.1.0 && git push origin v1.1.0
```

GitHub Actions compila la app universal (Apple Silicon + Intel), crea el `.dmg` y el `.zip`
y los publica en Releases. Para empaquetar en local: `scripts/build-release.sh 1.1.0`.
Con una cuenta de Apple Developer, añade los secretos descritos en
`.github/workflows/release.yml` y las versiones saldrán firmadas y notarizadas, sin aviso.

## Instalación en 1 paso (con Claude Code)

Abre Claude Code en una carpeta cualquiera y pega:

```
Instálame Ghost desde github.com/MagdaIG/ghost
```

Claude clonará el repositorio en `~/ghost`, leerá sus instrucciones (`CLAUDE.md`), compilará
la app, la firmará localmente, la copiará a `/Applications`, instalará el comando `ghost` y
la abrirá. Si falta algo (por ejemplo las herramientas de desarrollo de Apple), te dirá
exactamente qué pulsar.

> **Incluye siempre `MagdaIG/ghost`.** Si dices solo "instala ghost", Claude podría
> confundirlo con *Ghost*, la plataforma de blogs (`npm install ghost-cli`), que no tiene
> nada que ver.
>
> Si ya tienes el repositorio abierto en Claude Code, basta con decir: **"Instálame esto"**.

### Qué hace (y qué no) el instalador

- Compila el código fuente de este repositorio en tu Mac; no descarga binarios.
- Solo escribe en `/Applications/Ghost.app` (o `~/Applications`), en `/usr/local/bin/ghost`
  (o `~/.local/bin/ghost`) y en `~/Library/Application Support/Ghost`.
- Nunca pide tu contraseña ni envía datos a internet. Ghost no tiene telemetría ni
  conexiones de red.
- Todo se revierte con `./uninstall.sh`.

## Instalación manual

Requisitos: macOS 14 Sonoma o posterior.

```bash
xcode-select --install          # solo si nunca instalaste las Command Line Tools
git clone https://github.com/MagdaIG/ghost.git
cd ghost
./install.sh
```

Opciones: `--no-launch` (no abrir al terminar), `--no-cli` (no instalar el comando `ghost`),
`--user` (instalar en `~/Applications`).

---

## Uso

Busca el **fantasma** en la barra de menú:

| Icono | Estado |
|---|---|
| Contorno con ojos abiertos (atenuado) | Inactivo: el Mac duerme con normalidad |
| Relleno con ojos abiertos | Mac despierto (la pantalla puede apagarse) |
| Relleno con ojos abiertos y una «z» | Modo Sonámbulo: despierto y con la pantalla siempre encendida |
| Relleno con ojos cerrados | Modo Ghost: despierto y con la pantalla apagada |
| Batería baja | En pausa por batería baja |

- **Clic**: abre el panel (selector **Apagado · Despierto · Sonámbulo**, tapa cerrada,
  Modo Ghost, duración, estado en vivo). **Ajustes…** se abre dentro del mismo panel; vuelves con
  **‹ Volver** o `Esc`.
- **Clic derecho**: activa/desactiva "mantener despierto".
- **⌥ + clic**: entra o sale del Modo Ghost.

### Atajo global: `⇧⌘G`

- Con la pantalla encendida → mantiene el Mac despierto y **apaga la pantalla**.
- Con la pantalla apagada → **la enciende** y sale del Modo Ghost.
- Si Ghost estaba apagado cuando entraste en Modo Ghost, al salir el Mac vuelve a su
  reposo normal (no se queda despierto sin límite).

La tecla nunca llega a la app que tengas delante. Puedes cambiar el atajo en Ajustes.

### Duración

15 min, 30 min, 1 h, 2 h, 4 h o sin límite, con cuenta atrás en el panel. Con **⋯** eliges
una hora concreta («hasta las 18:00», se aplica al cambiarla) y con **+15 min** alargas la sesión en curso
(`ghost more` desde la terminal). Al terminar, el Mac vuelve a su reposo normal.

Si el Mac está despierto por un trigger (una app, un agente de IA, CPU o red), el panel lo
dice y ofrece **Ignorar** hasta que termine.

### Triggers inteligentes (Ajustes)

- **Apps**: mantener despierto mientras Docker, Xcode, tu cliente de torrent, etc. estén abiertos.
- **Mac muy ocupado**: mientras la CPU supere el 50 %.
- **Descargas o subidas**: mientras el tráfico supere 500 KB/s.

CPU y red se mantienen 60 s después de bajar del umbral para no cortar una descarga
irregular.

### Mientras trabaja tu IA o un comando

- **Agentes de IA** (activado por defecto): Claude Code, Codex, Gemini CLI, Aider, OpenCode,
  Cursor Agent… mantienen el Mac despierto **solo mientras están trabajando** (ellos o lo que
  ejecutan: tests, compilaciones, npm). Un agente abierto esperando no cuenta. Ghost suma la
  CPU del agente y de sus procesos hijos, en local; nada sale del Mac.
- **`ghost run -- comando`**: despierto mientras corre ese comando, y devuelve su mismo
  código de salida. Ej.: `ghost run -- npm run build`.

### Cuando termine el trabajo (Ajustes)

Elige **Dormir** o **Bloquear** el Mac cuando acabe lo que lo mantenía despierto (el
temporizador, un agente, `ghost run`, una app…). Solo actúa si llevas más de 2 minutos sin
tocar el Mac, avisa y espera 1 minuto más. Si lo apagas tú, no hace nada.

### Bloquear al entrar en Modo Ghost (Ajustes)

Apaga la pantalla **y bloquea la sesión**: el Mac sigue trabajando, pero nadie puede usarlo
sin tu contraseña.

### Guardia de temperatura

Con «tapa cerrada» activo, si macOS avisa de temperatura alta, Ghost suelta ese modo y te
avisa.

### Resumen del día

El panel muestra cuánto tiempo estuvo hoy el Mac despierto gracias a Ghost y cuánto de ese
tiempo con la pantalla apagada.

### Protección de batería

Si el MacBook está desenchufado y la batería baja del umbral (20 % por defecto), Ghost se
desactiva solo y el Mac vuelve a poder dormir.

### Modo Sonámbulo

Por defecto Ghost deja que la pantalla se apague según tus ajustes. Si quieres que **la
pantalla también siga encendida** (para leer, presentar, mirar un panel o un vídeo sin
tocar nada), elige **Sonámbulo** en el selector del panel o usa `ghost sonambulo on`.

- Es una de las tres opciones del selector (Apagado · Despierto · Sonámbulo).
  Al apagar Sonámbulo, el Mac vuelve a su reposo normal. El temporizador y la protección
  de batería funcionan igual.
- El icono de la barra muestra el fantasma con una **«z»**.
- Es compatible con el Modo Ghost: con `⇧⌘G` la pantalla se apaga igual y, al volver,
  sigue encendida.

### Funcionar con la tapa cerrada

Por defecto, macOS duerme el Mac al cerrar la tapa aunque haya apps pidiendo que siga
despierto. Activa **«Funcionar con la tapa cerrada»** en el panel (o `ghost lid on`) para
poder cerrarla y seguir usando el Mac en remoto (por ejemplo, desde el teléfono), con
descargas o servidores en marcha.

- La **primera vez** macOS te pide la contraseña. Ghost instala una regla en
  `/etc/sudoers.d/ghost` que solo permite ejecutar sin contraseña
  `pmset -a disablesleep 1` y `pmset -a disablesleep 0`. Nada más.
- Es **independiente** del selector: no enciende ni apaga «Despierto» o «Sonámbulo», y por sí
  solo mantiene el Mac despierto. Se desactiva cuando lo apagas tú, con `ghost off`, al
  salir de Ghost, por batería baja y si el Mac se calienta demasiado. Si Ghost se cerrara de forma inesperada, lo restaura al volver a
  abrirse (activa el inicio automático con `ghost login on` para más tranquilidad).
- ⚠️ **Déjalo sobre una mesa, nunca en una mochila o funda**: sin dormir se calienta y
  gasta batería. Para muchas horas, enchúfalo.

### Cortina negra

Una alternativa a apagar la pantalla: cubre todas las pantallas con negro puro. Útil con
**Compartir Pantalla / VNC** (apagar el panel puede cortar la imagen remota) o con monitores
externos que no obedecen al apagado. Sales con el atajo, `Esc` o doble clic.

---

## Terminal

```bash
ghost on              # despierto sin límite
ghost on 2h           # durante 2 horas (también: 30, 45m, 1h30m)
ghost sleep           # Modo Ghost: apaga la pantalla ya
ghost curtain         # Modo Ghost con cortina negra
ghost wake            # enciende la pantalla
ghost sonambulo on|off  # mantener también la pantalla encendida
ghost lid on|off      # seguir despierto con la tapa cerrada
ghost off             # vuelve al reposo normal
ghost status          # estado (añade --json para scripts)
ghost login on|off    # abrir Ghost al iniciar sesión
ghost more [15m]      # alargar la sesión (15 min por defecto)
ghost run -- npm test # despierto solo mientras corre ese comando
ghost settings        # abrir ajustes
ghost quit            # cerrar Ghost
```

Ejemplo: `ghost on 3h && ghost sleep` antes de irte a comer con una descarga en curso.

### URL scheme y app Atajos

Todo está disponible como URL, así que puedes usarlo desde la app **Atajos** (acción
«Abrir URLs»), Raycast, Alfred, Stream Deck, etc.:

```
ghost://on            ghost://on?minutes=90     ghost://on?hours=2
ghost://off           ghost://toggle            ghost://sleep
ghost://wake          ghost://curtain           ghost://toggle-ghost
ghost://sonambulo-on  ghost://sonambulo-off     ghost://toggle-sonambulo
ghost://lid-on        ghost://lid-off           ghost://toggle-lid
ghost://settings      ghost://quit
```

Las duraciones temporizadas (`minutes`, `hours` y `ghost on <duración>`) van de 1 minuto a
30 días; una duración no válida se ignora. Para más tiempo usa `ghost on` sin duración.

En Atajos también puedes usar «Ejecutar script de shell» con `/usr/local/bin/ghost sleep`.

---

## Cómo funciona

macOS decide cuándo dormir según *aserciones de energía*. Ghost usa estas dos:

| Aserción | Efecto | Ghost |
|---|---|---|
| `PreventUserIdleSystemSleep` | El sistema no duerme por inactividad | ✅ la crea |
| `PreventUserIdleDisplaySleep` | La pantalla no se apaga | Solo en Modo Sonámbulo, y la suelta en Modo Ghost |

Así la pantalla sigue apagándose según tus ajustes, y además Ghost puede apagarla al
momento con `pmset displaysleepnow` (o, como alternativa, `IORequestIdle` de IOKit). Para
encenderla usa `IOPMAssertionDeclareUserActivity`, que no envía pulsaciones falsas a
ninguna app. Compruébalo tú mismo:

```bash
pmset -g assertions | grep Ghost
```

Si Ghost se cierra o falla, macOS libera la aserción automáticamente: nunca deja tu Mac
"atascado" sin dormir.

## Limitaciones

- **Tapa cerrada**: sin monitor externo, macOS duerme al cerrar la tapa y ninguna app puede
  evitarlo con aserciones normales. Usa «Funcionar con la tapa cerrada» (ver arriba), que
  requiere tu contraseña una vez. Con monitor externo + corriente, el modo clamshell nativo
  de macOS también funciona.
- **Pantalla de bloqueo**: si tienes "Solicitar contraseña al apagar la pantalla", al
  despertar verás el bloqueo. Tus procesos siguen funcionando igualmente.
- **Entrada segura**: mientras haya un campo de contraseña activo (o Terminal con *Secure
  Keyboard Entry*), macOS bloquea todos los atajos globales, incluido el de Ghost.
- **Brillo**: la cortina negra no cambia el brillo del panel (requeriría APIs privadas),
  pero en OLED / Mini-LED el negro puro apaga los píxeles o zonas.

## Desinstalar

```bash
./uninstall.sh            # quita la app, el comando, el PATH y el inicio automático
./uninstall.sh --purge    # además borra tus ajustes
```

## Desarrollo

```bash
swift build               # compila (debug)
./install.sh --no-launch  # empaqueta e instala
```

Estructura, reglas y solución de problemas en [CLAUDE.md](CLAUDE.md).

## Licencia

MIT — ver [LICENSE](LICENSE).
