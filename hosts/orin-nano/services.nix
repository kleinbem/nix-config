{
  config,
  lib,
  pkgs,
  myInventory,
  secretFile,
  ...
}:
let
  meshDistillVersion = "0.11.0";
  # Official aarch64 release archive repacked with Nix dynamic linker + libgcc_s
  # via autoPatchelfHook so mesh-llm.service runs mesh-distill with zero local
  # Rust compilation on this 8 GB host and no runtime nix-ld dependency.
  meshDistillArchive = pkgs.stdenvNoCC.mkDerivation {
    pname = "mesh-distill-plugin";
    version = meshDistillVersion;
    src = pkgs.fetchurl {
      url = "https://github.com/Mesh-LLM/distill-plugin/releases/download/v${meshDistillVersion}/mesh-distill-${meshDistillVersion}-aarch64-unknown-linux-gnu.tar.gz";
      hash = "sha256-2AkqCorMZpTBcVietMi+2PFbl8j4XWRXEgUoiYp5OW0=";
    };
    sourceRoot = ".";
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    # Run autoPatchelf explicitly before tar; stdenv executes postFixup before
    # postFixupHooks, which would otherwise archive the unpatched ELF binary.
    dontAutoPatchelf = true;
    installPhase = ''
      mkdir -p $out/share
      cp -r mesh-distill $out/share/mesh-distill
      chmod +x $out/share/mesh-distill/mesh-distill
    '';
    # Keep $out/share/mesh-distill unpacked alongside the tarball so Nix tracks
    # runtime references to glibc and libgcc_s.
    postFixup = ''
      autoPatchelf $out/share/mesh-distill
      tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner \
        -czf $out/mesh-distill.tar.gz -C $out/share mesh-distill
    '';
  };
