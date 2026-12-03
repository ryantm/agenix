# Features {#features}

* Secrets are encrypted with post-quantum `age` keys (`age1pq1...` / `age1tagpq1...`)
  * automatic host key generation at `/etc/agenix/key.txt` (+ `key.pub`) and Home Manager user key generation at `~/.config/age/key.txt` (+ `key.pub`)
  * `agenix-rules.nix` accepts `.pub` key file paths directly in `publicKeys`
  * legacy SSH keys remain supported during [migration](#post-quantum-migration)
* No GPG
* Very little code, so it should be easy for you to audit
* Encrypted secrets are stored in the Nix store, so a separate distribution mechanism is not necessary
