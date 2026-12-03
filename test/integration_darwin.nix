{
  config,
  pkgs,
  options,
  ...
}:
let
  secret = "hello";
  testScript = pkgs.writeShellApplication {
    name = "agenix-integration";
    text = ''
      grep "${secret}" "${config.age.secrets.system-secret.path}"
      test -s /etc/agenix/key.txt
      test -s /etc/agenix/key.pub
      grep -q '^AGE-SECRET-KEY-PQ-1' /etc/agenix/key.txt
      grep -q '^age1pq1' /etc/agenix/key.pub
    '';
  };
in
{
  imports = [
    ./install_ssh_host_keys_darwin.nix
    ../modules/age.nix
  ];

  age = {
    identityPaths = options.age.identityPaths.default ++ [ "/etc/ssh/this_key_wont_exist" ];
    secrets.system-secret.file = ../example/secret1.age;
    secrets.owned-secret = {
      file = ../example/secret1.age;
      owner = "runner";
    };
  };

  # The owner must match a declared user, and nix-darwin users have no `group`.
  users.users.runner = { };

  environment.systemPackages = [ testScript ];

  system.stateVersion = 6;
}
