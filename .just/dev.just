import 'common.just'

set working-directory := ".."

# --- Local Development Workflows ---

# Probe cache coverage; exit 0 = cached, 1 = would build locally, 2 = probe failed.
# Assembly-only drvs (activation, units, sops manifests, preferLocalBuild) count
# as covered (scripts/heavy-drvs.sh): CI never builds them for the host.
[group("Development")]
attic-coverage host="$(hostname)":
    #!/usr/bin/env bash
    set -uo pipefail
    echo "🔍 Probing cache coverage for {{host}} closure..."
    rc=0
    output=$({{LOCK_CMD}} nix build --no-link --dry-run .#nixosConfigurations.{{host}}.config.system.build.toplevel {{OVERRIDES}} --impure 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
        # An evaluation error leaves no "will be built" list either; don't report it as covered.
        echo "❌ Coverage probe failed (exit $rc) — the closure doesn't evaluate or build-plan:"
        echo "$output" | grep -iE 'error' | head -5
        exit 2
    fi
    if ! classified=$(echo "$output" | scripts/heavy-drvs.sh); then
        echo "❌ Coverage probe failed: couldn't classify the build plan."
        exit 2
    fi
    if [ -z "$classified" ]; then
        echo "✓ Closure fully covered by Attic + cache.nixos.org — apply will only download."
        exit 0
    fi
    mapfile -t heavy < <(sed -n 's/^heavy //p' <<<"$classified")
    small=$(grep -c '^small ' <<<"$classified" || true)
    if [ "${#heavy[@]}" -eq 0 ]; then
        echo "✓ Covered except $small small system-assembly steps (build locally in seconds)."
        exit 0
    fi
    echo "⚠️  ${#heavy[@]} derivations would build locally (not in any cache), plus $small small system-assembly steps:"
    printf '  %s\n' "${heavy[@]}" | head -25
    echo ""
    echo "   Tip: commit + push so CI builds them → pulls into Attic → just jj::pull-all && just dev::apply {{host}}"
    exit 1

# Exit 0 = built, 1 = failed or cancelled, 2 = still building,
# 3 = GitHub did not answer, 4 = no build of this commit.
# What CI's build of a host said for the newest pushed commit in @'s history.
[group("Development")]
[no-exit-message]
ci-status host="$(hostname)":
    #!/usr/bin/env bash
    set -uo pipefail
    repo=kleinbem/nix-config
    sha=$(jj log --ignore-working-copy --no-graph -r 'heads(::@ & ::main@origin)' -T commit_id 2>/dev/null)
    [ -n "$sha" ] || { echo "ℹ️  CI status unknown: no pushed commit found."; exit 4; }
    at="{{host}} at ${sha:0:8}"
    no_answer() { echo "ℹ️  CI status of $at unknown: GitHub didn't answer."; exit 3; }
    status=$(timeout 15 gh api "repos/$repo/commits/$sha/statuses?per_page=100" \
        --jq '[.[] | select(.context == "CI/{{host}}")][0] // empty | [.state, .description, .target_url] | @tsv' 2>/dev/null) || no_answer
    if [ -z "$status" ]; then
        # A run queued behind an older one hasn't set its status yet, and one
        # cancelled in the queue never will: take the run's own state. A green
        # run without a status for this host didn't build it.
        workflow=build-all.yaml
        [ "{{host}}" != nixos-nvme ] || workflow=build-nvme.yaml
        status=$(timeout 15 gh api "repos/$repo/actions/workflows/$workflow/runs?head_sha=$sha" \
            --jq '.workflow_runs[0] // empty | select(.status != "completed" or (.conclusion | IN("success", "skipped", "neutral") | not))
                | [if .status == "completed" then .conclusion else "pending" end, "run \(.conclusion // .status)", .html_url] | @tsv' 2>/dev/null) || no_answer
        [ -n "$status" ] || { echo "ℹ️  CI has no build of $at."; exit 4; }
    fi
    IFS=$'\t' read -r state desc url <<<"$status"

    show_jobs() {
        timeout 15 gh run view "${url##*/}" -R "$repo" --json createdAt,jobs --jq '
            "   triggered \((now - (.createdAt | fromdate)) / 60 | floor) min ago, \([.jobs[] | select(.status == "completed")] | length) of \(.jobs | length) jobs done",
            (.jobs[] | select(.conclusion == "failure") | "   ✗ \(.name)"),
            (.jobs[] | select(.status == "in_progress") | "   ⏵ \(.name)")' 2>/dev/null || true
        echo "   $url"
    }

    case "$state" in
        success) echo "✓ CI built $at; anything not cached comes from local changes." ;;
        pending)
            echo "⏳ CI is still building $at:"
            show_jobs
            exit 2
            ;;
        failure)
            echo "❌ CI could not build $at: $desc"
            show_jobs
            echo "   A local build most likely fails the same way."
            exit 1
            ;;
        *)
            echo "⚠️  CI's build of $at did not finish: $desc"
            echo "   $url"
            exit 1
            ;;
    esac

