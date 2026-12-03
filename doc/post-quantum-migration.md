# Post-quantum migration {#post-quantum-migration}

Legacy `age` encryption using SSH keys (`ssh-ed25519`, `ssh-rsa`) or classic `age1...` (X25519) keys is deprecated because files encrypted with those keys are vulnerable to future quantum computers ("harvest now, decrypt later"). `age` v1.3.0+ supports hybrid post-quantum encryption (`mlkem768x25519`, with `age1pq1...` public keys and `AGE-SECRET-KEY-PQ-1...` secret keys, plus hardware-backed `age1tagpq1...` keys).

SSH keys cannot be converted into post-quantum encryption keys — even OpenSSH's post-quantum host keys (`ssh-mldsa44-ed25519`) are signature keys, not key-encapsulation keys. Each user and host needs a native post-quantum `age` identity.

> [!IMPORTANT]
> `age` refuses to mix post-quantum and legacy recipients in the same `.age` file (a single legacy recipient would weaken the whole secret). However, `age --decrypt` accepts **both** post-quantum and legacy SSH identities at the same time. This lets you migrate hosts and secrets with zero downtime in two phases.

## Before you start

1. **Upgrade target hosts to `age >= 1.3.0` first.** NixOS 26.05+ ships `age` 1.3.2. If a target host is still running `age < 1.3.0` (or `rage < 0.13.0`), it will fail to decrypt post-quantum `.age` files.
2. **Update your `agenix` input.** If your `flake.nix` still has `inputs.agenix.inputs.darwin.follows = "";` from an older release, remove that unused line before running `nix flake update agenix`.
3. **Persist the host key on impermanent systems.** By default, `agenix` generates the host identity at `/etc/agenix/key.txt` (mode `0600`) and writes its public key to `/etc/agenix/key.pub` (mode `0644`). If your root filesystem is ephemeral, persist `/etc/agenix/key.txt` or point `age.key.path` at persistent storage marked `neededForBoot = true`.

## Phase 1: Provision post-quantum identities (zero downtime)

Existing SSH-encrypted secrets keep decrypting throughout this phase, and hosts will log a single activation-time summary warning listing secrets that still use legacy encryption.

1. **Hosts (NixOS / nix-darwin):** Upgrade `agenix` and deploy to your hosts (or publish to your fleet update pipeline).
   - Any host that already has enabled `age.secrets` has `age.enable = true` and `age.key.enable = true` by default, so rebuilding automatically generates `/etc/agenix/key.txt` (`0600`) and `/etc/agenix/key.pub` (`0644`) while keeping existing SSH host keys in `age.identityPaths`.
   - For a new host with no secrets yet, set `age.enable = true;` and rebuild once to generate `/etc/agenix/key.txt` and `/etc/agenix/key.pub` (secret mounting is skipped until secrets are configured).
   - **Offline or asleep machines in a fleet:** It is completely safe to roll out Phase 1 when laptops or workstations are offline. Online hosts generate keys right away; offline hosts generate `/etc/agenix/key.txt` and `/etc/agenix/key.pub` automatically on their next rebuild or pull-based update.
   - Verify key generation on each host:

     ```ShellSession
     $ ssh host1 'sudo stat -c "%U:%G %a %n" /etc/agenix/key.txt /etc/agenix/key.pub && head -c 20 /etc/agenix/key.pub; echo'
     ```

2. **Users (developers & Home Manager):**
   - Run `agenix --keygen` on the machine where you edit secrets to generate `~/.config/age/key.txt` (`0600`) and `~/.config/age/key.pub` (`0644`).
   - With Home Manager, `age.key.enable` also defaults to `true` whenever `age.enable = true`, automatically creating `${config.xdg.configHome}/age/key.txt` and `key.pub` on activation.
   - If you edit secrets from multiple workstations, either generate a separate key on each workstation (and list each `.pub` file in `agenix-rules.nix`) or back up your private key securely.

## Phase 2: Audit rules, collect public keys, and rekey incrementally

1. **Audit your rules file and prune retired hosts:**
   - If you still use the legacy `secrets.nix` filename, rename it to `agenix-rules.nix`.
   - Run `agenix --check` to see every secret still using legacy encryption.
   - Remove any decommissioned or retired hosts from `agenix-rules.nix`. Because all recipients of a given secret must be migrated together, leaving a retired host in a secret's `publicKeys` list will block migrating that secret.

2. **Collect public keys into a `keys/` directory:**
   Because `age1pq1...` public keys are ~2 KB long, storing them as `.pub` files in your secrets repository keeps `agenix-rules.nix` readable. `agenix` accepts Nix path literals directly in `publicKeys` and ignores blank lines and `#` comments:

   ```ShellSession
   $ mkdir -p keys
   $ cp ~/.config/age/key.pub keys/alice.pub
   $ ssh host1 cat /etc/agenix/key.pub > keys/host1.pub
   ```

3. **Update `agenix-rules.nix` and rekey (all at once or incrementally):**
   On a multi-host fleet where some laptops are still offline, you do **not** have to wait for every machine before starting Phase 2:
   - Migrate **host-scoped secrets** (for example, a single server's credentials) as soon as that host and your user key are ready.
   - Hold **fleet-wide secrets** (for example, shared user passwords or VPN keys) on SSH until every active recipient host has completed Phase 1 and you have collected its `/etc/agenix/key.pub`.

   ```nix
   {
     # Already migrated to post-quantum:
     "server1-api-token.age".publicKeys = [
       ./keys/alice.pub
       ./keys/host1.pub
     ];

     # Still waiting for an offline laptop to complete Phase 1:
     "shared-password.age".publicKeys = [ aliceSsh host1Ssh laptop1Ssh ];
   }
   ```

   Because `agenix` auto-discovers both `~/.config/age/key.txt` and `~/.ssh/id_ed25519` / `~/.ssh/id_rsa`, it decrypts legacy files with your SSH key and re-encrypts them to the new post-quantum recipients:

   ```ShellSession
   # Migrate a single secret (or subset of secrets) without touching others:
   $ agenix -r server1-api-token.age

   # Or migrate every remaining legacy secret (skipping already-PQ secrets):
   $ agenix -r --only-legacy
   ```

   Track your remaining legacy secrets at any time:

   ```ShellSession
   $ agenix --check
   ```

## Phase 3: Rotate exposed secrets and enforce post-quantum

> [!WARNING]
> Re-encrypting a `.age` file protects future values, **not** ciphertexts already recorded in git history. If a secret was ever committed to a public or shared repository under legacy SSH/X25519 encryption, **rotate the underlying secret** (passwords, API tokens, private keys) after migrating.

Once `agenix --check` reports zero legacy secrets:

- Enforce post-quantum encryption in CI with `agenix --check --require-pq` (or `AGE_PQC_REQUIRED=ALLOW_ONLY_DECRYPT`).
- Enforce post-quantum encryption at NixOS / nix-darwin / Home Manager build time with `age.requirePostQuantum = true;`.
- Optionally remove SSH host keys from `age.identityPaths` (hosts no longer need `services.openssh.enable` solely for `agenix`).

## Controlling deprecation warnings

- CLI warnings respect upstream `age`'s `AGE_PQC_WARNINGS=SILENCE_I_KNOW_ITS_NOT_SAFE` and `AGE_PQC_REQUIRED` environment variables.
- Module activation warnings can be silenced with `age.warnOnLegacyEncryption = false;` (or `AGE_PQC_WARNINGS=SILENCE_I_KNOW_ITS_NOT_SAFE`).
