{
  nixpkgs ? <nixpkgs>,
  pkgs ? import <nixpkgs> {
    inherit system;
    config = { };
  },
  system ? builtins.currentSystem,
  home-manager ? <home-manager>,
}:
pkgs.testers.nixosTest {
  name = "agenix-integration";
  nodes.system1 =
    {
      config,
      pkgs,
      options,
      ...
    }:
    {
      imports = [
        ../modules/age.nix
        ./install_ssh_host_keys.nix
        "${home-manager}/nixos"
      ];

      services.openssh.enable = true;

      age.secrets = {
        disabled.enable = false;
        pq-secret.file = ./fixtures/pq/pq-secret1.age;
        passwordfile-user1.file = ../example/passwordfile-user1.age;
        leading-hyphen.file = ../example/-leading-hyphen-filename.age;
        named-owner = {
          file = ../example/secret1.age;
          owner = "getpsyched";
        };
        "nested/subsecret" = {
          file = ../example/secret1.age;
          owner = "user1";
        };
        direct = {
          file = ../example/secret1.age;
          path = "/var/lib/agenix-direct/secret";
          symlink = false;
          owner = "user1";
          group = "users";
          mode = "0400";
        };
      };

      age.identityPaths = options.age.identityPaths.default ++ [
        "/etc/agenix-pq-fixture"
        "/etc/ssh/this_key_wont_exist"
      ];

      users = {
        mutableUsers = false;

        users = {
          user1 = {
            isNormalUser = true;
            hashedPasswordFile = config.age.secrets.passwordfile-user1.path;
            uid = 1000;
          };
          primary = {
            name = "getpsyched";
            isNormalUser = true;
            group = "users";
            uid = 1001;
          };
        };
      };

      home-manager.users.user1 =
        { options, ... }:
        {
          imports = [
            ../modules/age-home.nix
          ];

          home.stateVersion = pkgs.lib.trivial.release;

          age = {
            verbosity = "quiet";
            secrets.disabled.enable = false;
            identityPaths = options.age.identityPaths.default ++ [
              "/home/user1/.config/age/fixture-key.txt"
              "/home/user1/.ssh/this_key_wont_exist"
            ];
            secrets.pq-secret = {
              file = ./fixtures/pq/pq-secret2.age;
            };
            secrets.pq-armored = {
              file = ./fixtures/pq/pq-armored.age;
            };
            secrets.secret2 = {
              # Only decryptable by user1's key
              file = ../example/secret2.age;
            };
            secrets.secret2Path = {
              file = ../example/secret2.age;
              path = "/home/user1/secret2";
            };
            secrets.armored-secret = {
              file = ../example/armored-secret.age;
            };
          };
        };
    };

  nodes.disabled = { pkgs, ... }: {
    imports = [
      ../modules/age.nix
      "${home-manager}/nixos"
    ];
    age.secrets.only-disabled.enable = false;
    home-manager.users.user1 = { ... }: {
      imports = [ ../modules/age-home.nix ];
      home.username = "user1";
      home.homeDirectory = "/home/user1";
      home.stateVersion = pkgs.lib.trivial.release;
      age.secrets.only-disabled.enable = false;
    };
    users.users.user1 = {
      isNormalUser = true;
      uid = 1000;
    };
  };

  nodes.forcedDisabled = { pkgs, ... }: {
    imports = [
      ../modules/age.nix
      "${home-manager}/nixos"
    ];
    age.enable = false;
    age.secrets.configured.file = ../example/secret1.age;
    users.users.user1 = {
      isNormalUser = true;
      uid = 1000;
    };
    home-manager.users.user1 = { ... }: {
      imports = [ ../modules/age-home.nix ];
      home.username = "user1";
      home.homeDirectory = "/home/user1";
      home.stateVersion = pkgs.lib.trivial.release;
      age.enable = false;
      age.secrets.configured.file = ../example/secret2.age;
    };
  };

  nodes.bootstrap =
    { pkgs, ... }:
    {
      imports = [
        ../modules/age.nix
        "${home-manager}/nixos"
      ];
      age.enable = true;
      users.users.user1 = {
        isNormalUser = true;
        uid = 1000;
      };
      home-manager.users.user1 =
        { ... }:
        {
          imports = [ ../modules/age-home.nix ];
          home.username = "user1";
          home.homeDirectory = "/home/user1";
          home.stateVersion = pkgs.lib.trivial.release;
          age.enable = true;
        };
    };

  nodes.pqStrict =
    { ... }:
    {
      imports = [ ../modules/age.nix ];
      system.activationScripts.agenixInstall.deps = [ "installPqFixtureKey" ];
      system.activationScripts.installPqFixtureKey.text = ''
        install -m 0600 ${../example_keys/system1-pq} /etc/agenix-pq-fixture
      '';
      age = {
        requirePostQuantum = true;
        key.enable = false;
        identityPaths = [ "/etc/agenix-pq-fixture" ];
        secrets.pq.file = ./fixtures/pq/pq-secret1.age;
      };
    };

  testScript =
    let
      user = "user1";
      password = "password1234";
      secret2 = "world!";
      hyphen-secret = "filename started with hyphen";
      armored-secret = "Hello World!";
    in
    ''
      system1.wait_for_unit("multi-user.target")
      system1.succeed("test -e /home/user1/.config/systemd/user/agenix.service")

      # Host PQ key is auto-generated with proper permissions and format.
      assert system1.succeed("stat -c '%a' /etc/agenix/key.txt").strip() == "600"
      assert system1.succeed("stat -c '%a' /etc/agenix/key.pub").strip() == "644"
      system1.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /etc/agenix/key.txt")
      system1.succeed("grep -q '^age1pq1' /etc/agenix/key.pub")
      host_pub_before = system1.succeed("cat /etc/agenix/key.pub").strip()

      # Mixed PQ + legacy SSH decryption works simultaneously on system1.
      assert system1.succeed("cat /run/agenix/pq-secret").strip() == "hello pq"

      # Home Manager PQ key is auto-generated for user1.
      assert system1.succeed("stat -c '%a' /home/user1/.config/age/key.txt").strip() == "600"
      assert system1.succeed("stat -c '%a' /home/user1/.config/age/key.pub").strip() == "644"
      system1.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /home/user1/.config/age/key.txt")
      system1.succeed("grep -q '^age1pq1' /home/user1/.config/age/key.pub")

      disabled.wait_for_unit("multi-user.target")
      disabled.fail("test -e /run/agenix")
      disabled.fail("test -e /etc/agenix/key.txt")
      disabled.fail("test -e /home/user1/.config/age/key.txt")
      disabled.fail("systemctl cat agenix-install-secrets.service")
      disabled.fail("systemctl cat agenix-chown.service")
      disabled.fail("test -e /home/user1/.config/systemd/user/agenix.service")
      forcedDisabled.wait_for_unit("multi-user.target")
      forcedDisabled.fail("test -e /run/agenix")
      forcedDisabled.fail("test -e /etc/agenix/key.txt")
      forcedDisabled.fail("test -e /home/user1/.config/age/key.txt")
      forcedDisabled.fail("test -e /home/user1/.config/systemd/user/agenix.service")

      # Bootstrapping with age.enable = true and no secrets generates PQ keys without activating secrets.
      bootstrap.wait_for_unit("multi-user.target")
      assert bootstrap.succeed("stat -c '%a' /etc/agenix/key.txt").strip() == "600"
      assert bootstrap.succeed("stat -c '%a' /etc/agenix/key.pub").strip() == "644"
      bootstrap.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /etc/agenix/key.txt")
      bootstrap.succeed("grep -q '^age1pq1' /etc/agenix/key.pub")
      bootstrap.fail("test -e /run/agenix")
      assert bootstrap.succeed("stat -c '%a' /home/user1/.config/age/key.txt").strip() == "600"
      assert bootstrap.succeed("stat -c '%a' /home/user1/.config/age/key.pub").strip() == "644"
      bootstrap.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /home/user1/.config/age/key.txt")
      bootstrap.succeed("grep -q '^age1pq1' /home/user1/.config/age/key.pub")
      bootstrap.fail("test -e /home/user1/.config/systemd/user/agenix.service")

      # Strict PQ node builds/boots cleanly with age.requirePostQuantum = true and emits no legacy warnings.
      pqStrict.wait_for_unit("multi-user.target")
      assert pqStrict.succeed("cat /run/agenix/pq").strip() == "hello pq"
      pqStrict.fail("test -e /etc/agenix/key.txt")
      pqStrict.succeed("/run/current-system/activate 2> /tmp/pq-stderr")
      assert "deprecated non-post-quantum" not in pqStrict.succeed("cat /tmp/pq-stderr")
      # The owner is a Linux username, while its users.users attribute is "primary".
      # The default secret group should come from that user's configuration.
      owner_group = system1.succeed("stat -Lc '%U:%G' /run/agenix/named-owner").strip()
      assert owner_group == "getpsyched:users", owner_group
      system1.wait_until_succeeds("pgrep -f 'agetty.*tty1'")
      system1.sleep(2)
      system1.send_key("alt-f2")
      system1.wait_until_succeeds("[ $(fgconsole) = 2 ]")
      system1.wait_for_unit("getty@tty2.service")
      system1.wait_until_succeeds("pgrep -f 'agetty.*tty2'")
      system1.wait_until_tty_matches("2", "login: ")
      system1.send_chars("${user}\n")
      system1.wait_until_tty_matches("2", "login: ${user}")
      system1.wait_until_succeeds("pgrep login")
      system1.sleep(2)
      system1.send_chars("${password}\n")
      system1.send_chars("whoami > /tmp/1\n")
      system1.wait_for_file("/tmp/1")
      assert "${user}" in system1.succeed("cat /tmp/1")
      system1.send_chars("cat /run/user/$(id -u)/agenix/secret2 > /tmp/2\n")
      system1.wait_for_file("/tmp/2")
      assert "${secret2}" in system1.succeed("cat /tmp/2")
      system1.fail("test -e /run/user/1000/agenix/disabled")
      system1.send_chars("cat /run/user/$(id -u)/agenix/armored-secret > /tmp/3\n")
      system1.wait_for_file("/tmp/3")
      assert "${armored-secret}" in system1.succeed("cat /tmp/3")
      system1.send_chars("cat /run/user/$(id -u)/agenix/pq-secret > /tmp/4\n")
      system1.wait_for_file("/tmp/4")
      assert system1.succeed("cat /tmp/4").strip() == "world pq!"
      system1.send_chars("cat /run/user/$(id -u)/agenix/pq-armored > /tmp/5\n")
      system1.wait_for_file("/tmp/5")
      assert system1.succeed("cat /tmp/5").strip() == "Hello PQ World!"

      # Home Manager's quiet mode still reports a missing identity and a single legacy summary warning on stderr.
      home_log = system1.succeed("journalctl -b _SYSTEMD_USER_UNIT=agenix.service --no-pager -o cat")
      assert "[agenix] WARNING: config.age.identityPaths entry /home/user1/.ssh/this_key_wont_exist not present!" in home_log
      assert "use deprecated non-post-quantum encryption" in home_log
      assert "pq-secret" not in home_log
      assert "[agenix] decrypting secrets..." not in home_log
      assert "decrypting '" not in home_log

      assert "${hyphen-secret}" in system1.succeed("cat /run/agenix/leading-hyphen")
      system1.fail("test -e /run/agenix/disabled")

      # Nested secret subdirectory should be 0751 (not world-listable 0755).
      assert system1.succeed("cat /run/agenix/nested/subsecret").strip() == "hello"
      nested_dir_mode = system1.succeed("stat -Lc '%a' /run/agenix/nested").strip()
      assert nested_dir_mode == "751", nested_dir_mode

      # Direct (symlink = false) secret should have proper content, mode, and ownership,
      # and must not follow a symlink planted by a non-root directory owner.
      assert system1.succeed("cat /var/lib/agenix-direct/secret").strip() == "hello"
      direct_meta = system1.succeed("stat -c '%U:%G:%a' /var/lib/agenix-direct/secret").strip()
      assert direct_meta == "user1:users:400", direct_meta
      system1.succeed("printf 'sentinel\\n' > /etc/agenix-victim && chmod 0600 /etc/agenix-victim")
      system1.succeed("chown user1:users /var/lib/agenix-direct")
      system1.succeed("rm -f /var/lib/agenix-direct/secret && ln -s /etc/agenix-victim /var/lib/agenix-direct/secret")
      # Also plant a stale file in the next generation directory to ensure it is cleaned up.
      next_gen = int(system1.succeed("basename $(readlink /run/agenix)").strip()) + 1
      system1.succeed(f"mkdir -p /run/agenix.d/{next_gen} && printf stale > /run/agenix.d/{next_gen}/stale")
      system1.succeed("/run/current-system/activate 2> /tmp/sys-stderr")
      assert system1.succeed("cat /etc/agenix/key.pub").strip() == host_pub_before
      sys_stderr = system1.succeed("cat /tmp/sys-stderr")
      assert "use deprecated non-post-quantum encryption" in sys_stderr
      assert "pq-secret" not in sys_stderr
      assert system1.succeed("cat /etc/agenix-victim").strip() == "sentinel"
      assert system1.succeed("stat -c '%U:%G' /etc/agenix-victim").strip() == "root:root"
      assert system1.succeed("test ! -L /var/lib/agenix-direct/secret && cat /var/lib/agenix-direct/secret").strip() == "hello"
      assert system1.succeed("stat -c '%U:%G:%a' /var/lib/agenix-direct/secret").strip() == "user1:users:400"
      system1.fail("test -e /run/agenix/stale")

      # Re-activation must not over-mount /run/agenix.d.
      mount_count = int(system1.succeed("grep -c ' /run/agenix.d ' /proc/mounts").strip())
      assert mount_count == 1, mount_count

      # Home Manager secrets directories should be 0700 (private to the user) and service active.
      hm_dir_mode = system1.succeed("stat -c '%a' /run/user/1000/agenix.d").strip()
      assert hm_dir_mode == "700", hm_dir_mode
      hm_gen_mode = system1.succeed("stat -Lc '%a' /run/user/1000/agenix").strip()
      assert hm_gen_mode == "700", hm_gen_mode
      system1.succeed("su - user1 -c 'XDG_RUNTIME_DIR=/run/user/1000 systemctl --user is-active agenix.service'")

    '';
}