in
{
  # ─── Virtualization ─────────────────────────────────────────
  containers = lib.mkIf config.my.containers.ollama.enable {
    ollama.config.nixpkgs.config = {
      allowUnfree = true;
      allowUnfreePredicate = _: true;
      allowUnsupportedSystem = true;
    };
  };

  # RTSP creds for Frigate, gated on environmentFile so a camera-less Frigate
  # runs without the key. Create it before setting environmentFile.
  # Format: FRIGATE_RTSP_USER=… / FRIGATE_RTSP_PASSWORD=…
  sops.secrets.frigate_rtsp_env =
    lib.mkIf
      (config.my.containers.frigate.enable && config.my.containers.frigate.environmentFile != null)
      {
        sopsFile = secretFile "nix/per-host/orin-nano.yaml";
      };

  # ─── Frigate data disk (second SSD, nvme1n1) ────────────────
  # Stage-2 unlock for orin_frigate_crypt: with initrdUnlock = false disko
  # emits nothing to open it. Stage 2 because the keyfile is on /nix, inside
  # the Tang-unlocked root. nofail so a missing disk never wedges boot.
  environment.etc.crypttab.text = ''
    orin_frigate_crypt /dev/disk/by-partlabel/disk-second-frigate /nix/persist/etc/crypt/frigate.key luks,discard,nofail,x-systemd.requires=nix.mount,x-systemd.after=nix.mount
  '';

  assertions = [
    {
      assertion = lib.versionAtLeast config.services.mesh-llm.package.version "0.81.0";
      message = "mesh-distill v${meshDistillVersion} requires mesh-llm >= 0.81.0 (got ${config.services.mesh-llm.package.version})";
    }
  ];

  services.mesh-llm.settings = {
    # Hindsight's fact-extraction prompt alone is ~5k tokens; mesh-llm's default
    # left the Orin with a smaller window and every retain was rejected.
    defaults.model_fit.ctx_size = 8192;
    plugin = [
      {
        name = "mesh-distill";
        allow_inference_observation = true;
        settings = {
          jobs_dir = "/mnt/data/mesh-distill/jobs";
          worker_python = "/run/current-system/sw/bin/mesh-distill-python";
          max_temp_celsius = 82;
          max_power_mw = 15000;
          min_free_disk_gib = 8;
          auto_resume_idle_secs = 90;
          max_wall_secs = 7200;
        };
      }
    ];
  };

  # Shared group so both martin (CLI) and mesh-llm.service (DynamicUser=true)
  # can read and write persistent distillation state under /mnt/data/mesh-distill.
  users = {
    groups.mesh-distill = { };
    users.martin.extraGroups = [ "mesh-distill" ];
  };

  systemd.services.mesh-llm = {
    path = [
      pkgs.jq
      pkgs.uv
      # no-link: llama-quantize is CPU-bound; cudaSupport = false pulls cache.nixos.org and avoids compiling CUDA llama-cpp on 8 GB RAM.
      (pkgs.llama-cpp.override { cudaSupport = false; })
    ];
    environment.XDG_STATE_HOME = "/mnt/data";
    preStart = lib.mkAfter ''
      stamp="$HOME/.mesh-llm/plugins/mesh-distill/.nix-store-stamp"
      installed_bin="$HOME/.mesh-llm/plugins/installed/mesh-distill/mesh-distill"
      if [ "$(cat "$stamp" 2>/dev/null || true)" != "${meshDistillArchive}" ] || [ ! -L "$installed_bin" ]; then
        ${config.services.mesh-llm.package}/bin/mesh-llm plugins install \
          --archive "${meshDistillArchive}/mesh-distill.tar.gz" \
          --name mesh-distill \
          --version "${meshDistillVersion}"
        # no-link: NixOS-specific DynamicUser=true layout; point the executable at /nix/store
        # (matching blobstore) so it executes from the immutable store rather than
        # /var/lib/private/mesh-llm, while keeping plugin-install.json and bundle/ for Web UI loading.
        ln -sf "${meshDistillArchive}/share/mesh-distill/mesh-distill" "$installed_bin"
        printf '%s\n' "${meshDistillArchive}" > "$stamp"
      fi
    '';
    serviceConfig = {
      ReadWritePaths = [ "/mnt/data/mesh-distill" ];
      SupplementaryGroups = [ "mesh-distill" ];
      # no-link: PyTorch/CUDA/libffi worker subprocesses spawned by mesh-distill need W+X mappings for JIT/trampolines.
      MemoryDenyWriteExecute = lib.mkForce false;
    };
  };

  services.nix-gantry.updater = {
    enable = true;
    manifestUrl = "https://github.com/kleinbem/nix-config/releases/download/container-manifest/manifest.json";
    containers =
      let
        # Exclude containers with host-only overrides not mirrored in
        # container-factory (see hosts/container-factory/known-mismatches.nix),
        # so an updater run cannot silently revert host settings.
        excludeFromUpdater = [
          "llama-cpp"
          "frigate"
          "syncthing"
        ];
        allEnabled = lib.attrNames (lib.filterAttrs (_: v: v.enable or false) config.my.containers);
      in
      lib.subtractLists excludeFromUpdater allEnabled;
  };

  # ─── AI Edge Services ──────────────────────────────────────
  my = {
    boot.clevis-initrd = {
      enable = true;
      luksDevice = "orin_crypt";
      hostIp = myInventory.hosts.orin-nano.ip;
      # JWE lives in kleinbem-secrets (private): Tang-wrapped LUKS key material
      # must not sit in this public repo.
      secretFile = pkgs.writeText "cryptroot.jwe" (
        builtins.readFile (secretFile "initrd/cryptroot_orin-nano.jwe")
      );
      fallbackMessage = "Tang still unreachable; continuing (clevis falls back to passphrase)";
    };
    services = {
      tang.enable = true;
      # Nightly GPU half of the nix-packages mesh-llm canary; it serves on its
      # own ports (29337/23131/27842), so it coexists with the node below.
      meshLlmGpuRunner.enable = true;
      # The fleet's Cadre/MeshLLM node that creates the mesh (always on, CUDA).
      # Qwen3-4B because goose needs tool calling.
      cadre = {
        enable = true;
        package = pkgs.mesh-llm-cuda;
        models = [ "Qwen3-4B-Q4_K_M" ];
        extraArgs = [ "--listen-all" ];
      };
    };
    # Off because the Orin runs no airlocked AI webapps.
    security.ai-hardening.enable = false;
    # Orin uses wired Ethernet, not wlo1 (Wi-Fi default)
    network.externalInterface = "enP8p1s0";

    containers = {
      ollama = {
        enable = false; # Switched to llama-cpp for better memory efficiency
        ip = "${myInventory.network.nodes.ollama-orin.ip}/24";
        hostDataDir = "/mnt/models/ollama";
        acceleration = "cuda";
        memoryLimit = "6G";
      };
      llama-cpp = {
        enable = false; # Replaced by my.services.cadre above
        enableCuda = true;
        ip = "10.85.46.126/24";
        modelPath = "/mnt/models/gemma-3-4b-it-Q4_K_M.gguf"; # Gemma 3 4B — fits 8GB unified mem with headroom
        contextSize = 8192; # KV cache is q4_0-quantized + flash-attn, so cheap even at 8k
        memoryLimit = "5G";
      };
      # Closure settings shared with container-factory (./frigate-settings.nix).
      frigate = {
        # Camera-less, CPU-only smoke test. For GPU detection: enableGPU,
        # jetson, detector = "tensorrt" (engine built on-device), add cameras,
        # create frigate_rtsp_env and set environmentFile.
        enable = true;
        ip = "${myInventory.network.nodes.frigate.ip}/24";
        # The preset default binds nodes this board lacks (nvhost-ctrl, -nvdec,
        # -vic, -nvjpg), and a missing node fails container start. The iGPU lives
        # under /dev/nvgpu/igpu0/*. The minimal TensorRT set is still unconfirmed.
        jetsonDevices = [
          "/dev/nvhost-ctrl-gpu"
          "/dev/nvhost-gpu"
          "/dev/nvhost-as-gpu"
          "/dev/nvhost-prof-gpu"
          "/dev/nvmap"
          "/dev/nvgpu/igpu0/as"
          "/dev/nvgpu/igpu0/channel"
          "/dev/nvgpu/igpu0/ctrl"
          "/dev/nvgpu/igpu0/power"
          "/dev/nvgpu/igpu0/sched"
          "/dev/nvgpu/igpu0/tsg"
        ];
        mediaDir = "/mnt/data/frigate";
        hostDataDir = "/nix/persist/var/lib/frigate"; # persist across tmpfs reboots
        memoryLimit = "3G"; # leave room for mesh-llm (Qwen3-4B, ~3 GB) + syncthing + system on 8GB host
        # RTSP creds for Frigate's {VAR} substitution. null keeps the secret
        # optional; set "/run/secrets/frigate_rtsp_env" when adding cameras.
        environmentFile = null;
        inherit (import ./frigate-settings.nix)
          detector
          enableGPU
          jetson
          innerConfig
          ;
      };
      syncthing = {
        enable = true;
        ip = "${myInventory.network.nodes.syncthing-orin.ip}/24";
        hostDataDir = "/var/lib/images/syncthing";
        guiPasswordFile = lib.mkIf config.my.containers.syncthing.enable config.sops.secrets.syncthing_gui_password.path;
        vaults = {
          # Container path = host path (persistent — / is tmpfs on Orin)
          "/home/martin/Develop/github.com/kleinbem/nix" = "/nix/persist/syncthing/nix-config";
        };
      };
    };
    monitoring.node.enable = true;
  };

  # Create persistent syncthing vault, frigate data, and mesh-distill state on persistent disks
  # (keeps ML venv, jobs, and promoted GGUFs off the 4 GiB tmpfs root on this 8 GB host).
  systemd.tmpfiles.rules = [
    "d /nix/persist/syncthing/nix-config 0755 1000 100 - -"
    "d /nix/persist/var/lib/frigate 0755 root root - -"
    "d /mnt/data/mesh-distill 2775 martin mesh-distill - -"
    "d /mnt/data/mesh-distill/jobs 2775 martin mesh-distill - -"
    "d /mnt/data/mesh-distill/promoted 2775 martin mesh-distill - -"
    # Default POSIX ACL grants group rwX even under mesh-llm.service's UMask=0077
    # without loosening the umask on node identity keys in /var/lib/mesh-llm.
    "A+ /mnt/data/mesh-distill - - - - d:g:mesh-distill:rwx,d:m::rwx,g:mesh-distill:rwX,m::rwx"
  ];
}
