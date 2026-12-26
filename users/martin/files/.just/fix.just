# `os fix::*` — quick fixes for known recurring issues.

# Fix YubiKey/Smartcard issues (restart pcscd & agents).
yubikey:
    pkill lxqt-openssh-askpass || true
    gpgconf --kill gpg-agent || true
    sudo systemctl restart pcscd

# Fix Chrome — restart Chrome + YubiKey agents.
# Leaves gnome-shell alone: on Wayland, killing it ends the whole session.
chrome:
    #!/usr/bin/env bash
    set -euo pipefail
    # Verify sudo upfront so a failed auth does not leave Chrome closed.
    sudo -v
    # [g]: the pattern must not match this recipe's own shell line.
    pkill -f '[g]oogle-chrome' || true
    for _ in $(seq 1 20); do
        pgrep -f '[g]oogle-chrome' >/dev/null || break
        sleep 0.25
    done
    just --justfile "{{source_file()}}" yubikey
    nohup google-chrome-stable >/dev/null 2>&1 &
