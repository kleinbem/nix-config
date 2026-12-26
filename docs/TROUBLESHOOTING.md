# Fleet Troubleshooting & Diagnostics Guide

Quick reference for diagnosing and resolving issues in the kleinbem NixOS infrastructure.

---

## 🔍 Diagnostic Checklist

Before troubleshooting, gather information:

```bash
# Device status
jj status
jj log -n 5  # Recent commits

# System state
systemctl status
systemctl list-failed

# Hardware
lsblk                  # Disk/partition state
nix-tree               # Dependency graph

# Network
ip addr show           # Network interfaces
ss -tlnp               # Listening ports
systemctl status NetworkManager

# Flakes
nix flake metadata
just dev::check <host>   # evaluates the host, fails on eval errors

# Containers (if applicable)
machinectl list
systemctl list-units --state=failed | grep container
```

---

## Network & Connectivity Issues

### Issue: SSH Connection Refused / Timeout

**Symptoms:** `ssh <host>` hangs or fails with "Connection refused"

**Diagnosis:**
```bash
# 1. Check host is reachable
ping 10.0.0.XX          # LAN IP from inventory

# 2. Check SSH is listening
nmap -p 22 10.0.0.XX    # Or: nc -zv 10.0.0.XX 22

# 3. Check firewall
sudo nft list ruleset | grep tcp
ssh -vvv user@host      # Verbose output

# 4. On the host, check SSH service
systemctl status sshd

# 5. Check SSH key
ssh-add -l              # Loaded keys
cat ~/.ssh/authorized_keys  # On remote
```

**Solutions:**

