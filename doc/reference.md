# Reference {#reference}

## `age` module reference {#age-module-reference}

### `age.enable`

`age.enable` controls whether agenix runs key generation and secret activation.
It defaults to true when at least one secret is enabled, and false otherwise.
Set `age.enable = true` on a fresh host with no secrets yet to generate its
post-quantum keypair without mounting or activating secrets.
Set it to false to disable the module even when secrets are configured.
Switching an existing system to `false` does not remove secrets already
decrypted in `/run`; reboot to clear them.

### `age.verbosity`

`age.verbosity` controls agenix's routine activation messages. It accepts
`"quiet"`, `"summary"`, `"progress"`, or `"detailed"` and defaults to
`"detailed"`, preserving the current output.

| Value | Messages |
| --- | --- |
| `"quiet"` | No routine agenix messages |
| `"summary"` | One decryption summary |
| `"progress"` | Summary and generation, linking, cleanup, and ownership steps |
| `"detailed"` | All of the above, plus one line per secret |

Warnings and errors remain visible at every level. The Home Manager module
uses the same levels, without an ownership step. This option does not control
output from Nix, systemd, other activation scripts, or the `agenix` CLI.
The CLI's `-v` option enables shell tracing independently of this setting.

### `age.secrets`

`age.secrets` attrset of secrets. You always need to use this
configuration option. Defaults to `{}`.

### `age.secrets.<name>.enable`

`age.secrets.<name>.enable` defaults to true. Set it to false to omit that
secret from the installed generation. A disabled secret does not need a
`file` value.

### `age.secrets.<name>.file`

`age.secrets.<name>.file` is the path to the encrypted `.age` for this
secret. This is required for enabled secrets.

Example:

```nix
{
  age.secrets.monitrc.file = ../secrets/monitrc.age;
}
```

### `age.secrets.<name>.path`

`age.secrets.<name>.path` is the path where the secret is decrypted
to. Defaults to `/run/agenix/<name>` (`config.age.secretsDir/<name>`).

Example defining a different path:

```nix
{
  age.secrets.monitrc = {
    file = ../secrets/monitrc.age;
    path = "/etc/monitrc";
  };
}
```

For many services, you do not need to set this. Instead, refer to the
decryption path in your configuration with
`config.age.secrets.<name>.path`.

Example referring to path:

```nix
{
  users.users.ryantm = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.passwordfile-ryantm.path;
  };
}
```

#### builtins.readFile anti-pattern

```nix
{
  # Do not do this!
  config.password = builtins.readFile config.age.secrets.secret1.path;
}
```

This can cause the cleartext to be placed into the world-readable Nix
store. Instead, have your services read the cleartext path at runtime.

### `age.secrets.<name>.mode`

`age.secrets.<name>.mode` is permissions mode of the decrypted secret
in a format understood by chmod. Usually, you only need to use this in
combination with `age.secrets.<name>.owner` and
`age.secrets.<name>.group`

Example:

```nix
{
  age.secrets.nginx-htpasswd = {
    file = ../secrets/nginx.htpasswd.age;
    mode = "770";
    owner = "nginx";
    group = "nginx";
  };
}
```

### `age.secrets.<name>.owner`

`age.secrets.<name>.owner` is the username of the decrypted file's
owner. Usually, you only need to use this in combination with
`age.secrets.<name>.mode` and `age.secrets.<name>.group`

Example:

```nix
{
  age.secrets.nginx-htpasswd = {
    file = ../secrets/nginx.htpasswd.age;
    mode = "770";
    owner = "nginx";
    group = "nginx";
  };
}
```

### `age.secrets.<name>.group`

`age.secrets.<name>.group` is the name of the decrypted file's
group. Usually, you only need to use this in combination with
`age.secrets.<name>.owner` and `age.secrets.<name>.mode`

Example:

```nix
{
  age.secrets.nginx-htpasswd = {
    file = ../secrets/nginx.htpasswd.age;
    mode = "770";
    owner = "nginx";
    group = "nginx";
  };
}
```

### `age.secrets.<name>.symlink`

`age.secrets.<name>.symlink` is a boolean. If true (the default),
secrets are symlinked to `age.secrets.<name>.path`. If false, secrets
are copied to `age.secrets.<name>.path`. Usually, you want to keep
this as true, because it secure cleanup of secrets no longer
used. (The symlink will still be there, but it will be broken.) If
false, you are responsible for cleaning up your own secrets after you
stop using them.

Some programs do not like following symlinks (for example Java
programs like Elasticsearch).

Example:

```nix
{
  age.secrets."elasticsearch.conf" = {
    file = ../secrets/elasticsearch.conf.age;
    symlink = false;
  };
}
```

### `age.secrets.<name>.name`

`age.secrets.<name>.name` is the string of the name of the file after
it is decrypted. Defaults to the `<name>` in the attrpath, but can be
set separately if you want the file name to be different from the
attribute name part.

Example of a secret with a name different from its attrpath:

```nix
{
  age.secrets.monit = {
    name = "monitrc";
    file = ../secrets/monitrc.age;
  };
}
```

