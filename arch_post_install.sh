#!/usr/bin/env bash
# =============================================================================
#  Arch Linux Post-Install Script
#  Target: Lenovo ThinkPad L460 | i5-6200U | Intel HD 520 | btrfs
# =============================================================================

set -euo pipefail

# ── Colours ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}${BOLD}[INFO]${RESET}  $*"; }
ok()      { echo -e "${GREEN}${BOLD}[ OK ]${RESET}  $*"; }
warn()    { echo -e "${YELLOW}${BOLD}[WARN]${RESET}  $*"; }
die()     { echo -e "${RED}${BOLD}[FAIL]${RESET}  $*" >&2; exit 1; }
section() { echo -e "\n${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; \
            echo -e "${BOLD}${CYAN}  $*${RESET}"; \
            echo -e "${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; }

# ── Safety checks ─────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && die "Run as root (sudo $0)"
command -v yay &>/dev/null || die "yay not found — install it first"

# =============================================================================
section "1 · System Update"
# =============================================================================

info "Full system upgrade..."
pacman -Syu --noconfirm
ok "System up to date"

# =============================================================================
section "2 · CPU & Power Management"
# =============================================================================

info "Installing Intel microcode + power tools..."
pacman -S --noconfirm --needed \
    intel-ucode \
    thermald \
    powertop \
    tlp \
    tlp-rdw \
    acpi \
    acpi_call \
    acpid

# TLP — ThinkPad-specific config
info "Configuring TLP for ThinkPad..."
cat > /etc/tlp.conf.d/thinkpad-l460.conf << 'EOF'
# ThinkPad L460 TLP tuning
TLP_ENABLE=1
TLP_DEFAULT_MODE=AC

CPU_SCALING_GOVERNOR_ON_AC=powersave
CPU_SCALING_GOVERNOR_ON_BAT=powersave

CPU_ENERGY_PERF_POLICY_ON_AC=balance_performance
CPU_ENERGY_PERF_POLICY_ON_BAT=power

CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=0

# ThinkPad battery charge thresholds (requires acpi_call or tp_smapi)
START_CHARGE_THRESH_BAT0=40
STOP_CHARGE_THRESH_BAT0=80

RUNTIME_PM_ON_AC=auto
RUNTIME_PM_ON_BAT=auto

WIFI_PWR_ON_BAT=on
EOF

systemctl enable --now tlp
systemctl enable --now thermald
systemctl enable --now acpid
ok "Power management configured"

# =============================================================================
section "3 · Intel HD Graphics (Skylake / HD 520)"
# =============================================================================

info "Installing Intel graphics stack..."
pacman -S --noconfirm --needed \
    mesa \
    lib32-mesa \
    vulkan-intel \
    lib32-vulkan-intel \
    intel-media-driver \
    libva-utils \
    libvdpau \
    vdpauinfo \
    xf86-video-intel

info "Setting Intel DRI3 + TearFree Xorg config..."
mkdir -p /etc/X11/xorg.conf.d
cat > /etc/X11/xorg.conf.d/20-intel.conf << 'EOF'
Section "Device"
    Identifier  "Intel HD Graphics"
    Driver      "intel"
    Option      "DRI"           "3"
    Option      "TearFree"      "true"
    Option      "AccelMethod"   "sna"
EndSection
EOF

info "Setting LIBVA / VDPAU env vars system-wide..."
cat > /etc/environment.d/50-intel-va.conf << 'EOF'
LIBVA_DRIVER_NAME=iHD
VDPAU_DRIVER=va_gl
EOF

ok "Intel graphics configured"

# =============================================================================
section "4 · btrfs Maintenance"
# =============================================================================

info "Installing btrfs tools..."
pacman -S --noconfirm --needed \
    btrfs-progs \
    snapper \
    snap-pac \
    grub-btrfs

info "Enabling btrfs scrub timer (weekly on /)..."
systemctl enable --now btrfs-scrub@-.timer

info "Enabling grub-btrfsd for snapshot boot entries..."
systemctl enable --now grub-btrfsd

# Snapper config for root — only if /.snapshots doesn't already exist
if ! snapper list-configs 2>/dev/null | grep -q "^root"; then
    info "Creating snapper config for root subvolume..."
    snapper -c root create-config /
    # Sensible retention defaults
    snapper -c root set-config \
        "TIMELINE_CREATE=yes" \
        "TIMELINE_CLEANUP=yes" \
        "NUMBER_LIMIT=5" \
        "NUMBER_LIMIT_IMPORTANT=10" \
        "TIMELINE_LIMIT_HOURLY=5" \
        "TIMELINE_LIMIT_DAILY=7" \
        "TIMELINE_LIMIT_WEEKLY=2" \
        "TIMELINE_LIMIT_MONTHLY=1" \
        "TIMELINE_LIMIT_YEARLY=0"
    systemctl enable --now snapper-timeline.timer
    systemctl enable --now snapper-cleanup.timer
    ok "Snapper configured"
else
    warn "Snapper root config already exists — skipping"
fi

# =============================================================================
section "5 · ThinkPad Hardware Extras"
# =============================================================================

info "Installing ThinkPad-specific tools..."
pacman -S --noconfirm --needed \
    tp_smapi \
    hdparm \
    smartmontools

# TrackPoint and touchpad
info "Configuring TrackPoint + touchpad via libinput..."
cat > /etc/X11/xorg.conf.d/40-libinput.conf << 'EOF'
Section "InputClass"
    Identifier      "ThinkPad TrackPoint"
    MatchIsPointer  "on"
    Driver          "libinput"
    Option          "AccelSpeed"    "-0.5"
EndSection

Section "InputClass"
    Identifier      "ThinkPad TouchPad"
    MatchIsTouchpad "on"
    Driver          "libinput"
    Option          "Tapping"           "on"
    Option          "TappingDrag"       "on"
    Option          "NaturalScrolling"  "on"
    Option          "DisableWhileTyping" "on"
EndSection
EOF

ok "ThinkPad hardware extras done"

# =============================================================================
section "6 · Audio"
# =============================================================================

info "Installing PipeWire audio stack..."
pacman -S --noconfirm --needed \
    pipewire \
    pipewire-alsa \
    pipewire-pulse \
    pipewire-jack \
    wireplumber \
    pavucontrol

# Enable for the current user if running via sudo
if [[ -n "${SUDO_USER:-}" ]]; then
    sudo -u "$SUDO_USER" systemctl --user enable --now pipewire pipewire-pulse wireplumber
    ok "PipeWire enabled for $SUDO_USER"
else
    warn "Run 'systemctl --user enable --now pipewire pipewire-pulse wireplumber' as your user"
fi

# =============================================================================
section "7 · Networking & Bluetooth"
# =============================================================================

info "Installing NetworkManager + Bluetooth..."
pacman -S --noconfirm --needed \
    networkmanager \
    network-manager-applet \
    bluez \
    bluez-utils \
    blueman

systemctl enable --now NetworkManager
systemctl enable --now bluetooth
ok "Network & Bluetooth enabled"

# =============================================================================
section "8 · Fonts & Desktop Basics"
# =============================================================================

info "Installing font stack + common desktop tools..."
pacman -S --noconfirm --needed \
    noto-fonts \
    noto-fonts-cjk \
    noto-fonts-emoji \
    ttf-liberation \
    ttf-dejavu \
    ttf-jetbrains-mono \
    xdg-utils \
    xdg-user-dirs \
    gvfs \
    udisks2 \
    upower \
    polkit \
    xclip \
    xdotool

xdg-user-dirs-update &>/dev/null || true
ok "Fonts & desktop basics installed"

# =============================================================================
section "9 · AUR Packages (via yay)"
# =============================================================================

# Drop to the invoking user for yay (yay must NOT run as root)
if [[ -z "${SUDO_USER:-}" ]]; then
    warn "Cannot determine non-root user — skipping AUR packages"
    warn "Run manually: yay -S --noconfirm tlpui throttled"
else
    info "Installing AUR extras as $SUDO_USER..."
    sudo -u "$SUDO_USER" yay -S --noconfirm --needed \
        tlpui \
        throttled          # fix CPU throttling on Skylake ThinkPads

    # Enable throttled (fixes PL1/PL2 power-limit bug on this CPU)
    systemctl enable --now lenovo_fix || true
    ok "AUR packages installed"
fi

# =============================================================================
section "10 · initramfs & GRUB Rebuild"
# =============================================================================

info "Regenerating initramfs (includes intel-ucode)..."
mkinitcpio -P

info "Updating GRUB..."
grub-mkconfig -o /boot/grub/grub.cfg

ok "Boot config updated"

# =============================================================================
section "Done!"
# =============================================================================

echo -e """
${GREEN}${BOLD}All done. Reboot to apply everything.${RESET}

  ${BOLD}Post-reboot checklist:${RESET}
  • Verify microcode:  grep microcode /proc/cpuinfo
  • Check VA-API:      vainfo
  • Check TLP status:  sudo tlp-stat -s
  • Check btrfs scrub: sudo btrfs scrub status /
  • Snapper test snap: sudo snapper -c root create --description 'baseline'
  • Run powertop:      sudo powertop (auto-tune on bat: sudo powertop --auto-tune)
"""