| Cause | Fix |
|-------|-----|
| Host offline | Power on device, check LAN connectivity |
| SSH not listening | `systemctl restart sshd` |
| Firewall blocking | Check `networking.firewall.interfaces.<iface>.allowedTCPPorts` (e.g. `wt0`) or `allowedTCPPorts` in host config |
| Wrong key | Verify SSH key in inventory.nix or users/*/nixos.nix |
| firewall.enable = true but no rules | Add port 22 to the intended interface rule (e.g. `interfaces.wt0.allowedTCPPorts = [ 22 ]`), not globally unless LAN SSH is explicitly wanted |

---

### Issue: "Permission denied (publickey)" after Deploy

**Symptoms:** Deploy succeeds, but subsequent SSH fails

**Cause:** SSH keys not propagated properly

**Diagnosis:**
```bash
# On your machine
ssh-add -l              # What keys are loaded?

# On remote (via serial/console)
cat /home/martin/.ssh/authorized_keys
ls -la /home/martin/.ssh/

# Check deployment added keys
grep "openssh.authorizedKeys" hosts/<device>/default.nix
```

**Solutions:**

1. **Re-deploy with correct keys:**
   ```bash
   cd nix-config
   just deployment::deploy <device>
   ```

2. **Manual fix (via console/serial — `ssh-copy-id` won't work when publickey auth is rejecting you):**
   ```bash
   # On the host console, inspect the declared key file and temporarily restore access:
   cat /etc/ssh/authorized_keys.d/martin
   # Add your public key temporarily to ~/.ssh/authorized_keys (if needed), then fix
   # users.users.martin.openssh.authorizedKeys.keys in nix-config and redeploy so the fix is declarative.
   ```

3. **Check users config:**
   ```nix
   users.users.martin.openssh.authorizedKeys.keys = [
     # Make sure your key is here
   ];
   ```

---

### Issue: DNS Not Resolving

**Symptoms:** Can reach hosts by IP, but hostnames fail

**Diagnosis:**
```bash
# Check resolvers
cat /etc/resolv.conf

# Test resolution
nslookup google.com
dig @10.85.48.1 cache.kleinbem.dev    # Check internal DNS

# On container hosts
systemctl status systemd-resolved      # Or dnsmasq
ss -tlnp | grep 53                    # Check if DNS listening
```

**Solutions:**

1. **System resolver not working:**
   ```bash
   systemctl restart systemd-resolved
   ```

2. **Internal domain (cache.kleinbem.dev) not resolving:**
   - Check if Caddy is running (core-pi)
   - Check if DNS proxy is configured
   - Manually add to /etc/hosts (temporary)

---

## Storage & Persistence Issues

### Issue: /nix/persist Not Being Persisted

**Symptoms:** Data disappears after reboot (impermanent system)

**Diagnosis:**
```bash
# Check if impermanence is enabled
grep -r "impermanence" hosts/<device>/
nix eval .#nixosConfigurations.<device>.config.environment.persistence

# Check what's persisted
ls -la /nix/persist/

# Check disk space
df -h
du -sh /nix/persist/*

# Check the mount
mount | grep persist
```

**Solutions:**

1. **Not persisting (should be but isn't):**
   - Add path to `environment.persistence`:
   ```nix
   environment.persistence."/nix/persist" = {
     directories = [ "/path/to/data" ];
   };
   ```

2. **Disk full:**
   ```bash
   sudo du -sh /nix/persist/*  # Find largest dirs
   sudo ncdu /nix/persist/     # Interactive explorer
   ```

3. **Wrong mount point:**
   - Verify persistence target in disko.nix
   - Check if /nix/persist is mounted: `mount | grep persist`

---

### Issue: Container Data Lost After Reboot

**Symptoms:** Container state/database gone after reboot

**Diagnosis:**
```bash
# Check container persistence config
grep hostDataDir hosts/<device>/default.nix

# Verify directory is in persistence config
nix eval .#nixosConfigurations.<device>.config.environment.persistence

# Check where container data is actually stored
machinectl list
systemctl status container@<name>
systemctl show -p RootDirectory container@<name>

# Check if directory exists on disk
ls -la /var/lib/images/<container>/
```

**Solutions:**

1. **Data dir not persisted:**
   - With `services.nix-gantry.host.enablePersistence = true`, nix-gantry persists each container's `hostDataDir` itself. Don't add it to `environment.persistence` again: impermanence fails on duplicates.
   - On hosts without `services.nix-gantry.host`, add the directory to the host's persistence list.

2. **Container-updater is resetting state:**
   - Add to `excludeFromUpdater` if it's critical
   - Or ensure backup strategy for stateful containers

---

## Deployment & Build Issues

### Issue: NixOS Rebuild Fails / Eval Error

**Symptoms:** `nixos-rebuild switch` fails, cryptic eval error

**Diagnosis:**
```bash
# Get more details
nixos-rebuild build 2>&1 | head -50

# Check flake
nix flake show --all-systems

# Evaluate the host (fails on eval errors)
just dev::check <device>

# Check for typos in imports
grep imports hosts/<device>/default.nix
```

**Common Causes:**

| Error | Fix |
|-------|-----|
| `undefined variable 'foo'` | Module not imported, or typo |
| `attribute 'x' missing` | Required option not set |
| `infinite recursion` | Circular module dependency |
| `out of memory` | Disable/reduce binary caching, rebuild locally |

**Solutions:**

1. **Check recent changes:**
   ```bash
   jj log -n 5
   jj diff -r <change>
   ```

2. **Roll back:**
   - **Immediate host recovery:** run `sudo nixos-rebuild switch --rollback` on the host (or select the previous generation in the boot menu).
   - **Fleet-wide revert:** `jj revert -r <bad> -o @` creates a local revert commit only — push and merge it in a PR so CI builds and promotes it to `production`. See [DEPLOYMENT-STRATEGY.md](DEPLOYMENT-STRATEGY.md#rollback).

3. **Minimal test:**
   ```bash
   nix eval .#nixosConfigurations.<device>.config.system.nixos.version
   ```

---

### Issue: Binary Cache Not Working / Slow Builds

**Symptoms:** Even simple things rebuild from source, very slow

**Diagnosis:**
```bash
# Check cache connectivity
nix-shell -p curl --run "curl https://cache.kleinbem.dev/nix-cache-info"

# Check local cache
ls /nix/store | head -5

# Monitor build
watch -n 1 'ps aux | grep nix-build'

# Check the Attic container on core-pi
ssh core-pi "systemctl status container@attic"
```

**Solutions:**

1. **Cache unreachable:**
   - Ensure Caddy/core-pi is online
   - Check firewall rules
   - Verify DNS resolution

2. **Network slow:**
   - Check bandwidth: `iperf3 -c <cache-host>`
   - Use NetBird for large transfers

---

## Container Issues

### Issue: Container Won't Start / Fails to Deploy

**Symptoms:** `systemctl start container@<name>` fails

**Diagnosis:**
```bash
# Check systemd status
systemctl status container@<name>
journalctl -u container@<name> -n 50  # Recent logs

# Check image availability
machinectl list-images
systemctl status systemd-nspawn  # Underlying service

# Check network
systemctl status systemd-network

# Manual container test
systemd-nspawn -i <image> /bin/bash
```

**Solutions:**

1. **Image not found:**
   - Check if container preset is imported
   - Pull from cache: `systemctl start update-container@<name>.service` (works for nightly-excluded containers such as `attic` and `crowdsec` too)

2. **Port conflict:**
   - Check if port is already in use: `ss -tlnp | grep :<port>`
   - Change container IP in config

3. **Secrets missing:**
   - Verify sops decryption ran
   - Check `config.sops.secrets.<name>.path` exists

---

### Issue: Container Can't Reach External Network / Other Containers

**Symptoms:** Container A can't ping container B, or can't reach internet

**Diagnosis:**
```bash
# From container
machinectl shell <container>
ping 8.8.8.8             # External
ping 10.85.48.X          # Other container
ip addr show             # Check container IP
ip route show            # Check routes

# From host
ip link show             # Check bridge (cbr0)
nft list ruleset | grep cbr0
nft list ruleset | grep forward
```

**Solutions:**

1. **Firewall blocking:**
   - Check `extraForwardRules` in config
   - Add rules for container traffic

2. **Wrong subnet:**
   - Verify container IP is in correct subnet
   - Check bridge configuration

3. **NAT issues (NetBird):**
   - Check if PREROUTING rules are correct
   - Verify NAT translation with `nft trace`

---

## Secrets & Encryption Issues

### Issue: Sops Decryption Fails / "Permission Denied"

**Symptoms:** `sops.secrets.<name>` shows "cannot decrypt"

**Diagnosis:**
```bash
# Check sops file exists
ls -la /run/secrets/<name>

# Verify your YubiKey age identity is available
age-plugin-yubikey --list

# Check the recipients and test decryption without printing anything
cd ~/Develop/github.com/kleinbem/kleinbem-secrets
grep -A5 "<host>" .sops.yaml
sops -d nix/shared.yaml >/dev/null && echo ok
```

**Solutions:**

1. **Host can't decrypt:**
   - Hosts decrypt with their own age key (`sops.age.*` in `hosts/<host>/secrets.nix`); check the host's key is a recipient of the file in `kleinbem-secrets/.sops.yaml`, then `sops updatekeys`

2. **YubiKey required but unavailable:**
   - Plug in either YubiKey (primary or backup); both are recipients on every file
   - CI never decrypts: it builds against dummy secrets (`.github/scripts/setup-dummy-secrets.sh`)

3. **Secret not in file:**
   - Verify secret exists in sops file
   - Add it: `sops kleinbem-secrets/nix/shared.yaml` → add key

---

### Issue: Secrets Accessible But Shouldn't Be / Security Issue

**Symptoms:** Unencrypted secrets in /run/secrets/, or wrong permissions

**Solutions:**

1. **Verify permissions:**
   ```bash
   ls -la /run/secrets/
   # Should be: -rw------- root root (600, owned by process)
   ```

2. **Check sops-install-secrets ran:**
   ```bash
   systemctl status sops-install-secrets
   journalctl -u sops-install-secrets -n 20
   ```

3. **Audit what's exposed:**
   ```bash
   find /run/secrets -type f
   strings /run/secrets/* | grep -i "password\|token\|key"
   ```

---

## Performance Issues

### Issue: System Slow / High CPU / Memory Pressure

**Diagnosis:**
```bash
# System load
top -b -n 1

# Memory
free -h
vmstat 5 5

# Disk I/O
iotop -b -n 1

# Process tree
ps auxf | head -20

# Nix-related
ps aux | grep nix-
du -sh /nix/{store,var}
```

**Common Causes & Fixes:**

| Cause | Fix |
|-------|-----|
| Nix GC needed | `nix-collect-garbage -d` |
| Container OOM | Increase memoryLimit, check processes inside |
| Disk full | `du -sh /nix/store/*` → find large packages |
| Evaluator spinning | Stop `nix eval`, check for infinite recursion |

---

## Monitoring & Observability

### Issue: Monitoring Not Working / Grafana Down

**Diagnosis:**
```bash
# Monitoring is a container on mac-mini (10.85.50.2)
ssh mac-mini "systemctl status container@monitoring"

# Check if metrics are being scraped
ssh mac-mini "curl -s http://10.85.50.2:8428/api/v1/targets"   # VictoriaMetrics
```

**Solutions:**

1. **Monitoring container not running:**
   ```bash
   ssh mac-mini "systemctl restart container@monitoring"
   ```

2. **Scrape targets down:**
   - Check `my.containers.monitoring.nodeTargets` in `hosts/mac-mini/`
   - Verify hosts are reachable

---

## Still Stuck?

### Debug Steps

1. **Get full context:**
   ```bash
   jj log -n 10                    # Recent history
   nix flake show --all-systems    # Flake state
   systemctl status --failed       # Failed units
   journalctl -xe -n 30            # Full journal
   ```

2. **Search fleet for similar issue:**
   ```bash
   grep -r "error-text" hosts/
   grep -r "error-text" modules/
   ```

3. **Check related docs:**
   - DEVICE-TIERS.md — Device roles & requirements
   - MODULE-ORGANIZATION.md — Module patterns
   - CONTAINER-HOST-SETUP.md — where the container host module lives

4. **Create minimal reproduction:**
   - Comment out recent changes
   - Test on a different host
   - Isolate to one module

---

## Reporting Issues

When reporting a bug, include:

```
Device: <name from inventory.nix>
Role: <tier from DEVICE-TIERS.md>
Symptom: <what happened>
Diagnostic output:
  - jj log -n 5
  - systemctl list-failed
  - journalctl -xe -n 30
Recent changes:
  - jj log -n 5 -p
Environment:
  - nix --version
  - jj --version
```

---

## Related Resources

- **Architecture:** DEVICE-TIERS.md, MODULE-ORGANIZATION.md
- **Containers:** CONTAINER-HOST-SETUP.md
- **Secrets:** SECRETS-MANAGEMENT.md
- **Backups:** BACKUP-RECOVERY.md
- **CI/CD:** kleinbem/docs/MAINTENANCE-AUTOMATION.md

