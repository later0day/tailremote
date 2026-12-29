> **Community-Fork von [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote), gepflegt unter [later0day/tailremote](https://github.com/later0day/tailremote).** Für diese Version den `main`-Quellcode bauen. Es sind noch keine geeigneten Fork-Pakete ab **2.5.3** veröffentlicht; v2.5.2 ist älter. Keine offiziellen Pakete oder R2-Mirrors als Ersatz verwenden. [Update-Kanal](../UPDATING-FORK.md).

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Native Remote-Desktop-Hosts für macOS, Windows und Linux Wayland — Steuerung im Browser.**

**[Upstream-Referenz · Native Apps: iPad, Android, Desktop & Steam Deck (über Steam) · TestFlight beitreten →](https://tailremote.com/de/apps)**

**[Upstream-Referenz · Website](https://tailremote.com/de)** &nbsp;·&nbsp; **[Docs](https://tailremote.com/de/docs)** &nbsp;·&nbsp; **[#1 Benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac-Benchmark](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Unterstützen](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<a href="README.ja.md">日本語</a> ·
<a href="README.ko.md">한국어</a> ·
<b>Deutsch</b> ·
<a href="README.fr.md">Français</a> ·
<a href="README.es.md">Español</a> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="UI-Beispiel mit Platzhalter-URLs, keine Live-Medien. Alle drei Tabs bleiben sichtbar; jeder Modus läuft sechs Sekunden. Cloudflare ist die Anfangs- und Reduced-Motion-Ansicht, mit einem Mac als Host." />
</picture>
<sub>UI-Beispiel mit Platzhalter-URLs, keine Live-Medien. Alle drei Tabs bleiben sichtbar; jeder Modus läuft sechs Sekunden. Cloudflare ist die Anfangs- und Reduced-Motion-Ansicht, mit einem Mac als Host.</sub>

</div>

<br />

TailRemote überträgt Bild, Systemton und Eingaben; Funktionen wie Zwischenablage, Dateien und virtuelle Displays hängen von Plattform und Browser ab. Tailscale, ein vorhandenes LAN/VPN und der optionale Cloudflare-Modus stehen nebeneinander. Cloudflare als nativer Host ist nur auf dem Mac verfügbar.

<br />

## Schnellstart

Diesen Fork aus dem Quellcode bauen; der vollständige [Agent-Leitfaden](../../SKILL.md) gehört zu diesem Repository, nicht zur offiziellen Website. Quellcode-Builds nutzen ihre lokale Signaturidentität und erben keine offizielle Publisher-Identität.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Auf Apple-Silicon-Macs werden Xcode/Swift, CMake und Ninja benötigt. Danach die gebaute App öffnen und Bildschirm-/Systemaudioaufnahme sowie Bedienungshilfen für genau diese App erlauben. Bestehende Signaturidentität und Einstellungen bei einem Austausch erhalten. [Build-Anleitung](../DEVELOPMENT.md), [Windows-Quellcode](../../windows/README.md#command-line-build), [Linux-Quellcode](../../linux/README.md#build-from-source).

### Verbindungswege

| Modus | Nativer Host | Browser-Voraussetzung |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | Berechtigter Zugang zum selben Tailnet |
| LAN / VPN | macOS / Windows / Linux Wayland | Erreichbares vertrauenswürdiges LAN oder privates VPN |
| Cloudflare Direct | **Nur Mac** | Worker-HTTPS-Seite und Viewer-Schlüssel; kein Tailscale nötig |

1. **Tailscale:** Host und Viewer ins berechtigte Tailnet aufnehmen, HTTPS-Zertifikate aktivieren und den HTTPS-Link der App öffnen (normalerweise Port 7443).
2. **LAN / VPN:** Den Modus in der App wählen oder `tailremote direct on` ausführen. HTTP-Port 7444 erfordert den privaten Zugangscode/Link. Nur in vertrauenswürdigem LAN oder verschlüsseltem VPN nutzen, nicht öffentlich weiterleiten; HTTP kann Browser-Zwischenablagefunktionen einschränken. `tailremote direct off` beendet den Listener.
3. **Cloudflare:** Den eigenen Worker gemäß [Bereitstellungsanleitung](../CLOUDFLARE-DEPLOYMENT.md) einrichten. Auf dem Mac `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev` verwenden; Host-Geheimnis nur verdeckt/über sicheren stdin eingeben. App weiterlaufen lassen, Worker-Seite im Browser öffnen und den separaten Viewer-Schlüssel dort eingeben. Geheimnisse nie in Argumente, URLs oder Logs schreiben.

Windows und Linux können **Browser-Viewer** eines Cloudflare-Macs sein, bieten aber keinen nativen Cloudflare-Host. Worker und Mac-WSS dienen nur Authentifizierung, begrenzter API und SDP; Bild/Ton/Eingaben laufen direkt über UDP WebRTC. IPv6 erhält eine begrenzte Präferenz, IPv4-STUN-Kandidaten stammen aus demselben Medien-Socket; der Browser nominiert das Paar. UDP/NAT kann beide Wege blockieren. Kein TURN, SFU oder Medien-WebSocket-Relay. [Protokoll und Grenzen](../CLOUDFLARE-DIRECT.md).

Die folgenden Vergleichs- und Performance-Angaben sind **Upstream-Referenzen**, keine neuen Messungen oder Plattform-Abnahme dieses Forks. Für dessen geprüfte Grenzen siehe [Validierungsindex](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline).

<br />

## Vergleich

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="Funktionsvergleich von TailRemote mit TeamViewer, RustDesk, Parsec und Moonlight + Sunshine" />
</picture>
</div>

<details>
<summary>Vollständige Vergleichstabelle anzeigen</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Browser-Viewer (keine Viewer-App)** | **Jeder Browser** | Kostenpflichtig / Konto | Pro / Vorschau | Chromium (Windows-Hosts) | Nein |
| **Host-Größe** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 50–120 MB installiert (3–5 MB Downloader) | 10–43 MB (Sunshine) |
| **Kein Konto / keine Paywall** | **Ja** (AGPL-3.0, P2P) | Kostenpflichtig / Popups | **Ja** (Self-Host) | Konto / Warp kostenpflichtig | **Ja** |
| **120fps Hardware-HEVC** | **Ja** | Nein (max. 60fps) | **Ja** | **Ja** | **Ja** |
| **Virtueller Bildschirm + Anpassung** | **Ja** (macOS / Win / Linux) | Kostenpflichtig / begrenzt | Nur Windows | Windows (Extras kostenpflichtig) | Externes VDD |
| **Fernentsperrung (Sperre / UAC)** | **Ja** | **Ja** | **Ja** | **Ja** | **Ja** |
| **Agent-freundlich** | **Ja** (CLI + `SKILL.md`) | Nein | Nein | Nein | Nein |
| **Linux-Host** | **Ja** (Wayland · [Matrix](../../linux/README.md)) | **Ja** | **Ja** | Nur Client | **Ja** |
| **HDR10-Streaming** | **Ja** (Windows) | Nein | Nein | Nein | **Ja** |
| **Spontaner Support (ohne VPN)** | Nein | **Ja** | **Ja** | Konto | Nein |
| **4:4:4-Chroma** | Nein (4:2:0) | Nein | **Ja** | Kostenpflichtig (Warp) | **Ja** |
| **Gamepad** | Nein | Nein | Nein | **Ja** | **Ja** |

</details>

<br />

## Unter der Haube

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="TailRemote Zero-Relay-P2P-Architektur: Jeder Browser verbindet sich direkt per WebRTC DTLS/SRTP über Tailscale WireGuard oder LAN mit dem macOS-, Windows- oder Linux-Host ohne Cloud-Server" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="TailRemote nativer Stack ohne Framework: ScreenCaptureKit, DXGI und Wayland/PipeWire, VideoToolbox, NVENC/AMF/QSV und VA-API Hardware-HEVC sowie eigenes TailRTC ohne Electron oder Qt" />
</picture>
</div>

<br />

- **Eigene reine C-WebRTC-Engine (`TailRTC`)** - Ersetzt Googles mehrere MB großes `libwebrtc` durch einen schlanken C11-Stack ([`tailrtc/`](../../tailrtc/README.md)) mit Hardware-HEVC/H.264-Video (`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), Opus-Audio (Apple `AudioToolbox` auf macOS, integriertes `TailOpus` auf Windows & Linux), Überlastkontrolle und Datenkanälen. Verkleinert die signierte macOS `.dmg` auf **`0,51 MB`**.
- **Native Hosts ohne Frameworks** - Direkt gegen OS-APIs geschrieben: reines AppKit + `Network.framework` auf macOS, reines Win32/Direct2D + Winsock2 auf Windows (`0,53 MB` Installer) sowie eine native C11-Wayland-Hub-UI, PipeWire-Audio, Wayland-/Portal-Capture & -Eingabe, Zwischenablage, automatisches Display-Aufwecken & Ruhezustandssperre und Wake-on-LAN unter Linux ([linux/README.md](../../linux/README.md)). Kein WebView, kein FFmpeg, keine externen DLLs.
- **Für Desktop und Touch gebaut** - Öffnet auf macOS und Windows rahmenlose Desktop-Fenster bzw. unter Linux die native Wayland-Hub-UI; auf Smartphones und Tablets bietet TailRemote einen flüssigen lokalen Cursor, schwebende Touch-Steuerung mit einhändigem Halten-und-Ziehen, OS-abhängige Modifikatortasten (`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), die Stream-Modi **`Maxxing`** / **`Datensparmodus`** sowie 3-Zonen-Drag-and-Drop (**Downloads**, **Desktop**, **Zwischenablage**).
- **Virtuelle Bildschirme & Fernentsperrung** - Native HiDPI-Retina-Bildschirme auf Headless-Macs, 1-Klick-Installation des Open-Source-VDD auf Windows mit SHA-256-Prüfung, native virtuelle Bildschirme unter Linux (Hyprland, Sway, GNOME und KDE Plasma 6) sowie ein winziger lokaler `SMAppService`-LaunchDaemon / Windows-Dienst für Sperrbildschirm (Ctrl+Alt+Del), UAC-Abfragen und Programme mit Administratorrechten wie den Task-Manager.
- **Für reale Grenzfälle gebaut** - Bidirektionale Zwischenablage und Streaming-Drag-and-Drop-Dateiübertragung direkt per P2P ohne Cloud-Relay, präzise Koordinatenabbildung bei gemischtem DPI und Multi-Monitor-Setups, vollständige CJK-IME- und plattformübergreifende Tastenbelegung, automatischer Software-H.264-Fallback auf älteren oder GPU-losen Hosts sowie TWCC-Staukontrolle mit automatischer Wiederverbindung bei Paketverlust.

<br />

## CLI & KI-Agenten

macOS, Windows und Linux liefern eine `tailremote`-CLI mit klarer Klartext-Ausgabe für Menschen und KI-Agenten mit (Details in [SKILL.md](../../SKILL.md)):

```sh
tailremote start                                           # Host lautlos starten & URL ausgeben (Linux: tailremote up)
tailremote status                                          # URL, Displays, Berechtigungen, Sitzungen & Peers
tailremote wake <peer|mac>                                 # Schlafenden Peer per LAN oder Tailnet-Relay wecken (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # 2x HiDPI virtuelles Display anlegen (macOS)
tailremote stop                                            # Host stoppen (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>Aus dem Quellcode bauen &amp; Entwicklung</b></summary>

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

Anleitungen für Apple-Notarisierung (`macos/release.sh`), Benchmarks und E2E-Tests findest du in **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)**.

</details>

<br />

## Philosophie

Nicht vertrauliche Probleme dieses Forks gehören in [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues). Quellcodearbeit folgt dem Nutzerauftrag und den Projektregeln; die Clean-Room-Beitragsregeln des Upstreams gelten nicht pauschal für diesen Fork. Sicherheitsdetails nur über einen angekündigten privaten Kontakt gemäß [Sicherheitsrichtlinie](../../SECURITY.md#reporting-a-vulnerability) senden.

<br />

## Unterstützen

Wenn TailRemote dir ein kostenpflichtiges Remote-Desktop-Abo erspart hat, unterstütze gerne die Weiterentwicklung:

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
Lizenziert unter <a href="../../LICENSE">AGPL-3.0</a> · <a href="../../SECURITY.md">Sicherheit</a> · <a href="../../THIRD_PARTY_LICENSES.md">Drittanbieter-Lizenzen</a> · Keine Verbindung zu Tailscale Inc.<br />
Entwickelt von <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">Unterstützen</a>
</sub>

</div>
