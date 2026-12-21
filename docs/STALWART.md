# Stalwart mail

Persona mail server. Runs as the `stalwart` container on **nasbook**.

## How it works

| Thing | Value | Where |
|---|---|---|
| Container | `stalwart` on nasbook, `10.85.47.137` on cbr0 | `hosts/nasbook/default.nix`, `inventory.nix` `network.nodes.stalwart` |
| Module | Stalwart 0.15, `services.stalwart` inside the container | `nix-presets/containers/stalwart.nix` |
| Build | Standalone image from container-factory, pulled by the host's container updater | `hosts/container-factory/default.nix` |
| Data | host `/var/lib/images/stalwart` (RocksDB), backed up as a `secure` item of `my.backup` | preset |
| Domain | `kleinbem.dev`, hostname `mail.kleinbem.dev` | preset |
| Listeners | smtp 25, submission 587, imap 143, http 8080 (JMAP + webadmin, no TLS) | preset |
| Web admin | `https://stalwart.kleinbem.dev`, mesh only, through Caddy on core-pi | `inventory.nix` `meshOnly`, NetBird DNS in `nix/infra/netbird` |
| Fallback admin | user `admin`; sops holds only the sha-512 hash, the plaintext is in Bitwarden | `stalwart_admin_password_hash` in `kleinbem-secrets/nix/per-container/stalwart.yaml` |
| Mailboxes | logins declared, address and password hash in sops | `lib/stalwart-accounts.nix`, `stalwart_mailbox_<login>_email` / `_hash` |
| Outbound relay | none: direct delivery, fine for persona-to-persona mail | preset `relaySecretFile` |

The admin secret is per-container (not per-host) so the mail server can move hosts.

## Add a mailbox

Logins are declared in `lib/stalwart-accounts.nix`, which nasbook and container-factory both import: the list ends up in the image's config, so both must match. Addresses stay out of it: the image is built in public CI, so each address is read from sops at startup, which also keeps it away from spam harvesters. Stalwart then uses a `memory` directory built from it, and the webadmin shows accounts read-only. Mail data is keyed by login name, so editing the list doesn't move mail between accounts.

Each login needs `stalwart_mailbox_<login>_hash` (a sha-512 crypt hash) and `stalwart_mailbox_<login>_email` (its primary address), both without a trailing newline, in `kleinbem-secrets/nix/per-container/stalwart.yaml`; nasbook's `secrets.nix` derives the sops keys from the list. Merge both keys in kleinbem-secrets first, then in the nix-config PR that adds the login bump the lock (`NIX_CONFIG="access-tokens = github.com=$(gh auth token)" nix flake update kleinbem-secrets`) and build nasbook's `system.build.sops-nix-manifest`. Without the bump, nasbook's whole switch fails on the missing key. The new image reaches nasbook with the nightly `update-containers` run, or right away with `update-container-stage@stalwart` then `update-container-activate@stalwart`; a host switch alone doesn't change it.

Your own login (password into Bitwarden first):

```bash
cd ~/Develop/github.com/kleinbem/kleinbem-secrets
mkpasswd -m sha-512 | tr -d '\n' | jq -Rs . \
  | sops set --value-stdin nix/per-container/stalwart.yaml '["stalwart_mailbox_<login>_hash"]'
printf '%s' '<address>' | jq -Rs . \
  | sops set --value-stdin nix/per-container/stalwart.yaml '["stalwart_mailbox_<login>_email"]'
```

Personas: `just personas::add <persona>` stores the hash of the persona's `mailbox_password` and its address; after that kleinbem-secrets change merges, add the persona to `logins` in `lib/stalwart-accounts.nix` with the lock bump above.

## Rotate a password

`just personas::mailbox-passwd [login]` does it end to end: hashes the new password into the same key, opens and waits for the kleinbem-secrets PR and the nix-config lock bump. Once nasbook has deployed, restart Stalwart (`sudo systemctl restart container@stalwart`); it reads the hash only at start. The fallback admin works the same way with `stalwart_admin_password_hash`. Add a line to `kleinbem-secrets/ROTATIONS.md`.

## Verify

```bash
ssh nasbook 'machinectl status stalwart'
echo QUIT | nc -w5 10.85.47.137 25   # SMTP banner
```

A commit as a persona checks the identity end to end: `just as <persona> save-all "chore: mail smoke test"` from `nix/`.

## Bitwarden entry

| Field | Value |
|---|---|
| Name | `Stalwart Mail — admin` |
| Username | `admin` |
| URI | `https://stalwart.kleinbem.dev` (webadmin) |
| Notes | Hash in `kleinbem-secrets/nix/per-container/stalwart.yaml` as `stalwart_admin_password_hash` |

## External mail

Inbound: the MX is `mail.kleinbem.dev`, whose A record mac-mini's `cloudflare-dyndns` keeps on the WAN IP. The ISP router forwards WAN port 25 by hand (not in any repo). nasbook DNATs port 25 on `enp4s0` to Stalwart (`mail-nat` in `hosts/nasbook/default.nix`); mac-mini has the same rule on `enp2s0f0` as a fallback. Check from off-LAN with `nc mail.kleinbem.dev 25`: the router doesn't hairpin, so a LAN test proves nothing.

Outbound to the internet needs a relay. `nix/infra/aws-ses.tf.disabled` is the SES draft; any SMTP provider works. Set `relaySecretFile` (a file with `USERNAME=` / `PASSWORD=` lines) on the nasbook container block and on the container-factory entry (a dummy there).

`inventory.nix` `git.email` stays on gmail until a `@kleinbem.dev` mailbox is verified on the GitHub account, or signed pushes to protected branches break.

## Webmail

Roundcube runs in its own container on nasbook at `https://webmail.kleinbem.dev`, mesh only like
the web admin. Sign in with the Stalwart login (`martin`, not the address) and its password.
Roundcube reaches Stalwart over the bridge (IMAP 143 and submission 587, STARTTLS, certificate not
verified because Stalwart's is self-signed).

On the first login, open Settings → Identities and set the address to the account's real one:
Roundcube derives `<login>@<domain>` from the login, and Stalwart refuses to send from an address
the account doesn't own.
