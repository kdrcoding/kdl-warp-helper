# kdl-warp-helper

**Keeps big MEGA downloads going on Windows, without you watching them.**

You start a 100 GB MEGA download and go to bed. In the morning it's stuck at 40%: MEGA's download limit kicked in, or the connection dropped and the downloader quit. This little tool watches the download for you and fixes that:

- 🛡️ It sits as a **shield icon next to your clock**. No window to keep open.
- 🔄 **Download stopped moving for 60 seconds?** It gets you a **new internet address (IP)** through Cloudflare WARP, and the download carries on.
- ♻️ **Downloader crashed or quit?** It gets a new IP and **starts it again**. The download **continues where it stopped**; nothing is lost.
- 🚫 **Never downloads a finished file twice.**
- ✅ **Everything downloaded?** It tells you, opens the folder, and **quits by itself**.

It uses two free programs: **[kiwi-dl](https://github.com/ruizhengu/kiwi-dl)** (`kdl`), which does the actual MEGA download, and **[Cloudflare WARP](https://1.1.1.1)** (the "1.1.1.1" app), which gives the new IPs. This tool is the glue between them.

> ⚠️ **Heads-up:** getting a new IP means re-registering WARP, which **drops your PC's whole internet for a few seconds** each time, and the Cloudflare app may flash its welcome screen. If WARP only has a couple of IPs where you live, this can happen often. Best used when you're away from the PC (overnight).

> The screenshots below are example screens. They show exactly what the tool shows, with made-up paths and links.

---

## What you need

- Windows 10 or 11
- About 10 minutes, once

That's all. Everything below is free.

---

## Setup (one time)

### Step 1: Install Cloudflare WARP

1. Go to **https://1.1.1.1** and download **WARP for Windows**.
2. Install it and open it.
3. Choose **Private browsing → Agree to terms & continue**, then press **Connect**.
4. When it says **Connected**, you're done with this step.

### Step 2: Install kiwi-dl (the MEGA downloader)

1. Press the **Windows key**, type **PowerShell**, and open **Windows PowerShell**.
2. Copy this line, paste it into the blue window (right-click pastes), and press **Enter**:

   ```powershell
   irm https://raw.githubusercontent.com/ruizhengu/kiwi-dl/main/install.ps1 | iex
   ```

3. Wait until it says it's finished, then **close PowerShell**.

### Step 3: Get this tool

1. At the top of this page, click the green **Code** button → **Download ZIP**.
2. Open the ZIP and drag the **kdl-warp-helper** folder somewhere you'll find it again, for example your **Documents** folder.
   (Don't run it from inside the ZIP.)

---

## How to use it

### 1. Double-click `start.bat`

It asks for the MEGA link. Paste it and click **OK**:

![Paste the MEGA link](docs/1-paste-link.png)

Next, it asks **where to save** the download. Pick a folder and click **OK**.

> **Tip:** use an **empty folder** for each new download. To **continue an old download**, pick **the same link and the same folder** as before.

### 2. Watch it work (or don't)

A window opens showing the download progress:

![The download window](docs/4-kdl-window.png)

**Leave this window open.** You can minimize it.

The **shield icon** appears next to your clock. Hover over it to see how it's going: speed, how many seconds nothing has come in, and how many times it got a new IP:

![The tray icon](docs/2-tray-icon.png)

> Don't see it? Click the little **^** arrow next to the clock. The icon may be hiding there.

### 3. Right-click the shield for options

![The tray menu](docs/3-tray-menu.png)

| Option | What it does |
|---|---|
| **New IP now** | Gets a new IP right away, if the download looks stuck to you. |
| **Open download folder** | Opens the folder your files are going into. |
| **Open log** | Shows what the tool did and when (see below). |
| **Stop** | Stops the download and the tool. **Nothing is lost:** start again with the same link and folder to continue. |

### 4. Done

When everything is downloaded, you get this message, the folder opens, and the tool quits by itself:

![Download finished](docs/6-finished.png)

---

## The log: what happened while I was away?

Right-click the shield → **Open log**. You'll see something like this:

![The log](docs/5-log.png)

- `new IP ... (no download for 60 s)`: the download got stuck, and the tool changed the IP.
- `kdl stopped ... Connection aborted`: the downloader crashed; the tool started it again.
- `STOP: Everything is downloaded`: finished.

The log file is `helper.log`, in the same folder as `start.bat`.

---

## Questions

**Is my download lost if my PC restarts or I press Stop?**
No. Start `start.bat` again, give the **same link** and the **same folder**, and it continues. Finished files are skipped.

**It says "no new IP after 8 tries" in the log.**
WARP only has a few IPs for your area, and MEGA may have limited all of them for a while. The tool waits 10 minutes and tries again on its own; the downloader also keeps retrying. Just leave it running.

**The Cloudflare app showed a "What would you like to use the client for?" window.**
That can flash up for a moment while the tool gets a new IP; WARP is briefly between two registrations. Close it with the **X**. Don't change anything there; the tool reconnects by itself.

**It says "kdl is already running".**
Close the other download window first. Two downloads into the same folder would get in each other's way.

**Windows says "Windows protected your PC".**
Click **More info → Run anyway**. Windows shows this for downloaded scripts. You can open `kdl-warp-helper.ps1` in Notepad and read everything it does first.

**Does it change my WARP settings?**
It sets WARP to its normal full mode (all your internet traffic through WARP), because the DNS-only mode can't change your IP. WARP stays **on** when the tool finishes.

**Can I make it faster?**
Open `kdl-warp-helper.ps1` in Notepad. At the top there are a few settings: `$Workers = 16` is how many connections per file (more can be faster). Save and start again.

---

## Good to know

- This tool only **automates** two separate free programs. It does nothing secret. The whole tool is one readable file: `kdl-warp-helper.ps1`.
- **Respect MEGA's and Cloudflare's terms of service**, and only download things you're allowed to download. You use this at your own risk.
- Not affiliated with MEGA, Cloudflare, or kiwi-dl.

## License

MIT. See [LICENSE](LICENSE).
