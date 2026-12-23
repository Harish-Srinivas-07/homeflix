<div align="center">
  <img src="docs/homeflix.png" alt="HomeFlix Logo" width="96" />
  <h1>HomeFlix</h1>
  <p><strong>Self-hosted personal streaming for Android TV &amp; Android phones</strong><br />Flutter · <code>media_kit</code> (<code>libmpv</code>) · Cloudflare Workers (R2 · D1 · KV)</p>
  <p>
    <a href="https://github.com/Harish-Srinivas-07/homeflix/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/Harish-Srinivas-07/homeflix?color=E50914&style=flat-square" /></a>
    <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50+-02569B?style=flat-square&logo=flutter&logoColor=white" />
    <img alt="Cloudflare" src="https://img.shields.io/badge/Cloudflare-Workers%20%2B%20R2-F38020?style=flat-square&logo=cloudflare&logoColor=white" />
    <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square" /></a>
  </p>
  <p>
    <a href="https://deploy.workers.cloudflare.com/?url=https://github.com/Harish-Srinivas-07/homeflix/tree/master/worker"><img src="https://deploy.workers.cloudflare.com/button" alt="Deploy to Cloudflare" /></a>
  </p>
</div>

---

![HomeFlix TV Player](docs/screenshots/player_1_normal_tv.png)

## Quick Start (3 Commands)

For forks and self-hosters with Node 20+, JDK 21, and a Cloudflare account:

```bash
git clone https://github.com/Harish-Srinivas-07/homeflix.git && cd homeflix
npm --prefix worker ci
node scripts/setup.mjs   # Use --dry-run to preview every command first
```

Or click **Deploy to Cloudflare** above, then grab the latest APKs from [**GitHub Releases**](https://github.com/Harish-Srinivas-07/homeflix/releases/latest) (`tv-*` for Android TV, standard ARM64/ARM32 for Android phones).

## TV Pairing & Streaming

1. **Phone Setup:** Open HomeFlix → **Setup**, enter your Worker URL and `ADMIN_TOKEN`, tap **Save & Test Connection**.
2. **TV Reverse QR:** Open HomeFlix on Android TV on the same Wi-Fi, scan the **Connect your server** QR with your phone camera (or Admin → TVs → **Scan QR**) to send your Worker URL. `ADMIN_TOKEN` is never sent to the TV.
3. **Approve TV:** Approve the 6-digit pairing code in **Admin → TVs**.
4. **Smooth Playback:** Both Phone and TV stream via a local `127.0.0.1` parallel-range proxy (`8 × 4 MiB` chunks) backed by the Worker's signed `/stream` HTTP Range route (`6h` TTL) with automatic `403` refresh-and-resume.
5. **Torrents:** Open **Torrents** at the top of the app. On the phone, paste a magnet link or open a `.torrent` file; on the TV, scan the QR code to send one from your phone (same Wi-Fi). Paired devices share the list and your place in each video. Torrents stream straight to the device, not through Cloudflare: other people sharing the torrent can see your IP address. Only a part of the video around where you are watching is kept on the device (about 400 MB), and no video data is uploaded to others. Where the disk cannot free watched parts, the whole file is downloaded.

## Architecture

```mermaid
flowchart LR
  TV["Android TV\n(lib/main_tv.dart)"] -->|Device token| W["Cloudflare Worker\n(homeflix-worker)"]
  Phone["Android Phone\nWatch + Admin (lib/main.dart)"] -->|Admin / Device token| W
  W --> D1[("D1 SQL")]
  W --> KV[("PAIR_KV")]
  W --> R2[("Private R2 Bucket")]
  W -.->|Signed /stream 8x4MiB| TV
  W -.->|Signed /stream 8x4MiB| Phone
```

## Costs (Cloudflare Free Tier)

- **R2 egress / bandwidth:** **$0** (free unlimited egress).
- **R2 storage:** **10 GB/month free**, then Cloudflare standard per-GB storage pricing ($0.015/GB-month, $0.0185 from March 15, 2027).
- **R2 operations:** 1M Class A (write) and 10M Class B (read) ops/month free (`/stream` uses 2 Class B ops per range request).
- **Workers Free plan:** **100,000 requests/day**, **10 ms CPU/request**, **128 MB isolate RAM**, **50 subrequests/invocation**.

## Docs

- [**docs/setup.md**](docs/setup.md) — Manual Cloudflare, D1, R2, KV, WAF rate limiting & CI setup
- [**docs/forking.md**](docs/forking.md) — Renaming `applicationId`, keystore backups, updater slug
- [**SECURITY.md**](SECURITY.md) — Reporting vulnerabilities & threat model
- [**CONTRIBUTING.md**](CONTRIBUTING.md) — Dev workflow & test commands
- [**CHANGELOG.md**](CHANGELOG.md) — Release notes

## Disclaimer

HomeFlix includes **no media, playlists, or streaming sources**. Self-host and stream only content you own or have the legal right to use.

## License

Licensed under the [**GNU General Public License v3.0**](LICENSE).
