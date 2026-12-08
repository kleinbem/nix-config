# Workstation disk hygiene for nixos-nvme:
# - Park Hugging Face model caches on /mnt/data (2 TB SSD, outside the legacy
#   /home backup) so multi-GB incompressible weights stay off the 607 GiB /home.
# - Weekly low-priority reaper for Rust build artifacts untouched for >14 days
#   in ~/Develop and standalone ~/.cache/*-target / ~/.cache/cargo-targets/*
#   dirs so abandoned agent workspaces never fill /home again.
{ config, pkgs, ... }:
let
  reapScript = pkgs.writeShellApplication {
    name = "cargo-target-reaper";
    runtimeInputs = [
      pkgs.cargo
      pkgs.cargo-sweep
      pkgs.coreutils
      pkgs.findutils
      pkgs.util-linux
    ];
    text = ''
      set -euo pipefail
      home_dir="${config.home.homeDirectory}"

      # Sweep stale Cargo artifacts inside active repos and sibling <repo>.ws/
      # workspaces (non-hidden; omit --hidden so .git/.jj trees are skipped).
      # Skip NixOS/ (huge nixpkgs checkout with no local Rust builds).
      if [ -d "$home_dir/Develop/github.com" ]; then
        targets=()
        for org in "$home_dir/Develop/github.com"/*; do
          [ -d "$org" ] || continue
          [ "$(basename "$org")" = "NixOS" ] && continue
          targets+=("$org")
        done
        if [ "''${#targets[@]}" -gt 0 ]; then
          cargo-sweep sweep --time 14 --recursive "''${targets[@]}" || true
        fi
      fi

      # cargo-sweep only visits dirs with a Cargo.toml, so prune standalone
      # CARGO_TARGET_DIR caches under ~/.cache once idle for >14 days.
      shopt -s nullglob
      for dir in "$home_dir/.cache/"*-target "$home_dir/.cache/cargo-targets/"*; do
        [ -d "$dir" ] && [ ! -L "$dir" ] || continue
        recent=$(find "$dir" -mtime -14 -print -quit) || continue
        if [ -n "$recent" ]; then
          continue
        fi
        locked=0
        for lock in "$dir/.cargo-lock" "$dir/debug/.cargo-lock" "$dir/release/.cargo-lock"; do
          if [ -e "$lock" ] && ! flock -n "$lock" true; then
            locked=1
            break
          fi
        done
        [ "$locked" -eq 0 ] || continue
        echo "Removing stale Cargo target cache: $dir"
        rm -rf -- "$dir"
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
