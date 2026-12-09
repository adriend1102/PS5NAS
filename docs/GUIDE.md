# PS5NAS

**[Español](GUIA.md) · English**

<img src="../app/sce_sys/icon0.png" width="128" align="right" alt="">

A **multi-user** file server that runs directly on a jailbroken PS5 (formerly
called *PS5 Share*). Each user has their own password and only sees the folders
you assign them, as **read only** or **read and write**. It is managed from a
**web panel** (users, folders and settings) and accessed over **SFTP**
(encrypted), from the browser itself (file browser with upload and download)
or, if you enable it, over classic FTP.

It includes **encrypted private folders** (only encrypted data is stored on
disk), a **web file browser** that opens photos, videos, music and PDFs and
edits text files, **password recovery** (by email or by asking the
administrator), **"Keep me signed in on this device"** and a **home screen
app** that starts the server, shows the addresses (including the Tailscale IP)
and opens the panel in the console's browser.

It is designed to work together with **Tailscale for PS5**, so the console is
both the server and the VPN access point, with no PC switched on.

It is a fork of [ftpsrv](https://github.com/ps5-payload-dev/ftpsrv) by John
Törnblom (GPLv3).

```
 Phone / laptop away from home                  PS5 (always on)
 ┌───────────────────────────┐   Tailscale    ┌──────────────────────────────┐
 │ Browser → http://ps5:8000  │ ═════════════► │ tailscale.elf  (VPN, :8090)  │
 │ My Files → SFTP ps5:2222   │  (WireGuard)  │   └► forwards to 127.0.0.1   │
 └───────────────────────────┘                 │ ps5nas.elf                   │
                                               │   web :8000 · SFTP :2222     │
 At home: http://192.168.178.100:8000          │   users → SSD folders        │
          sftp 192.168.178.100 port 2222       └──────────────────────────────┘
```

## What's included

| | |
|---|---|
| `PPSA27360.zip` | The **PS5NAS** home screen app (the server is inside it). |
| `ps5nas.elf` | The PS5 payload (web + SFTP, and optional FTP), if you prefer it without the app. |
| `windows/enviar-payload.ps1` | Sends any `.elf` to the PS5 (port 9021). |
| `windows/instalar-tailscale-ps5.ps1` | Downloads the latest Tailscale for PS5 and sends it. |
| `windows/planB-windows-subnet-router.ps1` | Plan B if Tailscale doesn't work on your firmware: Windows acts as the bridge. |

## Getting started

### 1. Install the app or load the payload

**With the app (recommended).** You need
[ShadowMountPlus](https://github.com/drakmor/ShadowMountPlus) and an ELF loader
on port 9021 (elfldr). Unzip `PPSA27360.zip` and copy the `PPSA27360` folder to
`/data/homebrew/` (so you end up with `/data/homebrew/PPSA27360/eboot.bin`),
with all permissions set to `777`. After a few seconds **PS5NAS** appears on the
home screen. When you open it, it:

1. starts the server if it isn't running (it sends its `ps5nas.elf` to the
   loader);
2. opens the panel in the PS5 browser (`http://127.0.0.1:8000`), where you
   sign in with your user;
3. shows the addresses to connect from home and, if the Tailscale payload is
   running, its `100.x.y.z` IP to connect from outside.
   **X** opens the panel again and **TRIANGLE** restarts the server.

Tick **"Keep me signed in on this device"** when you sign in from the console
(it's already ticked in the PS5 browser) and next time you'll go straight in,
even if the server restarts. It lasts 180 days or until you press **Sign out**.

**Payload only.** With the jailbreak and the ELF loader running:

```powershell
cd windows
.\enviar-payload.ps1 -Archivo ..\ps5nas.elf -PS5 192.168.178.100
```

A notification with the addresses appears on the PS5. The first time it
generates the SFTP server keys, so it may take a little longer to start.
ps5share doesn't stop any other payload: if you have the original ftpsrv or
another app that bundles it (such as Machete IA), they keep working.

### 2. Create the administrator and the users

Open `http://192.168.178.100:8000` on your PC or phone:

1. The first time, it asks you to create the **administrator** account.
2. In **Users → New**: name, password and the folders they can access. For each
   folder you choose the name the user will see, the real path (**Choose…**
   button to browse the PS5's drives) and the permission.
3. If you want to see files too, add folders to your own user.

Changes apply immediately: if you disable or delete a user, their SFTP, FTP and
web sessions are cut off.

**Users' own passwords.** For each user you can tick:

* *Can change their own password on the web*: they can change it from **My
  account** on the web (also from a phone browser).
* *Force them to change it when signing in on the web*: the first time they
  sign in on the web they must set a new password before doing anything else.
  Until they do, they can't connect over SFTP or FTP (those protocols have no
  way to ask for the change). Use it when you add someone with a temporary
  password.

Users created with earlier versions have both options turned off; turn them on
in their profile if you want.

**Seeing a user's password.** In their profile, the eye next to *Current
password* shows it. Passwords are stored encrypted with a console key
(`/data/ps5share/master.key`), not in plain text. For users created with earlier
versions, the password is only known after they sign in once more (over SFTP or
the web).

Common PS5 storage paths: `/mnt/ext0` (M.2 SSD or extended storage),
`/mnt/usb0`, `/mnt/usb1` (USB drives), `/data`.

### 3. Remote access with Tailscale on the PS5

It uses [holdmysocks/ps5-tailscale](https://github.com/holdmysocks/ps5-tailscale),
which runs Tailscale inside the PS5 (userspace mode) and exposes on your
Tailscale network the TCP ports listening on the console.

```powershell
.\instalar-tailscale-ps5.ps1 -PS5 192.168.178.100
```

The installer respects the version the console already has: if it's running
its own build or a fork's (its version has a suffix, such as `0.7.3-adrian1`),
it doesn't replace it with the official one. To install from a fork, use
`-Repo user/ps5-tailscale`; for your own `.elf`, `-Archivo .\tailscale.elf`; to
replace whatever is there, `-Forzar`. ps5share only needs Tailscale's local API
(`http://127.0.0.1:8090/api/status`), which every version has.

On the Tailscale status page (`http://192.168.178.100:8090`):

1. Sign in to your Tailscale account.
2. **Set a password** for that page.
3. In *Settings → TCP ports never exposed* add **2121, 8080, 9021, 2323,
   3232**. These are ftpsrv (including the one bundled in apps such as Machete
   IA), websrv, the payload loader, the shell and other payloads' log: none of
   them asks for a password and they must not be reachable from outside.
   Careful: Tailscale on the PS5 also exposes services that only listen on
   `127.0.0.1`. If you don't want anyone else on your tailnet to use Machete IA,
   add **7860** too.
4. Note down the PS5's Tailscale IP (`100.x.y.z`). If you enable FTP, also paste
   it in **ps5share → Settings → The PS5's Tailscale IP** (only passive FTP uses
   it; SFTP doesn't need it).

From any device with Tailscale: web at `http://100.x.y.z:8000` (or
`http://ps5:8000` with MagicDNS) and SFTP at `100.x.y.z`, port `2222`.

### 4. Giving access to other people

1. Create their user in ps5share with their folders.
2. That person installs Tailscale with their own account.
3. From the Tailscale admin console (*Machines → ps5 → Share*) share **only the
   ps5 device** with them. They don't see the rest of your devices.
4. On the PS5, leave `allowFrom` at its default value (if you set it to `"own"`,
   shared devices are left out).

With the ports blocked in step 3, all they can reach is ps5share's web and FTP,
where they only see their own folders.

### 5. Starting automatically

Payloads are lost when the console reboots or wakes from rest mode without the
jailbreak. You can open the PS5NAS app after each jailbreak, or add
`tailscale.elf` (the one you're running: the official one or your fork's) and
`ps5nas.elf` (it's in the app's `assets` folder) to your autoloader (whichever
autoloader or payload manager you use) so they load by themselves after every
jailbreak. The PS5 doesn't accept connections in rest mode: it has to be on.

## Two-step verification (2FA) and app passwords

Each user can turn it on for themselves (administrators too) in **My account →
Two-step verification**. It's optional.

1. Type your password and press **Turn on two-step verification**.
2. Scan the QR code with an authenticator app (Google Authenticator,
   Microsoft Authenticator, Aegis, 2FAS…). On a phone you can tap
   "Open it directly in the app".
3. Type the 6-digit code and keep the **10 recovery codes** (each one works
   once if you lose your phone).

With verification turned on:

| Where | What it asks for |
|---|---|
| PS5NAS web (home or internet) and published apps | Password + 6-digit code (or a recovery code) |
| Bitwarden apps (mobile, extension, desktop, `bw`) | Master password + code. You can tick "Remember me" for 30 days on that device |
| SFTP and FTP (Samsung *My Files*, WinSCP, a network drive on Windows/Linux…) | An **app password**, not the normal one |

**App passwords.** In *My account*, create one per device ("Samsung phone",
"Windows PC"…). They are long and random, only work for SFTP/FTP and are shown
only once: paste it into the program's *password* field as if it were the normal
one. If you lose a device, delete just its password. Encrypted private folders
work the same with them.

**If you lose your phone and the codes**, another administrator can remove it
in **Users → (your user) → Remove it**. After 5 wrong codes in a row the account
waits 15 minutes.

## Password recovery

The sign-in screen has **"Forgot your password?"**, with two methods (you can
enable one, both or neither in **Settings → Password recovery**):

* **By email.** The user types their name and their *recovery email*; if they
  match, they get an email with their current password. The email address is
  set in the user's profile (users you already had don't have one: add it
  yourself) and they can change it in **My account** (and set it when changing
  their temporary password). For security, the web always gives the same answer,
  whether the user exists or not, and sends no more than one email every 2
  minutes per user.
* **By asking the administrator.** The user types their name and leaves the page
  open. The administrator gets a notification on the PS5 and the request appears
  in **Users** (with a counter on the tab). If you **Accept** it, the user sees
  their password on their screen (only once). If their password isn't known yet,
  set a new one before accepting.

**Setting up email (Gmail).** Emails are sent from a Gmail account of yours:

1. Turn on two-step verification on that Google account.
2. Create an **app password** at
   <https://myaccount.google.com/apppasswords> (16 letters).
3. In **Settings → Password recovery**, enter the Gmail account and that
   password, save and press **Send test email**.

Server `smtp.gmail.com`, port 465 (TLS). Any other provider works too: port 465
for direct TLS or 587 for STARTTLS. The server's certificate is checked; the
email password is stored encrypted.

## Viewing and editing files on the web

In **Files**, click a file to open it: photos (with previous/next), video,
music and text are shown on the page itself; PDFs open in a new tab. Text files
(`.txt`, `.md`, `.json`, `.srt`, `.ini`, code…) can be **edited and saved**
(Ctrl+S), and **New file** creates one. You can also create folders, rename,
delete, upload (or drag and drop) and download. Everything works the same in
encrypted private folders and over SFTP.

## Internet access without a VPN (free Oracle Cloud + DuckDNS)

With a free intermediate server, PS5NAS and the apps you choose open from
anywhere with a normal address and real HTTPS, without installing Tailscale on
phones:

| Address | What it is |
|---|---|
| `https://YOURNAME.duckdns.org` | PS5NAS (web and password manager: works with the Bitwarden apps without installing certificates) |
| `https://APP.YOURNAME.duckdns.org` | each published app; it first asks you to sign in to PS5NAS and only lets through users with permission |
| `YOURNAME.duckdns.org`, port `2222` | SFTP |

The PS5 doesn't open anything to the internet: the server joins your Tailscale
network and reaches the console through it. Passwords are still PS5NAS's, which
blocks repeated attempts per IP.

**1. Free domain (DuckDNS).** Go to <https://www.duckdns.org>, sign in with your
Google account, create a name (for example `tunas`) and note down the **token**
shown at the top.

**2. Free server (Oracle Cloud "Always Free").**

1. Create the account at <https://www.oracle.com/cloud/free/> (they ask for a
   card only for verification; pick a European region, e.g. Madrid or
   Frankfurt).
2. *Compute → Instances → Create instance*. Image **Ubuntu 24.04**; shape
   **VM.Standard.A1.Flex** (ARM, free) with 1 OCPU and 6 GB, or
   **VM.Standard.E2.1.Micro**. Under *Add SSH keys* press **Save private key**.
   (If it says there's no capacity, try another *Availability domain* or try
   later.)
3. Open the ports: on the instance, *Subnet → Default Security List → Add
   Ingress Rules*: source `0.0.0.0/0`, TCP, ports `80,443,2222`.
4. Note down the instance's **public IP**.

**3. In PS5NAS:** *Settings → Internet access (no VPN)*: type the domain
(`tunas.duckdns.org`), tick *Enable internet access* and save. The key and the
command to run appear. Press **Download the server script**.

**4. On the server**, from the Windows command prompt (with the key you saved):

```cmd
scp -i path\to\the-key.key ps5nas-gateway.sh ubuntu@SERVER_IP:
ssh -i path\to\the-key.key ubuntu@SERVER_IP
```

and once inside, paste the command from Settings, replacing `TU_TOKEN_DUCKDNS`
with your token. Halfway through it will ask you to open a link to add the
server to your Tailscale.

**5. Publishing apps:** in *Apps*, edit each one and set a **subdomain** (e.g.
`machete`). Within a minute the server publishes it at
`https://machete.tunas.duckdns.org`. Remove the subdomain to stop publishing it.

You can also publish web apps from **another device on your Tailscale network**
(for example a PC running Jellyfin): set its Tailscale IP and port as the
destination, `http://100.x.y.z:8096` (or just `100.x.y.z:8096`). The
intermediate server reaches that device directly over Tailscale, with the same
PS5NAS sign-in in front. If you installed the gateway before this version, run
`sudo bash ps5nas-gateway.sh` again on the server (no options: it remembers the
ones from the first time) with the new script; until then, those apps simply
aren't published. On that device, allow the port in its firewall for
connections coming in over Tailscale.

For apps that already have their own sign-in (e.g. Jellyfin and its phone and
TV apps, which can't go through the PS5NAS web sign-in), you can publish them
**without the PS5NAS sign-in** from the app's settings. Anyone on the internet
will then see that app's own sign-in page, and the per-user permission set in
PS5NAS doesn't apply from outside. You can turn the PS5NAS sign-in back on at
any time.

Details: the server asks PS5NAS every minute what to publish
(`/api/gate/routes`) and, before opening each app, whether the session has
permission (`/api/gate`). Both only answer with the gateway key. To remove
everything from the server: `sudo bash ps5nas-gateway.sh --uninstall`.

## Languages (Spanish, English and German)

* **Web:** it opens in the browser's language (Spanish, English or German; any
  other language falls back to English). There's a selector at the top right to
  change it, which is remembered on that device. Adding `?lang=de` (or `en`,
  `es`) to the address also sets it. The "Forgot your password?" email is sent
  in the language of the web page it was requested from.
* **Console app:** it uses the PS5 system language. **SQUARE** switches it
  (Spanish → English → German) and saves it; the panel opened with **X** uses
  that same language.
* Translations live in `web/i18n/strings.py`. After changing them, run
  `python3 tools/i18n.py` (and `--check` to list untranslated texts).

## Apps: shortcuts to the console's other web apps

The **Apps** tab gathers shortcuts to the other web apps you have on the PS5
(Machete IA on 7860, Tailscale on 8090, a download manager…) or on your network.
The administrator adds them with **Add app**:

* **Destination:** a port, with an optional path (`7860`, `8090/path`), or a
  full address (`http://192.168.1.10:8096`). With a port, the app opens on the
  same address you used to reach PS5NAS, so it works at home, from outside over
  Tailscale and in the console's browser.
* **Who sees it:** all users, or only the ones you tick. Administrators see all
  of them. If a user has none, the tab doesn't appear for them.

It's only a shortcut: PS5NAS doesn't protect those web apps on your network. If
an app has no password of its own, anyone who reaches that port can open it even
if it's not in their list.

## Connecting over SFTP

* Server: `192.168.178.100` at home, or the `100.x.y.z` Tailscale IP from
  outside.
* Port: **2222**. User name and password: the ones you created on the web.
* The first time, the client shows you the server's **key fingerprint**: check
  that it matches the one in **Settings** and accept it. If one day it warns you
  that the fingerprint has changed and you haven't deleted the keys, don't
  connect.

**Samsung "My Files":** *Network storage → Add network storage → SFTP*. Server,
port 2222, user name and password. With Tailscale on in the phone, it works the
same away from home (use the 100.x IP).

**PC:** WinSCP or FileZilla (SFTP protocol, port 2222), or from the terminal
`sftp -P 2222 user@192.168.178.100`.

Only SFTP is allowed: no shell, no command execution and no port forwarding,
even if the user has a valid password.

### FTP (optional)

Off by default because it encrypts nothing. If some client only speaks FTP,
turn it on in Settings: port **2121**, **passive** mode, passive ports
50000–50099.

## Encrypted private folders

In a user's profile, choose **Private (encrypted)** as a folder's permission.
From then on:

* Everything that user saves there (including file and folder names) is written
  encrypted to disk. The administrator, other users or anyone reading the PS5's
  drive only see meaningless names and encrypted data.
* The user doesn't have to do anything different: they connect over SFTP or the
  web with their usual user name and password and see everything normally.
* The key is protected with **their password**. If they change their password,
  or you change it for them, their files stay accessible (the key is protected
  again with the new one). The only exception: a user from an earlier version
  whose password isn't known yet (they haven't signed in again); if you set a
  different one first, they lose whatever they had encrypted.
