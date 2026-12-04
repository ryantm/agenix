#!/usr/bin/env bash
# Keep the existing conditional function calls and command substitutions: changing
# their set -e behavior would alter how edit, rekey, and decrypt report failures.
# shellcheck disable=SC2310,SC2312
set -Eeuo pipefail
shopt -s assoc_expand_once 2>/dev/null || true

PACKAGE="agenix"
MIGRATION_DOC_URL="https://ryantm.github.io/agenix/post-quantum-migration/"

function show_help () {
  echo "${PACKAGE} - edit, rekey, and check age secret files"
  echo " "
  echo "${PACKAGE} -e FILE [-i PRIVATE_KEY]"
  echo "${PACKAGE} -r [--only-legacy] [-i PRIVATE_KEY] [FILE...]"
  echo "${PACKAGE} -c [--require-pq]"
  echo "${PACKAGE} -d FILE [-i PRIVATE_KEY]"
  echo "${PACKAGE} --keygen [PATH]"
  echo ' '
  echo 'options:'
  echo '-h, --help                show help'
  echo "-e, --edit FILE           edits FILE using \$EDITOR"
  echo '-r, --rekey [FILE...]     re-encrypts all (or specified) secrets with configured recipients'
  echo '    --only-legacy         with -r/--rekey, skip secrets already using post-quantum encryption'
  echo '-c, --check               checks encrypted recipients and post-quantum status against the rules'
  echo '    --require-pq          with -c/--check, fail if any secret uses non-post-quantum encryption'
  echo '-d, --decrypt FILE        decrypts FILE to STDOUT'
  echo '    --keygen [PATH]       generates a post-quantum age identity (default: ~/.config/age/key.txt)'
  echo '-i, --identity PATH       identity to use when decrypting (can be repeated)'
  echo '-v, --verbose             verbose output'
  echo ' '
  echo 'FILE an age-encrypted file'
  echo ' '
  echo 'PRIVATE_KEY a path to a private age or SSH key used to decrypt file'
  echo 'If -i is omitted, agenix tries ~/.config/age/key.txt (respecting XDG_CONFIG_HOME),'
  echo '  ~/.config/age/keys.txt, ~/.ssh/id_ed25519, and ~/.ssh/id_rsa.'
  echo ' '
  echo 'EDITOR environment variable of editor to use when editing FILE'
  echo ' '
  echo 'If STDIN is not interactive, its contents replace the secret.'
  echo 'Piped input replaces a secret without decrypting it first.'
  echo ' '
  echo 'AGENIX_RULES environment variable with path to Nix file specifying recipient public keys.'
  echo 'Searches the current directory for agenix-rules.nix, then secrets.nix.'
  echo 'Searches parent directories for agenix-rules.nix only.'
  echo "Resolves relative secret paths from the selected rules file's directory."
  echo ' '
  echo "agenix version: @version@"
  echo "age binary path: @ageBin@"
  echo "age version: $(@ageBin@ --version)"
}

function join_csv() {
  local result="" item
  for item in "$@"; do
    if [[ -n "${result}" ]]; then
      result+=", ${item}"
    else
      result="${item}"
    fi
  done
  JOINED_CSV=${result}
}

JOINED_CSV=""

function warn() {
  printf '%s\n' "$*" >&2
}

function err() {
  warn "$*"
  exit 1
}

function pqc_warnings_silenced() {
  [[ "${AGE_PQC_WARNINGS:-}" == "SILENCE_I_KNOW_ITS_NOT_SAFE" ]]
}

function set_mode() {
  if [[ -n "${MODE}" ]]; then
    err "Cannot combine multiple operation modes (-e, -r, -c, -d, --keygen)."
  fi
  MODE=$1
}

