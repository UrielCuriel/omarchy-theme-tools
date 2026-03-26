#!/bin/bash
# install.sh - Install omarchy-theme-tools
#
# Flags:
#   --reconfigure   Skip file installation; only re-detect keyboards and update config.json
#   --dry-run       Print what would happen without making any changes

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RECONFIGURE=false
DRY_RUN=false

for arg in "$@"; do
  case "$arg" in
    --reconfigure) RECONFIGURE=true ;;
    --dry-run)     DRY_RUN=true ;;
    *) echo "Unknown argument: $arg"; echo "Usage: $0 [--reconfigure] [--dry-run]"; exit 1 ;;
  esac
done

TODAY=$(date +%Y%m%d)

# ── Helpers ──────────────────────────────────────────────────────────────────

log()  { echo "$*"; }
warn() { echo "[WARN] $*"; }
ok()   { echo "[OK]  $*"; }
err()  { echo "[ERR] $*" >&2; }

dry_or_run() {
  if $DRY_RUN; then
    echo "  [dry-run] $*"
  else
    "$@"
  fi
}

install_file() {
  local src="$1"
  local dst="$2"
  local chmod_arg="${3:-}"

  if [[ ! -f "$src" ]]; then
    warn "source not found, skipping: $src"
    return
  fi

  if $DRY_RUN; then
    echo "  [dry-run] install $src -> $dst${chmod_arg:+ (chmod $chmod_arg)}"
    return
  fi

  mkdir -p "$(dirname "$dst")"

  # Backup if destination exists and differs
  if [[ -f "$dst" ]] && ! diff -q "$src" "$dst" >/dev/null 2>&1; then
    cp "$dst" "${dst}.bak.${TODAY}"
    echo "  Backed up: ${dst}.bak.${TODAY}"
  fi

  cp "$src" "$dst"
  if [[ -n "$chmod_arg" ]]; then
    chmod "$chmod_arg" "$dst"
  fi
}