* **Careful:** since the administrator can see passwords, they could also sign
  in with that user's account and see their folder. The encryption protects
  against anyone reading the drive (for example, if your SSD is stolen), against
  the other users and against looking at the folder from another account.
* The folder must be new or empty (if it doesn't exist it's created
  automatically) and can only belong to one user.
* It only works over **SFTP and the web**. FTP doesn't show it.
* Limitations: the number of files and their approximate size are visible; names
  can be at most 140 characters long; whoever controls the console could modify
  the server to capture passwords when they're used, so for anything that needs
  more than "the admin can't see it", use its own strong password and don't
  share it.

Technical details: a 256-bit data key per user, wrapped with AES-256-GCM and a
PBKDF2-SHA256 key derived from their password; contents in 64 KiB blocks with
AES-256-GCM (random nonce per block, own key per file); names with SIV
(HMAC-SHA256 + AES-256-CTR) in base32, which also works on exFAT drives.

## Password manager (Bitwarden-compatible)

Each user can have their own **password manager** stored on the PS5. It's used
from the **Passwords** tab on the web (also in the console's browser) and with
the **official, free Bitwarden apps**: the Android/iPhone app (with autofill),
the extension for Chrome, Edge, Firefox, Brave, Opera and Safari, and the
desktop app. The password is **the same as PS5NAS's**.

```
 Phone / laptop                           PS5
 ┌──────────────────────────┐   HTTPS   ┌──────────────────────────────────┐
 │ Bitwarden app / extension │ ════════► │ PS5NAS :8443 (own certificate)   │
 │  "self-hosted" server     │ Tailscale │   /data/ps5share/vault/<user>    │
 └──────────────────────────┘           └──────────────────────────────────┘
```

### Turning it on

1. **Settings → Password manager**: it's on by default. You can choose the
   **Folder where the data is stored** (**Choose…** button, e.g. a USB drive or
   the M.2 SSD); when you change it, the data is moved automatically.
2. In each user's profile tick **Password manager** (it's ticked for new users
   and the initial administrator). Their manager is created immediately if their
   password is known, or the next time they sign in on the web.
