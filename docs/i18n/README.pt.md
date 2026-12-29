> **Fork comunitário de [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote), mantido em [later0day/tailremote](https://github.com/later0day/tailremote).** Compile o código de `main`. Ainda não foram publicados pacotes elegíveis **2.5.3+** deste fork; v2.5.2 é anterior. Não substitua por pacotes oficiais ou espelhos R2. [Canal de atualização](../UPDATING-FORK.md).

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**Hosts nativos de desktop remoto para macOS, Windows e Linux Wayland, controlados pelo navegador.**

**[Referência do projeto original · Apps nativos: iPad, Android, Desktop e Steam Deck (via Steam) · Entrar no TestFlight →](https://tailremote.com/pt/apps)**

**[Referência do projeto original · Site](https://tailremote.com/pt)** &nbsp;·&nbsp; **[Docs](https://tailremote.com/pt/docs)** &nbsp;·&nbsp; **[1º Benchmark](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Benchmark Mac](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[Apoiar](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<a href="README.ja.md">日本語</a> ·
<a href="README.ko.md">한국어</a> ·
<a href="README.de.md">Deutsch</a> ·
<a href="README.fr.md">Français</a> ·
<a href="README.es.md">Español</a> ·
<b>Português</b>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="Exemplo de interface com URLs fictícias, sem mídia ao vivo. As três abas permanecem visíveis e cada modo dura seis segundos. Cloudflare é a visualização inicial e com movimento reduzido, com um Mac como host." />
</picture>
<sub>Exemplo de interface com URLs fictícias, sem mídia ao vivo. As três abas permanecem visíveis e cada modo dura seis segundos. Cloudflare é a visualização inicial e com movimento reduzido, com um Mac como host.</sub>

</div>

<br />

TailRemote transmite imagem, áudio do sistema e controles; área de transferência, arquivos e telas virtuais dependem da plataforma e do navegador. Escolha Tailscale, uma LAN/VPN existente ou Cloudflare opcional. O host nativo Cloudflare é exclusivo do Mac.

<br />

## Início rápido

Compile este fork a partir do código-fonte; o [guia para agentes](../../SKILL.md) pertence a este repositório, não ao site oficial. Builds fonte usam sua própria identidade de assinatura local, sem herdar a do editor oficial.

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

No Mac Apple Silicon são necessários Xcode/Swift, CMake e Ninja. Abra o App compilado e conceda gravação de tela/áudio do sistema e acessibilidade ao mesmo App. Preserve a identidade de assinatura e os ajustes ao substituí-lo. [Guia de compilação](../DEVELOPMENT.md), [fonte Windows](../../windows/README.md#command-line-build), [fonte Linux](../../linux/README.md#build-from-source).

### Modos de conexão

| Modo | Host nativo | Requisito do navegador |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | Acesso autorizado à mesma tailnet |
| LAN / VPN | macOS / Windows / Linux Wayland | LAN confiável ou VPN privada acessível |
| Cloudflare Direct | **Somente Mac** | Página HTTPS do Worker e chave do viewer, sem Tailscale |

1. **Tailscale:** conecte host e viewer à tailnet autorizada, ative certificados HTTPS e abra o link HTTPS do App (normalmente porta7443).
2. **LAN / VPN:** escolha o modo no App ou execute `tailremote direct on`. HTTP na porta7444 exige o código/link privado. Use apenas LAN confiável ou VPN criptografada, sem encaminhamento público; HTTP pode limitar a área de transferência do navegador. `tailremote direct off` encerra o listener.
3. **Cloudflare:** prepare seu Worker com o [guia de implantação](../CLOUDFLARE-DEPLOYMENT.md). No Mac use `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev`; forneça o segredo host somente por entrada oculta/stdin seguro. Mantenha o App aberto, visite o Worker no navegador e insira a chave separada do viewer. Nunca coloque segredos em argumentos, URLs ou logs.

Windows e Linux podem ser **viewers no navegador** de um Mac Cloudflare, mas não hosts nativos Cloudflare. Worker e WSS de saída do Mac só tratam autenticação, API limitada e SDP; vídeo/áudio/entrada usam UDP WebRTC direto. IPv6 recebe preferência limitada e IPv4 STUN usa o mesmo socket de mídia; o navegador nomeia o par. NAT/UDP pode impedir ambas as rotas. Sem TURN, SFU ou relay de mídia WebSocket. [Protocolo e limites](../CLOUDFLARE-DIRECT.md).

As comparações e os números de desempenho abaixo são **referências do projeto original**, não novas medições nem aceitação de plataformas deste fork. [Índice de validação e limites](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline).

<br />

## Comparação

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="Comparação de recursos do TailRemote com TeamViewer, RustDesk, Parsec e Moonlight + Sunshine" />
</picture>
</div>

<details>
<summary>Ver a tabela comparativa completa</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Visualizador web (sem aplicativo)** | **Qualquer navegador** | Pago / conta | Pro / prévia | Chromium (hosts Windows) | Não |
| **Tamanho do host** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | 50–120 MB instalado (baixador de 3–5 MB) | 10–43 MB (Sunshine) |
| **Sem conta / sem barreira de pagamento** | **Sim** (AGPL-3.0, P2P) | Pago / pop-ups | **Sim** (Hospedagem própria) | Conta / Warp pago | **Sim** |
| **HEVC por hardware a 120fps** | **Sim** | Não (Máx. 60fps) | **Sim** | **Sim** | **Sim** |
| **Tela virtual + ajuste** | **Sim** (macOS / Win / Linux) | Pago / limitado | Somente Windows | Windows (extras pagos) | VDD externo |
| **Desbloqueio remoto (bloqueio / UAC)** | **Sim** | **Sim** | **Sim** | **Sim** | **Sim** |
| **Pronto para agentes** | **Sim** (CLI + `SKILL.md`) | Não | Não | Não | Não |
| **Host Linux** | **Sim** (Wayland · [matriz](../../linux/README.md)) | **Sim** | **Sim** | Somente cliente | **Sim** |
| **Streaming HDR10** | **Sim** (Windows) | Não | Não | Não | **Sim** |
| **Suporte pontual (sem VPN)** | Não | **Sim** | **Sim** | Conta | Não |
| **Croma 4:4:4** | Não (4:2:0) | Não | **Sim** | Pago (Warp) | **Sim** |
| **Controle** | Não | Não | Não | **Sim** | **Sim** |

</details>

<br />

## Por baixo dos panos

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="Arquitetura P2P sem relay do TailRemote: qualquer navegador conecta-se diretamente ao host macOS, Windows ou Linux via WebRTC DTLS/SRTP sobre Tailscale WireGuard ou LAN sem servidor na nuvem" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="Stack nativo sem frameworks do TailRemote: captura via ScreenCaptureKit, DXGI e Wayland/PipeWire; codificação HEVC por hardware com VideoToolbox, NVENC/AMF/QSV e VA-API; e TailRTC próprio sem Electron ou Qt" />
</picture>
</div>

<br />

- **Motor WebRTC próprio em C puro (`TailRTC`)** - Substitui o pesado `libwebrtc` do Google por uma stack C11 enxuta ([`tailrtc/`](../../tailrtc/README.md)) com vídeo HEVC/H.264 por hardware (`VideoToolbox`, NVENC, AMF, QuickSync, VA-API), áudio Opus (`AudioToolbox` da Apple no macOS, `TailOpus` integrado no Windows e Linux), controle de congestionamento e canais de dados. Reduz o `.dmg` assinado do macOS para **`0,51 MB`**.
- **Hosts nativos sem frameworks** - Escritos diretamente sobre APIs do sistema: AppKit puro e `Network.framework` no macOS, Win32/Direct2D puro e Winsock2 no Windows (instalador de `0,53 MB`), e no Linux interface Hub nativa em Wayland em C11 puro, áudio PipeWire, captura e entrada Wayland/portal, área de transferência, despertar automático de tela com inibição de suspensão e Wake-on-LAN ([linux/README.md](../../linux/README.md)). Sem WebView, FFmpeg nem DLLs externas.
- **Feito para desktop e toque** - Abre janelas independentes sem bordas no macOS e Windows, ou a interface Hub nativa do Wayland no Linux; em celulares e tablets oferece cursor local fluido, controles táteis flutuantes com arraste com uma mão, modificadores por sistema (`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`), modos de transmissão **`Maxxing`** / **`Economia de dados`** e arrastar e soltar em 3 zonas (**Downloads**, **Área de Trabalho**, **Área de Transferência**).
- **Telas virtuais e desbloqueio remoto** - Telas virtuais Retina HiDPI nativas em Macs headless, driver VDD open source em 1 clique com verificação SHA-256 no Windows, telas virtuais nativas no Linux (Hyprland, Sway, GNOME e KDE Plasma 6) e um serviço local minúsculo `SMAppService` LaunchDaemon / Windows Service para tela de bloqueio (Ctrl+Alt+Del), prompts UAC e aplicativos elevados como o Gerenciador de Tarefas.
- **Feito para casos de borda reais** - Área de transferência bidirecional e transferência de arquivos por arrastar e soltar em streaming direto P2P sem relay na nuvem, mapeamento preciso em múltiplos monitores com DPI misto, suporte completo a IME CJK e atalhos entre sistemas, fallback automático em software H.264 em hosts antigos ou sem GPU, e controle de congestionamento TWCC com reconexão automática em redes Wi-Fi ou móveis com perda de pacotes.

<br />

## CLI e agentes de IA

macOS, Windows e Linux incluem a CLI `tailremote` com saída em texto simples para pessoas e agentes de IA (veja [SKILL.md](../../SKILL.md)):

```sh
tailremote start                                           # Inicia o host em silêncio e imprime a URL (Linux: tailremote up)
tailremote status                                          # URL, telas, permissões, sessões e dispositivos online
tailremote wake <peer|mac>                                 # Acorda um dispositivo suspenso via LAN ou relay da tailnet (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # Cria tela virtual 2x HiDPI (macOS)
tailremote stop                                            # Para o host (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>Compilar do código-fonte e desenvolvimento</b></summary>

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

Veja **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)** para notarização Apple (`macos/release.sh`), benchmarks e testes E2E.

</details>

<br />

## Filosofia

Problemas não confidenciais deste fork devem ir para [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues). O trabalho no código segue a autorização do usuário e as regras do projeto; a política clean-room original não proíbe de forma geral o trabalho autorizado neste fork. Envie detalhes de segurança apenas por um contato privado anunciado, conforme a [política de segurança](../../SECURITY.md#reporting-a-vulnerability).

<br />

## Apoiar

Se o TailRemote substituiu uma assinatura paga de acesso remoto ou facilitou seu dia, considere apoiar o desenvolvimento contínuo:

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
Licenciado sob <a href="../../LICENSE">AGPL-3.0</a> · <a href="../../SECURITY.md">Segurança</a> · <a href="../../THIRD_PARTY_LICENSES.md">Licenças de terceiros</a> · Sem afiliação com a Tailscale Inc.<br />
Criado por <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">Apoiar</a>
</sub>

</div>
