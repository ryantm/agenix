# Rekeying {#rekeying}

If you change the public keys in `agenix-rules.nix`, you should rekey your
secrets:

```ShellSession
$ agenix --rekey
```

You can also rekey specific secret(s), or skip secrets that already use
post-quantum encryption during a [post-quantum migration](#post-quantum-migration):

```ShellSession
$ agenix --rekey secret1.age secret2.age
$ agenix --rekey --only-legacy
```

To rekey a secret, you have to be able to decrypt it. Because of
randomness in `age`'s encryption algorithms, rekeyed files always change
even if the recipients do not.
