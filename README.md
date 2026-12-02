# MEGA Easy Downloader

**Download big MEGA files and folders on Windows, in one simple window.**

Paste the link, pick a folder, press **Download**. That's it.

![MEGA Easy Downloader while downloading](docs/app-downloading.png)

- 📊 **Real progress:** percent, GB done, speed and time left.
- ♻️ **Never starts over.** Connection dropped, PC restarted, window closed? Press Download again: it continues where it stopped.
- 🚫 **Never downloads a finished file twice.**
- 🛑 **Hit MEGA's download limit?** It tells you in plain words and gives you a one-click fix (see [MEGA's download limit](#megas-download-limit)).
- 🔁 **Optional, free: Proton Auto Switch.** One tick in the app: it moves to another free Proton VPN server by itself every time MEGA's limit hits or the speed drops below your number, so big downloads run without you (see [Automatic server switching](#automatic-server-switching-free-no-clicking)).
- 🔒 **Nothing hidden:** the whole app is plain readable files (`MegaEasyDownloader.ps1`, `MegaEngine.cs`, `ProtonAutoSwitch.ps1`). No `.exe`, no installer, nothing else to install, nothing runs in the background after you close it.
- ✅ **Checks every finished file** with MEGA's own checksum, so you know it is not damaged.

It has its **own download engine** (`MegaEngine.cs`): 16 connections at once, decrypts MEGA's files on the fly, and can even continue downloads started with kiwi-dl.

---

## Setup (one time, about 2 minutes)

### 1. Download this app

1. At the top of this page, click the green **Code** button, then **Download ZIP**.
2. Open the ZIP and drag the folder inside to somewhere easy, for example **Documents**.
   (Don't run it from inside the ZIP.)

### 2. Open it

Double-click **`Start MEGA Easy Downloader.bat`**.

> If Windows shows a blue box "Windows protected your PC", click **More info**, then **Run anyway**. Windows shows that for every downloaded script.

---

## How to use it

![Ready to download](docs/app-ready.png)

1. **Copy the MEGA link** (the whole link, including the part after `#`) and click **Paste**.
2. Click **Choose...** and pick where to save it. Use an **empty folder** for a new download.
3. Click **Download**.

The link and folder fields slide away, and the window shows just the progress, the speed and the time left:

![Downloading](docs/app-downloading.png)

Now just wait. You can minimize the window. When it's finished you hear a sound, the folder opens, and the window shows this:

![Download finished](docs/app-done.png)

### Continue a download later

Closed the window, restarted the PC, or pressed **Stop**? Open the app again. It remembers your last link and folder. Press **Download**: it continues where it stopped and skips files that are already finished.

---

## MEGA's download limit

MEGA only lets each internet address (IP) download a few GB for free, then pauses it for a few hours. When that happens, the app shows:

![MEGA limit reached](docs/app-limit.png)

**Your download is safe.** Pick any of these free ways around it:

| Button | What it does |
|---|---|
| **Start Auto Switch** | Shows up once you set up [Proton Auto Switch](#automatic-server-switching-free-no-clicking). Changes server for you every time the limit hits. |
| **Open Proton VPN** / **Get Proton VPN (free)** | **Recommended.** Proton VPN is free with no data limit. It gives you a different IP, so MEGA lets you download again. See below. |
| **New WARP IP** / **Get WARP (free)** | Uses Cloudflare WARP (the free "1.1.1.1" app) to get a new IP. If you don't have it, the button opens the download page (see [Using Cloudflare WARP](#using-cloudflare-warp-free)). ⚠️ Your PC's internet drops for a few seconds while it changes IP, and WARP has only a few IPs, so it may give the same one again. Turn Proton off first. |
| *(do nothing)* | Just leave it open. It keeps trying and continues by itself when MEGA's limit wears off (usually a few hours). |

### Using Proton VPN (free)

1. Click **Get Proton VPN (free)** in the app, download it and install it.
2. Open it, make a free account, and click **Connect**.
3. The download continues by itself within about a minute.
4. Limit hit again? In Proton VPN click **Change server**. It continues by itself again.

> Free Proton servers are shared by many people, so some servers are already limited by MEGA. If it still says "paused: MEGA limit" after a minute or two, click **Change server** again.

> Use **only one VPN at a time.** If you use Proton, turn Cloudflare WARP off. If you use WARP, disconnect Proton and stop Auto Switch.

### Using Cloudflare WARP (free)

1. Click **Get WARP (free)** in the app (or go to https://one.one.one.one/), download **Windows**, install it.
2. Open **Cloudflare WARP** (the orange cloud near the clock) and switch it **on**.
3. When MEGA's limit hits, click **New WARP IP** in the app and confirm. Your internet drops for a few seconds, then the download continues.
4. If it says WARP gave the same IP again, try once more later, or use Proton VPN instead.

### Which free VPN should I use?

A VPN gives your PC a different internet address (IP). MEGA counts its limit **per IP**, so a new IP = you can download again. Use a **free** one, you don't need to pay:

| VPN | Free data | Good for MEGA? |
|---|---|---|
| **Proton VPN Free** | **Unlimited** | ✅ **Best choice.** Many free servers, no data cap, works with Auto Switch below. |
| Cloudflare WARP (1.1.1.1) | Unlimited | ⚠️ Only a few IPs, and they are often already limited by MEGA. |
| Windscribe Free | 10 GB a month | ⚠️ Fine for small files, too little for big ones. |
| Other "free VPN" apps | Small or unknown | ❌ Often slow, full of ads, or unsafe. Avoid. |

> Tools like DNS changers or "anti-censorship" tools (GreenTunnel, GoodbyeDPI...) **don't help**: they keep your own IP, so MEGA still sees the same address.

### Automatic server switching (free, no clicking)

Each free server usually gives a few GB before MEGA limits it. For a big file that means clicking **Change server** many times. **Proton Auto Switch** does it for you: when MEGA's limit hits, it moves to the next free Proton server by itself, and your download continues.

**What you need:** a free Proton account + the free app **WireGuard** (a small, official VPN app that Auto Switch uses to change servers).

#### One-time setup (about 10 minutes)

**Step 1. Install WireGuard**

1. Open https://www.wireguard.com/install/
2. Under **Windows**, click **Download Windows Installer**, open the file, click **Yes**.
3. A WireGuard window opens. You can close it, you don't have to do anything in it.

**Step 2. Get the free Proton server files**

Each "server file" (`.conf`) is like a key to one Proton server. You need several, so Auto Switch has servers to switch between.

1. Open https://account.protonvpn.com/downloads and sign in with your Proton account.
2. Scroll down to **WireGuard configuration** (not "OpenVPN").
3. **1. Give a name:** type anything, for example `mega1`.
4. **2. Select platform:** click **Windows**.
5. **4. Select a server:** click **Free server configs**. A list of free servers appears (Canada, Netherlands, Norway, United States...).
6. Click **Create** next to one server. A box appears. Click **Download**. A file like `mega1-NL-FREE-14.conf` is saved to your **Downloads** folder.
7. Do steps 3–6 again **6 to 10 times**, each time with a new name (`mega2`, `mega3`...) and a **different server**. Mix countries. More files = more IPs to switch to.
8. Open the app's folder. There is a folder called **`proton-configs`**. Move all the `.conf` files from **Downloads** into it.

> 🔒 These files contain your private VPN key. They stay on your PC and are never uploaded (the folder is ignored by git). Don't share them. If one leaks, click **Revoke** next to it on the same Proton page.

#### Every time you download

1. In the **Proton VPN app**, click **Disconnect**. (Auto Switch connects through WireGuard instead. Two VPNs at once don't work.)
2. In **MEGA Easy Downloader**, tick **Auto switch server when MEGA limits or speed is below [1] MB/s** at the bottom of the window. Change the number if you like (for example `2` = switch when slower than 2 MB/s). The app remembers it.
3. Start your download as usual. Auto Switch starts by itself.
4. Windows asks *"Do you want to allow this app to make changes?"*. Click **Yes**. (It needs this to switch VPN servers.)
5. A **shield icon** appears at the bottom right, next to the clock. Done. You can walk away.

> Untick the box any time: Auto Switch turns the VPN off and closes. You can also start it by hand with **`Start Proton Auto Switch.bat`**.

What happens next:

- When MEGA says "limit reached", Auto Switch connects the next server within about a minute. The download continues by itself.
- If a server is **slower than your MB/s number for a whole minute**, it moves to a faster one too (that slow server is skipped for 30 minutes). Change the number in the app's bottom row; Auto Switch picks it up within seconds.
- A server MEGA limited is skipped for 6 hours, then tried again.
- Running out of servers? Make more `.conf` files and drop them in `proton-configs`. Auto Switch uses them at the next switch, no restart needed.
- When no download has run for 3 minutes, it turns the VPN off and closes. Your normal internet is back.
- Right-click the shield for **Switch server now**, **Open config folder** or **Stop (VPN off)**.

**Something wrong?**

| You see | Do this |
|---|---|
| "Proton VPN app is still connected" | Click **Disconnect** in the Proton VPN app, then start Auto Switch again. |
| "Put at least 2 Proton VPN WireGuard files..." | You have fewer than 2 `.conf` files in `proton-configs`. Do Step 2 above. |
| "WireGuard for Windows is not installed" | Do Step 1 above. |
| "None of the config files connect" | The files may be old or revoked. Make new ones (Step 2). |
| Download still "paused: MEGA limit" for a long time | All your servers are limited right now. Add more files with other servers, or just wait a few hours. |

The log is at `%LOCALAPPDATA%\MegaEasyDownloader\proton-switch.log`.

---

## Questions

**Where is my file while it's downloading?**
In the folder you picked. Big files show their full size from the start, but they're only finished when the app says so. Don't open them before that.

**It says "MEGA did not accept this link".**
The link is probably cut off. Copy it again, including the part after `#`.

**Can I make it faster?**
Open `MegaEasyDownloader.ps1` in Notepad. Near the top, `$Workers = 16` is the number of connections per file. More can be faster. Save, then open the app again.

**Where are the logs?**
`%LOCALAPPDATA%\MegaEasyDownloader\app.log`. Paste that path into the File Explorer address bar.

---

## Good to know

- Only download things you're allowed to download, and respect MEGA's terms. Use at your own risk.
- Not affiliated with MEGA, Proton or Cloudflare.

## License

MIT. See [LICENSE](LICENSE).