function normalize_file_arg() {
  local value=$1
  while [[ "${value}" == ./* ]]; do
    value=${value#./}
  done
  if [[ -z "${value}" ]]; then
    err "no FILE specified"
  fi
  NORMALIZED_FILE=${value}
}

function set_file() {
  normalize_file_arg "$1"
  FILE=${NORMALIZED_FILE}
}

if [[ $# -eq 0 ]]; then
  show_help
  exit 1
fi

MODE=""
FILE=""
NORMALIZED_FILE=""
HAS_IDENTITY=0
ONLY_LEGACY=0
REQUIRE_PQ=0
DEFAULT_DECRYPT=(--decrypt)
POSITIONAL_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      show_help
      exit 0
      ;;
    -e|--edit)
      shift
      set_mode edit
      if [[ $# -gt 0 && -n "$1" ]]; then
        set_file "$1"
      else
        err "no FILE specified"
      fi
      shift
      ;;
    -i|--identity)
      shift
      if [[ $# -gt 0 && -n "$1" ]]; then
        identity_path=$1
        if [[ "${identity_path}" != /* ]]; then
          identity_path="${PWD}/${identity_path}"
        fi
        DEFAULT_DECRYPT+=(--identity "${identity_path}")
        HAS_IDENTITY=1
      else
        err "no PRIVATE_KEY specified"
      fi
      shift
      ;;
    -r|--rekey)
      shift
      set_mode rekey
      ;;
    --only-legacy)
      shift
      ONLY_LEGACY=1
      ;;
    -c|--check)
      shift
      set_mode check
      ;;
    --require-pq)
      shift
      REQUIRE_PQ=1
      ;;
    --keygen)
      shift
      set_mode keygen
      ;;
    -d|--decrypt)
      shift
      set_mode decrypt
      if [[ $# -gt 0 && -n "$1" ]]; then
        set_file "$1"
      else
        err "no FILE specified"
      fi
      shift
      ;;
    -v|--verbose)
      shift
      set -x
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        POSITIONAL_ARGS+=("$1")
        shift
      done
      ;;
    -*)
      show_help
      exit 1
      ;;
    *)
      POSITIONAL_ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ -z "${MODE}" ]]; then
  show_help
  exit 1
fi

if (( ONLY_LEGACY )) && [[ "${MODE}" != "rekey" ]]; then
  err "--only-legacy can only be used with -r/--rekey."
fi

if (( REQUIRE_PQ )) && [[ "${MODE}" != "check" ]]; then
  err "--require-pq can only be used with -c/--check."
fi

case "${MODE}" in
  edit|decrypt|check)
    if (( ${#POSITIONAL_ARGS[@]} > 0 )); then
      err "Unexpected argument: ${POSITIONAL_ARGS[0]}"
    fi
    ;;
  keygen)
    if (( ${#POSITIONAL_ARGS[@]} > 1 )); then
      err "Unexpected argument: ${POSITIONAL_ARGS[1]}"
    fi
    ;;
  rekey) ;;
  *)
    show_help
    exit 1
    ;;
esac

if [[ "${MODE}" == "check" ]] && [[ "${AGE_PQC_REQUIRED:-}" == "ALLOW_ONLY_DECRYPT" || "${AGE_PQC_REQUIRED:-}" == "YES" ]]; then
  REQUIRE_PQ=1
fi

function keygen() {
  local target pub_target target_dir pub_key
  if (( ${#POSITIONAL_ARGS[@]} == 1 )); then
    target=${POSITIONAL_ARGS[0]}
    if [[ -z "${target}" ]]; then
      err "no PATH specified for --keygen"
    fi
  else
    target="${XDG_CONFIG_HOME:-${HOME}/.config}/age/key.txt"
  fi

  if [[ "${target}" == *.txt ]]; then
    pub_target="${target%.txt}.pub"
  else
    pub_target="${target}.pub"
  fi

  if [[ -e "${target}" ]]; then
    err "Identity file '${target}' already exists; refusing to overwrite."
  fi
  if [[ -e "${pub_target}" ]]; then
    err "Public key file '${pub_target}' already exists; refusing to overwrite."
  fi

  target_dir=$(dirname -- "${target}")
  mkdir -p -- "${target_dir}"

  if ! (
    umask 077
    @ageKeygenBin@ -pq -o "${target}" 2>/dev/null
  ); then
    err "Failed to generate post-quantum age identity at '${target}'."
  fi
  chmod -- 0600 "${target}"

  pub_key=$(@ageKeygenBin@ -y -- "${target}") || err "Failed to derive public key from '${target}'."
  (
    umask 022
    printf '%s\n' "${pub_key}" > "${pub_target}"
  )

  printf 'Generated post-quantum age identity: %s\n' "${target}"
  printf 'Public key saved to: %s\n' "${pub_target}"
  printf 'Public key: %s\n' "${pub_key}"
}

if [[ "${MODE}" == "keygen" ]]; then
  keygen
  exit 0
fi

function find_rules {
    # Keep secrets.nix discovery limited to the current directory.
    local cwd="${PWD}"
    if [[ -f "${cwd}/agenix-rules.nix" ]]; then
        printf '%s\n' "${cwd}/agenix-rules.nix"
        return 0
    fi
    if [[ -f "${cwd}/secrets.nix" ]]; then
        printf '%s\n' "${cwd}/secrets.nix"
        return 0
    fi
    while [[ "${cwd}" != '/' ]]
    do
        cwd=$(dirname -- "${cwd}")
        if [[ -f "${cwd}/agenix-rules.nix" ]]; then
            printf '%s\n' "${cwd}/agenix-rules.nix"
            return 0
        fi
    done
    err "${PACKAGE} needs a rules file. Set AGENIX_RULES, create agenix-rules.nix in the current directory or a parent, or create secrets.nix in the current directory."
}

legacy_rules_variable=0
if [[ -v AGENIX_RULES ]]; then
    RULES=${AGENIX_RULES}
    rules_variable=AGENIX_RULES
elif [[ -v RULES ]]; then
    legacy_rules_variable=1
    rules_variable=RULES
else
    RULES=$(find_rules) || exit 1
    rules_variable=''
fi

if [[ -n "${rules_variable}" && ! -f "${RULES}" ]]; then
    err "Rules file '${RULES}' specified via the variable ${rules_variable} not found."
fi
[[ -r "${RULES}" ]] || err "Cannot read rules file '${RULES}'."
# Nix path literals need an explicit ./ prefix for relative bare filenames.
case "${RULES}" in
    /*|./*|../*) ;;
    *) RULES="./${RULES}" ;;
esac
RULES_DIR=$(cd -- "$(dirname -- "${RULES}")" && pwd -P) || err "Cannot access rules directory for '${RULES}'."
RULES="${RULES_DIR}/$(basename -- "${RULES}")"
if (( legacy_rules_variable )) || [[ -z "${rules_variable}" && "${RULES##*/}" == secrets.nix ]]; then
    warn 'warning: RULES and automatic discovery of secrets.nix are deprecated and will be removed in a future version of agenix; use AGENIX_RULES and agenix-rules.nix instead.'
fi
cd -- "${RULES_DIR}" || err "Cannot access rules directory '${RULES_DIR}'."

CLEARTEXT_DIR=""
REENCRYPTED_DIR=""
CHECK_TMP_FILE=""

function cleanup {
    if [[ -n "${CLEARTEXT_DIR}" ]]; then
        rm -rf -- "${CLEARTEXT_DIR}"
        CLEARTEXT_DIR=""
    fi
    if [[ -n "${REENCRYPTED_DIR}" ]]; then
        rm -rf -- "${REENCRYPTED_DIR}"
        REENCRYPTED_DIR=""
    fi
    if [[ -n "${CHECK_TMP_FILE}" ]]; then
        rm -f -- "${CHECK_TMP_FILE}"
        CHECK_TMP_FILE=""
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 131' QUIT
trap 'exit 143' TERM

# Shared Nix helper to normalize publicKeys entries:
# - accepts both strings and Nix path literals (e.g. ./keys/host.pub)
# - splits multi-line entries, trims whitespace, and ignores blank/# comment lines
NIX_NORMALIZE_KEYS='
  normalizeKeyEntry = entry:
    let
      raw =
        if builtins.isPath entry then
          builtins.readFile entry
        else if builtins.isString entry then
          entry
        else
          throw "publicKeys entries must be strings or paths.";
      lines = builtins.filter builtins.isString (builtins.split "\r?\n" raw);
      trim = s:
        let
          m = builtins.match "[[:space:]]*(.*[^[:space:]])[[:space:]]*" s;
        in
        if m == null then "" else builtins.head m;
      trimmed = map trim lines;
    in
    builtins.filter (l: l != "" && builtins.substring 0 1 l != "#") trimmed;
  normalizeKeys = keys: builtins.concatLists (map normalizeKeyEntry keys);
'

# Evaluate a single secret's rule safely via --argstr (no Nix expression interpolation).
function eval_rule {
    local target=$1
    @nixInstantiate@ --json --eval --strict \
        --argstr rulesPath "${RULES}" \
        --argstr file "${target}" \
        -E "{ rulesPath, file }:
            let
                ${NIX_NORMALIZE_KEYS}
                rules = import (/. + rulesPath);
            in
            if !(builtins.hasAttr file rules) then
                throw (\"There is no rule for \" + file + \" in \" + rulesPath + \".\")
            else
                let
                    rule = builtins.getAttr file rules;
                in {
                    publicKeys = normalizeKeys rule.publicKeys;
                    armor = builtins.hasAttr \"armor\" rule && rule.armor;
                }"
}

# Evaluate all rules in a single nix-instantiate invocation.
function eval_all_rules {
    @nixInstantiate@ --json --eval --strict \
        --argstr rulesPath "${RULES}" \
        -E "{ rulesPath }:
            let
                ${NIX_NORMALIZE_KEYS}
                rules = import (/. + rulesPath);
            in
            builtins.mapAttrs (_: rule: {
                publicKeys = normalizeKeys rule.publicKeys;
                armor = builtins.hasAttr \"armor\" rule && rule.armor;
            }) rules"
}

RECIPIENT_KIND=""
RECIPIENT_STANZA=""

function classify_recipient {
    local key=$1
    case "${key}" in
        age1pq1*)
            RECIPIENT_KIND="pq"
            RECIPIENT_STANZA="mlkem768x25519"
            ;;
        age1tagpq1*)
            RECIPIENT_KIND="pq"
            RECIPIENT_STANZA="mlkem768p256tag"
            ;;
        ssh-ed25519\ *)
            RECIPIENT_KIND="legacy"
            RECIPIENT_STANZA="ssh-ed25519"
            ;;
        ssh-rsa\ *)
            RECIPIENT_KIND="legacy"
            RECIPIENT_STANZA="ssh-rsa"
            ;;
        age1tag1*)
            RECIPIENT_KIND="legacy"
            RECIPIENT_STANZA="p256tag"
            ;;
        age1*)
            if [[ "${key}" =~ ^age1[02-9ac-hj-np-z]{58}$ ]]; then
                RECIPIENT_KIND="legacy"
                RECIPIENT_STANZA="X25519"
            else
                RECIPIENT_KIND="unknown"
                RECIPIENT_STANZA="unknown"
            fi
            ;;
        *)
            RECIPIENT_KIND="unknown"
            RECIPIENT_STANZA="unknown"
            ;;
    esac
}