[group("Development")]
apply *args="":
    #!/usr/bin/env bash
    set -euo pipefail
    set -- {{args}}

    TARGET_HOST="$(hostname)"
    MODE="switch"
    FAST=0
    DEBUG=0
    AUTH=""
    ROLLBACK=0
    ALLOW_LOCAL=0

    show_help() {
        cat <<'HELP'
    Usage: just dev::apply [HOST] [FLAGS]

    Align sub-flakes with origin/main, check CI's build of
    that commit, evaluate the host closure, surface any paths not yet in Attic, and switch the system.
    If HOST is provided, applies to that remote device using nixos-rebuild.

    Mode flags (mutually exclusive):
      (default)         Build the current config, activate it immediately, AND set as boot default.
      --boot            Build and set as boot default ONLY (activates on next reboot).
      --rollback        Roll back to the previous system generation.

    Modifiers (composable with each other and with mode flags):
      --fast            Skip the eval check + attic-coverage probe.
                        Use when you trust the current state and want speed.
      --debug           Verbose nh output + --show-trace on the build.
      --auth sudo       Cache the sudo timestamp up front; avoids mid-run prompt.
      --allow-local-build
                        Don't ask when CI isn't green or paths would build locally.

      -h, --help        Print this help and exit.

    Examples:
      just dev::apply
      just dev::apply core-pi
      just dev::apply core-pi --fast
      just dev::apply --boot --fast
      just dev::apply --debug --auth sudo
      just dev::apply --rollback
    HELP
    }

    # Parse arguments
    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help) show_help; exit 0 ;;
            --fast) FAST=1; shift ;;
            --debug) DEBUG=1; shift ;;
            --boot) MODE="boot"; shift ;;
            --rollback) ROLLBACK=1; shift ;;
            --allow-local-build) ALLOW_LOCAL=1; shift ;;
            --auth) AUTH="$2"; shift 2 ;;
            --auth=*) AUTH="${1#--auth=}"; shift ;;
            -*) echo "❌ Unknown flag: $1" >&2; echo "Try: just dev::apply --help" >&2; exit 2 ;;
            *)
                # If we haven't seen a flag, it's the target host.
                # If it's `sudo`, it might be an auth argument passed strangely, but we support --auth=sudo.
                if [ "$1" = "sudo" ]; then AUTH="sudo"; else TARGET_HOST="$1"; fi
                shift
                ;;
        esac
    done

    # Cache sudo timestamp if requested
    if [ "$AUTH" = "sudo" ] || [ "$AUTH" = "preauth" ] || [ "$AUTH" = "auth" ]; then
        sudo -v
        while true; do sudo -nv; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
        SUDO_PID=$!
        trap 'kill $SUDO_PID 2>/dev/null || true' EXIT
    fi

    # --rollback short-circuits everything else; no pull, no eval needed
    if [ "$ROLLBACK" -eq 1 ]; then
        echo "↩️  Rolling back system to previous generation on $TARGET_HOST..."
        if [ "$TARGET_HOST" = "$(hostname)" ]; then
            {{LOCK_CMD}} nh os switch --rollback . -- {{OVERRIDES}}
        else
            echo "Remote rollback via nixos-rebuild not yet implemented."
            exit 1
        fi
        exit 0
    fi

    # 1. Align with CI's last green build (fetch + rebase every sub-repo)
    if [ -f "{{META}}/nix/justfile" ]; then just -f "{{META}}/nix/justfile" jj::pull-all; elif [ -f "{{META}}/justfile" ]; then just -f "{{META}}/justfile" jj::pull-all; fi

    # No lockfile re-pin: builds pass OVERRIDES and CI bumps the sibling pins on
    # main; uncommitted re-pins conflict on the next pull. By hand if needed:
    # `just maintenance::update-local` in nix/.

    # 2. CI's verdict first: the eval below takes minutes. Asks only at a
    # terminal; the coverage probe still catches uncached paths after it.
    while true; do
        ci=0
        just dev::ci-status "$TARGET_HOST" || ci=$?
        if [ "$ci" -ne 1 ] && [ "$ci" -ne 2 ]; then break; fi
        if [ "$FAST" -eq 1 ] || [ "$ALLOW_LOCAL" -eq 1 ] || [ ! -t 0 ]; then break; fi
        if [ "$ci" -eq 1 ]; then
            read -r -p "Apply anyway? [y/N] " answer || answer=n
            # Some terminal modes send \r with Enter; here and below.
            case "${answer//[[:space:]]/}" in [yY]*) break ;; *) echo "Not applying."; exit 1 ;; esac
        fi
        read -r -p "[w]ait for CI, [c]ontinue or [a]bort? [W/c/a] " answer || answer=a
        case "${answer//[[:space:]]/}" in
            [cC]*) break ;;
            ""|[wW]*) ;;
            *) echo "Not applying."; exit 1 ;;
        esac
        echo "Waiting for CI, checking every minute (Ctrl-C stops)..."
        while [ "$ci" -eq 2 ] || [ "$ci" -eq 3 ]; do
            sleep 60
            ci=0
            just dev::ci-status "$TARGET_HOST" >/dev/null || ci=$?
        done
    done

    # 3. Eval check + cache coverage (skipped with --fast)
    if [ "$FAST" -eq 0 ]; then
        if [ "$TARGET_HOST" = "$(hostname)" ]; then
            just dev::check
        else
            echo "✅ Verifying NixOS configuration for $TARGET_HOST..."
            {{LOCK_CMD}} {{TIMER}} nix eval .#nixosConfigurations."$TARGET_HOST".config.system.build.toplevel.drvPath {{OVERRIDES}} --impure
        fi
        cov=0
        just dev::attic-coverage "$TARGET_HOST" || cov=$?
        if [ "$cov" -eq 2 ]; then
            echo "❌ Not applying: the coverage probe failed." >&2
            exit 1
        fi
        # Why paths are missing: CI failed on this commit, or isn't done yet.
        [ "$cov" -ne 1 ] || just dev::ci-status "$TARGET_HOST" || true
        if [ "$cov" -eq 1 ] && [ "$ALLOW_LOCAL" -eq 0 ]; then
            # Building locally can take hours.
            if [ -t 0 ]; then
                read -r -p "Build these locally anyway? [y/N] " answer
                # Strip stray whitespace/CR (some terminal modes send \r with Enter).
                answer=$(printf '%s' "$answer" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
                case "$answer" in y|yes) ;; *) echo "Not applying. Wait for CI, or rerun with --allow-local-build."; exit 1 ;; esac
            else
                echo "❌ Not applying: paths would build locally. Wait for CI, or rerun with --allow-local-build." >&2
                exit 1
            fi
        fi
    fi

    # 4. Deploy!
    if [ "$TARGET_HOST" = "$(hostname)" ]; then
        # A pull deploy switching at the same moment makes one of the two fail.
        # A running oneshot is "activating", which is-active's exit code misses.
        waited=0
        while [[ "$(systemctl is-active nixos-upgrade.service 2>/dev/null)" =~ ^(active|activating|reloading)$ ]] ||
            { command -v comin >/dev/null && comin status --json 2>/dev/null | jq -e '.deployer.is_deploying' >/dev/null; }; do
            [ "$waited" -eq 0 ] && echo "⏳ A pull deploy is switching this host; waiting for it to finish..."
            if [ "$waited" -ge 1800 ]; then
                echo "❌ The pull deploy is still running after 30 min; not applying." >&2
                exit 1
            fi
            sleep 10
            waited=$((waited + 10))
        done
        nh_mode="$MODE"
        [ "$MODE" = "boot" ] && nh_mode="switch-boot" # just nixos:: uses switch-boot mapping
        [ "$DEBUG" -eq 1 ] && nh_mode="$nh_mode-debug"
        just nixos::"$nh_mode" "$AUTH"
    else
        echo "🚀 Deploying $TARGET_HOST remotely using nixos-rebuild..."
        debug_flag=""
        [ "$DEBUG" -eq 1 ] && debug_flag="--show-trace"

        # nixos-rebuild's ssh subprocesses don't go through the ssh alias from
        # hosts/nixos-nvme/ssh-fido-recovery.nix, so mirror its fixes: terminal
        # PIN entry (SSH_ASKPASS_REQUIRE=never), then usbreset/agent restart.
        export SSH_ASKPASS_REQUIRE=never
        yubikey_id="1050:0406"
        errfile="$(mktemp)"
        trap 'rm -f "$errfile"' EXIT

        is_fido_glitch() {
            grep -qE 'sign_and_send_pubkey.*(invalid format|agent refused operation)|Connection closed by.*port 22|failed to start SSH connection' "$errfile"
        }

        export NIX_SSHOPTS="${NIX_SSHOPTS:-} -A"
        try_deploy() {
            : >"$errfile"
            # --no-reexec: prevents cross-architecture deployments (e.g. x86_64 -> aarch64)
            # from re-executing into the target architecture's nixos-rebuild under QEMU user emulation.
            nixos-rebuild "$MODE" --no-reexec --target-host "$TARGET_HOST" --build-host "$TARGET_HOST" --elevate=sudo --ask-elevate-password --flake .#"$TARGET_HOST" {{OVERRIDES}} $debug_flag 2> >(tee "$errfile" >&2)
        }

        if try_deploy; then
            :
        else
            status=$?
            if is_fido_glitch; then
                echo "⚠️  Detected FIDO2/SSH signing glitch — resetting YubiKey ($yubikey_id) and retrying..." >&2
                usbreset "$yubikey_id" >/dev/null 2>&1 || true
                sleep 1
                if try_deploy; then
                    :
                else
                    status=$?
                    if is_fido_glitch; then
                        echo "⚠️  Still glitching after USB reset — restarting ssh-agent and retrying once more..." >&2
                        systemctl --user restart ssh-agent.service 2>/dev/null || true
                        sleep 1
                        try_deploy
                    else
                        exit "$status"
                    fi
                fi
            else
                exit "$status"
            fi
        fi

        just deployment::push-cache --remote "$TARGET_HOST"
    fi

    # Reference docs are regenerated by CI (sync-docs.yaml) on every PR;
    # writing them here would leave the checkout dirty.

