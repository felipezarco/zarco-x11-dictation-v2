# zarco-x11-dictation

[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE.md)
[![Platform](https://img.shields.io/badge/platform-Ubuntu%20X11-E95420?style=flat-square&logo=ubuntu&logoColor=white)](https://ubuntu.com)
[![Session](https://img.shields.io/badge/session-Xorg%20only-informational?style=flat-square)](https://www.x.org)
[![Offline](https://img.shields.io/badge/mode-100%25%20offline-success?style=flat-square)](https://github.com/SYSTRAN/faster-whisper)
[![Powered by Whisper](https://img.shields.io/badge/powered%20by-faster--whisper-blueviolet?style=flat-square)](https://github.com/SYSTRAN/faster-whisper)
[![Stars](https://img.shields.io/github/stars/felipezarco/zarco-x11-dictation?style=flat-square)](https://github.com/felipezarco/zarco-x11-dictation/stargazers)

## Why type? I just talk to my machine now. 
Perfect Ubuntu (Xorg) offline dictation with a single keyboard shortcut.

I got tired of switching context to type every little thing. So I built this: I press a shortcut, say what I want, press it again — and the text appears wherever my cursor is. No cloud, no account, no subscription. 100% offline. Just my voice and my machine.

Press **CTRL+Alt+X** to start recording, say what you want, press **CTRL+Alt+X** again and the text is automatically typed wherever your cursor is — in any application.

<img width="1231" height="727" alt="image" src="https://github.com/user-attachments/assets/b08c9252-fa74-466a-95b0-1ead88aa5943" />

---

## ⚠️ Essential Requirement: Log in with Ubuntu (Xorg)

On the Ubuntu login screen, click the gear icon ⚙️ and select **"Ubuntu"** — **not "Ubuntu on Wayland"**.

> `xdotool` (responsible for typing text into windows) **does not work on Wayland**.
> If you skip this step, transcription will still work, but no text will be inserted.

```
Login screen → click ⚙️ → select "Ubuntu" (Xorg) → log in
```

---

## Install

### Option 1

Download it directly to your home directory and run:

```bash
curl -fsSL https://raw.githubusercontent.com/felipezarco/zarco-x11-dictation/main/setup-dictation.sh -o ~/setup-dictation.sh
chmod +x ~/setup-dictation.sh && ~/setup-dictation.sh
```

### Option 2

Clone the repository and run the setup script:

```bash
git clone https://github.com/felipezarco/zarco-x11-dictation.git
cd zarco-x11-dictation
chmod +x setup-dictation.sh && ./setup-dictation.sh
```

The script installs dependencies (`xdotool`, `xclip`, `alsa-utils`, `ffmpeg`, …), sets up the Python environment with [faster-whisper](https://github.com/SYSTRAN/faster-whisper), downloads the voice models (`base` ~74MB + `small` ~244MB), enables a persistent **systemd user daemon** that keeps the model in RAM (so transcription has no cold-start), and registers the **CTRL+Alt+X** shortcut in GNOME — all automatically.

## Usage

| Action | Result |
|---|---|
| **CTRL+Alt+X** (1st press) | Starts recording |
| Speak normally | — |
| **CTRL+Alt+X** (2nd press) | Transcribes and types the text where your cursor is |

Every transcription is also:
- **Copied to the clipboard** (paste anywhere with Ctrl+V) — useful if the cursor loses focus before typing finishes
- **Appended to `~/dictations/dictations.txt`** with a timestamp — full history, never lose a dictation

Works in any text field: terminal, VS Code, browser, editor, etc.

## How it works

- **[faster-whisper](https://github.com/SYSTRAN/faster-whisper)** — offline transcription using OpenAI's Whisper models
- **arecord** — captures microphone audio via ALSA
- **xdotool** — simulates typing in the active window (X11)
- **xclip** — copies the transcription to the system clipboard
- **Persistent daemon (systemd user service)** — the Whisper model (`small`) is loaded once at login and kept in RAM, so each Ctrl+Alt+X is pure inference (no 600MB cold-start, no model re-load from disk)
- **cgroup throttling** — the daemon runs at `Nice=19`, `IOSchedulingClass=idle` and `CPUQuota=400%` (max 4 CPU cores), so transcription doesn't starve the rest of the system
- **CPU governor = `performance`** — installed as a one-shot systemd service. On `powersave` (Ubuntu default) the kernel takes ~0.5–2s to scale up the clock when load spikes, and during that window *the whole machine* stutters (cursor freezes, keyboard lags). `performance` keeps the clock pinned at max, so inference starts at full speed and the UI stays smooth

## Customization

To change the Whisper model used by the daemon, edit `~/.local/bin/dictation-daemon.py` (the line `WhisperModel("small", ...)` → `tiny | base | small (default) | medium | large-v3`) and restart it:

```bash
systemctl --user restart dictation-daemon
```

The fallback `~/.local/bin/dictation-transcribe.py` (used only if the daemon is offline) uses `base` to keep memory pressure low.

To change the language, update `language="pt"` in `dictation-daemon.py`.

To raise/lower the CPU ceiling, edit `~/.config/systemd/user/dictation-daemon.service` (`CPUQuota=400%` = 4 cores) and run `systemctl --user daemon-reload && systemctl --user restart dictation-daemon`.

To change the keyboard shortcut, go to **Settings → Keyboard → Keyboard Shortcuts → Custom Shortcuts**.

## Uninstall

```bash
systemctl --user disable --now dictation-daemon.service
sudo systemctl disable --now cpu-governor-performance.service
sudo rm -f /etc/systemd/system/cpu-governor-performance.service
rm -f ~/.config/systemd/user/dictation-daemon.service
rm -f ~/.local/bin/dictation-start \
      ~/.local/bin/dictation-stop \
      ~/.local/bin/dictation-toggle \
      ~/.local/bin/dictation-transcribe.py \
      ~/.local/bin/dictation-daemon.py \
      ~/.local/bin/dictation-client.py
rm -rf ~/.dictation
gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "[]"
```

> `~/dictations/` (the transcription log) is intentionally **not deleted** by the uninstall — remove it manually if desired.

---

If this worked for you, please leave a ⭐ on the repository!

## Author

Luiz Felipe Zarco (felipezarco@hotmail.com)

## License

This code is licensed under the [MIT License](LICENSE.md).

---

## Donate

If you find this project useful, consider supporting its development:

[![Donate with PayPal](https://www.paypalobjects.com/en_US/i/btn/btn_donate_SM.gif)](https://www.paypal.com/donate?hosted_button_id=A4SYWHDBRXLQC)
