{
  config,
  options,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.age;
  verbosityLevel =
    {
      quiet = 0;
      summary = 1;
      progress = 2;
      detailed = 3;
    }
    .${cfg.verbosity};

  ageBin = lib.getExe cfg.package;
  ageKeygenBin = "${cfg.package}/bin/age-keygen";
  ageInspectBin = "${cfg.package}/bin/age-inspect";
  migrationDocUrl = "https://ryantm.github.io/agenix/post-quantum-migration/";

  ageVersion = cfg.package.version or null;
  ageSupportsPq = ageVersion == null || versionAtLeast ageVersion "1.3.0";

  isSshIdentityPath =
    p:
    let
      s = toString p;
    in
    hasInfix "ssh_host_" s || hasInfix "/.ssh/" s;

  keyPathStr = toString cfg.key.path;
  keyPubPathStr = toString cfg.key.publicKeyPath;

  isValidSecretName =
    name:
    name != ""
    && !(hasPrefix "/" name)
    && !(hasSuffix "/" name)
    && !(builtins.any (part: part == "" || part == "." || part == "..") (splitString "/" name));

  generateKey = ''
    _agenix_key=${escapeShellArg keyPathStr}
    _agenix_pub=${escapeShellArg keyPubPathStr}
    if [[ ! -s "$_agenix_key" ]]; then
      ${optionalString (verbosityLevel >= 2) ''
        echo ${escapeShellArg "[agenix] generating post-quantum age key at ${keyPathStr}..."}
      ''}
      _agenix_key_dir="$(${pkgs.coreutils}/bin/dirname -- "$_agenix_key")"
      ${pkgs.coreutils}/bin/mkdir -p -- "$_agenix_key_dir"
      _agenix_tmp_key="$(
        umask 077
        ${pkgs.coreutils}/bin/mktemp "$_agenix_key_dir/.agenix-key.XXXXXXXXXX"
      )"
      if ! (
        umask 077
        ${escapeShellArg ageKeygenBin} -pq > "$_agenix_tmp_key" 2>/dev/null
      ) || ! ${pkgs.coreutils}/bin/chmod -- 0600 "$_agenix_tmp_key"; then
        ${pkgs.coreutils}/bin/rm -f -- "$_agenix_tmp_key"
        exit 1
      fi
      if [[ ! -s "$_agenix_key" ]]; then
        ${pkgs.coreutils}/bin/mv -f -- "$_agenix_tmp_key" "$_agenix_key"
      else
        ${pkgs.coreutils}/bin/rm -f -- "$_agenix_tmp_key"
      fi
    fi
    if [[ -s "$_agenix_key" && ! -s "$_agenix_pub" ]]; then
      _agenix_pub_dir="$(${pkgs.coreutils}/bin/dirname -- "$_agenix_pub")"
      ${pkgs.coreutils}/bin/mkdir -p -- "$_agenix_pub_dir"
      _agenix_tmp_pub="$(${pkgs.coreutils}/bin/mktemp "$_agenix_pub_dir/.agenix-pub.XXXXXXXXXX")"
      if ${escapeShellArg ageKeygenBin} -y -- "$_agenix_key" > "$_agenix_tmp_pub" \
        && ${pkgs.coreutils}/bin/chmod -- 0644 "$_agenix_tmp_pub"; then
        ${pkgs.coreutils}/bin/mv -f -- "$_agenix_tmp_pub" "$_agenix_pub"
      else
        ${pkgs.coreutils}/bin/rm -f -- "$_agenix_tmp_pub"
        exit 1
      fi
    fi
  '';

  initDirs = ''
    _agenix_secrets_dir="${cfg.secretsDir}"
    _agenix_secrets_dir="''${_agenix_secrets_dir%/}"
    _agenix_mount_point="${cfg.secretsMountPoint}"
    _agenix_mount_point="''${_agenix_mount_point%/}"
  '';

  currentGeneration = ''
    _agenix_generation=0
    if [[ -L "$_agenix_secrets_dir" ]]; then
      _agenix_target="$(readlink -- "$_agenix_secrets_dir" || true)"
      _agenix_target="''${_agenix_target%/}"
      _agenix_base="''${_agenix_target##*/}"
      if [[ "$_agenix_base" =~ ^[0-9]+$ ]]; then
        _agenix_generation="$_agenix_base"
      fi
    fi
  '';

  newGeneration = ''
    ${currentGeneration}
    (( ++_agenix_generation ))
    ${optionalString (
      verbosityLevel >= 2
    ) ''echo "[agenix] creating new generation in $_agenix_mount_point/$_agenix_generation"''}
    mkdir -p -- "$_agenix_mount_point"
    chmod -- 0700 "$_agenix_mount_point"
    rm -rf -- "''${_agenix_mount_point:?}/$_agenix_generation"
    mkdir -p -- "$_agenix_mount_point/$_agenix_generation"
    chmod -- 0700 "$_agenix_mount_point/$_agenix_generation"
  '';

  probeIdentities = ''
    _agenix_identities=()
    for _agenix_identity in ${escapeShellArgs (map toString cfg.identityPaths)}; do
      if [[ ! -f "$_agenix_identity" ]]; then
        echo "[agenix] WARNING: config.age.identityPaths entry $_agenix_identity not present!" >&2
        continue
      fi
      if [[ ! -r "$_agenix_identity" || ! -s "$_agenix_identity" ]]; then
        continue
      fi
      _agenix_identities+=(-i "$_agenix_identity")
    done
    if (( ''${#_agenix_identities[@]} == 0 )); then
      echo "[agenix] WARNING: no readable identities found!" >&2
    fi
  '';

  checkLegacyHelper = ''
    _agenix_check_legacy_secret() {
      local _file="$1" _name="$2" _inspect_out="" _line _stanza_type
      if [[ -x ${escapeShellArg ageInspectBin} ]]; then
        _inspect_out="$(${escapeShellArg ageInspectBin} --json -- "$_file" 2>/dev/null || true)"
        if [[ "$_inspect_out" =~ \"postquantum\"[[:space:]]*:[[:space:]]*\"no\" ]]; then
          _agenix_legacy_secrets+=("$_name")
        fi
        return 0
      fi
      while IFS= read -r _line; do
        if [[ "$_line" == '--- '* ]]; then
          break
        fi
        if [[ "$_line" == '-> '* ]]; then
          read -r _ _stanza_type _ <<< "$_line"
          case "$_stanza_type" in
            ssh-ed25519|ssh-rsa|X25519|p256tag)
              _agenix_legacy_secrets+=("$_name")
              return 0
              ;;
          esac
        fi
      done < "$_file"
    }
  '';

  installSecretHelper = ''
    ${optionalString cfg.warnOnLegacyEncryption checkLegacyHelper}
    _agenix_install_secret() {
      local _file="$1" _name="$2" _custom_path="$3" _mode="$4" _symlink="$5"
      local _gen_dir="$_agenix_mount_point/$_agenix_generation"
      local _default_path="$_agenix_secrets_dir/$_name"
      local _path _true_path _tmp_file

      if [[ -n "$_custom_path" ]]; then
        _path="$_custom_path"
      else
        _path="$_default_path"
      fi

      if [[ "$_symlink" == 1 ]]; then
        _true_path="$_gen_dir/$_name"
      else
        _true_path="$_path"
      fi

      ${optionalString (verbosityLevel >= 3) ''
        echo "decrypting '$_file' to '$_true_path'..."
      ''}

      if [[ "$_symlink" == 1 ]]; then
        (
          umask 0077
          mkdir -p -- "$(dirname -- "$_true_path")"
        )
      else
        mkdir -p -- "$(dirname -- "$_true_path")"
      fi
      if [[ "$_path" != "$_default_path" ]]; then
        mkdir -p -- "$(dirname -- "$_path")"
      fi

      if [[ ! -f "$_file" ]]; then
        echo "[agenix] WARNING: encrypted file $_file does not exist!" >&2
      fi

      _tmp_file="$(mktemp "$_gen_dir/.agenix-tmp.XXXXXXXXXX")"
      if ! (
        umask u=r,g=,o=
        LANG=${
          escapeShellArg (if (config.i18n.defaultLocale or "") != "" then config.i18n.defaultLocale else "C")
        } ${escapeShellArg ageBin} --decrypt "''${_agenix_identities[@]}" -o "$_tmp_file" -- "$_file"
      ); then
        rm -f -- "$_tmp_file"
        return 1
      fi

      if ! chmod -- "$_mode" "$_tmp_file" || ! mv -f -- "$_tmp_file" "$_true_path"; then
        rm -f -- "$_tmp_file"
        return 1
      fi

      if [[ "$_symlink" == 1 && "$_path" != "$_default_path" ]]; then
        ln -sfT -- "$_default_path" "$_path"
      fi

      ${optionalString cfg.warnOnLegacyEncryption ''
        _agenix_check_legacy_secret "$_file" "$_name"
      ''}
    }
  '';

  installSecretCall =
    secretType:
    let
      isDefaultPath = secretType.path == "${cfg.secretsDir}/${secretType.name}";
      pathArg = if isDefaultPath then "''" else ''"${secretType.path}"'';
    in
    ''
      _agenix_install_secret ${escapeShellArg "${secretType.file}"} ${escapeShellArg secretType.name} ${pathArg} ${escapeShellArg secretType.mode} ${
        if secretType.symlink then "1" else "0"
      }
    '';

  warnLegacySummary = ''
    if (( ''${#_agenix_legacy_secrets[@]} > 0 )) && [[ "''${AGE_PQC_WARNINGS:-}" != "SILENCE_I_KNOW_ITS_NOT_SAFE" ]]; then
      _agenix_legacy_list=""
      for _agenix_legacy_name in "''${_agenix_legacy_secrets[@]}"; do
        if [[ -n "$_agenix_legacy_list" ]]; then
          _agenix_legacy_list+=", $_agenix_legacy_name"
        else
          _agenix_legacy_list="$_agenix_legacy_name"
        fi
      done
      echo "[agenix] WARNING: ''${#_agenix_legacy_secrets[@]} secret(s) use deprecated non-post-quantum encryption ($_agenix_legacy_list). See ${migrationDocUrl}" >&2
    fi
  '';

  cleanupAndLink = ''
    ${currentGeneration}
    (( ++_agenix_generation ))
    ${optionalString (verbosityLevel >= 2)
      ''echo "[agenix] symlinking new secrets to $_agenix_secrets_dir (generation $_agenix_generation)..."''
    }
    mkdir -p -- "$(dirname -- "$_agenix_secrets_dir")"
    ln -sfT -- "$_agenix_mount_point/$_agenix_generation" "$_agenix_secrets_dir"

    if (( _agenix_generation > 1 )); then
      ${optionalString (
        verbosityLevel >= 2
      ) ''echo "[agenix] removing old secrets (generation $(( _agenix_generation - 1 )))..."''}
      rm -rf -- "''${_agenix_mount_point:?}/$(( _agenix_generation - 1 ))"
    fi
  '';

  enabledSecrets = lib.filter (secret: secret.enable) (builtins.attrValues cfg.secrets);
  hasEnabledSecrets = enabledSecrets != [ ];

  pqCheckDrv = pkgs.runCommand "agenix-home-post-quantum-check" { } ''
    status=0
    ${concatMapStringsSep "\n" (s: ''
      _inspect_out="$(${escapeShellArg ageInspectBin} --json -- ${escapeShellArg "${s.file}"})"
      if [[ ! "$_inspect_out" =~ \"postquantum\"[[:space:]]*:[[:space:]]*\"yes\" ]]; then
        echo "ERROR: age.secrets.${s.name} (${s.file}) does not use post-quantum encryption (age.requirePostQuantum = true)." >&2
        status=1
      fi
    '') enabledSecrets}
    if (( status != 0 )); then
      exit 1
    fi
    touch "$out"
  '';

  installSecrets = builtins.concatStringsSep "\n" (
    [ "_agenix_legacy_secrets=()" ]
    ++ (optional (verbosityLevel >= 1) "echo '[agenix] decrypting secrets...'")
    ++ [ probeIdentities ]
    ++ (optionals hasEnabledSecrets ([ installSecretHelper ] ++ (map installSecretCall enabledSecrets)))
    ++ (optional cfg.warnOnLegacyEncryption warnLegacySummary)
    ++ [ cleanupAndLink ]
  );

  secretType = types.submodule (
    {
      config,
      name,
      ...
    }:
    {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Whether to decrypt and install this secret.";
        };
        name = mkOption {
          type = types.str;
          default = name;
          description = ''
            Name of the file used in ''${cfg.secretsDir}
          '';
        };
        file = mkOption {
          type = types.path;
          description = ''
            Age file the secret is loaded from.
          '';
        };
        path = mkOption {
          type = types.str;
          default = "${cfg.secretsDir}/${config.name}";
          description = ''
            Path where the decrypted secret is installed.
          '';
        };
        mode = mkOption {
          type = types.str;
          default = "0400";
          description = ''
            Permissions mode of the decrypted secret in a format understood by chmod.
          '';
        };
        symlink = mkEnableOption "symlinking secrets to their destination" // {
          default = true;
        };
      };
    }
  );

  mountingScript =
    let
      app = pkgs.writeShellApplication {
        name = "agenix-home-manager-mount-secrets";
        runtimeInputs = with pkgs; [ coreutils ];
        text = ''
          ${optionalString cfg.requirePostQuantum "# post-quantum check: ${pqCheckDrv}"}
          ${optionalString cfg.key.enable generateKey}
          ${initDirs}
          ${newGeneration}
          ${installSecrets}
          exit 0
        '';
      };
    in
    lib.getExe app;

  userDirectory =
    dir:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      baseDir =
        if isDarwin then "$(${lib.getExe pkgs.getconf} DARWIN_USER_TEMP_DIR)" else "\${XDG_RUNTIME_DIR}";
    in
    "${baseDir}/${dir}";

  userDirectoryDescription =
    dir:
    literalExpression ''
      "''${XDG_RUNTIME_DIR}"/''${dir} on linux or "$(getconf DARWIN_USER_TEMP_DIR)"/''${dir} on darwin.
    '';
in
{
  options.age = {
    enable = mkEnableOption "agenix" // {
      default = hasEnabledSecrets;
    };

    package = mkPackageOption pkgs "age" { };

    key = {
      enable = mkEnableOption "generating a post-quantum age user identity" // {
        default = true;
      };
      path = mkOption {
        type = types.path;
        default = "${config.xdg.configHome}/age/key.txt";
        defaultText = literalExpression ''"''${config.xdg.configHome}/age/key.txt"'';
        description = ''
          Path where the user's post-quantum age private key is stored (mode 0600).
          Generated automatically when {option}`age.enable` and {option}`age.key.enable`
          are true and the file does not yet exist.
        '';
      };
      publicKeyPath = mkOption {
        type = types.path;
        default =
          let
            p = toString cfg.key.path;
          in
          if hasSuffix ".txt" p then "${removeSuffix ".txt" p}.pub" else "${p}.pub";
        defaultText = literalExpression ''"''${config.xdg.configHome}/age/key.pub"'';
        description = ''
          Path where the user's post-quantum age public key is written (mode 0644).
        '';
      };
    };

    warnOnLegacyEncryption = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to emit an activation-time warning on stderr when enabled secrets
        use deprecated non-post-quantum encryption.
      '';
    };

    requirePostQuantum = mkEnableOption "requiring all enabled secrets to use post-quantum encryption";

    verbosity = mkOption {
      type = types.enum [
        "quiet"
        "summary"
        "progress"
        "detailed"
      ];
      default = "detailed";
      description = ''
        Verbosity of agenix activation messages. "quiet" hides routine messages,
        "summary" prints a summary, "progress" also prints installation steps,
        and "detailed" also prints one line per secret. Warnings and errors are always shown.
        This does not affect the agenix command-line tool or other rebuild output.
      '';
    };

    secrets = mkOption {
      type = types.attrsOf secretType;
      default = { };
      description = ''
        Attrset of secrets.
      '';
    };

    identityPaths = mkOption {
      type = types.listOf types.path;
      default = optional cfg.key.enable cfg.key.path ++ [
        "${config.home.homeDirectory}/.ssh/id_ed25519"
        "${config.home.homeDirectory}/.ssh/id_rsa"
      ];
      defaultText = literalExpression ''
        optional config.age.key.enable config.age.key.path
        ++ [
          "''${config.home.homeDirectory}/.ssh/id_ed25519"
          "''${config.home.homeDirectory}/.ssh/id_rsa"
        ]
      '';
      description = ''
        Paths to age or SSH private keys to be used as identities in age decryption.
      '';
    };

    secretsDir = mkOption {
      type = types.str;
      default = userDirectory "agenix";
      defaultText = userDirectoryDescription "agenix";
      description = ''
        Folder where secrets are symlinked to
      '';
    };

    secretsMountPoint = mkOption {
      type =
        types.addCheck types.str (
          s: (builtins.match "[ \t\n]*" s) == null && s != "/" && (builtins.match ".+/" s) == null
        )
        // {
          description = "${types.str.description} (with check: non-empty without trailing slash)";
        };
      default = userDirectory "agenix.d";
      defaultText = userDirectoryDescription "agenix.d";
      description = ''
        Where secrets are created before they are symlinked to ''${cfg.secretsDir}
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = !hasEnabledSecrets || cfg.identityPaths != [ ];
        message = "age.identityPaths must be set when secrets are enabled.";
      }
      {
        assertion = !(builtins.any builtins.isPath cfg.identityPaths);
        message = "age.identityPaths must contain path strings (e.g. \"/home/user/.config/age/key.txt\"), not Nix path literals, which would copy private keys into the world-readable Nix store.";
      }
      {
        assertion = !cfg.key.enable || !builtins.isPath cfg.key.path;
        message = "age.key.path must be a path string (e.g. \"/home/user/.config/age/key.txt\"), not a Nix path literal.";
      }
      {
        assertion = !cfg.key.enable || !builtins.isPath cfg.key.publicKeyPath;
        message = "age.key.publicKeyPath must be a path string (e.g. \"/home/user/.config/age/key.pub\"), not a Nix path literal.";
      }
      {
        assertion = !cfg.key.enable || ageSupportsPq;
        message = "age.key.enable requires age >= 1.3.0 for post-quantum key generation (found ${toString ageVersion}).";
      }
      {
        assertion = !cfg.requirePostQuantum || ageSupportsPq;
        message = "age.requirePostQuantum requires age >= 1.3.0 with age-inspect (found ${toString ageVersion}).";
      }
      {
        assertion = builtins.all (s: isValidSecretName s.name) enabledSecrets;
        message = "Every enabled age.secrets.<name>.name must be a non-empty relative path without leading/trailing slashes or '.'/'..' components.";
      }
    ];

    warnings =
      optional
        (builtins.any (p: !builtins.isPath p && hasPrefix builtins.storeDir (toString p)) cfg.identityPaths)
        "age.identityPaths contains a path inside ${builtins.storeDir}; private keys in the Nix store are world-readable."
      ++ optional (
        cfg.key.enable && !builtins.isPath cfg.key.path && hasPrefix builtins.storeDir keyPathStr
      ) "age.key.path is inside ${builtins.storeDir}; private keys in the Nix store are world-readable."
      ++
        optional (!ageSupportsPq)
          "age.package version ${toString ageVersion} does not support post-quantum encryption; upgrade nixpkgs to age >= 1.3.0. See ${migrationDocUrl}"
      ++
        optional
          (
            hasEnabledSecrets
            && !cfg.key.enable
            && cfg.identityPaths != [ ]
            && builtins.all isSshIdentityPath cfg.identityPaths
          )
          "age.identityPaths only contains SSH keys, which do not support post-quantum encryption. Enable age.key or add a post-quantum age identity; see ${migrationDocUrl}";

    home.activation.agenixGenerateKey = mkIf cfg.key.enable (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run ${pkgs.writeShellScript "agenix-home-generate-key" generateKey}
      ''
    );

    systemd.user.services.agenix = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && hasEnabledSecrets) {
      Unit = {
        Description = "agenix activation";
      };
      Service = {
        Type = "oneshot";
        ExecStart = mountingScript;
        RemainAfterExit = true;
      };
      Install.WantedBy = [ "default.target" ];
    };

    launchd.agents.activate-agenix = lib.mkIf (pkgs.stdenv.hostPlatform.isDarwin && hasEnabledSecrets) {
      enable = true;
      config = {
        ProgramArguments = [ mountingScript ];
        KeepAlive = {
          Crashed = false;
          SuccessfulExit = false;
        };
        RunAtLoad = true;
        ProcessType = "Background";
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/agenix/stdout";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/agenix/stderr";
      };
    };
  };
}
