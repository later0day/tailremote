> **Fork communautaire de [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote), maintenu dans [later0day/tailremote](https://github.com/later0day/tailremote).** Compilez les sources de `main`. Aucun paquet admissible **2.5.3+** du fork n’est publié ; v2.5.2 est antérieur. Ne les remplacez pas par des paquets officiels ou un miroir R2. [Canal de mise à jour](../UPDATING-FORK.md).

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Hôtes de bureau à distance natifs pour macOS, Windows et Linux Wayland, pilotés depuis un navigateur.**

**[Référence du projet amont · Apps natives : iPad, Android, Desktop & Steam Deck (via Steam) · Rejoindre TestFlight →](https://tailremote.com/fr/apps)**

**[Référence du projet amont · Site web](https://tailremote.com/fr)** &nbsp;·&nbsp; **[Docs](https://tailremote.com/fr/docs)** &nbsp;·&nbsp; **[N°1 Benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Benchmark Mac](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Soutenir](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<a href="README.ja.md">日本語</a> ·
<a href="README.ko.md">한국어</a> ·
<a href="README.de.md">Deutsch</a> ·
<b>Français</b> ·
<a href="README.es.md">Español</a> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="Illustration d’interface avec URL fictives, sans médias en direct. Les trois onglets restent visibles ; chaque mode dure six secondes. Cloudflare est la vue initiale et à animation réduite, avec un Mac comme hôte." />
</picture>
<sub>Illustration d’interface avec URL fictives, sans médias en direct. Les trois onglets restent visibles ; chaque mode dure six secondes. Cloudflare est la vue initiale et à animation réduite, avec un Mac comme hôte.</sub>

</div>

<br />

TailRemote transmet image, son système et commandes ; presse-papiers, fichiers et écrans virtuels dépendent de la plateforme et du navigateur. Choisissez Tailscale, un LAN/VPN existant ou Cloudflare en option. L’hôte natif Cloudflare est réservé au Mac.

<br />

## Démarrage rapide

Compilez ce fork depuis ses sources ; le [guide pour agents](../../SKILL.md) appartient à ce dépôt, pas au site officiel. Les builds source utilisent leur identité de signature locale, sans hériter de celle de l’éditeur officiel.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Sur Mac Apple Silicon, Xcode/Swift, CMake et Ninja sont nécessaires. Ouvrez l’App compilée et accordez l’enregistrement écran/audio système et l’accessibilité à cette même App. Conservez l’identité de signature et les réglages lors du remplacement. [Guide de compilation](../DEVELOPMENT.md), [sources Windows](../../windows/README.md#command-line-build), [sources Linux](../../linux/README.md#build-from-source).

### Modes de connexion

| Mode | Hôte natif | Prérequis du navigateur |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | Accès autorisé au même tailnet |
| LAN / VPN | macOS / Windows / Linux Wayland | LAN de confiance ou VPN privé accessible |
| Cloudflare Direct | **Mac uniquement** | Page HTTPS du Worker et clé du viewer ; sans Tailscale |

1. **Tailscale :** reliez hôte et viewer au tailnet autorisé, activez les certificats HTTPS et ouvrez le lien HTTPS de l’App (port 7443 normalement).
2. **LAN / VPN :** choisissez ce mode dans l’App ou lancez `tailremote direct on`. HTTP sur le port 7444 exige le code/lien privé. Réservez-le à un LAN de confiance ou VPN chiffré, sans redirection publique ; HTTP peut limiter le presse-papiers du navigateur. `tailremote direct off` ferme l’écoute.
3. **Cloudflare :** préparez votre Worker avec le [guide de déploiement](../CLOUDFLARE-DEPLOYMENT.md). Sur Mac, utilisez `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev` ; fournissez le secret hôte uniquement par saisie masquée/stdin sécurisé. Gardez l’App ouverte, visitez le Worker dans le navigateur et saisissez la clé viewer distincte. Aucun secret dans les arguments, URL ou journaux.

Windows et Linux peuvent être des **viewers dans un navigateur** d’un Mac Cloudflare, mais pas des hôtes natifs Cloudflare. Worker et WSS sortant ne transportent qu’authentification, API limitée et SDP ; image/son/entrée utilisent UDP WebRTC direct. IPv6 reçoit une préférence bornée ; IPv4 STUN utilise le même socket média et la nomination finale est effectuée par le navigateur. UDP/NAT peut bloquer les deux voies. Aucun TURN, SFU ou relais média WebSocket. [Protocole et limites](../CLOUDFLARE-DIRECT.md).

Les comparaisons et performances ci-dessous sont des **références amont**, pas de nouvelles mesures ni une validation des plateformes de ce fork. [Index de validation et limites](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline).

<br />

## Comparatif

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="Comparaison des fonctionnalités de TailRemote avec TeamViewer, RustDesk, Parsec et Moonlight + Sunshine" />
</picture>
</div>

<details>
<summary>Afficher le tableau comparatif complet</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Visionneuse web (sans application)** | **Tout navigateur** | Payant / compte | Pro / aperçu | Chromium (hôtes Windows) | Non |
| **Taille de l’hôte** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 50–120 MB installés (téléchargeur de 3–5 MB) | 10–43 MB (Sunshine) |
| **Sans compte / sans restriction payante** | **Oui** (AGPL-3.0, P2P) | Payant / fenêtres publicitaires | **Oui** (Auto-hébergement) | Compte / Warp payant | **Oui** |
| **HEVC matériel à 120fps** | **Oui** | Non (60fps max.) | **Oui** | **Oui** | **Oui** |
| **Écran virtuel + adaptation** | **Oui** (macOS / Win / Linux) | Payant / limité | Windows uniquement | Windows (options payantes) | VDD externe |
| **Déverrouillage à distance (verrouillage / UAC)** | **Oui** | **Oui** | **Oui** | **Oui** | **Oui** |
| **Adapté aux agents** | **Oui** (CLI + `SKILL.md`) | Non | Non | Non | Non |
| **Hôte Linux** | **Oui** (Wayland · [matrice](../../linux/README.md)) | **Oui** | **Oui** | Client uniquement | **Oui** |
| **Streaming HDR10** | **Oui** (Windows) | Non | Non | Non | **Oui** |
| **Assistance ponctuelle (sans VPN)** | Non | **Oui** | **Oui** | Compte | Non |
| **Chroma 4:4:4** | Non (4:2:0) | Non | **Oui** | Payant (Warp) | **Oui** |
| **Manette** | Non | Non | Non | **Oui** | **Oui** |

</details>

<br />

## Sous le capot

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="Architecture P2P sans relais de TailRemote : tout navigateur se connecte directement à l'hôte macOS, Windows ou Linux en WebRTC DTLS/SRTP via Tailscale WireGuard ou LAN sans serveur cloud" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="Pile logicielle native sans framework de TailRemote : capture ScreenCaptureKit, DXGI et Wayland/PipeWire ; encodage matériel HEVC VideoToolbox, NVENC/AMF/QSV et VA-API ; et TailRTC maison sans Electron ni Qt" />
</picture>
</div>

<br />

- **Moteur WebRTC maison en C pur (`TailRTC`)** - Remplace le lourd `libwebrtc` de Google par une pile C11 compacte ([`tailrtc/`](../../tailrtc/README.md)) gérant l'encodage matériel HEVC/H.264 (`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), l'audio Opus (`AudioToolbox` Apple sur macOS, `TailOpus` intégré sur Windows et Linux), le contrôle de congestion et les canaux de données. Réduit le `.dmg` macOS signé à **`0,51 Mo`**.
- **Hôtes natifs sans framework** - Écrits directement sur les API système : AppKit pur et `Network.framework` sur macOS, Win32/Direct2D pur et Winsock2 sur Windows (programme d'installation de `0,53 Mo`), et sur Linux interface Hub native Wayland en C11 pur, audio PipeWire, capture et entrée Wayland/portail, presse-papiers, réveil d'écran automatique avec blocage de mise en veille et Wake-on-LAN ([linux/README.md](../../linux/README.md)). Sans WebView, FFmpeg ni DLL tierce.
- **Pensé pour le bureau et le tactile** - Ouvre une fenêtre d'application sans bordure sur macOS et Windows, ou l'interface Hub native Wayland sur Linux ; sur mobile et tablette, ajoute un curseur local fluide, des contrôles tactiles flottants avec glisser-déposer à une main, des touches modificatrices adaptées à l'OS (`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), les modes de flux **`Maxxing`** / **`Éco. données`** et le transfert de fichiers en 3 zones (**Téléchargements**, **Bureau**, **Presse-papiers**).
- **Écrans virtuels et déverrouillage à distance** - Écrans virtuels Retina HiDPI natifs sur Mac sans écran, pilote VDD open source en 1 clic avec vérification SHA-256 sur Windows, écrans virtuels natifs sur Linux (Hyprland, Sway, GNOME et KDE Plasma 6), et léger service local `SMAppService` LaunchDaemon / Windows Service pour l'écran de verrouillage (Ctrl+Alt+Del), les invites UAC et les applications élevées comme le Gestionnaire des tâches.
- **Conçu pour les cas limites réels** - Presse-papiers bidirectionnel et transfert de fichiers en glisser-déposer en streaming directement en P2P sans relais cloud, mappage précis multi-écrans et DPI mixte, prise en charge complète des IME CJK et des raccourcis multi-OS, bascule automatique en encodage logiciel H.264 sur hôtes anciens ou sans GPU, et contrôle de congestion TWCC avec reconnexion automatique sur Wi-Fi ou réseau mobile dégradé.

<br />

## CLI et agents IA

macOS, Windows et Linux embarquent une CLI `tailremote` à sortie texte brute pour humains et agents IA (voir [SKILL.md](../../SKILL.md)) :

```sh
tailremote start                                           # Démarrer l'hôte en silence et afficher l'URL (Linux : tailremote up)
tailremote status                                          # URL, écrans, permissions, sessions et pairs en ligne
tailremote wake <peer|mac>                                 # Réveiller un pair en veille via LAN ou relais Tailnet (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # Créer un écran virtuel 2x HiDPI (macOS)
tailremote stop                                            # Arrêter l'hôte (Linux : systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>Compiler depuis les sources et développement</b></summary>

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

Consultez **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)** pour la notarisation Apple (`macos/release.sh`), les benchmarks et les tests E2E.

</details>

<br />

## Philosophie

Les problèmes non confidentiels du fork vont dans [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues). Le travail source suit l’autorisation utilisateur et les règles du projet ; la politique clean-room amont n’est pas une interdiction générale pour ce fork. Pour la sécurité, utilisez seulement un contact privé annoncé selon la [politique de sécurité](../../SECURITY.md#reporting-a-vulnerability).

<br />

## Soutenir

Si TailRemote a remplacé un abonnement payant ou vous a fait gagner du temps, vous pouvez soutenir le développement :

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
Sous licence <a href="../../LICENSE">AGPL-3.0</a> · <a href="../../SECURITY.md">Sécurité</a> · <a href="../../THIRD_PARTY_LICENSES.md">Licences tierces</a> · Non affilié à Tailscale Inc.<br />
Créé par <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">Soutenir</a>
</sub>

</div>
