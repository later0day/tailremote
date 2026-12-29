> **Fork comunitario de [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote), mantenido en [later0day/tailremote](https://github.com/later0day/tailremote).** Compila el código de `main`. Aún no hay paquetes del fork aptos **2.5.3+**; v2.5.2 es anterior. No los sustituyas por paquetes oficiales ni espejos R2. [Canal de actualización](../UPDATING-FORK.md).

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Hosts de escritorio remoto nativos para macOS, Windows y Linux Wayland, controlados desde el navegador.**

**[Referencia del proyecto original · Apps nativas: iPad, Android, Escritorio y Steam Deck (vía Steam) · Unirse a TestFlight →](https://tailremote.com/es/apps)**

**[Referencia del proyecto original · Sitio web](https://tailremote.com/es)** &nbsp;·&nbsp; **[Docs](https://tailremote.com/es/docs)** &nbsp;·&nbsp; **[N.º 1 Benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Benchmark Mac](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Apoyar](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<a href="README.ja.md">日本語</a> ·
<a href="README.ko.md">한국어</a> ·
<a href="README.de.md">Deutsch</a> ·
<a href="README.fr.md">Français</a> ·
<b>Español</b> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="Ejemplo de interfaz y URL ficticias, sin medios en directo. Las tres pestañas permanecen visibles; cada modo dura seis segundos. Cloudflare es la vista inicial y de movimiento reducido, con un Mac como host." />
</picture>
<sub>Ejemplo de interfaz y URL ficticias, sin medios en directo. Las tres pestañas permanecen visibles; cada modo dura seis segundos. Cloudflare es la vista inicial y de movimiento reducido, con un Mac como host.</sub>

</div>

<br />

TailRemote transmite imagen, audio del sistema y controles; portapapeles, archivos y pantallas virtuales dependen de la plataforma y el navegador. Puedes elegir Tailscale, una LAN/VPN existente o Cloudflare opcional. El host nativo Cloudflare solo está disponible en Mac.

<br />

## Inicio rápido

Compila este fork desde el código fuente; la [guía para agentes](../../SKILL.md) es la de este repositorio, no la del sitio oficial. Las compilaciones fuente usan su propia firma local y no heredan la identidad del editor oficial.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

En Mac Apple Silicon se necesitan Xcode/Swift, CMake y Ninja. Abre la App compilada y concede grabación de pantalla/audio del sistema y accesibilidad a esa misma App. Conserva la identidad de firma y los ajustes al reemplazarla. [Guía de compilación](../DEVELOPMENT.md), [fuente Windows](../../windows/README.md#command-line-build), [fuente Linux](../../linux/README.md#build-from-source).

### Formas de conexión

| Modo | Host nativo | Requisito del navegador |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | Acceso autorizado a la misma tailnet |
| LAN / VPN | macOS / Windows / Linux Wayland | LAN de confianza o VPN privada accesible |
| Cloudflare Direct | **Solo Mac** | Página HTTPS del Worker y clave del visor; sin Tailscale |

1. **Tailscale:** une host y visor a la tailnet autorizada, activa certificados HTTPS y abre el enlace HTTPS de la App (normalmente puerto 7443).
2. **LAN / VPN:** elige el modo en la App o ejecuta `tailremote direct on`. HTTP en el puerto 7444 exige el código/enlace privado. Úsalo solo en LAN de confianza o VPN cifrada, nunca con reenvío público; HTTP puede limitar el portapapeles del navegador. `tailremote direct off` cierra el listener.
3. **Cloudflare:** prepara tu Worker con la [guía de despliegue](../CLOUDFLARE-DEPLOYMENT.md). En el Mac usa `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev`; entrega el secreto host solo mediante entrada oculta/stdin seguro. Mantén la App abierta, visita el Worker desde el navegador e introduce allí la clave independiente del visor. Nunca pongas secretos en argumentos, URL o logs.

Windows y Linux pueden ser **visores de navegador** de un Mac Cloudflare, pero no hosts nativos Cloudflare. Worker y WSS saliente del Mac solo llevan autenticación, API limitada y SDP; imagen/audio/entrada usan UDP WebRTC directo. IPv6 tiene preferencia limitada; los candidatos IPv4 STUN proceden del mismo socket de medios y el navegador nomina el par. UDP/NAT puede impedir ambas rutas. Sin TURN, SFU ni relay de medios WebSocket. [Protocolo y límites](../CLOUDFLARE-DIRECT.md).

Las comparativas y cifras de rendimiento siguientes son **referencias del proyecto original**, no mediciones ni aceptación de plataformas de este fork. [Índice de validación y límites](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline).

<br />

## Comparativa

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="Comparación de funciones de TailRemote con TeamViewer, RustDesk, Parsec y Moonlight + Sunshine" />
</picture>
</div>

<details>
<summary>Ver la tabla comparativa completa</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Visor web (sin aplicación)** | **Cualquier navegador** | De pago / cuenta | Pro / vista previa | Chromium (hosts Windows) | No |
| **Tamaño del host** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 50–120 MB instalado (descargador de 3–5 MB) | 10–43 MB (Sunshine) |
| **Sin cuenta / sin barrera de pago** | **Sí** (AGPL-3.0, P2P) | De pago / ventanas emergentes | **Sí** (Alojamiento propio) | Cuenta / Warp de pago | **Sí** |
| **HEVC por hardware a 120fps** | **Sí** | No (60fps máx.) | **Sí** | **Sí** | **Sí** |
| **Pantalla virtual + ajuste** | **Sí** (macOS / Win / Linux) | De pago / limitado | Solo Windows | Windows (extras de pago) | VDD externo |
| **Desbloqueo remoto (bloqueo / UAC)** | **Sí** | **Sí** | **Sí** | **Sí** | **Sí** |
| **Compatible con agentes** | **Sí** (CLI + `SKILL.md`) | No | No | No | No |
| **Host Linux** | **Sí** (Wayland · [matriz](../../linux/README.md)) | **Sí** | **Sí** | Solo cliente | **Sí** |
| **Streaming HDR10** | **Sí** (Windows) | No | No | No | **Sí** |
| **Soporte puntual (sin VPN)** | No | **Sí** | **Sí** | Cuenta | No |
| **Croma 4:4:4** | No (4:2:0) | No | **Sí** | De pago (Warp) | **Sí** |
| **Mando** | No | No | No | **Sí** | **Sí** |

</details>

<br />

## Bajo el capó

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="Arquitectura P2P sin servidores intermedios de TailRemote: cualquier navegador se conecta directamente al host macOS, Windows o Linux por WebRTC DTLS/SRTP sobre Tailscale WireGuard o LAN" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="Arquitectura nativa sin frameworks de TailRemote: captura con ScreenCaptureKit, DXGI y Wayland/PipeWire; HEVC por hardware con VideoToolbox, NVENC/AMF/QSV y VA-API; y TailRTC propio sin Electron ni Qt" />
</picture>
</div>

<br />

- **Motor WebRTC propio en C puro (`TailRTC`)** - Sustituye el pesado `libwebrtc` de Google por una pila C11 compacta ([`tailrtc/`](../../tailrtc/README.md)) con vídeo HEVC/H.264 por hardware (`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), audio Opus (`AudioToolbox` de Apple en macOS, `TailOpus` integrado en Windows y Linux), control de congestión y canales de datos. Reduce el `.dmg` firmado de macOS a **`0,51 MB`**.
- **Hosts nativos sin frameworks** - Escritos directamente sobre APIs del sistema: AppKit puro y `Network.framework` en macOS, Win32/Direct2D puro y Winsock2 en Windows (`0,53 MB`), y en Linux interfaz Hub nativa en Wayland en C11 puro, audio PipeWire, captura y entrada Wayland/portal, portapapeles, activación automática de pantalla con bloqueo de suspensión y Wake-on-LAN ([linux/README.md](../../linux/README.md)). Sin WebView, FFmpeg ni DLLs externas.
- **Diseñado para escritorio y táctil** - Abre ventanas independientes sin bordes en macOS y Windows, o la interfaz Hub nativa de Wayland en Linux; en móviles y tablets ofrece cursor local fluido, controles táctiles flotantes con arrastre con una mano, modificadores según SO (`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), modos de transmisión **`Maxxing`** / **`Ahorro de datos`** y transferencia de archivos en 3 zonas (**Descargas**, **Escritorio**, **Portapapeles**).
- **Pantallas virtuales y desbloqueo remoto** - Pantallas virtuales Retina HiDPI nativas en Mac headless, controlador VDD open source en 1 clic con verificación SHA-256 en Windows, pantallas virtuales nativas en Linux (Hyprland, Sway, GNOME y KDE Plasma 6) y un diminuto servicio local `SMAppService` LaunchDaemon / Windows Service para pantalla de bloqueo (Ctrl+Alt+Del), avisos UAC y aplicaciones elevadas como el Administrador de tareas.
- **Preparado para casos límite reales** - Portapapeles bidireccional y transferencia de archivos por arrastrar y soltar en streaming directo P2P sin servidores intermedios, mapeo preciso en entornos multimonitor y DPI mixto, soporte completo de IME CJK y atajos entre sistemas, respaldo automático por software H.264 en equipos antiguos o sin GPU, y control de congestión TWCC con reconexión automática en redes con pérdida de paquetes.

<br />

## CLI y agentes de IA

macOS, Windows y Linux incluyen una CLI `tailremote` con salida en texto plano para personas y agentes de IA (ver [SKILL.md](../../SKILL.md)):

```sh
tailremote start                                           # Inicia el host en segundo plano y muestra la URL (Linux: tailremote up)
tailremote status                                          # URL, pantallas, permisos, sesiones y nodos en línea
tailremote wake <peer|mac>                                 # Despierta un equipo en suspensión por LAN o relay Tailnet (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # Crea una pantalla virtual 2x HiDPI (macOS)
tailremote stop                                            # Detiene el host (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>Compilar desde el código fuente y desarrollo</b></summary>

<br />

```sh
# macOS (Swift 5.10+ / Xcode Command Line Tools)
./macos/install.sh
open ~/Applications/TailRemote.app

# Windows (CMake 3.24+ / Visual Studio 2022 Build Tools)
.\windows\build.ps1 -Architecture x64

# Linux (CMake + Ninja + Wayland + PipeWire + OpenSSL)
cmake -S linux -B linux/build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build linux/build
```

Consulta **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)** para notarización de Apple (`macos/release.sh`), benchmarks y pruebas E2E.

</details>

<br />

## Filosofía

Los problemas no confidenciales de este fork van a [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues). El trabajo en código sigue la autorización del usuario y las reglas del proyecto; la política clean-room del proyecto original no es una prohibición general para este fork. Envía detalles de seguridad solo por un contacto privado anunciado, según la [política de seguridad](../../SECURITY.md#reporting-a-vulnerability).

<br />

## Apoyar

Si TailRemote reemplazó una suscripción de escritorio remoto de pago o te ahorró problemas, puedes apoyar su desarrollo:

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
Licenciado bajo <a href="../../LICENSE">AGPL-3.0</a> · <a href="../../SECURITY.md">Seguridad</a> · <a href="../../THIRD_PARTY_LICENSES.md">Licencias de terceros</a> · No afiliado a Tailscale Inc.<br />
Creado por <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">Apoyar</a>
</sub>

</div>
