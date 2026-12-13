# Source me: `source scripts/env.sh`. Rust is keg-only under Homebrew, so cargo is not on PATH.
if command -v brew >/dev/null 2>&1; then
  _ghn_rustup_bin="$(brew --prefix rustup)/bin"
else
  _ghn_rustup_bin="/opt/homebrew/opt/rustup/bin"
fi
export PATH="$_ghn_rustup_bin:$PATH"
unset _ghn_rustup_bin
