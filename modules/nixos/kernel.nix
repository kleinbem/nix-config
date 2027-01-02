{ lib, pkgs, ... }:
# Kernel performance and hardware tuning for the AI workstation tier.
# Hardening lives in security/hardening.nix.
{
  boot = {
    kernelModules = [ "tcp_bbr" ];

    kernel.sysctl = {
      # BBR with fq pacing, TCP Fast Open both ways.
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
      "net.ipv4.tcp_fastopen" = 3;

      "kernel.nmi_watchdog" = 1; # recover from hard hangs

      # Memory: zram-first, flush dirty pages early (THP is set via kernelParams,
      # MGLRU via systemd.tmpfiles.rules since /sys/kernel/mm/* are sysfs, not sysctl).
      "vm.swappiness" = lib.mkDefault 150;
      "vm.vfs_cache_pressure" = lib.mkDefault 50;
      "vm.watermark_boost_factor" = 0;
      "vm.dirty_ratio" = 5;
      "vm.dirty_background_ratio" = 2;
    };

    kernelParams = [
      "transparent_hugepage=madvise"
      "nvme_load_type=1"
      "quiet"
      "loglevel=3"
      "systemd.show_status=auto"
      "rd.udev.log_level=3"
      "audit=1" # auditd events (audit.nix)
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isx86 [
      "intel_pstate=active"
      # Avoid forced GuC/HuC override and aggressive display power-saving (PSR/DC),
      # which cause rcs0 GPU hangs and GuC engine reset timeouts on Raptor Lake-P.
      # no-link: Raptor Lake-P i915 PSR/DC hang; no upstream drm/intel issue filed yet.
      "i915.enable_psr=0"
      "i915.enable_dc=0"
      "snd_hda_intel.power_save=0"
      "snd_hda_intel.power_save_controller=N"
      "acpi_osi=Linux"
    ];

    # Early KMS for i915; the module does not exist in the Tegra kernel.
    initrd.kernelModules = lib.optionals pkgs.stdenv.hostPlatform.isx86 [ "i915" ];

    crashDump.enable = true;
  };

  # MGLRU lives in sysfs (/sys/kernel/mm/*), not sysctl; `w` is a no-op if absent.
  systemd.tmpfiles.rules = [ "w /sys/kernel/mm/lru_gen/enabled - - - - 7" ];

  # thermald does not compile on aarch64.
  services.thermald.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isx86;
  services.power-profiles-daemon.enable = lib.mkForce false; # conflicts with thermald
}
