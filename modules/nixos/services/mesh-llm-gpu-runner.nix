# GitHub runner for the private kleinbem/mesh-llm-gpu repo (mesh-llm GPU tests
# and on-demand builds). Never attach it to a public repo.
# To enable: a fine-grained PAT for that repo only (Administration: read and
# write) as mesh_llm_gpu_runner_pat in nix/per-host/orin-nano.yaml. Orin only:
# it relaxes the sandbox for the Jetson GPU nodes.
{
  config,
  lib,
  pkgs,
  secretFile,
  ...
}:

let
  cfg = config.my.services.meshLlmGpuRunner;
  # Markers the runner's jobs write (group-writable for the runner only), and
  # the window's own state (root only).
  buildWindowDir = "/run/mesh-llm-build-window";
  buildWindowState = "/run/mesh-llm-build-window-state";
  runnerWorkDir = "/mnt/data/github-runner/mesh-llm-gpu";
in
{
  options.my.services.meshLlmGpuRunner.enable =
    lib.mkEnableOption "the GitHub runner for the mesh-llm GPU tests (kleinbem/mesh-llm-gpu)";

  config = lib.mkIf cfg.enable {
    sops.secrets.mesh_llm_gpu_runner_pat.sopsFile = secretFile "nix/per-host/orin-nano.yaml";

    services.github-runners.mesh-llm-gpu = {
      enable = true;
      url = "https://github.com/kleinbem/mesh-llm-gpu";
      tokenFile = config.sops.secrets.mesh_llm_gpu_runner_pat.path;
      extraLabels = [
        "orin"
        "cuda"
      ];
      replace = true;
      # A fresh registration and work directory for every job.
      ephemeral = true;
      # On the SSD: the default (/run) is a 1.9 GB tmpfs that a nixpkgs
      # checkout fills, and the node can't start while /run is full.
      workDir = runnerWorkDir;
      user = "mesh-llm-gpu-runner";
      group = "mesh-llm-gpu-runner";
      # Besides the module's bash, coreutils, git and nix: the canary script's
      # tools, and nvidia-smi (l4t-nvml), from which MeshLLM learns the GPU's
      # CUDA architecture; without it the CUDA runtime is rejected.
      extraPackages = with pkgs; [
        curl
        gawk
        gnugrep
        gnused
        jq
        nvidia-jetpack.l4t-nvml
        python3
      ];
      serviceOverrides = {
        # CUDA on Jetson goes through /dev/nvmap and the nvgpu nodes; a device
        # allow list blocks it silently (CPU fallback), as with services.mesh-llm.
        PrivateDevices = false;
        DeviceAllow = lib.mkForce [ ];
        ProtectClock = false;
        PrivateUsers = false;
        SupplementaryGroups = [
          "video"
          "mesh-llm-build-window"
        ];
        # The nightly writes its end marker here (build window below).
        ReadWritePaths = [ buildWindowDir ];
      };
    };

    # The Orin's builds and the MeshLLM node don't fit into 8 GB together: on
    # the GPU the node's model is pinned unified memory (5.7 GB with
    # Qwen3-4B), and the CUDA build was OOM-killed on 2026-10-31. So a build
    # job opens a window: its first step writes `start` (the node stops), its
    # last step `done` (the node starts again). Jobs open it themselves
    # because GitHub starts the nightly schedule hours late and manual runs
    # come at any time. A fallback at 23:30 UTC starts the node if a job died
    # without writing `done`, unless a job is still running. Only a node the
    # window stopped is started again: one stopped by hand stays off.
    users = {
      groups.mesh-llm-build-window = { };
      # Manual builds take the window's lock (.just/orin.just test-mesh/build-mesh).
      users.${config.my.username}.extraGroups = [ "mesh-llm-build-window" ];
      users.mesh-llm-gpu-runner = {
        isSystemUser = true;
        group = "mesh-llm-gpu-runner";
      };
      groups.mesh-llm-gpu-runner = { };
    };
    systemd = {
      tmpfiles.settings."10-mesh-llm-build-window" = {
        ${buildWindowDir}.d = {
          mode = "0770";
          user = "root";
          group = "mesh-llm-build-window";
        };
        "/run/mesh-llm-build-window-lock".d = {
          mode = "0750";
          user = "root";
          group = "mesh-llm-build-window";
        };
        "/run/mesh-llm-build-window-lock/manual.lock".f = {
          mode = "0660";
          user = "root";
          group = "mesh-llm-build-window";
        };
        ${buildWindowState}.d = {
          mode = "0700";
          user = "root";
          group = "root";
        };
      };
      services = {
        # A deploy (comin switch) must not start the stopped node in the
        # middle of a build: it did twice on 2026-10-31, and the build was
        # OOM-killed. So a switch leaves the node alone; it picks up a changed
        # unit when the window closes (or on a manual restart).
        mesh-llm.restartIfChanged = false;
        mesh-llm-build-window-start = {
          description = "Stop the MeshLLM node for a GPU runner build";
          serviceConfig.Type = "oneshot";
          script = ''
            rm -f ${buildWindowDir}/start ${buildWindowDir}/done
            touch ${buildWindowState}/open
            if systemctl is-active --quiet mesh-llm.service; then
              touch ${buildWindowState}/stopped
              systemctl stop mesh-llm.service
            fi
          '';
        };
        mesh-llm-build-window-end = {
          description = "Start the MeshLLM node again after a GPU runner build";
          serviceConfig.Type = "oneshot";
          path = [ pkgs.util-linux ];
          script = ''
            had_done=0
            if [ -e ${buildWindowDir}/done ]; then
              had_done=1
              rm -f ${buildWindowDir}/done
            fi
            # Set only by the fallback, and only for this run: a window that
            # opened after its check belongs to a new build.
            reopened=0
            if [ -e ${buildWindowState}/fallback-check ]; then
              if [ ${buildWindowState}/open -nt ${buildWindowState}/fallback-check ]; then
                reopened=1
              fi
              rm -f ${buildWindowState}/fallback-check
            fi
            # A manual build (.just/lib/mesh-build-window.sh) holds this lock
            # and restarts the node itself when it ends. Held through the
            # restart, so a new manual build waits and then stops it again.
            exec 9>/run/mesh-llm-build-window-lock/manual.lock
            if ! flock -n -x 9; then
              echo "manual build still running; it restarts mesh-llm"
              exit 0
            fi
            # Manual builds started before the lock moved hold the old path.
            if [ -e ${buildWindowDir}/manual.lock ]; then
              exec 8>${buildWindowDir}/manual.lock
              if ! flock -n -x 8; then
                echo "manual build still running; it restarts mesh-llm"
                exit 0
              fi
            fi
            if [ "$had_done" -eq 0 ] && [ "$reopened" -eq 1 ]; then
              echo "new build window opened after fallback check; leaving mesh-llm stopped"
              exit 0
            fi
            rm -f ${buildWindowState}/open
            if [ -e ${buildWindowState}/stopped ]; then
              systemctl restart mesh-llm.service
              rm -f ${buildWindowState}/stopped
            fi
          '';
        };
        mesh-llm-build-window-fallback = {
          description = "Start the MeshLLM node if a GPU runner build died in its window";
          serviceConfig.Type = "oneshot";
          path = [ pkgs.procps ];
          # Not while a job still runs: it needs the window open.
          script = ''
            if ! pgrep -x Runner.Worker >/dev/null; then
              touch ${buildWindowState}/fallback-check
              systemctl start mesh-llm-build-window-end.service
            fi
          '';
        };
      };
      paths = {
        mesh-llm-build-window-start = {
          wantedBy = [ "paths.target" ];
          pathConfig.PathExists = "${buildWindowDir}/start";
        };
        mesh-llm-build-window-end = {
          wantedBy = [ "paths.target" ];
          pathConfig.PathExists = "${buildWindowDir}/done";
        };
      };
      timers.mesh-llm-build-window-fallback = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = "*-*-* 23:30:00 UTC";
      };
    };

    nix.settings = {
      # Builds go to the SSD: /tmp is in RAM on this 8 GB host.
      build-dir = "/mnt/data/nix-build";
      # Parallel CUDA builds don't fit into 8 GB (core.nix allows 3 jobs).
      max-jobs = lib.mkForce 1;
      cores = lib.mkDefault 2;
    };
    systemd.tmpfiles.settings."10-mesh-llm-gpu-build-dir" = {
      "/mnt/data/nix-build".d = {
        mode = "0755";
        user = "root";
        group = "root";
      };
      ${runnerWorkDir}.d = {
        mode = "0700";
        user = "mesh-llm-gpu-runner";
        group = "mesh-llm-gpu-runner";
      };
    };
  };
}
