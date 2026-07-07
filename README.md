# omarchy-theme-tools

Keyboard RGB automation and wallpaper-based theme generation tools for [Omarchy](https://omarchy.org).

On every theme change, your keyboard lighting is automatically updated to match. Use `omarchy-theme-from-wallpaper` to generate a full Material You color theme from any image.

---

## What this is

Two main capabilities:

1. **Auto keyboard RGB on theme change** — A hook fires after `omarchy-theme-set`, reads the `keyboard_lighting` (or `accent`) color from the theme, and applies it to all configured keyboards via their respective drivers.

2. **Wallpaper-based theme generation** — `omarchy-theme-from-wallpaper` uses [matugen](https://github.com/InioX/matugen) to extract a Material You color palette from a wallpaper and generates a full Omarchy theme (colors.toml + Zed/VSCode/GTK templates).

---

## Requirements

| Dependency | Required for |
|---|---|
| [omarchy](https://omarchy.org) | Base system (hooks, themes) |
| `python3` | `via-custom-rgb`, `omarchy-theme-kb-apply` |
| [matugen](https://github.com/InioX/matugen) | Wallpaper color extraction, GTK/Zed/VSCode templates |
| [vitaly](https://github.com/nickcoutsos/vitaly) | Vial-compatible keyboards (Keychron, etc.) |

> **Note:** VIA custom menu keyboards require HID access to `/dev/hidraw*`. The installer writes a per-device udev rule using `TAG+="uaccess"` so the active desktop user can access supported keyboards without root. Hooks never request `sudo`.

---

## Quick install

```bash
git clone https://github.com/UrielCuriel/omarchy-theme-tools ~/omarchy-theme-tools
cd ~/omarchy-theme-tools
./install.sh
```

The installer auto-detects your connected keyboards and writes a config file. Re-run with `--reconfigure` after connecting new keyboards.

---

## What gets installed

| Source | Destination |
|---|---|
| `bin/via-custom-rgb` | `~/.local/bin/via-custom-rgb` |
| `bin/omarchy-theme-kb-apply` | `~/.local/bin/omarchy-theme-kb-apply` |
| `bin/omarchy-theme-from-wallpaper` | `~/.local/bin/omarchy-theme-from-wallpaper` |
| `matugen/config.toml` | `~/.config/matugen/config.toml` |
| `matugen/templates/*` | `~/.config/matugen/templates/` |
| `hooks/theme-set` | `~/.config/omarchy/hooks/theme-set` |
| `keyboards/supported.json` | `~/.local/share/omarchy-theme-tools/keyboards/supported.json` |

Existing files are backed up as `filename.bak.YYYYMMDD` before being overwritten.

A udev rule is written to `/etc/udev/rules.d/99-omarchy-keyboards.rules` so supported HID keyboards are accessible to the active desktop user without root.

---

## Keyboard support

### Vial-compatible keyboards (Keychron, etc.)

These keyboards are controlled via [vitaly](https://github.com/nickcoutsos/vitaly). The installer auto-detects them using `vitaly devices` and saves their IDs to config.

Install vitaly:
```bash
cargo install vitaly
```

### VIA custom menu keyboards (Epomaker, etc.)

These keyboards use the VIA custom menu protocol (HID commands `0x07`/`0x08`/`0x09`) and are controlled by `via-custom-rgb` through `/dev/hidraw*`.

**Permissions:** Accessing `/dev/hidraw*` requires root or a udev rule. The installer writes a udev rule to `/etc/udev/rules.d/99-omarchy-keyboards.rules` to grant access through the active user session, but this may require a reboot or re-plugging the keyboard to take effect. If the udev rule is not active, hooks will skip keyboard updates instead of prompting for `sudo` in the background.

Run the installer to set up the udev rule:
```bash
./install.sh
```

Then either reboot, re-plug your keyboard, or run:
```bash
sudo udevadm control --reload-rules && sudo udevadm trigger
```

Currently supported models are listed in `keyboards/supported.json`.

### Adding a new keyboard to supported.json

Use the VIA app to find the custom menu channel and IDs for your keyboard. Then add an entry to `keyboards/supported.json`:

```json
{
  "name": "Your Keyboard Name",
  "vid": "0xXXXX",
  "pid": "0xXXXX",
  "protocol": "via-custom-menu",
  "rgb": {
    "channel": 3,
    "ids": {
      "brightness": 1,
      "effect": 2,
      "speed": 3,
      "color_hs": 4
    },
    "effects": {
      "off": 0,
      "solid": 1,
      "cycle_all": 12
    }
  },
  "script": "via-custom-rgb",
  "notes": "Uses VIA custom menu protocol (0x07/0x08/0x09)"
}
```

After adding a keyboard, run:
```bash
cd ~/omarchy-theme-tools && ./install.sh --reconfigure
```

---

## Scripts reference

### `omarchy-theme-kb-apply <#rrggbb> [--verbose]`

Reads `~/.config/omarchy-theme-tools/config.json` and applies the given hex color to all enabled keyboards using their configured driver. This is the single entry point called by the theme-set hook.

```bash
omarchy-theme-kb-apply "#7c3aed"
omarchy-theme-kb-apply "#7c3aed" --verbose
```

### `via-custom-rgb`

Low-level script for controlling VIA custom menu keyboards directly.

```bash
via-custom-rgb -c "#7c3aed"          # set color
via-custom-rgb -c "#7c3aed" -b 150   # set color with brightness
via-custom-rgb --off                  # turn off
via-custom-rgb --status               # show current state
via-custom-rgb -c "#7c3aed" --no-save # set without saving to EEPROM
```

Reads keyboard definitions from `~/.local/share/omarchy-theme-tools/keyboards/supported.json` at runtime.

**Permissions:** Requires HID access (`/dev/hidraw*`). If the udev rule installed by `install.sh` is not active, run from a terminal with explicit elevation:

```bash
via-custom-rgb --sudo -c "#7c3aed"
omarchy-theme-kb-apply "#7c3aed" --sudo
```

The `theme-set` hook intentionally does not pass `--sudo`, because Omarchy runs hooks non-interactively and redirects their output. Hook diagnostics are written to `~/.cache/omarchy-theme-tools/theme-set.log`.

### `omarchy-theme-from-wallpaper <wallpaper-path> [theme-name]`

Generate a complete Omarchy theme from a wallpaper image using matugen.

```bash
omarchy-theme-from-wallpaper ~/Pictures/forest.jpg forest
omarchy-theme-from-wallpaper ~/Downloads/abstract.png  # name derived from filename
```

This creates a new theme at `~/.config/omarchy/themes/<theme-name>/` with:
- `colors.toml` — full Material You color palette
- `backgrounds/1-wallpaper.*` — the wallpaper

Then applies the theme (including keyboard color and matugen templates).

---

## Config file

`~/.config/omarchy-theme-tools/config.json` is written by `install.sh` and controls which keyboards are active.

```json
{
  "version": 1,
  "keyboards": [
    {
      "name": "Epomaker Split 70",
      "driver": "via-custom-rgb",
      "enabled": true
    },
    {
      "name": "Keychron Q8",
      "driver": "vitaly",
      "vitaly_id": 385,
      "enabled": true
    }
  ],
  "matugen": { "enabled": true }
}
```

- Set `"enabled": false` to disable a keyboard without removing it.
- `vitaly` driver requires `vitaly_id` (from `vitaly devices`).
- `via-custom-rgb` driver uses `keyboards/supported.json` for hardware details.

---

## Re-configure

After connecting a new keyboard, re-run keyboard detection without reinstalling files:

```bash
cd ~/omarchy-theme-tools
./install.sh --reconfigure
```

---

## Dry run

Preview what the installer would do without making any changes:

```bash
./install.sh --dry-run
./install.sh --reconfigure --dry-run
```