# Before pushing to main: formatting, CI's pre-commit-check and the host evaluation.
[group("Development")]
preflight:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🧹 Formatting (treefmt, whole tree)..."
    nix fmt -- --fail-on-change
    echo "🔎 pre-commit-check (as CI)..."
    {{LOCK_CMD}} nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).pre-commit-check" {{OVERRIDES}} --impure
    just dev::check
    echo "✅ Preflight passed."

# (`nix eval` of the toplevel itself prints evaluation errors inline and exits 0.)
# Evaluate the host's derivation path, so evaluation errors fail.
[group("Development")]
check host="":
    #!/usr/bin/env bash
    set -euo pipefail
    h="{{host}}"
    [ -n "$h" ] || { h="$(hostname -s)"; [ -d "hosts/$h" ] || h="nixos-nvme"; }
    echo "✅ Verifying NixOS configuration for $h..."
    {{LOCK_CMD}} {{TIMER}} nix eval ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" {{OVERRIDES}} --impure

[group("Development")]
check-hosts *args="--impure":
    @echo "🏗️  Verifying all Host Configurations (Evaluation & Build)..."
    @{{LOCK_CMD}} {{TIMER}} nix flake check . {{OVERRIDES}} {{args}}

[group("Development")]
sync-agent:
    #!/usr/bin/env bash
    set -uo pipefail
    echo "🤖 Syncing system context for Antigravity..."
    ./scripts/sync-agent-context.sh
    generated=$?
    # jj diff briefly contends for the working-copy lock with other jj
    # activity (e.g. a jj-aware shell prompt polling status) — retry once
    # after a short wait before giving up, rather than treating one 30s
    # stall as a deadlock.
    timeout 15 jj diff --quiet docs/SYSTEM_REFERENCE.md docs/OPTIONS.md docs/IMPORTS.md docs/REVDEPS.md docs/surveyor-index.json 2>/dev/null
    rc=$?
    if [ "$rc" -eq 124 ]; then
        sleep 2
        timeout 15 jj diff --quiet docs/SYSTEM_REFERENCE.md docs/OPTIONS.md docs/IMPORTS.md docs/REVDEPS.md docs/surveyor-index.json 2>/dev/null
        rc=$?
    fi
    if [ "$rc" -eq 124 ]; then
        echo "  ⏱️  jj diff timed out after retrying — skipping doc-change check (apply not blocked)."
        echo "     (jj working-copy lock stayed held; re-run sync-agent later.)"
    elif [ "$rc" -ne 0 ]; then
        echo "  📝 Reference docs updated — already in jj working copy (@)."
        echo "     Commit when convenient: jj describe -m 'docs: auto-update AI reference docs'"
    fi
    if [ "$generated" -ne 0 ]; then
        echo "  ❌ A generator failed (see above): its document is stale."
        exit "$generated"
    fi

