#!/bin/sh

# Installs Nix on HarmonyOS, single-user, into the private storage of the
# terminal app (HiShell), which is the same path on every device. Run it in
# HiShell, from the unpacked binary tarball.

set -e

umask 0022

dest="/data/storage/el2/base/files/nix"
self="$(dirname "$0")"
nix="@nix@"
cacert="@cacert@"

# The binary cache for HarmonyOS. cache.nixos.org cannot be used: its paths
# are for /nix/store.
defaultSubstituter=https://cache.ohnix.fyi
defaultTrustedPublicKey=nix-ohos-1:jvXgNAPLiho8vDZ5Lrg2LsZ/bBD3hb5v1T+oFYMmG5I=

substituters=
trustedPublicKeys=
modifyProfile=1
channelAdd=1

while [ $# -gt 0 ]; do
    case $1 in
        --substituter|--trusted-public-key)
            case ${2-} in
                ''|--*)
                    echo "$0: $1 requires a value" >&2
                    exit 1;;
            esac
            if [ "$1" = --substituter ]; then
                substituters="$substituters $2"
            else
                trustedPublicKeys="$trustedPublicKeys $2"
            fi
            shift;;
        --no-modify-profile)
            modifyProfile=;;
        --no-channel-add)
            channelAdd=;;
        *)
            {
                echo "install [--substituter URL]... [--trusted-public-key KEY]... [--no-modify-profile]"
                echo "        [--no-channel-add]"
                echo ""
                echo " --substituter URL:        a binary cache to download packages from,"
                echo "                           instead of $defaultSubstituter"
                echo " --trusted-public-key KEY: a key whose signatures on cached paths are trusted"
                echo " --no-modify-profile:      don't make the shell load Nix"
                echo " --no-channel-add:         don't subscribe to the nixpkgs channel"
            } >&2
            exit 1;;
    esac
    shift
done

if [ -z "$substituters" ]; then
    substituters=" $defaultSubstituter"
    trustedPublicKeys=" $defaultTrustedPublicKey$trustedPublicKeys"
fi

if [ "$(uname -s)" != HarmonyOS ]; then
    echo "$0: this installer is for HarmonyOS" >&2
    exit 1
fi

if ! [ -f "$self/.reginfo" ] || ! [ -d "$self/store" ]; then
    echo "$0: incomplete installer (.reginfo or store is missing)" >&2
    exit 1
fi

for path in "$nix" "$cacert"; do
    case $path in
        "$dest/store/"*) ;;
        *)
            echo "$0: $path was built for a different Nix store (expected $dest/store)" >&2
            exit 1;;
    esac
    if ! [ -d "$self/store/${path##*/}" ]; then
        echo "$0: incomplete installer (store/${path##*/} is missing)" >&2
        exit 1
    fi
done

if [ -z "$HOME" ]; then
    echo "$0: \$HOME is not set" >&2
    exit 1
fi

# Only the terminal app can write here.
if ! mkdir -p "$dest/store" "$dest/var/nix" "$dest/etc/nix" 2> /dev/null; then
    echo "$0: cannot create $dest; run this installer in HiShell" >&2
    exit 1
fi

echo "copying Nix to $dest/store..." >&2
for path in "$self"/store/*; do
    target="$dest/store/${path##*/}"
    if [ -e "$target" ] || [ -L "$target" ]; then
        continue
    fi
    staged="$target.$$"
    rm -rf "$staged"
    cp -RPp "$path" "$staged"
    if ! [ -L "$staged" ]; then
        chmod -R a-w "$staged"
    fi
    mv "$staged" "$target"
done

