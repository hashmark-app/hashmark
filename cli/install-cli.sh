#!/bin/sh
# Installs the hashmark command: https://hashmarkmd.com/cli
#   curl -fsSL https://hashmarkmd.com/install-cli.sh | sh
# Puts the script in /usr/local/bin when you can write there, otherwise in ~/.local/bin.
# Never uses sudo. HASHMARK_INSTALL_DIR picks another folder.
set -eu

script_url="${HASHMARK_SCRIPT_URL:-https://hashmarkmd.com/hashmark}"
if [ -n "${HASHMARK_INSTALL_DIR:-}" ]; then
  dir="$HASHMARK_INSTALL_DIR"
elif [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then
  dir=/usr/local/bin
else
  dir="$HOME/.local/bin"
fi
mkdir -p "$dir"

tmp=$(mktemp "${TMPDIR:-/tmp}/hashmark.XXXXXX")
trap 'rm -f "$tmp"' EXIT
curl -fsSL "$script_url" -o "$tmp"
if ! head -n 1 "$tmp" | grep -q '^#!/bin/sh'; then
  echo "install-cli: $script_url isn't the hashmark script; nothing was installed." >&2
  exit 1
fi
chmod 755 "$tmp"
mv "$tmp" "$dir/hashmark"
trap - EXIT
echo "Installed $dir/hashmark"

case ":$PATH:" in
  *":$dir:"*) echo "Try it: hashmark README.md" ;;
  *)
    echo "$dir isn't on your PATH yet. Add it, then open a new terminal window:"
    echo "  echo 'export PATH=\"$dir:\$PATH\"' >> ~/.zshrc" ;;
esac
