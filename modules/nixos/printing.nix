{
  config,
  pkgs,
  lib,
  ...
}:

let
  # Ricoh printer driver package from nix-packages overlay
  ricohDriver = pkgs.ricoh-driver;
  cfg = config.my.services.printing;
in
{
  options.my.services.printing = {
    enable = lib.mkEnableOption "Printing Services";
  };

  config = lib.mkIf cfg.enable {
    services.printing = {
      enable = true;
      startWhenNeeded = false; # Fix socket clash on port 631
      logLevel = "info";
      listenAddresses = [ "*:631" ];
      allowFrom = [
        "localhost"
        "@LOCAL"
      ];
      browsing = true;
      # no-link: cups-browsed fails to generate PPDs for printers with partial IPP attributes (missing media-col-default) and creates broken ///dev/null dummy queues
      browsed.enable = false;
      # Access is limited by allowFrom + the bridge-only firewall; keep the queue
      # shared so container clients on cbr0 aren't rejected as non-localhost.
      defaultShared = true;
      extraConf = ''
        # no-link: permanent local policy: discard failing print jobs rather than stopping the queue indefinitely
        ErrorPolicy abort-job
      '';
      drivers = [ ricohDriver ];
    };

    # Expose CUPS only on the container bridge (never on public Wi-Fi);
    # outbound printing to 10.0.5.10:631/9100 needs no inbound firewall rules.
    networking = {
      firewall.interfaces."${config.my.network.bridge}".allowedTCPPorts = [ 631 ];

      # Fix Routing: Ensure the PC talks directly to the 10.0.x.x subnet
      # This fixes the "Redirect Host" issue where traffic to the printer goes to the router first
      interfaces.${config.my.network.externalInterface}.ipv4.routes = [
        {
          address = "10.0.0.0";
          prefixLength = 16;
        }
      ];
    };

    hardware.printers = {
      ensurePrinters = [
        {
          name = "Ricoh_SP_220Nw";
          # no-link: ricoh-sp220 backend wrapper strips PageSize/ColorModel which Ricoh firmware rejects on Validate-Job, and enforces IPP/1.0 atomic Print-Job
          deviceUri = "ricoh-sp220://10.0.5.10:631/ipp/print?version=1.0";
          model = "ricoh/RICOH-SP-220Nw.ppd";
          ppdOptions = {
            print-color-mode = "monochrome";
          };
        }
      ];
      ensureDefaultPrinter = "Ricoh_SP_220Nw";
    };
  };
}