# The root file system is read-only, /tmp included, and the system points
# TMPDIR at the home directory, which is on hmdfs (no Unix sockets, odd
# permissions). Keep temporary and runtime files in the app's storage.
appdir=${dest%/*}
mkdir -p "$appdir/tmp"
(umask 0077; mkdir -p "$appdir/run")
export TMPDIR="$appdir/tmp"
export XDG_RUNTIME_DIR="$appdir/run"
export XDG_CONFIG_HOME="$HOME/.config"

conf="$dest/etc/nix/nix.conf"
if ! [ -e "$conf" ]; then
    {
        echo "experimental-features = nix-command flakes"
        echo "# The system filters the system calls a build sandbox needs."
        echo "sandbox = false"
        echo "use-xdg-base-directories = true"
        # HarmonyOS has no CA bundle of its own; use the one installed into the
        # profile below, also where the shell setup is not loaded.
        echo "ssl-cert-file = ${XDG_STATE_HOME:-$HOME/.local/state}/nix/profile/etc/ssl/certs/ca-bundle.crt"
        if [ -n "$substituters" ]; then
            echo "substituters =$substituters"
        fi
        if [ -n "$trustedPublicKeys" ]; then
            echo "trusted-public-keys =$trustedPublicKeys"
        fi
    } > "$conf"
fi

# Nixpkgs and Home Manager support HarmonyOS only in these forks, so point
# `nixpkgs` and `home-manager` in flake references at them.
registry="$dest/etc/nix/registry.json"
if ! [ -e "$registry" ]; then
    cat > "$registry" << EOF
{
  "version": 2,
  "flakes": [
    {
      "from": { "type": "indirect", "id": "nixpkgs" },
      "to": { "type": "github", "owner": "nix-ohos", "repo": "nixpkgs", "ref": "ohos-26.11" }
    },
    {
      "from": { "type": "indirect", "id": "home-manager" },
      "to": { "type": "github", "owner": "nix-ohos", "repo": "home-manager", "ref": "ohos-26.11" }
    }
  ]
}
EOF
fi

if ! "$nix/bin/nix-store" --store local --load-db < "$self/.reginfo"; then
    echo "$0: unable to register valid paths" >&2
    exit 1
fi

# shellcheck source=./nix-profile.sh.in
. "$nix/etc/profile.d/nix.sh"

profile=${NIX_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/nix}/profile
if [ -e "$profile/manifest.json" ]; then
    # The profile is managed by `nix profile`, which `nix-env` refuses to
    # change, so replace the Nix and the certificate bundle there with these.
    "$nix/bin/nix" --store local --extra-experimental-features nix-command profile remove nix nss-cacert &&
        "$nix/bin/nix" --store local --extra-experimental-features nix-command profile add "$nix" "$cacert"
else
    "$nix/bin/nix-env" --store local -i "$nix" "$cacert"
fi || {
    echo "$0: unable to install Nix and the certificate bundle into your default profile" >&2
    exit 1
}

# Subscribe the user to the Nixpkgs channel and fetch it, as the other
# installers do, for `<nixpkgs>` and `nix-env -iA nixpkgs.hello`. The fork
# has no channel of its own; a tarball of its branch serves as one.
if [ -n "$channelAdd" ]; then
    if ! "$nix/bin/nix-channel" --list | grep -q "^nixpkgs "; then
        "$nix/bin/nix-channel" --add https://github.com/nix-ohos/nixpkgs/archive/ohos-26.11.tar.gz nixpkgs
    fi
    if ! "$nix/bin/nix-channel" --update nixpkgs; then
        echo "Fetching the nixpkgs channel failed. (Are you offline?)"
        echo "To try again later, run \"nix-channel --update nixpkgs\"."
    fi
fi

# The shell setup: Nix's own profile script, then what HarmonyOS needs.
profileScript="$dest/etc/profile.d/nix-ohos.sh"
mkdir -p "$(dirname "$profileScript")"
cat > "$profileScript" << EOF
# Written by the Nix installer for HarmonyOS.
export TMPDIR="$TMPDIR"
export XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR"
# HiShell points XDG_CONFIG_HOME at its private storage; ssh logins don't.
# Use the same configuration for both.
export XDG_CONFIG_HOME="\$HOME/.config"
for p in "\${NIX_STATE_HOME:-\${XDG_STATE_HOME:-\$HOME/.local/state}/nix}/profile" "\$HOME/.nix-profile"; do
    if [ -e "\$p/etc/profile.d/nix.sh" ]; then . "\$p/etc/profile.d/nix.sh"; break; fi
done
EOF

added=
skipped=
if [ -n "$modifyProfile" ]; then
    line="if [ -e '$profileScript' ]; then . '$profileScript'; fi # added by Nix installer"
    for i in .zshrc .bashrc .profile; do
        fn="$HOME/$i"
        if grep -q "$profileScript" "$fn" 2> /dev/null; then
            added=1
            continue
        fi
        # Leave alone what cannot be written, such as a link into a Home
        # Manager generation, as the other installers do.
        if { [ -e "$fn" ] || [ -L "$fn" ]; } && ! [ -w "$fn" ]; then
            echo "not modifying $fn, which cannot be written" >&2
            skipped=1
            continue
        fi
        echo "modifying $fn..." >&2
        printf '\n%s\n' "$line" >> "$fn"
        added=1
    done
fi

cat >&2 << EOF

Installation finished! To ensure that the necessary environment variables
are set, either open a new HiShell tab or type

  . $profileScript

in your shell.
EOF
if [ -z "$added" ] || [ -n "$skipped" ]; then
    echo "Add the line above to your shell's startup file to load Nix there." >&2
fi