### `age.package`

The `age` package used for decryption, post-quantum key generation (`age-keygen`),
and secret inspection (`age-inspect`). Defaults to `pkgs.age`.

### `age.ageBin`

`age.ageBin` is the string path to the `age` binary. Usually, you
don't need to change this. Defaults to `"${config.age.package}/bin/age"`.

Overriding `age.ageBin` example:

```nix
{pkgs, ...}:{
    age.ageBin = "${pkgs.age}/bin/age";
}
```

### `age.key.enable`

Whether to automatically generate a post-quantum `age` host identity (`age-keygen -pq`)
when `age.enable` is true and `age.key.path` does not yet exist. Defaults to `true`.
Set to `false` if you manage host identities externally.

### `age.key.path`

Path where the host's post-quantum `age` private key is stored (mode `0600`).
Defaults to `"/etc/agenix/key.txt"`. Must be a string path, not a Nix path literal.

### `age.key.publicKeyPath`

Path where the host's post-quantum `age` public key is written (mode `0644`).
Defaults to `"/etc/agenix/key.pub"` (derived from `age.key.path`).

### `age.warnOnLegacyEncryption`

Whether to emit a single activation-time summary warning on `stderr` when any
enabled secrets use deprecated non-post-quantum encryption. Defaults to `true`.
Can also be silenced by setting `AGE_PQC_WARNINGS=SILENCE_I_KNOW_ITS_NOT_SAFE`.

### `age.requirePostQuantum`

When `true`, adds a build-time check verifying via `age-inspect` that every enabled
secret uses post-quantum encryption (`mlkem768x25519` or `mlkem768p256tag`), failing
the build otherwise. Defaults to `false`.

### `age.identityPaths`

`age.identityPaths` is a list of paths to recipient keys to try to use to
decrypt the secrets. By default, it includes `age.key.path` (when `age.key.enable`
is true) followed by the `rsa` and `ed25519` keys in `config.services.openssh.hostKeys`
(or `/etc/ssh/ssh_host_{ed25519,rsa}_key` on Darwin), so both post-quantum and legacy
SSH secrets decrypt seamlessly during migration. The list items should be strings
(`"/etc/agenix/key.txt"`), not Nix paths (`../path/to/key.txt`), as the latter would
copy your private key to the Nix store, which is the exact situation `agenix` is
designed to avoid. At least one of the file paths must be present at runtime and able
to decrypt the secret in question. Overriding `age.identityPaths` example:

```nix
{
    age.identityPaths = [ "/var/lib/persistent/agenix/key.txt" ];
}
```

### `age.secretsDir`

`age.secretsDir` is the directory where secrets are symlinked to by
default.Usually, you don't need to change this. Defaults to
`/run/agenix`.

Overriding `age.secretsDir` example:

```nix
{
    age.secretsDir = "/run/keys";
}
```

### `age.secretsMountPoint`

`age.secretsMountPoint` is the directory where the secret generations
are created before they are symlinked. Usually, you don't need to
change this. Defaults to `/run/agenix.d`.


Overriding `age.secretsMountPoint` example:

```nix
{
    age.secretsMountPoint = "/run/secret-generations";
}
```

## Home Manager module reference {#home-manager-module-reference}

The Home Manager module manages secrets for one user. Its options are separate
from the NixOS module options above, even where they share a name.

### `age.enable`

Defaults to true when at least one secret is enabled. Set `age.enable = true`
without secrets to auto-generate `${config.xdg.configHome}/age/key.txt` and `key.pub`
without starting the secrets service. Set it to false to disable the Home Manager
agenix module. Disabling the service does not remove secrets decrypted by earlier activations.

### `age.verbosity`

Accepts the same four levels described above and defaults to `"detailed"`.
There is no ownership step in the Home Manager service. Warnings and errors
remain visible at every level.

### `age.package`

The `age` package used to decrypt secrets, generate post-quantum keys, and inspect files.
Defaults to `pkgs.age`.

### `age.key.enable`

Whether to automatically generate a post-quantum `age` user identity when `age.enable`
is true and `age.key.path` does not yet exist. Defaults to `true`.

### `age.key.path`

Path where the user's post-quantum `age` private key is stored (mode `0600`).
Defaults to `"${config.xdg.configHome}/age/key.txt"`.

### `age.key.publicKeyPath`

Path where the user's post-quantum `age` public key is written (mode `0644`).
Defaults to `"${config.xdg.configHome}/age/key.pub"`.

### `age.warnOnLegacyEncryption`

Whether to emit a single activation-time summary warning on `stderr` when enabled
secrets use deprecated non-post-quantum encryption. Defaults to `true`.

### `age.requirePostQuantum`

When `true`, verifies at build time via `age-inspect` that all enabled secrets use
post-quantum encryption. Defaults to `false`.

### `age.secrets`

An attribute set of secrets. Defaults to `{}`.

### `age.secrets.<name>.enable`

Defaults to true. Set it to false to omit the secret; a disabled secret does
not need a `file` value.