install_dir() {
  local src_dir="$1"
  local dst_dir="$2"
  local chmod_arg="${3:-}"

  if [[ ! -d "$src_dir" ]]; then
    warn "source dir not found, skipping: $src_dir"
    return
  fi

  if $DRY_RUN; then
    echo "  [dry-run] install $src_dir/* -> $dst_dir/${chmod_arg:+ (chmod $chmod_arg)}"
    return
  fi

  mkdir -p "$dst_dir"
  for f in "$src_dir"/*; do
    [[ -f "$f" ]] || continue
    install_file "$f" "$dst_dir/$(basename "$f")" "$chmod_arg"
  done
}

# ── Step 1: Dependency checks ─────────────────────────────────────────────────

log ""
log "=== Step 1: Checking dependencies ==="

MATUGEN_OK=true
VITALY_OK=true
HIDAPI_OK=true

if ! command -v python3 >/dev/null 2>&1; then
  err "python3 is required but not found. Please install python3."
  exit 1
fi
ok "python3 found: $(python3 --version)"

if ! command -v matugen >/dev/null 2>&1; then
  warn "matugen not found. Install it for wallpaper-based theme generation."
  MATUGEN_OK=false
else
  ok "matugen found: $(matugen --version 2>/dev/null || echo 'ok')"
fi

if ! command -v vitaly >/dev/null 2>&1; then
  warn "vitaly not found. Install it for Vial-compatible keyboards (e.g. Keychron)."
  VITALY_OK=false
else
  ok "vitaly found"
fi

if python3 -c "import hid" 2>/dev/null; then
  ok "python3-hidapi found"
  HIDAPI_OK=true
else
  HIDAPI_OK=false
  # Will install later if needed
fi

# ── Step 2: Keyboard detection ────────────────────────────────────────────────

log ""
log "=== Step 2: Detecting keyboards ==="

DETECTED_KEYBOARDS=()   # JSON objects as strings, collected into config
VIA_KEYBOARD_FOUND=false

# Parse vitaly devices output
# Format: Product name: "Name" id: 12345,
declare -A VITALY_DEVICES  # name -> id

if $VITALY_OK; then
  while IFS= read -r line; do
    if [[ "$line" =~ Product\ name:\ \"(.+)\"\ id:\ ([0-9]+) ]]; then
      vname="${BASH_REMATCH[1]}"
      vid_num="${BASH_REMATCH[2]}"
      VITALY_DEVICES["$vname"]="$vid_num"
    fi
  done < <(vitaly devices 2>/dev/null || true)

  for vname in "${!VITALY_DEVICES[@]}"; do
    vid_num="${VITALY_DEVICES[$vname]}"
    # Check if it has real RGB effects (more than just "0) Disable")
    rgb_list=$(vitaly -i "$vid_num" rgb -l 2>/dev/null || true)
    effect_count=$(echo "$rgb_list" | grep -c ') ' || true)

    if [[ "$effect_count" -gt 1 ]]; then
      # Full Vial RGB keyboard
      log "  Detected (vitaly): $vname (id=$vid_num)"
      if $DRY_RUN; then
        echo "  [dry-run] would add to config: $vname -> vitaly (id=$vid_num)"
      else
        DETECTED_KEYBOARDS+=("{\"name\": \"$vname\", \"driver\": \"vitaly\", \"vitaly_id\": $vid_num, \"enabled\": true}")
      fi
    else
      # Candidate for via-custom-rgb: check supported.json
      SUPPORTED_JSON="$SCRIPT_DIR/keyboards/supported.json"
      if [[ -f "$SUPPORTED_JSON" ]]; then
        # Try to match via vitaly's HID enumeration
        # vitaly uses VID/PID; we look up the device name in supported.json
        matched_kb=$(python3 - "$SUPPORTED_JSON" "$vname" << 'PYEOF'
import sys, json
supported_path = sys.argv[1]
name = sys.argv[2]
with open(supported_path) as f:
    data = json.load(f)
for kb in data.get("keyboards", []):
    if kb.get("name", "").lower() == name.lower():
        print(json.dumps(kb))
        sys.exit(0)
sys.exit(1)
PYEOF
        ) || true
        if [[ -n "$matched_kb" ]]; then
          log "  Detected (via-custom-rgb): $vname"
          VIA_KEYBOARD_FOUND=true
          if $DRY_RUN; then
            echo "  [dry-run] would add to config: $vname -> via-custom-rgb"
          else
            DETECTED_KEYBOARDS+=("{\"name\": \"$vname\", \"driver\": \"via-custom-rgb\", \"enabled\": true}")
          fi
        else
          log "  Detected by vitaly (Disable-only): $vname — not in supported.json, skipping"
        fi
      fi
    fi
  done
else
  log "  vitaly not available, skipping vitaly detection"
fi

# Also check /dev/hidraw* directly against supported.json for VIA keyboards
# not detected by vitaly
if [[ -f "$SCRIPT_DIR/keyboards/supported.json" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    name=$(echo "$line" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('name',''))" 2>/dev/null || true)
    vid=$(echo "$line"  | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('vid',''))"  2>/dev/null || true)
    pid=$(echo "$line"  | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('pid',''))"  2>/dev/null || true)
    [[ -z "$vid" || -z "$pid" ]] && continue
    # Normalize: strip 0x, lowercase
    vid_norm=$(echo "$vid" | sed 's/0x//I' | tr '[:upper:]' '[:lower:]')
    pid_norm=$(echo "$pid" | sed 's/0x//I' | tr '[:upper:]' '[:lower:]')
    # Check if already in detected list (by name)
    already=false
    for entry in "${DETECTED_KEYBOARDS[@]:-}"; do
      if echo "$entry" | grep -q "\"$name\""; then
        already=true; break
      fi
    done
    $already && continue
    # Check if hidraw device with matching VID/PID exists
    for hidraw in /dev/hidraw* 2>/dev/null; do
      [[ -e "$hidraw" ]] || continue
      udev_info=$(udevadm info --query=all --name="$hidraw" 2>/dev/null || true)
      udev_lower=$(echo "$udev_info" | tr '[:upper:]' '[:lower:]')
      if echo "$udev_lower" | grep -q "id_vendor_id=$vid_norm" && \
         echo "$udev_lower" | grep -q "id_model_id=$pid_norm"; then
        log "  Detected (hidraw/via-custom-rgb): $name ($hidraw)"
        VIA_KEYBOARD_FOUND=true
        if $DRY_RUN; then
          echo "  [dry-run] would add to config: $name -> via-custom-rgb"
        else
          DETECTED_KEYBOARDS+=("{\"name\": \"$name\", \"driver\": \"via-custom-rgb\", \"enabled\": true}")
        fi
        break
      fi
    done
  done < <(python3 - "$SCRIPT_DIR/keyboards/supported.json" << 'PYEOF'
import sys, json
with open(sys.argv[1]) as f:
    data = json.load(f)
for kb in data.get("keyboards", []):
    print(json.dumps(kb))
PYEOF
  )
fi

if $VIA_KEYBOARD_FOUND && ! $HIDAPI_OK; then
  log ""
  log "  VIA custom menu keyboard detected. Installing python3 hidapi..."
  dry_or_run pip install hidapi --quiet
  if python3 -c "import hid" 2>/dev/null; then
    ok "python3-hidapi installed"
    HIDAPI_OK=true
  else
    warn "hidapi install may have failed. Try: pip install hidapi"
  fi
fi

if [[ ${#DETECTED_KEYBOARDS[@]:-0} -eq 0 ]]; then
  log "  No keyboards detected automatically."
  log "  You can manually edit ~/.config/omarchy-theme-tools/config.json after install."
fi

# ── Step 3: Write config.json ─────────────────────────────────────────────────

log ""
log "=== Step 3: Writing config.json ==="

CONFIG_DIR="$HOME/.config/omarchy-theme-tools"
CONFIG_FILE="$CONFIG_DIR/config.json"
MATUGEN_ENABLED=$([[ "$MATUGEN_OK" == "true" ]] && echo "true" || echo "false")

if $DRY_RUN; then
  echo "  [dry-run] would write $CONFIG_FILE"
  echo "  Keyboards that would be configured:"
  for kb in "${DETECTED_KEYBOARDS[@]:-}"; do
    echo "    $kb"
  done
else
  mkdir -p "$CONFIG_DIR"

  # Build keyboards JSON array
  kb_array=""
  sep=""
  for kb in "${DETECTED_KEYBOARDS[@]:-}"; do
    kb_array="${kb_array}${sep}    ${kb}"
    sep=$',\n'
  done

  cat > "$CONFIG_FILE" << JSONEOF
{
  "version": 1,
  "keyboards": [
$(echo "$kb_array")
  ],
  "matugen": { "enabled": $MATUGEN_ENABLED }
}
JSONEOF
  ok "config.json written: $CONFIG_FILE"
fi

# ── Step 4: Install files ─────────────────────────────────────────────────────

if $RECONFIGURE; then
  log ""
  log "=== Skipping file installation (--reconfigure) ==="
else
  log ""
  log "=== Step 4: Installing files ==="

  # bin/ scripts
  install_file "$SCRIPT_DIR/bin/via-custom-rgb" \
    "$HOME/.local/bin/via-custom-rgb" "+x"
  ok "via-custom-rgb             -> ~/.local/bin/"

  install_file "$SCRIPT_DIR/bin/omarchy-theme-kb-apply" \
    "$HOME/.local/bin/omarchy-theme-kb-apply" "+x"
  ok "omarchy-theme-kb-apply     -> ~/.local/bin/"

  install_file "$SCRIPT_DIR/bin/omarchy-theme-from-wallpaper" \
    "$HOME/.local/bin/omarchy-theme-from-wallpaper" "+x"
  ok "omarchy-theme-from-wallpaper -> ~/.local/bin/"

  # matugen config.toml
  install_file "$SCRIPT_DIR/matugen/config.toml" \
    "$HOME/.config/matugen/config.toml"
  ok "matugen config.toml        -> ~/.config/matugen/"

  # matugen templates
  install_dir "$SCRIPT_DIR/matugen/templates" \
    "$HOME/.config/matugen/templates"
  ok "matugen templates          -> ~/.config/matugen/templates/"

  # hook
  install_file "$SCRIPT_DIR/hooks/theme-set" \
    "$HOME/.config/omarchy/hooks/theme-set" "+x"
  ok "hook theme-set             -> ~/.config/omarchy/hooks/"

  # keyboards/supported.json
  install_file "$SCRIPT_DIR/keyboards/supported.json" \
    "$HOME/.local/share/omarchy-theme-tools/keyboards/supported.json"
  ok "supported.json             -> ~/.local/share/omarchy-theme-tools/keyboards/"
fi

# ── Step 5: udev rule ─────────────────────────────────────────────────────────

UDEV_FILE="/etc/udev/rules.d/99-omarchy-keyboards.rules"
HID_KEYBOARDS=()

if [[ -f "$SCRIPT_DIR/keyboards/supported.json" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    vid=$(echo "$line" | python3 -c "import sys,json; d=json.loads(sys.stdin.read()); print(d.get('vid','').lower().replace('0x',''))" 2>/dev/null || true)
    pid=$(echo "$line" | python3 -c "import sys,json; d=json.loads(sys.stdin.read()); print(d.get('pid','').lower().replace('0x',''))" 2>/dev/null || true)
    [[ -n "$vid" && -n "$pid" ]] && HID_KEYBOARDS+=("$vid:$pid")
  done < <(python3 -c "
import sys, json
with open('$SCRIPT_DIR/keyboards/supported.json') as f:
    data = json.load(f)
for kb in data.get('keyboards', []):
    print(json.dumps(kb))
")
fi

if [[ ${#HID_KEYBOARDS[@]} -gt 0 ]]; then
  log ""
  log "=== Step 5: Writing udev rule ==="

  if $DRY_RUN; then
    echo "  [dry-run] would write $UDEV_FILE:"
    for entry in "${HID_KEYBOARDS[@]}"; do
      vid="${entry%%:*}"
      pid="${entry##*:}"
      echo "    SUBSYSTEM==\"hidraw\", ATTRS{idVendor}==\"$vid\", ATTRS{idProduct}==\"$pid\", MODE=\"0666\", TAG+=\"uaccess\""
    done
  else
    UDEV_CONTENT=""
    for entry in "${HID_KEYBOARDS[@]}"; do
      vid="${entry%%:*}"
      pid="${entry##*:}"
      UDEV_CONTENT+="SUBSYSTEM==\"hidraw\", ATTRS{idVendor}==\"$vid\", ATTRS{idProduct}==\"$pid\", MODE=\"0666\", TAG+=\"uaccess\"\n"
    done

    if sudo tee "$UDEV_FILE" > /dev/null << UDEVEOF
$(printf "$UDEV_CONTENT")
UDEVEOF
    then
      ok "udev rule                  -> $UDEV_FILE"
      sudo udevadm control --reload-rules 2>/dev/null && \
        sudo udevadm trigger 2>/dev/null && \
        log "  udev rules reloaded" || \
        warn "udevadm reload failed (try manually: sudo udevadm control --reload-rules)"
    else
      warn "Could not write udev rule (sudo failed). Add manually:"
      for entry in "${HID_KEYBOARDS[@]}"; do
        vid="${entry%%:*}"
        pid="${entry##*:}"
        echo "  SUBSYSTEM==\"hidraw\", ATTRS{idVendor}==\"$vid\", ATTRS{idProduct}==\"$pid\", MODE=\"0666\", TAG+=\"uaccess\""
      done
      echo "  to $UDEV_FILE"
      echo "  then run: sudo udevadm control --reload-rules && sudo udevadm trigger"
    fi
  fi
fi

# ── Step 6: Summary ───────────────────────────────────────────────────────────

log ""
log "=== Summary ==="
log ""

if ! $RECONFIGURE && ! $DRY_RUN; then
  ok "via-custom-rgb             -> ~/.local/bin/"
  ok "omarchy-theme-kb-apply     -> ~/.local/bin/"
  ok "omarchy-theme-from-wallpaper -> ~/.local/bin/"
  ok "matugen templates          -> ~/.config/matugen/"
  ok "hook theme-set             -> ~/.config/omarchy/hooks/"
  [[ ${#HID_KEYBOARDS[@]} -gt 0 ]] && ok "udev rule                  -> $UDEV_FILE"
fi

if ! $VITALY_OK; then
  warn "vitaly not found          -> install: cargo install vitaly"
fi
if ! $MATUGEN_OK; then
  warn "matugen not found         -> see https://github.com/InioX/matugen"
fi
if ! $HIDAPI_OK; then
  warn "python3-hidapi not installed -> run: pip install hidapi"
fi

log ""
if [[ ${#DETECTED_KEYBOARDS[@]:-0} -gt 0 ]]; then
  log "Keyboards configured:"
  if ! $DRY_RUN; then
    python3 - "$CONFIG_FILE" << 'PYEOF'
import sys, json
with open(sys.argv[1]) as f:
    data = json.load(f)
for kb in data.get("keyboards", []):
    name = kb.get("name", "?")
    driver = kb.get("driver", "?")
    extra = f" (id={kb['vitaly_id']})" if "vitaly_id" in kb else ""
    print(f"  {name}  -> {driver}{extra}")
PYEOF
  fi
else
  log "No keyboards auto-detected."
  log "Edit ~/.config/omarchy-theme-tools/config.json to add keyboards manually."
fi

log ""
log "Run './install.sh --reconfigure' to re-detect keyboards after connecting new ones."
