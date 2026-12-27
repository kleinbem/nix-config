{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

let
  cfg = config.my.desktop;

  # mat2's test_all_parametred has an ffmpeg-version-dependent assertion that
  # flakes; skip just that test.
  metadata-cleaner-fixed = pkgs.metadata-cleaner.overrideAttrs (old: {
    # `dependencies` becomes propagatedBuildInputs before mkDerivation, so
    # that's the attribute to patch.
    propagatedBuildInputs = map (
      dep:
      if (dep.pname or null) == "mat2" then
        dep.overridePythonAttrs (o: {
          disabledTests = (o.disabledTests or [ ]) ++ [ "test_all_parametred" ];
        })
      else
        dep
    ) old.propagatedBuildInputs;
  });
in
{
  options.my.desktop = {
    gnome.enable = lib.mkEnableOption "Desktop Environment (GNOME 50)";
    omarchy = {
      enable = lib.mkEnableOption "Omarchy Desktop Environment (Hyprland + QuickShell)";
      screens = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Monitor output names to restrict Omarchy's top bar and app dock to (empty means all screens).";
      };
      lockBar = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Keep Omarchy's bar pinned to the top edge and disable drag-to-move/widget-reorder mouse gestures.";
      };
    };
    cosmic.enable = lib.mkEnableOption "COSMIC Desktop Environment";
    sway.enable = lib.mkEnableOption "Sway Wayland compositor";
  };

  imports = [
    inputs.nix-omarchy.nixosModules.default
  ];

  config = lib.mkMerge [
    # ==========================================
    # DESKTOP (GNOME 50)
    # ==========================================
    (lib.mkIf cfg.gnome.enable {
      # Insecure re-acks, gated to desktop hosts. electron: bitwarden-desktop's
      # pinned Electron. firefox-esr-140: Zotero's runtime; drop when Zotero 11
      # moves to ESR 153. no-link: upstream Zotero 11 release packaging.
      nixpkgs.config.allowInsecurePredicate =
        pkg:
        builtins.elem (lib.getName pkg) [
          "electron"
          "firefox-esr-140-bin-unwrapped"
        ];

      # Opt into Zotero here, alongside its firefox-esr-140-bin-unwrapped
      # allowlist above (kept out of sandboxed-apps' default list so consumers
      # without that exception still evaluate).
      my.desktop.sandboxedApps.extraApps = [ "zotero" ];

      services = {
        displayManager.gdm = {
          enable = true;
        };
        desktopManager.gnome.enable = true;
      };

      # GNOME specific optimizations
      services.gnome = {
        core-apps.enable = true;
        gnome-keyring.enable = true;
        gnome-remote-desktop.enable = true;
      };

      # Chromium-based apps pick their key store from XDG_CURRENT_DESKTOP: GNOME gets the
      # login keyring, Hyprland and Sway a plaintext fallback, so logins break on a switch.
      # no-link: documented Chromium behaviour (--password-store), not a bug.
      # mkAfter: runs after the nix-packages overlay that defines the Antigravity apps.
      nixpkgs.overlays = lib.mkAfter [
        (
          final: prev:
          let
            pin = "--password-store=gnome-libsecret";
            # symlinkJoin, not overrideAttrs: no rebuild of the app itself.
            pinWrapped =
              pkg: bins:
              final.symlinkJoin {
                inherit (pkg) pname version meta;
                name = "${pkg.pname}-${pkg.version}";
                paths = [ pkg ];
                nativeBuildInputs = [ final.makeWrapper ];
                postBuild = lib.concatMapStrings (b: ''
                  wrapProgram $out/bin/${b} --add-flags "${pin}"
                '') bins;
              };
          in
          {
            google-chrome = prev.google-chrome.override { commandLineArgs = pin; };
            bitwarden-desktop = pinWrapped prev.bitwarden-desktop [ "bitwarden" ];
            google-antigravity = pinWrapped prev.google-antigravity [ "antigravity" ];
            google-antigravity-ide-no-fhs = pinWrapped prev.google-antigravity-ide-no-fhs [
              "antigravity-ide"
            ];
          }
        )
      ];

      # Same Secret portal in every session; the COSMIC, Hyprland and Sway defaults have none.
      xdg.portal.config = {
        cosmic."org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        hyprland = {
          default = [
            "hyprland"
            "gtk"
          ];
          "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        };
        sway."org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
      };

      # Disable GDM smartcard login to show normal user list when YubiKey is plugged in
      programs.dconf.profiles.gdm = {
        databases = [
          {
            settings = {
              "org/gnome/login-screen" = {
                "enable-smartcard-authentication" = false;
                "disable-user-list" = false;
              };
            };
          }
        ];
      };

      # Enable local CUPS daemon to act as a proxy/client for GUI applications like Chrome
      services.printing = {
        enable = true;
      };

      xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gnome ];

      # Exclude legacy or redundant default apps
      environment.gnome.excludePackages = with pkgs; [
        gnome-tour
        epiphany # Gnome Web
        geary # Email
        gnome-characters # Replaced by smile
        totem # Replaced by showtime
        gnome-music # Replaced by amberol
        gnome-system-monitor # Replaced by mission-center
      ];

      environment.systemPackages = with pkgs; [
        # GNOME Tweaks & Tools
        gnome-tweaks
        dconf-editor
        gnome-extension-manager

        # Check an extension supports the current Shell before adding it
        # (search-light, media-controls: not on Shell 50 yet). Enable/dconf
        # settings live in modules/home-manager/gnome.nix.
        gnomeExtensions.blur-my-shell
        gnomeExtensions.dash-to-dock # Fast autohide bottom dock
        gnomeExtensions.arcmenu # Top-bar app menu (search, categories, pinned/recent apps)
        gnomeExtensions.appindicator
        gnomeExtensions.just-perfection
        gnomeExtensions.vitals
        gnomeExtensions.caffeine
        gnomeExtensions.clipboard-indicator # Clipboard manager
        gnomeExtensions.gsconnect
        gnomeExtensions.space-bar
        gnomeExtensions.removable-drive-menu
        gnomeExtensions.tiling-assistant
        gnomeExtensions.custom-command-list # Top-bar shortcuts to `just` recipes
        gnomeExtensions.bluetooth-quick-connect # Connect paired BT devices from Quick Settings
        gnomeExtensions.quick-settings-audio-panel # Per-app volume + output switcher in QS
        gnomeExtensions.rounded-window-corners-reborn # Completes the blur-my-shell aesthetic
        gnomeExtensions.top-panel-notification-icons-w-count # Individual app icons with unread badges in top panel
        gnomeExtensions.notification-banner-re-reloaded # Anchor notification banners to top-right corner
        gnomeExtensions.notification-timeout # Configurable auto-dismiss timeout for notification banners
        gnomeExtensions.brightness-control-using-ddcutil # Per-monitor brightness slider in Quick Settings via DDC/CI

        # Modern GNOME Apps & Utilities (Premium Suite)
        ptyxis # Container-aware terminal
        gnome-text-editor
        loupe # Image Viewer
        showtime # Modern Video Player (Successor to Totem)
        amberol # Beautiful, minimal Music Player
        papers # Modern Document/PDF Viewer (Successor to Evince)
        kdePackages.okular # PDF annotation/form-filling (native Wayland, KDE)
        mission-center # Advanced System Monitoring (Pro Task Manager)
        newsflash # Modern feed reader (GTK4 / Libadwaita)
        fragments # Elegant BitTorrent client
        snapshot # Camera
        baobab # Disk Usage
        gnome-disk-utility
        gnome-calculator
        gnome-calendar
        gnome-weather
        gnome-clocks
        gnome-font-viewer
        gnome-logs
        smile # Modern Emoji Picker

        # Utilities (homelab / privacy / imaging)
        impression # GUI USB/SD image writer (Orin/OpenWrt installer flashing)
        metadata-cleaner-fixed # Strip EXIF/metadata before sharing (privacy)
        switcheroo # Batch image format/resize converter (GTK4)
        dialect # Translation front-end (self-hostable backend)
        eyedropper # Color picker / palette builder

        # Screenshot annotation. Satty needs an input image; wire a GNOME
        # Wayland region-capture → satty pipeline (bound to <Super><Shift>s
        # in home-manager gnome.nix). Uses the GNOME Shell Screenshot D-Bus
        # API, which works under Wayland where grim/slurp do not.
        satty
        (writeShellApplication {
          name = "satty-screenshot";
          runtimeInputs = [
            glib # gdbus
            coreutils # mktemp, tr
            satty
            wl-clipboard # wl-copy for --copy-command
          ];
          text = ''
            tmp=$(mktemp --suffix=.png)
            trap 'rm -f "$tmp"' EXIT
            read -r x y w h < <(
              gdbus call --session \
                --dest org.gnome.Shell.Screenshot \
                --object-path /org/gnome/Shell/Screenshot \
                --method org.gnome.Shell.Screenshot.SelectArea \
                | tr -d '(),'
            )
            gdbus call --session \
              --dest org.gnome.Shell.Screenshot \
              --object-path /org/gnome/Shell/Screenshot \
              --method org.gnome.Shell.Screenshot.ScreenshotArea \
              "$x" "$y" "$w" "$h" false "$tmp" >/dev/null
            satty --filename "$tmp" --copy-command wl-copy --early-exit
          '';
        })

        # Password Management
        # Plain package, not sandboxed: its polkit policy (biometric
        # unlock) and desktop_proxy bridge (Chrome extension link) must land
        # in the system profile.
        bitwarden-desktop
      ];

      fonts.packages = with pkgs; [
        inter
        nerd-fonts.jetbrains-mono
      ];
    })

    # ==========================================
    # COMMON DESKTOP CONFIGURATION
    # ==========================================
    (lib.mkIf cfg.gnome.enable {
      boot.plymouth = {
        enable = true;
        theme = "bgrt";
      };

      services = {
        power-profiles-daemon.enable = lib.mkDefault true;
        flatpak = {
          enable = true;
        };
        pulseaudio.enable = false;
        pipewire = {
          enable = true;
          alsa.enable = true;
          alsa.support32Bit = true;
          pulse.enable = true;
        };
        dbus.enable = true;
      };

      hardware = {
        graphics.enable = true;
        bluetooth = {
          enable = true;
          powerOnBoot = true;
          settings = {
            General = {
              AutoEnable = "true";
            };
          };
        };
      };

      xdg.portal = {
        enable = true;
        extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      };

      programs = {
        dconf.enable = true;
        weylus = {
          enable = true;
          # Opened on wt0 below (not globally on Wi-Fi).
          openFirewall = false;
          users = [ config.my.username ];
        };
        xwayland.enable = true;
      };

      # Weylus UI (1701) and WebSocket (9001) on NetBird mesh only.
      networking.firewall.interfaces."wt0".allowedTCPPorts = [
        1701
        9001
      ];

      # System-wide Default Browser
      xdg.mime.defaultApplications = {
        "text/html" = "google-chrome.desktop";
        "x-scheme-handler/http" = "google-chrome.desktop";
        "x-scheme-handler/https" = "google-chrome.desktop";
        "x-scheme-handler/about" = "google-chrome.desktop";
        "x-scheme-handler/unknown" = "google-chrome.desktop";
      };

      environment = {
        # Chrome stays unmanaged (no policies/managed/): a managed policy
        # disables sign-in, sync and GenAI features. Browser flags live in
        # commandLineArgs (nix-presets/desktop.nix); install uBlock Origin by hand.
        sessionVariables.NIXOS_OZONE_WL = "1";

        systemPackages = with pkgs; [
          qt5.qtwayland
          qt6.qtwayland
          bleachbit
          just
          # pw-jack wrapper (replaces deprecated services.pipewire.jack.enable)
          pipewire.jack
        ];
      };

      fonts.fontconfig.enable = true;
    })

    # ==========================================
    # DESKTOP (OMARCHY)
    # ==========================================
    (lib.mkIf cfg.omarchy.enable (
      let
        flakeDir = "${config.my.developDir}/nix-config";
        applyCmd = "cd ${lib.escapeShellArg flakeDir} && ${pkgs.direnv}/bin/direnv exec . ${pkgs.just}/bin/just dev::apply";
        appCenterCmd = lib.mkIf cfg.nixAppCenter.enable "uwsm-app -- nix-app-center";
        hm = config.home-manager.users.${config.my.username};
        screensJson = builtins.toJSON cfg.omarchy.screens;
        lockBarJson = builtins.toJSON cfg.omarchy.lockBar;
        omarchyAltTabPlugin = pkgs.stdenvNoCC.mkDerivation {
          pname = "omarchy-alt-tab";
          version = "1.1.0-unstable-2026-09-05";
          src = pkgs.fetchFromGitHub {
            owner = "luwojtaszek";
            repo = "omarchy-alt-tab";
            rev = "dca3e9526f3ba4d4a68bbed81bd1a26e890b0ff1";
            hash = "sha256-ELH1vr7UHRi3UuQUiiIJJ8f/C1aMQpb9xg7zLNMCAlo=";
          };
          # Qt 6.12 shadows unqualified `Color` from `qs.Commons` with QtQuick's
          # built-in `Color` value type; qualify via `Commons.Color`.
          # no-link: upstream luwojtaszek/omarchy-alt-tab has no issue/PR yet for Qt 6.12 Color shadowing
          postPatch = ''
            substituteInPlace Switcher.qml \
              --replace-fail 'import qs.Commons' $'import qs.Commons\nimport qs.Commons as Commons' \
              --replace-fail 'Color.background' 'Commons.Color.background' \
              --replace-fail 'Color.foreground' 'Commons.Color.foreground' \
              --replace-fail 'Color.accent' 'Commons.Color.accent' \
              --replace-fail 'Color.muted' 'Commons.Color.muted'
          '';
          dontBuild = true;
          installPhase = ''
            runHook preInstall
            mkdir -p "$out"
            install -Dm644 manifest.json Service.qml Switcher.qml WindowModel.js "$out/"
            install -Dm755 apply-binds.sh "$out/apply-binds.sh"
            runHook postInstall
          '';
        };
        defaultShellJson = "${config.omarchy.package}/share/omarchy/config/omarchy/shell.json";
        barLayoutFilter = pkgs.writeText "omarchy-bar-layout.jq" ''
          def entry_id:
            if type == "object" then .id
            elif type == "string" then .
            else null end;

          (if (.bar | type) != "object" then .bar = ($defaults[0].bar // {}) else . end)
          | (if (.bar.layout | type) == "object" then
            .bar.layout |= with_entries(
              if (.value | type) == "array" then
                .value |= map(select(entry_id != "omarchy.system-update"))
              else . end
            )
            | if ([.bar.layout[]? | select(type == "array") | .[]? | entry_id] | index("nixos.system")) == null then
                .bar.layout.right = (
                  (if (.bar.layout.right | type) == "array" then .bar.layout.right else [] end) as $r
                  | ($r | map(entry_id) | index("omarchy.agents")) as $idx
                  | if $idx != null then
                      $r[:$idx + 1] + [{"id": "nixos.system"}] + $r[$idx + 1:]
                    else
                      [{"id": "nixos.system"}] + $r
                    end
                )
              else . end
          else . end)
          | if ($screens | length) > 0 then
              .bar.screens = $screens
              | .dock = ((if (.dock | type) == "object" then .dock else ($defaults[0].dock // {}) end) | .screens = $screens)
            else
              del(.bar.screens)
              | (if (.dock | type) == "object" then del(.dock.screens) else . end)
            end
          | if $lockBar then
              .bar.position = "top" | .bar.locked = true
            else
              del(.bar.locked)
            end
          | .plugins = (
              (if (.plugins | type) == "array" then .plugins else [] end) as $p
              | if ([$p[]? | entry_id] | index("io.github.luwojtaszek.alt-tab")) == null then
                  $p + [{"id": "io.github.luwojtaszek.alt-tab"}]
                else $p end
            )
        '';
        barLayoutNeedsUpdate = pkgs.writeText "omarchy-bar-needs-update.jq" ''
          def entry_id:
            if type == "object" then .id
            elif type == "string" then .
            else null end;

          (type == "object") and (
            ((.bar | type) != "object")
            or (((.bar.layout | type) == "object") and (
              (([.bar.layout[]? | select(type == "array") | .[]? | entry_id] | index("omarchy.system-update")) != null)
              or (([.bar.layout[]? | select(type == "array") | .[]? | entry_id] | index("nixos.system")) == null)
            ))
            or (if ($screens | length) > 0 then
              (.bar.screens != $screens)
              or (((.dock | type) != "object") or (.dock.screens != $screens))
            else
              (.bar | has("screens"))
              or (((.dock | type) == "object") and (.dock | has("screens")))
            end)
            or (if $lockBar then
              (.bar.position != "top") or (.bar.locked != true)
            else
              (.bar | has("locked"))
            end)
            or ((.plugins | type) != "array")
            or (([.plugins[]? | entry_id] | index("io.github.luwojtaszek.alt-tab")) == null)
          )
        '';
      in
      {
        omarchy = {
          enable = true;
          inherit flakeDir;
          full_name = config.my.git.name;
          email_address = config.my.git.email;
          timezone = "Europe/Dublin";
          commands = {
            apply = applyCmd;
            update = applyCmd;
            rollback = "${applyCmd} --rollback";
            packageInstall = appCenterCmd;
            packageRemove = appCenterCmd;
          };
          # Preserve OEM UEFI boot splash (bgrt) configured above
          plymouth.enable = false;
          # nix-mineral and kernel.nix manage workstation sysctl, udev, and zram
          systemTuning.enable = false;
          # Preserve user's own Neovim configuration; do not seed LazyVim
          nvimPackage = null;
          exclude_packages = [
            "chromium"
            "fcitx5"
            "fcitx5-gtk"
            "libsForQt5.fcitx5-qt"
            "fcitx5-chinese-addons"
            "fcitx5-hangul"
            "fcitx5-mozc"
            "fcitx5-chewing"
            "fcitx5-table-extra"
            "asdcontrol"
            "superwhisper"
            "omarchy-nvim"
            # Keep owe: without it the shell polls `owe render-status` every 50 ms forever.
            # tracking: kleinbem/nix-omarchy#60
            # Imperative/global toolchains superseded by direnv + nix-devshells
            "mise"
            "ruby"
            "dotnet-runtime"
            # Already installed and auto-updated via nix-presets / nix-config
            # (with Nixpak sandboxing for mpv and obsidian).
            "herdr"
            "mpv-with-scripts"
            "obsidian"
          ];
        };

        # GDM manages logins and offers session switching between GNOME and Omarchy
        services.greetd.enable = lib.mkIf cfg.gnome.enable (lib.mkForce false);

        # Voice dictation via Voxtype: sqlite is needed by voxtype's linker in this nixpkgs pin.
        nixpkgs.overlays = [
          (final: prev: {
            voxtype = prev.voxtype.overrideAttrs (old: {
              buildInputs = (old.buildInputs or [ ]) ++ [ final.sqlite ];
            });
          })
        ];
        hardware.uinput.enable = true;
        users.users.${config.my.username}.extraGroups = [
          "input"
          "uinput"
        ];

        # Omarchy desktop utilities: Vicinae launcher/window switcher, nwg-displays
        # monitor arranger, and hyprexpo overview plugin at a stable GC-rooted path.
        environment = {
          systemPackages = with pkgs; [
            vicinae
            nwg-displays
          ];
          etc."omarchy/plugins/libhyprexpo.so".source = "${
            inputs.nix-omarchy.packages.${pkgs.stdenv.hostPlatform.system}.hyprexpo
          }/lib/libhyprexpo.so";
        };

        systemd.user.services = {
          vicinae = {
            description = "Vicinae launcher and window switcher server";
            partOf = [ "graphical-session.target" ];
            after = [ "graphical-session.target" ];
            wantedBy = [ "graphical-session.target" ];
            unitConfig.ConditionEnvironment = "HYPRLAND_INSTANCE_SIGNATURE";
            serviceConfig = {
              ExecStart = "${pkgs.vicinae}/bin/vicinae server";
              Restart = "on-failure";
              RestartSec = 2;
            };
          };

          # Prevent mako (installed for other sessions) from D-Bus-activating under
          # Hyprland/Omarchy or COSMIC where their own notification daemons own the layer.
          mako = {
            overrideStrategy = "asDropin";
            unitConfig.ConditionEnvironment = [
              "!HYPRLAND_INSTANCE_SIGNATURE"
              "!XDG_CURRENT_DESKTOP=COSMIC"
            ];
          };
        };

        # Seed per-user config and agent skills; declaratively manage Hyprland
        # looknfeel.lua so floating windows snap to edges and never lose their
        # titlebars above the top bar when crossing monitors of different scales.
        home-manager = {
          sharedModules = [ inputs.nix-omarchy.homeModules.default ];
          users.${config.my.username} = {
            omarchy.enable = true;
            xdg.configFile = {
              "hypr/looknfeel.lua" = {
                source = ./files/omarchy-looknfeel.lua;
                force = true;
              };
              "hypr/bindings.lua" = {
                force = true;
                text = ''
                  -- Managed declaratively by nix-config (modules/nixos/desktop.nix).
                  -- Keep Alt + ` free for io.github.luwojtaszek.alt-tab (same-app windows).
                  local hyprexpo_so = "/etc/omarchy/plugins/libhyprexpo.so"
                  local f = io.open(hyprexpo_so, "r")
                  if f then
                    f:close()
                    hl.plugin.load(hyprexpo_so)
                  end

                  o.rebind("ALT + SPACE", "Workspace overview", function()
                    if hl.plugin and hl.plugin.hyprexpo then
                      hl.plugin.hyprexpo.expo("toggle")
                    end
                  end)
                '';
              };
              "hypr/input.lua" = {
                force = true;
                text = ''
                  -- Managed declaratively by nix-config (modules/nixos/desktop.nix).
                  -- Matches GNOME click-to-focus, flat pointer profile, and XKB layout.
                  hl.config({
                    input = {
                      kb_layout = ${builtins.toJSON config.services.xserver.xkb.layout},
                      follow_mouse = 2,
                      float_switch_override_focus = 0,
                      mouse_refocus = false,
                      accel_profile = "flat",
                      touchpad = {
                        natural_scroll = true,
                      },
                    },
                  })
                '';
              };
            };
            # Install third-party Quickshell plugins as regular files (omarchy-plugin-validate
            # rejects symlinks inside ~/.config/omarchy/plugins/<id>) and patch shell.json
            # in-place so runtime bar, dock, plugin, and migration writes stay writable.
            home.activation.omarchyAltTabPlugin =
              inputs.home-manager.lib.hm.dag.entryAfter [ "omarchySeedUserConfig" ]
                ''
                  plugins_dir=${lib.escapeShellArg "${hm.xdg.configHome}/omarchy/plugins"}
                  target="$plugins_dir/io.github.luwojtaszek.alt-tab"
                  src=${lib.escapeShellArg "${omarchyAltTabPlugin}"}
                  needs_sync=0
                  if [ ! -d "$target" ] || [ -L "$target" ] || [ -n "$(${pkgs.findutils}/bin/find "$target" -type l -print -quit 2>/dev/null)" ]; then
                    needs_sync=1
                  elif ! ${pkgs.diffutils}/bin/diff -qr "$src" "$target" >/dev/null 2>&1; then
                    needs_sync=1
                  fi
                  if [ "$needs_sync" -eq 1 ]; then
                    if [ -n "''${DRY_RUN:-}" ]; then
                      echo "Syncing Omarchy plugin io.github.luwojtaszek.alt-tab into $target"
                    else
                      mkdir -p "$plugins_dir"
                      stage=$(mktemp -d "$plugins_dir/.alt-tab.XXXXXX")
                      cp -rL --no-preserve=mode,ownership "$src"/. "$stage"/
                      chmod 0755 "$stage" "$stage/apply-binds.sh"
                      chmod 0644 "$stage/manifest.json" "$stage/Service.qml" "$stage/Switcher.qml" "$stage/WindowModel.js"
                      backup="$plugins_dir/.alt-tab.old.$$"
                      rm -rf "$backup"
                      if [ -e "$target" ] || [ -L "$target" ]; then mv -f "$target" "$backup"; fi
                      if mv -f "$stage" "$target"; then
                        rm -rf "$backup"
                      else
                        if [ -e "$backup" ] || [ -L "$backup" ]; then mv -f "$backup" "$target"; fi
                        rm -rf "$stage"
                        exit 1
                      fi
                    fi
                  fi
                '';
            home.activation.omarchyNixBarLayout =
              inputs.home-manager.lib.hm.dag.entryAfter [ "omarchySeedUserConfig" "omarchyAltTabPlugin" ]
                ''
                  f=${lib.escapeShellArg "${hm.xdg.configHome}/omarchy/shell.json"}
                  defaults=${lib.escapeShellArg defaultShellJson}
                  screens=${lib.escapeShellArg screensJson}
                  lock_bar=${lib.escapeShellArg lockBarJson}
                  if [ -s "$f" ] && [ ! -L "$f" ] && ${pkgs.jq}/bin/jq -e --argjson screens "$screens" --argjson lockBar "$lock_bar" -f ${barLayoutNeedsUpdate} "$f" >/dev/null 2>&1; then
                    if [ -n "''${DRY_RUN:-}" ]; then
                      echo "Updating Omarchy bar layout in $f"
                    else
                      tmp=$(mktemp "''${f}.XXXXXX")
                      if ${pkgs.jq}/bin/jq --slurpfile defaults "$defaults" --argjson screens "$screens" --argjson lockBar "$lock_bar" -f ${barLayoutFilter} "$f" > "$tmp"; then
                        chmod 0644 "$tmp"
                        mv -f "$tmp" "$f" || { rm -f "$tmp"; exit 1; }
                      else
                        rm -f "$tmp"
                        exit 1
                      fi
                    fi
                  fi
                '';
          };
        };
      }
    ))

    # ==========================================
    # DESKTOP (COSMIC)
    # ==========================================
    (lib.mkIf cfg.cosmic.enable {
      services.desktopManager.cosmic.enable = true;

      home-manager.users.${config.my.username}.xdg.configFile."cosmic/com.system76.CosmicTheme.Mode/v1/is_dark".text =
        "true";
    })

    # ==========================================
    # DESKTOP (SWAY)
    # ==========================================
    (lib.mkIf cfg.sway.enable {
      programs.sway = {
        enable = true;
        wrapperFeatures.gtk = true;
      };

      environment.etc."sway/config.d/99-background.conf".text = ''
        output * bg #000000 solid_color
      '';
    })
  ];
}