RULE_HAS_PQ=0
RULE_HAS_LEGACY=0
RULE_LEGACY_TYPES=""

function analyze_rule_keys {
    local keys=$1 key
    local -A seen_legacy=()
    local -a legacy_order=()
    RULE_HAS_PQ=0
    RULE_HAS_LEGACY=0
    RULE_LEGACY_TYPES=""

    while IFS= read -r key; do
        [[ -n "${key}" ]] || continue
        classify_recipient "${key}"
        case "${RECIPIENT_KIND}" in
            pq)
                RULE_HAS_PQ=1
                ;;
            legacy)
                RULE_HAS_LEGACY=1
                if [[ ! -v seen_legacy["${RECIPIENT_STANZA}"] ]]; then
                    seen_legacy["${RECIPIENT_STANZA}"]=1
                    legacy_order+=("${RECIPIENT_STANZA}")
                fi
                ;;
            *) ;;
        esac
    done <<< "${keys}"

    if (( ${#legacy_order[@]} > 0 )); then
        join_csv "${legacy_order[@]}"
        RULE_LEGACY_TYPES=${JOINED_CSV}
    fi
}

function decrypt {
    local file=$1 keys=$2 output_file=$3
    local -a decrypt_args=("${DEFAULT_DECRYPT[@]}")
    local has_id=${HAS_IDENTITY}
    local xdg_config="${XDG_CONFIG_HOME:-${HOME}/.config}"
    local candidate

    if [[ -z "${keys}" ]]; then
        err "There is no rule for ${file} in ${RULES}."
    fi

    if [[ -f "${file}" ]]; then
        if (( ! has_id )); then
            for candidate in \
                "${xdg_config}/age/key.txt" \
                "${xdg_config}/age/keys.txt" \
                "${HOME}/.ssh/id_ed25519" \
                "${HOME}/.ssh/id_rsa"
            do
                if [[ -f "${candidate}" && -r "${candidate}" && -s "${candidate}" ]]; then
                    decrypt_args+=(--identity "${candidate}")
                    has_id=1
                fi
            done
        fi
        if (( ! has_id )); then
            err "No identity found to decrypt ${file}. Generate a post-quantum identity with '${PACKAGE} --keygen', add an identity at ${xdg_config}/age/key.txt, or pass --identity."
        fi

        @ageBin@ "${decrypt_args[@]}" -o "${output_file}" -- "${file}" || exit 1
    fi
}

REKEY_MODE=0
REKEY_LEGACY_COUNT=0
REKEY_LEGACY_FILES=()

function edit {
    local file=$1 keys armor rule_json cleartext_file reencrypted_file recipients_file
    local -a encrypt_args=() editor_cmd=()

    if [[ $# -ge 3 ]]; then
        keys=$2
        armor=$3
    else
        rule_json=$(eval_rule "${file}") || exit 1
        keys=$(@jqBin@ -r '.publicKeys[]' <<< "${rule_json}") || exit 1
        armor=$(@jqBin@ -r '.armor' <<< "${rule_json}") || exit 1
    fi

    if [[ -z "${keys}" ]]; then
        err "There is no rule for ${file} in ${RULES}."
    fi

    analyze_rule_keys "${keys}"
    if (( RULE_HAS_PQ && RULE_HAS_LEGACY )); then
        err "${file}: cannot mix post-quantum and legacy (${RULE_LEGACY_TYPES}) recipients in the same secret. Migrate all recipients for this secret to post-quantum keys together; see ${MIGRATION_DOC_URL}"
    fi

    CLEARTEXT_DIR=$(@mktempBin@ -d)
    cleartext_file="${CLEARTEXT_DIR}/$(basename -- "${file}")"

    # Piped input replaces the cleartext without needing a decryption identity.
    # Rekeying still needs the old cleartext, even when stdin is not a terminal.
    if [[ -t 0 || "${EDITOR:-}" == ":" ]]; then
        (
            umask 077
            decrypt "${file}" "${keys}" "${cleartext_file}"
        ) || exit 1
    fi

    if [[ -f "${cleartext_file}" ]]; then
        (
            umask 077
            cp -- "${cleartext_file}" "${cleartext_file}.before"
        )
    fi

    # only edit if we're not rekeying
    if [[ "${EDITOR:-}" != ":" ]]; then
        if [[ -t 0 ]]; then
            if [[ -z "${EDITOR:-}" ]]; then
                err "EDITOR is not set. Set the EDITOR environment variable to edit ${file}."
            fi
            read -r -a editor_cmd <<< "${EDITOR}"
            "${editor_cmd[@]}" "${cleartext_file}"
        else
            (
                umask 077
                cat > "${cleartext_file}"
            )
        fi
    fi

    if [[ ! -f "${cleartext_file}" ]]; then
        warn "${file} wasn't created."
        return
    fi
    if [[ -f "${cleartext_file}.before" && "${EDITOR:-}" != ":" ]] && @diffBin@ -q -- "${cleartext_file}.before" "${cleartext_file}" >/dev/null; then
        warn "${file} wasn't changed, skipping re-encryption."
        return
    fi

    if [[ "${armor}" == "true" ]]; then
        encrypt_args+=(--armor)
    fi

    recipients_file="${CLEARTEXT_DIR}/.agenix-recipients"
    (
        umask 077
        printf '%s\n' "${keys}" > "${recipients_file}"
    )
    encrypt_args+=(-R "${recipients_file}")

    REENCRYPTED_DIR=$(@mktempBin@ -d)
    reencrypted_file="${REENCRYPTED_DIR}/$(basename -- "${file}")"

    encrypt_args+=(-o "${reencrypted_file}")

    @ageBin@ "${encrypt_args[@]}" < "${cleartext_file}" || exit 1

    mkdir -p -- "$(dirname -- "${file}")"

    mv -f -- "${reencrypted_file}" "${file}"

    if (( RULE_HAS_LEGACY )); then
        if (( REKEY_MODE )); then
            REKEY_LEGACY_COUNT=$(( REKEY_LEGACY_COUNT + 1 ))
            REKEY_LEGACY_FILES+=("${file}")
        elif ! pqc_warnings_silenced; then
            warn "warning: ${file} uses deprecated non-post-quantum recipients (${RULE_LEGACY_TYPES}). Migrate to post-quantum age keys (age1pq1...); see ${MIGRATION_DOC_URL}"
        fi
    fi
}

function is_file_post_quantum {
    local file=$1 pq_status line input=${1} found_header=0 saw_stanza=0 saw_non_pq=0 stanza_type
    if [[ ! -f "${file}" ]]; then
        return 1
    fi
    if [[ -x "@ageInspectBin@" ]]; then
        pq_status=$(@ageInspectBin@ --json -- "${file}" 2>/dev/null | @jqBin@ -r '.postquantum // empty' 2>/dev/null || true)
        [[ "${pq_status}" == "yes" ]]
        return
    fi

    IFS= read -r line < "${file}" || line=""
    line=${line%$'\r'}
    if [[ "${line}" == '-----BEGIN AGE ENCRYPTED FILE-----' ]]; then
        CHECK_TMP_FILE=$(@mktempBin@) || return 1
        input=${CHECK_TMP_FILE}
        # shellcheck disable=SC2016
        if ! LC_ALL=C @sedBin@ -n '1d; s/\r$//; /^-----END AGE ENCRYPTED FILE-----$/q0; p; $q1' -- "${file}" | @base64Bin@ --decode > "${input}"; then
            rm -f -- "${CHECK_TMP_FILE}"
            CHECK_TMP_FILE=""
            return 1
        fi
    fi

    {
        if IFS= read -r line && [[ "${line}" == 'age-encryption.org/v1' ]]; then
            found_header=1
            while IFS= read -r line; do
                if [[ "${line}" == '--- '* ]]; then
                    found_header=2
                    break
                fi
                if [[ "${line}" == '-> '* ]]; then
                    read -r _ stanza_type _ <<< "${line}"
                    [[ "${stanza_type}" == *-grease ]] && continue
                    saw_stanza=1
                    case "${stanza_type}" in
                        mlkem768x25519|mlkem768p256tag|scrypt) ;;
                        *) saw_non_pq=1 ;;
                    esac
                elif [[ ! "${line}" =~ ^[A-Za-z0-9+/]*$ ]]; then
                    break
                fi
            done
        fi
    } < "${input}"

    if [[ -n "${CHECK_TMP_FILE}" ]]; then
        rm -f -- "${CHECK_TMP_FILE}"
        CHECK_TMP_FILE=""
    fi

    (( found_header == 2 && saw_stanza == 1 && saw_non_pq == 0 ))
}

function rekey {
    local rules_json file armor_val rule_keys target arg
    local -A selected_files=()
    local filter_files=0
    rules_json=$(eval_all_rules) || exit 1

    if (( ${#POSITIONAL_ARGS[@]} > 0 )); then
        filter_files=1
        for arg in "${POSITIONAL_ARGS[@]}"; do
            normalize_file_arg "${arg}"
            target=${NORMALIZED_FILE}
            if ! @jqBin@ -e --arg f "${target}" 'has($f)' <<< "${rules_json}" >/dev/null; then
                err "There is no rule for ${target} in ${RULES}."
            fi
            selected_files["${target}"]=1
        done
    fi

    REKEY_MODE=1
    REKEY_LEGACY_COUNT=0
    REKEY_LEGACY_FILES=()

    while IFS= read -r -d '' -u 3 file && IFS= read -r -d '' -u 3 armor_val && IFS= read -r -d '' -u 3 rule_keys; do
        if (( filter_files )) && [[ ! -v selected_files["${file}"] ]]; then
            continue
        fi
        if (( ONLY_LEGACY )) && [[ -f "${file}" ]] && is_file_post_quantum "${file}"; then
            warn "skipping ${file} (already post-quantum)..."
            continue
        fi
        warn "rekeying ${file}..."
        EDITOR=: edit "${file}" "${rule_keys}" "${armor_val}"
        cleanup
    done 3< <(@jqBin@ -j 'to_entries[] | .key + "\u0000" + (.value.armor | tostring) + "\u0000" + (.value.publicKeys | join("\n")) + "\u0000"' <<< "${rules_json}")

    REKEY_MODE=0
    if (( REKEY_LEGACY_COUNT > 0 )) && ! pqc_warnings_silenced; then
        join_csv "${REKEY_LEGACY_FILES[@]}"
        warn "warning: ${REKEY_LEGACY_COUNT} rekeyed secret(s) still use deprecated non-post-quantum recipients (${JOINED_CSV}). See ${MIGRATION_DOC_URL}"
    fi
}

# age stores the first four bytes of the SSH public key's SHA-256 hash as a
# six-character, unpadded base64 tag in each SSH recipient stanza.
# The first 5 base64 chars of the 32-byte SHA-256 fingerprint match directly;
# the 6th char keeps only its top 2 bits (masking out the low 4 bits from byte 4).
declare -A SSH_TAG_CACHE=()
SSH_TAG_RESULT=""

function ssh_tag_into {
    local key=$1 key_type key_blob cache_key fingerprint prefix c6
    read -r key_type key_blob _ <<< "${key}"
    cache_key="${key_type} ${key_blob}"

    if [[ -v SSH_TAG_CACHE["${cache_key}"] ]]; then
        SSH_TAG_RESULT=${SSH_TAG_CACHE["${cache_key}"]}
        [[ -n "${SSH_TAG_RESULT}" ]]
        return
    fi

    if ! fingerprint=$(printf '%s\n' "${key}" | @sshKeygenBin@ -lf -); then
        SSH_TAG_CACHE["${cache_key}"]=""
        SSH_TAG_RESULT=""
        return 1
    fi
    fingerprint=${fingerprint#*SHA256:}
    fingerprint=${fingerprint%% *}
    if [[ ${#fingerprint} -lt 6 ]]; then
        SSH_TAG_CACHE["${cache_key}"]=""
        SSH_TAG_RESULT=""
        return 1
    fi
    prefix=${fingerprint:0:5}
    c6=${fingerprint:5:1}
    case "${c6}" in
        A|B|C|D|E|F|G|H|I|J|K|L|M|N|O|P) c6=A ;;
        Q|R|S|T|U|V|W|X|Y|Z|a|b|c|d|e|f) c6=Q ;;
        g|h|i|j|k|l|m|n|o|p|q|r|s|t|u|v) c6=g ;;
        w|x|y|z|0|1|2|3|4|5|6|7|8|9|+|/) c6=w ;;
        *)
            SSH_TAG_CACHE["${cache_key}"]=""
            SSH_TAG_RESULT=""
            return 1
            ;;
    esac
    SSH_TAG_RESULT="${prefix}${c6}"
    SSH_TAG_CACHE["${cache_key}"]=${SSH_TAG_RESULT}
}

KNOWN_LOADED=0
declare -A KNOWN_KEYS=()
declare -A AMBIGUOUS_KEYS=()

function add_known_key {
    local key=$1 key_type key_blob canonical tag stanza
    read -r key_type key_blob _ <<< "${key}"
    case "${key_type}" in
        ssh-ed25519|ssh-rsa) ;;
        *) return 0 ;;
    esac
    canonical="${key_type} ${key_blob}"
    ssh_tag_into "${canonical}" 2>/dev/null || return 0
    tag=${SSH_TAG_RESULT}
    stanza="${key_type} ${tag}"
    if [[ -v KNOWN_KEYS["${stanza}"] && "${KNOWN_KEYS["${stanza}"]}" != "${canonical}" ]]; then
        AMBIGUOUS_KEYS["${stanza}"]=1
    else
        KNOWN_KEYS["${stanza}"]=${canonical}
    fi
}

function load_known_keys {
    local rules_json=$1 key
    if (( KNOWN_LOADED )); then
        return 0
    fi
    KNOWN_LOADED=1
    while IFS= read -r key; do
        [[ -n "${key}" ]] || continue
        add_known_key "${key}"
    done < <(@jqBin@ -r '.[].publicKeys[]' <<< "${rules_json}")
    while IFS= read -r key; do
        [[ -n "${key}" ]] || continue
        add_known_key "${key}"
    done < <(@jqBin@ -Rr 'scan("ssh-(?:ed25519|rsa) [A-Za-z0-9+/=]+")' -- "${RULES}")
}

CHECK_TOTAL_COUNT=0
CHECK_LEGACY_COUNT=0

function check_file {
    local file=$1 rule_keys=$2 rules_json=$3 input=$1 line key tag stanza count
    local found_header=0 mismatch=0 expected_c actual_c stanza_type
    local -A expected_ssh=() actual_ssh=()
    local -a expected_ssh_order=() actual_ssh_order=()
    local -A expected_counts=(
        [mlkem768x25519]=0
        [mlkem768p256tag]=0
        [X25519]=0
        [p256tag]=0
    )
    local -A actual_counts=(
        [mlkem768x25519]=0
        [mlkem768p256tag]=0
        [X25519]=0
        [p256tag]=0
    )
    local -a counted_types=(mlkem768x25519 mlkem768p256tag X25519 p256tag)
    local -a actual_other_list=()
    local -A actual_legacy_seen=()
    local -a actual_legacy_order=()

    CHECK_TOTAL_COUNT=$(( CHECK_TOTAL_COUNT + 1 ))

    if [[ ! -f "${file}" ]]; then
        warn "✗ ${file}: file not found"
        return 1
    fi

    analyze_rule_keys "${rule_keys}"
    if (( RULE_HAS_PQ && RULE_HAS_LEGACY )); then
        warn "✗ ${file}: cannot mix post-quantum and legacy (${RULE_LEGACY_TYPES}) recipients in the same secret"
        return 1
    fi

    IFS= read -r line < "${file}" || line=""
    line=${line%$'\r'}
    if [[ "${line}" == '-----BEGIN AGE ENCRYPTED FILE-----' ]]; then
        CHECK_TMP_FILE=$(@mktempBin@) || return 1
        input=${CHECK_TMP_FILE}
        # shellcheck disable=SC2016
        if ! LC_ALL=C @sedBin@ -n '1d; s/\r$//; /^-----END AGE ENCRYPTED FILE-----$/q0; p; $q1' -- "${file}" | @base64Bin@ --decode > "${input}"; then
            warn "✗ ${file}: invalid age armor"
            rm -f -- "${CHECK_TMP_FILE}"
            CHECK_TMP_FILE=""
            return 1
        fi
    fi

    while IFS= read -r key; do
        [[ -n "${key}" ]] || continue
        classify_recipient "${key}"
        case "${RECIPIENT_STANZA}" in
            ssh-ed25519|ssh-rsa)
                if ! ssh_tag_into "${key}"; then
                    warn "✗ ${file}: invalid SSH recipient ${key}"
                    if [[ -n "${CHECK_TMP_FILE}" ]]; then
                        rm -f -- "${CHECK_TMP_FILE}"
                        CHECK_TMP_FILE=""
                    fi
                    return 1
                fi
                tag=${SSH_TAG_RESULT}
                stanza="${key%% *} ${tag}"
                if [[ ! -v expected_ssh["${stanza}"] ]]; then
                    expected_ssh["${stanza}"]=${key}
                    expected_ssh_order+=("${stanza}")
                fi
                ;;
            mlkem768x25519|mlkem768p256tag|X25519|p256tag)
                expected_counts["${RECIPIENT_STANZA}"]=$(( expected_counts["${RECIPIENT_STANZA}"] + 1 ))
                ;;
            *)
                warn "✗ ${file}: cannot check unsupported recipient ${key}"
                if [[ -n "${CHECK_TMP_FILE}" ]]; then
                    rm -f -- "${CHECK_TMP_FILE}"
                    CHECK_TMP_FILE=""
                fi
                return 1
                ;;
        esac
    done <<< "${rule_keys}"

    {
        if IFS= read -r line && [[ "${line}" == 'age-encryption.org/v1' ]]; then
            found_header=1
            while IFS= read -r line; do
                if [[ "${line}" == '--- '* ]]; then
                    found_header=2
                    break
                fi
                if [[ "${line}" == '-> '* ]]; then
                    read -r _ key tag _ <<< "${line}"
                    # age can add random GREASE stanzas to exercise parsers.
                    [[ "${key}" == *-grease ]] && continue
                    case "${key}" in
                        ssh-ed25519|ssh-rsa)
                            if [[ "${tag}" =~ ^[A-Za-z0-9+/]+$ ]]; then
                                stanza="${key} ${tag}"
                                count=${actual_ssh["${stanza}"]:-0}
                                count=$(( count + 1 ))
                                actual_ssh["${stanza}"]=${count}
                                if (( count == 1 )); then
                                    actual_ssh_order+=("${stanza}")
                                fi
                                if [[ ! -v actual_legacy_seen["${key}"] ]]; then
                                    actual_legacy_seen["${key}"]=1
                                    actual_legacy_order+=("${key}")
                                fi
                            else
                                actual_other_list+=("${key} ${tag}")
                            fi
                            ;;
                        mlkem768x25519|mlkem768p256tag)
                            actual_counts["${key}"]=$(( actual_counts["${key}"] + 1 ))
                            ;;
                        X25519|p256tag)
                            actual_counts["${key}"]=$(( actual_counts["${key}"] + 1 ))
                            if [[ ! -v actual_legacy_seen["${key}"] ]]; then
                                actual_legacy_seen["${key}"]=1
                                actual_legacy_order+=("${key}")
                            fi
                            ;;
                        *)
                            actual_other_list+=("${key} ${tag}")
                            ;;
                    esac
                elif [[ ! "${line}" =~ ^[A-Za-z0-9+/]*$ ]]; then
                    break
                fi
            done
        fi
    } < "${input}"

    if [[ -n "${CHECK_TMP_FILE}" ]]; then
        rm -f -- "${CHECK_TMP_FILE}"
        CHECK_TMP_FILE=""
    fi
    if (( found_header != 2 )); then
        warn "✗ ${file}: invalid age header"
        return 1
    fi

    for stanza in "${expected_ssh_order[@]}"; do
        if [[ ! -v actual_ssh["${stanza}"] ]]; then
            mismatch=1
        fi
    done
    for stanza in "${actual_ssh_order[@]}"; do
        count=${actual_ssh["${stanza}"]:-0}
        if [[ ! -v expected_ssh["${stanza}"] ]] || (( count > 1 )); then
            mismatch=1
        fi
    done
    for stanza_type in "${counted_types[@]}"; do
        if (( actual_counts["${stanza_type}"] != expected_counts["${stanza_type}"] )); then
            mismatch=1
        fi
    done
    if (( ${#actual_other_list[@]} > 0 )); then
        mismatch=1
    fi

    if (( mismatch )); then
        printf '✗ %s\n' "${file}"
        for stanza in "${expected_ssh_order[@]}"; do
            [[ -v actual_ssh["${stanza}"] ]] || printf '  missing: %s\n' "${expected_ssh["${stanza}"]}"
        done
        for stanza_type in "${counted_types[@]}"; do
            expected_c=${expected_counts["${stanza_type}"]}
            actual_c=${actual_counts["${stanza_type}"]}
            if (( actual_c < expected_c )); then
                printf '  missing: %d %s recipient(s)\n' "$(( expected_c - actual_c ))" "${stanza_type}"
            fi
        done
        for stanza in "${actual_ssh_order[@]}"; do
            count=${actual_ssh["${stanza}"]:-0}
            if [[ ! -v expected_ssh["${stanza}"] ]]; then
                load_known_keys "${rules_json}"
                if [[ -v KNOWN_KEYS["${stanza}"] && ! -v AMBIGUOUS_KEYS["${stanza}"] ]]; then
                    printf '  extra: %s\n' "${KNOWN_KEYS["${stanza}"]}"
                else
                    printf '  extra: %s\n' "${stanza}"
                fi
            elif (( count > 1 )); then
                printf '  extra: %s (duplicate)\n' "${stanza}"
            fi
        done
        for stanza_type in "${counted_types[@]}"; do
            expected_c=${expected_counts["${stanza_type}"]}
            actual_c=${actual_counts["${stanza_type}"]}
            if (( actual_c > expected_c )); then
                printf '  extra: %d %s recipient(s)\n' "$(( actual_c - expected_c ))" "${stanza_type}"
            fi
        done
        for stanza in "${actual_other_list[@]}"; do
            printf '  extra: %s\n' "${stanza}"
        done
        return 1
    fi

    if (( ${#actual_legacy_order[@]} > 0 )); then
        local legacy_summary
        join_csv "${actual_legacy_order[@]}"
        legacy_summary=${JOINED_CSV}
        CHECK_LEGACY_COUNT=$(( CHECK_LEGACY_COUNT + 1 ))
        if (( REQUIRE_PQ )); then
            printf '✗ %s (deprecated non-post-quantum: %s)\n' "${file}" "${legacy_summary}"
            return 1
        fi
        printf '⚠ %s (deprecated non-post-quantum: %s)\n' "${file}" "${legacy_summary}"
        return 0
    fi

    printf '✓ %s (post-quantum)\n' "${file}"
}

function check {
    local rules_json file rule_keys status=0
    rules_json=$(eval_all_rules) || return 1

    CHECK_TOTAL_COUNT=0
    CHECK_LEGACY_COUNT=0

    while IFS= read -r -d '' -u 3 file && IFS= read -r -d '' -u 3 rule_keys; do
        check_file "${file}" "${rule_keys}" "${rules_json}" || status=1
    done 3< <(@jqBin@ -j 'to_entries[] | .key + "\u0000" + (.value.publicKeys | join("\n")) + "\u0000"' <<< "${rules_json}")

    if (( CHECK_LEGACY_COUNT > 0 )) && ! pqc_warnings_silenced; then
        warn "warning: ${CHECK_LEGACY_COUNT}/${CHECK_TOTAL_COUNT} secret(s) use deprecated non-post-quantum encryption. See ${MIGRATION_DOC_URL}"
    fi
    return "${status}"
}

case "${MODE}" in
    check)
        check
        exit $?
        ;;
    rekey)
        rekey
        exit 0
        ;;
    decrypt)
        [[ -f "${FILE}" ]] || err "${FILE}: file not found"
        rule_json=$(eval_rule "${FILE}") || exit 1
        keys=$(@jqBin@ -r '.publicKeys[]' <<< "${rule_json}") || exit 1
        decrypt "${FILE}" "${keys}" "-"
        exit 0
        ;;
    edit)
        edit "${FILE}"
        cleanup
        exit 0
        ;;
    *)
        show_help
        exit 1
        ;;
esac