3. **Settings → HTTPS**: on, on port **8443**. If you use Tailscale MagicDNS,
   add the name (e.g. `ps5.your-net.ts.net`) under *Extra names for the
   certificate*.

To **turn it off** for everyone, untick *Enable the password manager* in
Settings (it applies immediately and nothing is deleted). For a single user,
untick the box in their profile. HTTPS can also be turned on, off or moved to
another port immediately.

### Connecting the apps and the extension

In the **Passwords → Connect apps** tab each user sees their server, their
sign-in email and step-by-step instructions:

1. **Install the PS5's certificate** (once per device). The Bitwarden apps only
   connect over HTTPS and the PS5 signs its own certificate. Download it from
   `http://YOUR-PS5-IP:8000/ps5nas-ca.crt` and install it as a *CA certificate*
   (Android), a profile + "full trust" (iPhone), in "Trusted Root Certification
   Authorities" (Windows) or in the keychain (Mac). Check that the fingerprint
   matches the one in **Settings**.
2. In Bitwarden, on the sign-in screen, choose **Self-hosted** and set the
   server URL to `https://YOUR-PS5-IP:8443` (at home) or
   `https://100.x.y.z:8443` (away from home with Tailscale).
3. Sign in with `user@ps5nas.local` (the domain can be changed in Settings) and
   your PS5NAS password.

