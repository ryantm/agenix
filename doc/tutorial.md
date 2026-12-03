# Tutorial {#tutorial}

1. Enable `agenix` on the system you want to deploy secrets to (by setting `age.enable = true;` in its NixOS or nix-darwin configuration) and rebuild once. This automatically generates a post-quantum host keypair at `/etc/agenix/key.txt` (`0600`) and `/etc/agenix/key.pub` (`0644`).

2. Generate a post-quantum user keypair on your workstation:

   ```ShellSession
   $ agenix --keygen
   ```

   This creates `~/.config/age/key.txt` (`0600`) and `~/.config/age/key.pub` (`0644`).

3. Make a directory to store secrets, public keys, and an `agenix-rules.nix` file for listing secrets and their recipient keys (this file is **not** imported into your NixOS configuration; it is only used by the `agenix` CLI):

   ```ShellSession
   $ mkdir -p secrets/keys
   $ cd secrets
   $ cp ~/.config/age/key.pub keys/user1.pub
   $ ssh system1 cat /etc/agenix/key.pub > keys/system1.pub
   $ touch agenix-rules.nix
   ```

4. Add recipient public key files to `agenix-rules.nix` (because `age1pq1...` public keys are ~2 KB long, referencing `.pub` files as Nix paths keeps the rules file clean; string literals are also supported):
   ```nix
   let
     user1 = ./keys/user1.pub;
     user2 = ./keys/user2.pub;
     users = [ user1 user2 ];

     system1 = ./keys/system1.pub;
     system2 = ./keys/system2.pub;
     systems = [ system1 system2 ];
   in
   {
     "secret1.age".publicKeys = [ user1 system1 ];
     "secret2.age".publicKeys = users ++ systems;
     "armored-secret.age" = {
       publicKeys = [ user1 ];
       armor = true;
     };
   }
   ```
   Each recipient needs the corresponding private key to decrypt the secret. The optional `armor = true` rule produces Base64 text, which can make diffs easier to read. If you are migrating existing secrets that use SSH keys, see [Post-quantum migration](#post-quantum-migration).

5. Edit secret files (these instructions assume your key is at `~/.config/age/key.txt`):
   ```ShellSession
   $ agenix -e secret1.age
   ```
   You can also pipe complete contents into `agenix -e secret1.age` to create
   or replace a secret without a decryption key. This overwrites the previous
   contents rather than editing them.

   ```ShellSession
   $ printf '%s\n' 'new secret' | agenix -e secret1.age
   ```

   To edit an existing secret with a key outside the default paths, pass it explicitly:

   ```ShellSession
   $ agenix -e secret1.age -i /path/to/key.txt
   ```
6. Add secret to a NixOS module config:
   ```nix
   {
     age.secrets.secret1.file = ../secrets/secret1.age;
   }
   ```
7. Use the secret in your config:
   ```nix
   {
     users.users.user1 = {
       isNormalUser = true;
       hashedPasswordFile = config.age.secrets.secret1.path;
     };
   }
   ```
8. NixOS rebuild or use your deployment tool like usual.

   The secret will be decrypted to the value of `config.age.secrets.secret1.path` (`/run/agenix/secret1` by default).

## Using agenix with Home Manager

The Home Manager module follows the same approach for secrets scoped to one
user. Install it using one of the methods above, set `age.enable = true;` to
bootstrap `~/.config/age/key.txt` + `key.pub` (or run `agenix --keygen`), then
declare a secret:

```nix
{
  age.secrets.example-secret.file = ../secrets/example-secret.age;
}
```

The module automatically generates and tries `${config.xdg.configHome}/age/key.txt`
(as well as legacy `~/.ssh/id_ed25519` and `~/.ssh/id_rsa` during migration) by default.
Set `age.identityPaths` to absolute paths if your keys are elsewhere. Use
`config.age.secrets.example-secret.path` for an application option that accepts
a secret file path.

After `home-manager switch`, secrets are available under
`$XDG_RUNTIME_DIR/agenix` on Linux or the Darwin user temporary directory by
default. See the [Home Manager module reference](#home-manager-module-reference)
for its options.