# Blast radius of changed files (nix-surveyor; config in nix-surveyor.toml).
[group("Development")]
impact *args="--changed":
    @nix run .#nix-surveyor -- impact {{args}}

[group("Development")]
lint-conventions *args="":
    @nix run .#nix-surveyor -- lint {{args}}

[group("Development")]
test-python *args="":
    @nix shell .#agent-python --command python3 -m pytest ./scripts/tests/ {{args}}

[group("Development")]
lint-python *args="":
    @nix shell nixpkgs#ruff --command ruff check ./scripts/ {{args}}

[group("Development")]
fmt-python *args="":
    @nix shell nixpkgs#ruff --command ruff format ./scripts/ {{args}}

# Trigger package build(s) on GitHub Actions and push them to Attic.
[group("Development")]
[positional-arguments]
remote-build *args="":
    #!/usr/bin/env bash
    set -euo pipefail

    TARGETS=()
    SYSTEM=""
    HOST="auto"
    FREE_DISK="false"
    NOTIFY="true"
    REF="main"
    WATCH=0

    show_help() {
        cat <<'HELP'
    Usage: just dev::remote-build TARGET [TARGET...] [FLAGS]

    Build one or more packages on GitHub Actions and push them to Attic (system).
    Streams completed dependencies to Attic in the background so partial progress
    is preserved even if a later step fails or times out.

    Arguments:
      TARGET            One or more package attrs (e.g. ollama llama-cpp) or
                        flake installables (e.g. nixpkgs#blender,
                        .#nixosConfigurations.nixos-nvme.pkgs.ollama).

    Flags:
      --system ARCH     Target architecture: x86_64-linux, aarch64-linux, or
                        both (default: current machine's architecture).
      --host HOST       Host pkgs to resolve bare names against (default: auto;
                        use "none" for raw nixpkgs).
      --free-disk       Reclaim ~20 GiB on the runner (for huge builds).
      --no-notify       Disable the ntfy phone alert on completion.
      --ref BRANCH      Git ref to run the workflow on (default: main).
      --watch           Wait and stream the GitHub Actions run logs.
      -h, --help        Print this help and exit.

    Examples:
      just dev::remote-build ollama
      just dev::remote-build ollama llama-cpp --watch
      just dev::remote-build python3Packages.torch --free-disk
      just dev::remote-build ollama --system both
      just dev::remote-build nixpkgs#blender
    HELP
    }

    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help) show_help; exit 0 ;;
            --system) SYSTEM="${2:?--system requires a value}"; shift 2 ;;
            --host) HOST="${2:?--host requires a value}"; shift 2 ;;
            --free-disk) FREE_DISK="true"; shift ;;
            --no-notify) NOTIFY="false"; shift ;;
            --ref) REF="${2:?--ref requires a value}"; shift 2 ;;
            --watch) WATCH=1; shift ;;
            -*) echo "Unknown flag: $1" >&2; exit 1 ;;
            *) TARGETS+=("$1"); shift ;;
        esac
    done

    if [ "${#TARGETS[@]}" -eq 0 ]; then
        show_help
        exit 1
    fi

    if [ -z "$SYSTEM" ]; then
        case "$(uname -m)" in
            x86_64) SYSTEM="x86_64-linux" ;;
            aarch64|arm64) SYSTEM="aarch64-linux" ;;
            *) echo "Unsupported architecture: $(uname -m) — pass --system" >&2; exit 1 ;;
        esac
    fi

    RUN_TAG="rb-$(date +%s)-$$"
    TARGET_STR="${TARGETS[*]}"
    echo "🚀 Dispatching build-package.yaml on $REF ($SYSTEM): $TARGET_STR"
    gh workflow run build-package.yaml \
        --repo kleinbem/nix-config \
        --ref "$REF" \
        -f "target=$TARGET_STR" \
        -f "system=$SYSTEM" \
        -f "host=$HOST" \
        -f "free_disk_space=$FREE_DISK" \
        -f "notify=$NOTIFY" \
        -f "run_tag=$RUN_TAG"

    if [ "$WATCH" -eq 1 ]; then
        run_id=""
        for _ in $(seq 1 15); do
            run_id=$(gh run list --repo kleinbem/nix-config --workflow build-package.yaml --branch "$REF" --limit 10 --json databaseId,displayTitle --jq ".[] | select(.displayTitle | contains(\"$RUN_TAG\")) | .databaseId" | head -n 1)
            [ -n "$run_id" ] && break
            sleep 2
        done
        if [ -n "$run_id" ]; then
            gh run watch --repo kleinbem/nix-config "$run_id"
        else
            echo "⚠️  Timed out waiting for run $RUN_TAG to appear; check: gh run list --repo kleinbem/nix-config --workflow build-package.yaml" >&2
        fi
    else
        echo "   View runs: gh run list --repo kleinbem/nix-config --workflow build-package.yaml"
    fi