### `age.secrets.<name>.file`

The path to the encrypted `.age` file. Required for enabled secrets.

### `age.secrets.<name>.name`

The decrypted file's name under `age.secretsDir`. Defaults to `<name>` from
the attribute path.

### `age.secrets.<name>.path`

The destination of the decrypted secret. Defaults to
`config.age.secretsDir/<name>`, which is usually
`$XDG_RUNTIME_DIR/agenix/<name>` on Linux or
`$(getconf DARWIN_USER_TEMP_DIR)/agenix/<name>` on Darwin.

### `age.secrets.<name>.mode`

Permissions of the decrypted secret in a format understood by `chmod`.
Defaults to `"0400"`.

### `age.secrets.<name>.symlink`

Defaults to true. If true, the destination is a symlink to the current secret
generation. If false, the decrypted file is copied to its destination; you
are then responsible for removing it when no longer needed.

### `age.identityPaths`

Paths to `age` or SSH private keys to try for decryption. By default, the module
includes `age.key.path` (when `age.key.enable` is true) followed by
`<home>/.ssh/id_ed25519` and `<home>/.ssh/id_rsa`, using `config.home.homeDirectory`
for `<home>`. At least one readable identity must be available when secrets are
decrypted. Use strings containing absolute paths when overriding this option; a Nix
path would copy the private key into the world-readable Nix store.

### `age.secretsDir`

Directory where secrets are exposed. Defaults to `$XDG_RUNTIME_DIR/agenix`
on Linux and `$(getconf DARWIN_USER_TEMP_DIR)/agenix` on Darwin.

### `age.secretsMountPoint`

Directory where generations are created before they are linked. Defaults to
`$XDG_RUNTIME_DIR/agenix.d` on Linux and
`$(getconf DARWIN_USER_TEMP_DIR)/agenix.d` on Darwin.

## agenix CLI reference {#agenix-cli-reference}

```
agenix - edit, rekey, and check age secret files

agenix -e FILE [-i PRIVATE_KEY]
agenix -r [--only-legacy] [-i PRIVATE_KEY] [FILE...]
agenix -c [--require-pq]
agenix -d FILE [-i PRIVATE_KEY]
agenix --keygen [PATH]

options:
-h, --help                show help
-e, --edit FILE           edits FILE using $EDITOR
-r, --rekey [FILE...]     re-encrypts all (or specified) secrets with configured recipients
    --only-legacy         with -r/--rekey, skip secrets already using post-quantum encryption
-c, --check               checks encrypted recipients and post-quantum status against the rules
    --require-pq          with -c/--check, fail if any secret uses non-post-quantum encryption
-d, --decrypt FILE        decrypts FILE to STDOUT
    --keygen [PATH]       generates a post-quantum age identity (default: ~/.config/age/key.txt)
-i, --identity PATH       identity to use when decrypting (can be repeated)
-v, --verbose             verbose output

FILE an age-encrypted file

PRIVATE_KEY a path to a private age or SSH key used to decrypt file
If -i is omitted, agenix tries ~/.config/age/key.txt (respecting XDG_CONFIG_HOME),
  ~/.config/age/keys.txt, ~/.ssh/id_ed25519, and ~/.ssh/id_rsa.

EDITOR environment variable of editor to use when editing FILE

If STDIN is not interactive, its contents replace the secret.
Piped input replaces a secret without decrypting it first.

AGENIX_RULES environment variable with path to Nix file specifying recipient public keys.
Searches the current directory for agenix-rules.nix, then secrets.nix.
Searches parent directories for agenix-rules.nix only.
Resolves relative secret paths from the selected rules file's directory.
```

In `agenix-rules.nix`, entries in `publicKeys` may be either public key strings
or Nix path literals (such as `./keys/host1.pub`). Blank lines and `#` comments
are ignored automatically.

`agenix --check` verifies each encrypted `.age` file header against the rules
file without decrypting it:

- For post-quantum secrets (`age1pq1...` / `age1tagpq1...`), it verifies header
  and armor integrity, post-quantum stanza types, and that the recipient stanza
  count matches the rules, printing `✓` (anonymous `mlkem768x25519` stanzas
  cannot be matched to individual public keys).
- For legacy secrets (`ssh-ed25519`, `ssh-rsa`, classic `age1...`), it verifies
  SSH 32-bit recipient tags (or stanza counts for classic `age1...`), printing
  `⚠` with a deprecation warning. Passing `--require-pq` (or setting
  `AGE_PQC_REQUIRED=ALLOW_ONLY_DECRYPT` or `YES`) makes `--check` exit nonzero
  on any legacy secret.
- Mixing post-quantum and legacy recipients in the same secret is rejected.

Like `age` itself, `agenix --check` does not authenticate the encrypted payload.

> [!WARNING]
> The legacy `RULES` environment variable and automatic discovery of
> `secrets.nix` still work, but agenix warns when either is used. Both will be
> removed in a future version. Explicitly selecting `secrets.nix` with
> `AGENIX_RULES` does not warn.