The server certificate includes the home IP, the Tailscale IP and `127.0.0.1`;
if they change, it's reissued automatically and you don't need to reinstall
anything. You only need to reinstall if you press **Create a new CA…**.

### What you can do

* **Web:** search, filter by folder or type, favourites, view and copy
  user name/password, password generator, logins, notes and cards, trash
  (restore or delete forever), folders, **import** the `.csv` exported by Google
  (passwords.google.com), Chrome, Edge, Firefox or Bitwarden, and **export** to
  CSV (it asks for your password).
* **Bitwarden apps:** all of the above plus autofill, TOTP codes, identities,
  SSH keys and custom fields.
* Not available: organisations/sharing, attachments, Bitwarden Send and
  two-step verification of the vault account itself.

### Passwords and security

* The contents are encrypted by the apps (AES-256 + HMAC, key derived with
  PBKDF2-SHA256 at 600,000 iterations). Only encrypted data is stored on disk.
* Since the password is PS5NAS's, when it's changed (in **My account**, or by the
  administrator in the profile) the console protects the manager's key again
  with the new one: nothing is lost and the apps ask you to sign in again. The
  password can't be changed from the Bitwarden app.
* If the administrator forces a temporary password change, the apps don't let
  the user in until they change it on the web.
* The web decrypts on the console (that's how it also works without HTTPS and in
  the PS5 browser), using a copy of the key sealed with `master.key`. As with
  private folders: it protects against anyone reading the drive and against the
  other users, but the administrator, who can see PS5NAS passwords, could sign in
  with someone else's account.
