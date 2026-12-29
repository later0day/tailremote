> **[LewisOrton/tailremote](https://github.com/LewisOrton/tailremote) のコミュニティ fork、[later0day/tailremote](https://github.com/later0day/tailremote) です。** 現在は `main` のソースからビルドしてください。適格な **2.5.3+** fork パッケージは未公開で、v2.5.2 は旧版です。公式パッケージや R2 ミラーで代用しないでください。[更新チャネル](../UPDATING-FORK.md)。

<div align="center">

<br />

<img src="../assets/logo.png" width="88" height="88" alt="TailRemote" />

# TailRemote

**macOS・Windows・Linux Wayland のネイティブホストを、ブラウザから操作するリモートデスクトップ。**

**[上流プロジェクト参考 · ネイティブアプリ：iPad・Android・デスクトップ & Steam Deck（Steam 経由） · TestFlight 参加 →](https://tailremote.com/ja/apps)**

**[上流プロジェクト参考 · 公式サイト](https://tailremote.com/ja)** &nbsp;·&nbsp; **[ドキュメント](https://tailremote.com/ja/docs)** &nbsp;·&nbsp; **[ベンチマーク1位](https://tailremote.com/blog/fastest-remote-desktop-benchmark)** &nbsp;·&nbsp; **[Mac ベンチマーク](https://tailremote.com/blog/best-remote-desktop-for-mac-benchmark)** &nbsp;·&nbsp; **[サポート](https://buymeacoffee.com/lewisorton)**

<sub>
<a href="../../README.md">English</a> ·
<a href="README.zh-CN.md">简体中文</a> ·
<a href="README.zh-TW.md">繁體中文</a> ·
<b>日本語</b> ·
<a href="README.ko.md">한국어</a> ·
<a href="README.de.md">Deutsch</a> ·
<a href="README.fr.md">Français</a> ·
<a href="README.es.md">Español</a> ·
<a href="README.pt.md">Português</a>
</sub>

<br /><br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/hero-modes-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/hero-modes-light.svg" />
  <img src="../assets/hero-modes-dark.svg" width="900" alt="仮の URL を使った UI 例で、実際の受信映像ではありません。3つのタブは常時表示され、各モードは6秒間です。初期表示と動きを減らす設定では Cloudflare を表示し、ホストは Mac です。" />
</picture>
<sub>仮の URL を使った UI 例で、実際の受信映像ではありません。3つのタブは常時表示され、各モードは6秒間です。初期表示と動きを減らす設定では Cloudflare を表示し、ホストは Mac です。</sub>

</div>

<br />

映像、システム音声、キーボード・マウス操作に対応します。クリップボード、ファイル転送、仮想画面などの機能は OS とブラウザに依存します。Tailscale、既存 LAN/VPN、任意の Cloudflare モードから選択できます。Cloudflare のネイティブホストは Mac のみです。

<br />

## クイックスタート

この fork のソースをビルドしてください。[Agent ガイド](../../SKILL.md) は本リポジトリのものを使い、公式サイトの手順と混同しないでください。ソースビルドは自身のローカル署名を使用し、上流公式の発行元身分を引き継ぎません。

```sh
git clone --branch main --single-branch https://github.com/later0day/tailremote.git
cd tailremote
# macOS Apple Silicon
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh --release
```

Apple Silicon Mac では Xcode/Swift、CMake、Ninja が必要です。ビルドした同じ App に画面・システム音声収録とアクセシビリティを許可します。置き換え時は既存の署名と設定を保持してください。[ビルドガイド](../DEVELOPMENT.md)、[Windows ソース](../../windows/README.md#command-line-build)、[Linux ソース](../../linux/README.md#build-from-source)。

### 接続方式

| モード | ネイティブホスト | ブラウザ側の条件 |
|---|---|---|
| Tailscale | macOS / Windows / Linux Wayland | 同じ tailnet への許可されたアクセス |
| LAN / VPN | macOS / Windows / Linux Wayland | 信頼できる LAN または既存の暗号化 VPN |
| Cloudflare Direct | **Mac のみ** | Worker の HTTPS ページと viewer キー。Tailscale 不要 |

1. **Tailscale:** ホストと閲覧端末を許可された tailnet に参加させ、HTTPS 証明書を有効にして App の HTTPS リンクを開きます（通常ポート7443）。
2. **LAN / VPN:** App で選択するか `tailremote direct on` を実行します。HTTP の既定ポート7444には非公開のコード／リンクが必要です。信頼できる LAN または暗号化 VPN に限定し、公開ポート転送はしません。HTTP ではブラウザのクリップボード機能が制限される場合があります。`tailremote direct off` で停止します。
3. **Cloudflare:** [デプロイ手順](../CLOUDFLARE-DEPLOYMENT.md)で自身の Worker を準備します。Mac で `tailremote cloudflare on --worker https://your-worker.your-subdomain.workers.dev` を実行し、host secret は非表示入力または安全な stdin だけで渡します。App を起動したまま Worker をブラウザで開き、別の viewer キーを入力します。秘密を引数・URL・ログへ入れません。

Windows と Linux は Cloudflare Mac の**ブラウザ閲覧端末**になれますが、ネイティブ Cloudflare ホストは実装していません。Worker と Mac の外向き WSS は認証・限定 API・SDP のみで、映像・音声・入力は UDP WebRTC の直接通信です。IPv6 を有界に優先し、IPv4 STUN は同じメディア UDP socket を使用します。最終 nomination はブラウザが行い、NAT／UDP 制限で両経路とも失敗し得ます。TURN・SFU・メディア WebSocket 中継はありません。[契約と制限](../CLOUDFLARE-DIRECT.md)。

以下の比較・性能値は**上流の参考資料**であり、この fork の新測定や全プラットフォーム合格を示しません。[検証索引と未確認範囲](../CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline)。

<br />

## 比較

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/compare-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/compare-light.svg" />
  <img src="../assets/compare-dark.svg" width="800" alt="TailRemote と TeamViewer、RustDesk、Parsec、Moonlight + Sunshine の機能比較" />
</picture>
</div>

<details>
<summary>完全なテキスト比較表を表示</summary>

| | **TailRemote** | TeamViewer | RustDesk | Parsec | Moonlight + Sunshine |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **ブラウザー操作（アプリ不要）** | **すべてのブラウザー** | 有料 / アカウント | Pro / プレビュー | Chromium（Windows ホスト） | 非対応 |
| **ホストサイズ** | **~0.5 MB** (macOS / Win / Linux) | 65–200 MB | 26–89 MB | インストール後 50–120 MB（ダウンローダー 3–5 MB） | 10–43 MB (Sunshine) |
| **アカウント不要 / 課金制限なし** | **対応** (AGPL-3.0, P2P) | 有料 / ポップアップ | **対応** (セルフホスト) | アカウント / Warp は有料 | **対応** |
| **120fps ハードウェア HEVC** | **対応** | 非対応 (最大 60fps) | **対応** | **対応** | **対応** |
| **仮想ディスプレイ + 解像度の一致** | **対応** (macOS / Win / Linux) | 有料 / 制限あり | Windows のみ | Windows（追加機能は有料） | 外部 VDD |
| **リモート解除（ロック / UAC）** | **対応** | **対応** | **対応** | **対応** | **対応** |
| **エージェント対応** | **対応** (CLI + `SKILL.md`) | 非対応 | 非対応 | 非対応 | 非対応 |
| **Linux ホスト** | **対応** (Wayland · [対応表](../../linux/README.md)) | **対応** | **対応** | クライアントのみ | **対応** |
| **HDR10 ストリーミング** | **対応** (Windows) | 非対応 | 非対応 | 非対応 | **対応** |
| **臨時リモートサポート（VPN 不要）** | 非対応 | **対応** | **対応** | アカウント | 非対応 |
| **4:4:4 クロマ** | 非対応 (4:2:0) | 非対応 | **対応** | 有料（Warp） | **対応** |
| **ゲームパッド** | 非対応 | 非対応 | 非対応 | **対応** | **対応** |

</details>

<br />

## 技術アーキテクチャ

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/arch-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/arch-light.svg" />
  <img src="../assets/arch-dark.svg" width="900" alt="TailRemote ゼロリレー P2P アーキテクチャ：任意のブラウザから Tailscale WireGuard または LAN 経由で macOS・Windows・Linux ホストへ WebRTC DTLS/SRTP で直接接続" />
</picture>
<br /><br />
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../assets/stack-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="../assets/stack-light.svg" />
  <img src="../assets/stack-dark.svg" width="900" alt="TailRemote ゼロフレームワーク・ネイティブ構成：ScreenCaptureKit・DXGI・Wayland/PipeWire キャプチャ、VideoToolbox・NVENC/AMF/QSV・VA-API ハードウェア HEVC、独自 TailRTC を採用（Electron / Qt 不使用）" />
</picture>
</div>

<br />

- **C 言語製の独自 WebRTC エンジン（`TailRTC`）** - 巨大な Google `libwebrtc` を小型の C11 スタック（[`tailrtc/`](../../tailrtc/README.md)）で置き換え、ハードウェア HEVC/H.264（`VideoToolbox`、NVENC、AMF、QuickSync、VA-API）、Opus 音声（macOS は Apple `AudioToolbox`、Windows・Linux は内蔵 `TailOpus`）、輻輳制御、データチャネルをサポート。署名済み macOS `.dmg` を **`0.51 MB`** に抑えます。
- **フレームワーク非依存のネイティブホスト** - OS API に直接記述：macOS は AppKit + `Network.framework` のみ、Windows は Win32/Direct2D + Winsock2 のみ（`0.53 MB` インストーラ）、Linux は C11 製のネイティブ Wayland Hub UI、PipeWire 音声、Wayland/ポータルによるキャプチャ＆入力、クリップボード、自動ディスプレイ復帰＆スリープ抑止、Wake-on-LAN を実装（[linux/README.md](../../linux/README.md)）。WebView・FFmpeg・外部 DLL は一切不要です。
- **デスクトップとタッチの両方に最適化** - macOS・Windows ではフレームレスな独立アプリウィンドウ、Linux ではネイティブ Wayland Hub UI で動作。スマートフォン・タブレットでは滑らかなローカルカーソル、片手で長押し＆スライドしてドラッグできるフローティング操作、OS 連動修飾キー（`⌘ ⌃ ⌥ ⇧` / `Ctrl Win Alt`）、**`Maxxing`** / **`Data Saver`** ストリームモード、3 ゾーンのドラッグ＆ドロップ転送（**ダウンロード**、**デスクトップ**、**クリップボード**）を提供します。
- **仮想ディスプレイとリモートロック解除** - ヘッドレス Mac でネイティブ HiDPI Retina 仮想ディスプレイを生成し、Windows では SHA-256 検証付きでオープンソース VDD を 1 クリック導入、Linux ではネイティブ仮想ディスプレイ（Hyprland、Sway、GNOME、KDE Plasma 6）に対応。ロック画面（Ctrl+Alt+Del）・UAC プロンプト・タスクマネージャーなどの管理者権限アプリの操作はローカル専用の極小 `SMAppService` LaunchDaemon / Windows サービスで安全に処理します。
- **実運用のエッジケースに対応** - クラウド中継なしの P2P 双方向クリップボードおよびストリーミングドラッグ＆ドロップ転送、混在 DPI・マルチモニター座標マッピング、日本語・中国語・韓国語 IME とクロス OS キーマップ対応、旧型・GPU なし環境での自動ソフトウェア H.264 フォールバック、高パケットロスな Wi-Fi / モバイル回線での TWCC 輻輳制御と自動再接続を備えます。

<br />

## CLI と AI Agent 自動化

macOS・Windows・Linux のすべてで、人間にも AI エージェントにも読みやすいプレーンテキスト出力の `tailremote` CLI を同梱しています（詳細は [SKILL.md](../../SKILL.md)）：

```sh
tailremote start                                           # ホストをサイレント起動して URL を表示 (Linux: tailremote up)
tailremote status                                          # URL・ディスプレイ・権限・セッション・ピア一覧を表示
tailremote wake <peer|mac>                                 # LAN または Tailnet リレー経由でスリープ中のピアを起動 (macOS / Windows)
tailremote display add --width 1920 --height 1080 --hidpi  # 2x HiDPI 仮想ディスプレイを作成 (macOS)
tailremote stop                                            # ホストを停止 (Linux: systemctl --user stop tailremote-host.service)
```

<details>
<summary><b>ソースからのビルドと開発</b></summary>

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

Apple 公証（`macos/release.sh`）、ベンチマーク、E2E テスト手順は **[docs/DEVELOPMENT.md](../DEVELOPMENT.md)** を参照してください。

</details>

<br />

## 設計思想

この fork の機密でない問題は [later0day/tailremote Issues](https://github.com/later0day/tailremote/issues) に報告してください。ソース作業はユーザーの許可とプロジェクト規則に従います。上流の clean-room 方針が本 fork の許可済み作業を一律禁止するわけではありません。脆弱性は[安全方針](../../SECURITY.md#reporting-a-vulnerability)に従い、公表された非公開連絡先を使ってください。

<br />

## サポート

TailRemote が有料リモートデスクトップの代わりになったり日々の作業に役立ったら、今後の開発を応援していただけると嬉しいです：

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20TailRemote-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=000000)](https://buymeacoffee.com/lewisorton)

---

<div align="center">

<sub>
<a href="../../LICENSE">AGPL-3.0</a> ライセンス · <a href="../../SECURITY.md">セキュリティ</a> · <a href="../../THIRD_PARTY_LICENSES.md">サードパーティライセンス</a> · Tailscale Inc. とは提携していません<br />
Built by <a href="https://lewiso.com/about">Lewis Orton</a> · <a href="https://buymeacoffee.com/lewisorton">サポート</a>
</sub>

</div>
