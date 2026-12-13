# Stalwart mail logins, shared by nasbook and container-factory: they end up
# in the image's config, so both must declare the same set. Addresses and
# password hashes stay in sops; `secretPath login kind` ("hash" or "email")
# gives the host path of each.
{ secretPath }:
let
  logins = [ "martin" ];
in
builtins.listToAttrs (
  map (login: {
    name = login;
    value = {
      secretFile = secretPath login "hash";
      emailFile = secretPath login "email";
    };
  }) logins
)