* When a user is deleted, their manager is renamed to `<user>.json.borrado` in
  the data folder (in case it was a mistake).
* **Don't block port 8443** on Tailscale if you want to use the apps away from
  home.

## Monthly Spotify playlists

PS5NAS can maintain on its own, with no PC, a playlist per month with the songs
you add to **Liked Songs**: "pl 11/2026", "pl 12/2026"… It uses the same internet
connection and the same TLS (wolfSSL) as the recovery email.

- It checks every hour (adjustable). Playlists with that name that already
  exist (the ones from the old Python script) **are reused**; only what's
  missing is added and nothing is ever deleted. If you delete a playlist in
  Spotify, it's created again.
- New ones are created as **private**.
- It uses the Web API endpoints current after the February 2026 changes
  (`/me/playlists`, `/playlists/{id}/items`).

### Most played: "top M/YYYY"

In addition, each month a playlist with your **most played** songs is kept (50 by
default, from 5 to 100), in the style of Reminiscencefy but calculated on the
console itself:

- The Web API only gives the **last 50 plays**, so PS5NAS records them every 20
  minutes (`spotify-plays.tsv`, keeps ~13 months) and counts them.
- If data is missing (the console was off or the month has just started), it's
  filled in with Spotify's own top of the last ~4 weeks, taken during that
  month.
