# Cloudflare tunnel ingress: every `public = true` inventory node's domain, and
# Caddy's static sites, go to Caddy. Shared by core-pi and the container
# factory, which must build the same routes.
{
  lib,
  myInventory,
  staticSites ? { },
}:
let
  caddy = "https://${myInventory.network.nodes.caddy.ip}:443";
  publicNodes = lib.filterAttrs (
    _: n: (n.public or false) && (n.enabled or true)
  ) myInventory.network.nodes;
in
{
  inherit publicNodes;
  ingress =
    lib.mapAttrs (_: _: caddy) staticSites
    // lib.mapAttrs' (_: n: lib.nameValuePair n.domain caddy) publicNodes;
}
