# Workstation disk hygiene for nixos-nvme:
# - Park Hugging Face model caches on /mnt/data (2 TB SSD, outside the legacy
#   /home backup) so multi-GB incompressible weights stay off the 607 GiB /home.
# - Weekly low-priority reaper for Rust target dirs untouched for >14 days in
#   ~/Develop, ~/.cache/*-target and ~/.cache/cargo-targets/*, so abandoned
#   agent workspaces never fill /home again.
{ config, pkgs, ... }:
let
  reapScript = pkgs.writeShellApplication {
    name = "cargo-target-reaper";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.util-linux
    ];
    text = ''
      set -euo pipefail
      home_dir="${config.home.homeDirectory}"

      reap() {
        local dir=$1 recent lock
        [ -d "$dir" ] && [ ! -L "$dir" ] || return 0
        recent=$(find "$dir" -mtime -14 -print -quit) || return 0
        [ -z "$recent" ] || return 0
        for lock in "$dir/.cargo-lock" "$dir/debug/.cargo-lock" "$dir/release/.cargo-lock"; do
          if [ -e "$lock" ] && ! flock -n "$lock" true; then
            return 0
          fi
        done
        echo "Removing stale Cargo target dir: $dir"
        rm -rf -- "$dir" || echo "Could not remove all of $dir" >&2
      }

      # Repos and their <repo>.ws/ workspaces. Other build systems have target/
      # dirs too: only take one with cargo's CACHEDIR.TAG next to a Cargo.toml.
      # Skip NixOS/ (huge nixpkgs checkout with no local Rust builds).
      while IFS= read -r -d "" dir; do
        if [ -f "$dir/CACHEDIR.TAG" ] && [ -f "''${dir%/*}/Cargo.toml" ]; then
          reap "$dir"
        fi
      done < <(
        find "$home_dir/Develop/github.com" \
          \( -path "$home_dir/Develop/github.com/NixOS" -o -name .git -o -name .jj -o -name node_modules \) -prune \
          -o -type d -name target -prune -print0
      )

      # Standalone CARGO_TARGET_DIR caches.
      shopt -s nullglob
      for dir in "$home_dir/.cache/"*-target "$home_dir/.cache/cargo-targets/"*; do
        reap "$dir"
      done
    '';
  };
in
{
  home.sessionVariables = {
    HF_HOME = "/mnt/data/cache/huggingface";
  };

  systemd.user.services.cargo-target-reaper = {
    Unit.Description = "Prune stale Rust target artifacts and standalone CARGO_TARGET_DIR caches";
    Service = {
      Type = "oneshot";
      ExecStart = "${reapScript}/bin/cargo-target-reaper";
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUSchedulingPolicy = "idle";
    };
  };

  systemd.user.timers.cargo-target-reaper = {
    Unit.Description = "Weekly sweep of stale Cargo build caches";
    Timer = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "2h";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