- The current month is updated on every sync; when the next one starts, the
  previous month's list is **frozen**.
- It also writes `Listas/Top 2026-11 Noviembre 2026.m3u8` with the files you
  have.

It uses the `user-top-read` and `user-read-recently-played` scopes: if you
connected your account before this version, press **Reconnect** once.

### Connecting the account

1. At <https://developer.spotify.com/dashboard> create an app with **Web API**
   and add this exact *Redirect URI*: `http://127.0.0.1:8888/callback`. If you
   use internet access (gateway), also add `https://YOURNAME.duckdns.org/spotify/callback`.
   You don't need the *Client Secret* (OAuth with PKCE is used).
   In development mode, your account must be in *User Management* and the
   app's owner needs **Premium**.
2. In the panel: **Spotify → Settings**, paste the *Client ID*, choose which
   month you want playlists from, and save.
3. Press **Connect to Spotify** and accept. With internet access turned on,
   Spotify sends you back to PS5NAS and the link is completed automatically.
   Otherwise the browser ends up on
   a page that doesn't load (`127.0.0.1:8888/callback?code=…`): copy that full
   address and paste it into the panel.

Spotify's authorisation expires after ~6 months; the panel shows the date and
the PS5 sends you a notification when you need to reconnect.

### Music folder

By default `/mnt/usb0/Adrian/Spotify` (it can be changed in the settings):

