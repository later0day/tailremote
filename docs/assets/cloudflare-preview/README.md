# Cloudflare UI previews

These images show the Cloudflare tab and browser access-key form used by this fork.

The Mac images render the real AppKit card, controls, theme and translations offscreen with an example Mac and a placeholder Worker URL. They include the corrected IPv6-preference / IPv4-STUN-fallback help text. They are UI previews rather than screenshots of the user's running App or a live media session.

The browser images use the unmodified frontend with a localhost-only synthetic config and an unauthenticated response. Access-key fields are empty. No production endpoint, credential, Cookie, viewer login, peer connection, media or input is used.

Dark/light native previews and English, Simplified Chinese and Traditional Chinese variants are provided. The web UI itself uses its existing dark theme. See [provenance.json](provenance.json) for source notes, dimensions and SHA-256 hashes. Benchmark and native-stack drawings elsewhere in the README remain upstream reference material.

The shared [Cloudflare steps GIF](cloudflare-steps.gif) reuses the existing English native/browser images. Its three frames have English/Chinese captions and permanent Example/示例 markings: Mac Cloudflare tab → copy an example Worker URL → browser access-key form with a blank key. It illustrates UI steps; no clipboard, login, connection, media or input operation is performed. It is 900×768, loops every 9.6 seconds (2.6/3.2/3.8 seconds per frame), and uses optimized delta frames for a small GIF file. The same animation is linked visibly near the top of the English, Simplified Chinese and Traditional Chinese README.
