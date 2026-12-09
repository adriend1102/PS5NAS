<div align="center">

<img src="app/sce_sys/icon0.png" width="160" alt="PS5NAS">

# PS5NAS

**[Español](README.md) · English**

**Turn your jailbroken PS5 into a multi-user NAS: SFTP, web, encrypted private folders and a Bitwarden-compatible password manager, with no PC switched on.**

![Version](https://img.shields.io/badge/version-0.12.1-2156d6)
![Platform](https://img.shields.io/badge/PS5-firmware%2013.x-0b0d12?logo=playstation)
![License](https://img.shields.io/badge/license-GPLv3-1f8a4c)
![Tests](https://img.shields.io/badge/tests-420%20OK-1f8a4c)

</div>

---

## ✨ What it does

| | |
|---|---|
| 👥 **Multi-user** | Each user has their own password and only sees the folders you assign them (read-only or read-write). |
| 🔐 **SFTP** | Encrypted connection (wolfSSH) from Samsung *My Files*, WinSCP, FileZilla, Cyberduck… |
| 🌐 **Web panel** | Manage users, folders and settings. File browser with photo, video, music and PDF viewers and a text editor. |
| 🔒 **Encrypted private folders** | Names and contents are encrypted on disk (AES‑256‑GCM). Nothing for the user to set up. |
| 🗝️ **Password manager** | Your own "Bitwarden" on the PS5: *Passwords* tab on the web and the official Bitwarden apps (mobile with autofill, browser extension, desktop). Imports the Google/Chrome/Firefox CSV. |
| 🔏 **Own HTTPS** | The PS5 creates its own certificate (home and Tailscale IPs); install it once on each device. |
| 🛡️ **Two-step verification** | Optional per user: codes from Google Authenticator, Aegis… on the web, published apps and Bitwarden. App passwords for SFTP/FTP (Samsung, Windows, Linux). |
| 🔑 **Password recovery** | By email (Gmail/SMTP with TLS) or by asking the administrator, who approves it from the panel. |
| 🧩 **Apps** | Tab with shortcuts to the console's other web apps (Machete IA, Tailscale…). The admin decides who sees each one. |
| 🌐 **From the internet without a VPN** | With a free server (Oracle Cloud) and DuckDNS: real HTTPS and each app on its own subdomain after signing in to PS5NAS. |
| 🌍 **Languages** | Spanish, English and German: the web and the app follow the device language and can be switched. |
| 📱 **Remember me** | Sign in straight away from the console or your phone for 180 days. |
| 🎵 **Spotify** | Automatic monthly playlists of your Liked Songs and your most played. Organises your music on the USB drive and creates `.m3u8` lists per playlist. |
| 🛰️ **Away from home** | Works with [Tailscale for PS5](https://github.com/holdmysocks/ps5-tailscale): the console is both the server and the VPN. |
| 🎮 **Home screen app** | Starts the server, shows the addresses (including the Tailscale IP) and opens the panel. |

```
 Phone / laptop away from home                PS5 (always on)
 ┌─────────────────────────────┐  Tailscale  ┌─────────────────────────────┐
 │ Browser  →  http://ps5:8000  │ ══════════► │ tailscale  (VPN)            │
 │ My Files → SFTP ps5:2222     │ (WireGuard) │ PS5NAS: web :8000, SFTP :2222│
 └─────────────────────────────┘             │   users → SSD folders       │
                                             └─────────────────────────────┘
```

## 🚀 Quick install

1. Download `PPSA27360.zip` from the latest [release](../../releases).
2. Copy the `PPSA27360` folder to `/data/homebrew/` (permissions `777`). Requires
   [ShadowMountPlus](https://github.com/drakmor/ShadowMountPlus) and an ELF loader on port 9021.
3. Open **PS5NAS** from the home screen: it starts the server and opens the panel.
4. Create the administrator and the users at `http://YOUR-PS5-IP:8000`.
5. Connect over SFTP to `YOUR-PS5-IP`, port `2222`, with your user.
6. Passwords: **Passwords → Connect apps** tab (self-hosted server `https://YOUR-PS5-IP:8443`).

Prefer no app? Send `ps5nas.elf` to port 9021.

## 📖 Documentation

The full guide (password manager and Bitwarden, Tailscale, recovery email, encrypted folders, security, building and configuration format) is in **[docs/GUIA.md](docs/GUIA.md)** (Spanish).

## 🛠️ Build

```sh
export PS5_PAYLOAD_SDK=/opt/ps5-payload-sdk
./third_party/fetch.sh      # wolfSSL + wolfSSH
./tools/build-app.sh        # payload + app → dist/PPSA27360.zip
sh test/run_tests.sh        # tests on Linux
```

## 🙏 Credits

The password manager is compatible with the [Bitwarden](https://bitwarden.com) clients (a trademark of Bitwarden Inc., not affiliated with this project); the API formats were checked against [Vaultwarden](https://github.com/dani-garcia/vaultwarden).
Based on [ftpsrv](https://github.com/ps5-payload-dev/ftpsrv) by John Törnblom. Uses
[wolfSSL](https://github.com/wolfSSL/wolfssl), [wolfSSH](https://github.com/wolfSSL/wolfssh) and [cJSON](https://github.com/DaveGamble/cJSON),
and the [ps5-native-app-boilerplate](https://github.com/drakmor/ps5-native-app-boilerplate) template.

**GPLv3** license — see [LICENSE](LICENSE).
