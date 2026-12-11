# Stalwart mail accounts, shared by nasbook and container-factory: they end up
# in the image's config, so both must declare the same set. `secretPath login`
# gives the host path of that login's password hash.
{ inputs, secretPath }:
let
  contact = import "${inputs.kleinbem-secrets}/personas/contact.nix";
in
{
  martin = {
    emails = [ contact.martin.email ];
    description = contact.martin.full-name;
    secretFile = secretPath "martin";
  };
}
