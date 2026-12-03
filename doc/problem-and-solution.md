# Problem and solution {#problem-and-solution}

All files in the Nix store are readable by any system user, so it is not a suitable place for including cleartext secrets. Many existing tools (like NixOps deployment.keys) deploy secrets separately from `nixos-rebuild`, making deployment, caching, and auditing more difficult. Out-of-band secret management is also less reproducible.

`agenix` solves these issues by using `age` (with post-quantum hybrid ML-KEM-768 + X25519 keys) to encrypt secrets into the Nix store. Secrets are decrypted using a host or user private key during system or Home Manager activation. Legacy SSH keys remain supported during migration; see [Post-quantum migration](#post-quantum-migration).