| | |
|---|---|
| `Artist - Title.flac` | All the songs, together in the root. |
| `Entrada/` | Drop new files here (over SFTP or from "Files"). Every 5 minutes their tags are read (FLAC and MP3; if they have none, the "Artist - Title" name), they're renamed and moved to the root. Duplicates go to `Entrada/_duplicados`. |
| `Listas/2026-11 Noviembre 2026.m3u8` | One list per playlist with relative paths (VLC, Kodi, foobar…). Missing ones appear as `# FALTA: …`. |
| `Listas/Faltan.txt` | Songs from the playlists that you don't have yet. |

PS5NAS doesn't download music: it only organises the files you put in
`Entrada` (purchases from Qobuz, Bandcamp, 7digital, ripped CDs…).

If Spotify's certificate CA ever changes and the connection fails with "CA not
recognised", copy its root CA in PEM format to `ca-extra.pem` in the
configuration folder.

## Security

* Passwords are checked with PBKDF2-SHA256 (20,000 iterations, random salt). An
  encrypted copy (AES-256-GCM) is also kept with the console key
  `/data/ps5share/master.key`, so it can be shown to the administrator and sent
  by email. Anyone with access to the PS5's files (jailbreak) can decrypt them:
  protect the console.
* Remembered sessions in `/data/ps5share/sessions.conf` (only the token's hash,
  not the token).
* Users can't leave their folders (neither with `..` nor with symbolic links)
  and can't delete or rename their assigned root folder.
* Web: `HttpOnly` + `SameSite=Strict` cookie, CSRF protection via header,
  temporary lockout after 10 failed attempts, files are served in a *sandbox* so
  an uploaded HTML file can't run anything.
* SFTP: SSH with [wolfSSH](https://github.com/wolfSSL/wolfssh) and
  [wolfSSL](https://github.com/wolfSSL/wolfssl) (curve25519, ECDH, AES-GCM/CTR,
  HMAC-SHA2). ECDSA P-256 and RSA 3072 server keys generated on the console
  itself (`/data/ps5share/ssh_host_*.der`). Password authentication only,
  lockout after 5 attempts per connection.
* FTP (if you turn it on): lockout after 5 attempts per connection, the data
  connection is only accepted from the client's IP, no `PORT` to third parties.
* **The web and FTP are unencrypted.** Over Tailscale everything travels
  encrypted by WireGuard; on your home network, only SFTP is encrypted. Don't
  open ports on your router.
* Over Tailscale all connections reach ps5share from `127.0.0.1`, so the web's
  failed-attempt lockout applies to all remote access at once.

## Plan B: Windows as a bridge

Only if Tailscale doesn't work on your firmware (ps5-tailscale is tested on
13.42). ps5share stays on the PS5; Windows advertises the console's IP to your
Tailscale network:

```powershell
# PowerShell as administrator, with Tailscale for Windows installed
.\planB-windows-subnet-router.ps1 -PS5 192.168.178.100
```

Then approve the route in the Tailscale admin console. From outside you'll use
`http://192.168.178.100:8000` and SFTP to `192.168.178.100`, port 2222. The
Windows PC has to stay on (and not go to sleep).

## Building the app

The native app is in `app/` (based on
[ps5-native-app-boilerplate](https://github.com/drakmor/ps5-native-app-boilerplate),
GPL-3.0-or-later). It requires clang-18 and lld-18:

```sh
export PS5_PAYLOAD_SDK=/opt/ps5-payload-sdk
./tools/build-app.sh            # payload + app → dist/PPSA27360.zip (permissions 777)
```

## Building the payload

With the [ps5-payload-sdk](https://github.com/ps5-payload-dev/sdk) on Linux or WSL:

```sh
./third_party/fetch.sh          # once: wolfSSL v5.9.4, wolfSSH v1.6.0 and cJSON v1.7.19
export PS5_PAYLOAD_SDK=/opt/ps5-payload-sdk
make -f Makefile.ps5            # builds ps5nas.elf
make -f Makefile.ps5 test PS5_HOST=192.168.178.100   # builds and sends it
```

To test on Linux without a console:

```sh
./test/run_tests.sh             # builds the Linux version and runs ~240 tests
BW_CLI=$(which bw) ./test/run_tests.sh   # also with the official Bitwarden CLI
./ps5nas-linux -d ./datos     # web on :8000, SFTP on :2222
```

### Layout

| File | What it does |
|---|---|
| `src/config.c` | `users.conf`, users, passwords (PBKDF2), settings |
| `src/vfs.c` | Per-user virtual folders and escape blocking |
| `src/sftp.c` | SFTP v3 server on wolfSSH, with the same VFS and permissions |
| `src/crypt.c` | Private folders: keys, encrypted names and contents |
| `src/smtp.c` | Sending email (SMTP with TLS) |
| `src/net.c` | Outgoing connections: DNS, wolfSSL TLS (root CAs in `src/cacerts.h`) and HTTPS client |
| `src/json.c` | Minimal JSON reader |
| `src/spotify.c` | Monthly and "top" playlists: OAuth PKCE, play history, sync and `spotify.conf` |
| `src/library.c` | Music folder: `Entrada`, FLAC/MP3 tags and `.m3u8` lists |
| `src/tsip.c` | Finds the console's Tailscale IP (payload API on `:8090`) |
| `tools/gen-icon.py` | Generates the app icon |
| `app/` | Home screen app (eboot.bin) |
| `src/ftp.c` | FTP server (derived from ftpsrv) with login and permissions |
| `third_party/` | wolfSSL/wolfSSH configuration and download script |
| `src/http.c` | Web server (HTTP and HTTPS) and JSON API |
| `src/tls.c` | The console's own CA, server certificate and TLS |
| `src/vault.c` | Bitwarden-compatible API (sign-in, sync, items) |
| `src/vaultweb.c` | The web's "Passwords" tab (encrypts and decrypts on the console) |
| `src/bwcrypto.c` | Bitwarden cryptography: PBKDF2, HKDF, AES-CBC+HMAC, RSA, JWT |
| `web/index.html` | Web interface (embedded in the ELF with `tools/embed.py`) |
| `src/main-prospero.c` | PS5 startup |

### `users.conf` format

Tab-separated. Better to edit it from the web. In `user` lines, after the hash
come *administrator*, *active*, *can change their password* and *must change it*
(1 = yes).

```
set	ftp_port	2121
set	http_port	8000
set	pasv_min	50000
set	pasv_max	50099
set	pasv_address	100.101.102.103
set	sftp_port	2222
set	sftp_enabled	1
set	ftp_enabled	0
user	ana	<salt>	<hash>	1	1	1	0
mount	ana	rw	Photos	/mnt/ext0/Fotos
mount	ana	ro	Movies	/mnt/usb0/Peliculas
mount	ana	enc	Private	/mnt/ext0/privado/ana
ukey	ana	<salt>	<wrapped data key>
pw	ana	<password encrypted with master.key>
email	ana	ana@example.com
```

The manager uses `vault_enabled`, `vault_dir` (empty = `/data/ps5share/vault`),
`vault_domain`, `https_enabled`, `https_port` and `tls_names`, and a
`vault	<user>` line for each user with a manager. The CA and the certificate
are in `/data/ps5share/tls/`.

The email settings are `smtp_host`, `smtp_port`, `smtp_user`, `smtp_pass`
(encrypted), `smtp_from_name`, `recover_email` and `recover_admin`.

If you forget the administrator password and have no recovery email or other
administrator: load the original ftpsrv, delete `/data/ps5share/users.conf` (or
just that user's lines) and load ps5share again. If no users are left, the web
asks you to create the administrator again.

## License

GPLv3 (see `LICENSE`). Based on ftpsrv © John Törnblom. Includes wolfSSL and
wolfSSH (GPLv3) © wolfSSL Inc.
