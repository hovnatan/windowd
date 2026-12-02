#!/usr/bin/env bash
#
# install.sh [--dwell <seconds>] [--log-root <dir>] -- build windowd, sign it,
# and start it under launchd (again):
#
#   swift build -c release
#     -> ~/.local/bin/windowd, signed as com.hovnatan.windowd
#     -> ~/Library/LaunchAgents/com.hovnatan.windowd.plist
#     -> launchd runs `windowd serve`, now and at every login
#
# The one binary is the daemon and the command that asks it (`windowd list`,
# `windowd status`: README.md), so with ~/.local/bin on PATH both are there.
#
#   --dwell <seconds>  how long a window keeps the focus before it counts as
#                      used; without it 0, every focus counts (README.md)
#   --log-root <dir>   where the daemon puts each run's log directory;
#                      without it, ~/Library/Logs/windowd
#
# Both go into the launchd job as given: a later run without them goes back
# to the defaults.
#
# Safe to re-run: it is how an edit of the sources goes live. The first run
# on a machine ends with macOS asking for the Accessibility permission
# (System Settings > Privacy & Security > Accessibility: switch windowd on);
# the daemon waits for it and starts work by itself.
#
# The signature is what keeps that permission across rebuilds. macOS ties it
# to the binary's signature, and an unsigned build's is its hash: every
# rebuild would be a stranger, switched on in Settings and refused all the
# same. So the binary is signed with a certificate of this machine's own,
# made here on the first run and kept in a keychain of its own,
# ~/Library/Keychains/windowd-signing.keychain-db. The keychain's password is
# in this file on purpose: the key in it signs nothing but this binary, and
# whoever can read the keychain can already write the binary.
#
# The plist is written here: launchd expands no $HOME, and running the
# daemon through `sh -c` to get it would leave macOS to decide whose
# permission it is.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
fail() {
  log "ERROR: $*"
  exit 1
}

DWELL=0
LOG_ROOT="$HOME/Library/Logs/windowd"
while [ $# -gt 0 ]; do
  case $1 in
    --dwell)
      [ $# -ge 2 ] && [ -n "$2" ] || fail "--dwell needs seconds"
      DWELL=$2
      shift 2
      ;;
    --log-root)
      [ $# -ge 2 ] && [ -n "$2" ] || fail "--log-root needs a directory"
      LOG_ROOT=$2
      shift 2
      ;;
    *) fail "unknown argument \"$1\"; usage: $0 [--dwell <seconds>] [--log-root <dir>]" ;;
  esac
done

[ "$(uname)" = Darwin ] || fail "windowd is for macOS; this is $(uname)"
command -v swift >/dev/null || fail "swift is missing: install Xcode's command line tools (xcode-select --install)"

LABEL=com.hovnatan.windowd
BIN="$HOME/.local/bin/windowd"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
KEYCHAIN="$HOME/Library/Keychains/windowd-signing.keychain-db"
KEYCHAIN_PASSWORD=windowd
IDENTITY=windowd-local-signing
DOMAIN="gui/$(id -u)"

log "building"
swift build -c release --package-path "$HERE" 2>&1 | while IFS= read -r line; do log "  $line"; done
BUILT="$HERE/.build/release/windowd"
[ -x "$BUILT" ] || fail "the build left no $BUILT"

if [ ! -f "$KEYCHAIN" ]; then
  log "making this machine's signing certificate in $KEYCHAIN"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cat >"$work/req.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CNF
  # macOS's own openssl (LibreSSL): its PKCS#12 is the kind `security` reads.
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/req.cnf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
    -out "$work/identity.p12" -passout "pass:$KEYCHAIN_PASSWORD" -name "$IDENTITY"
  security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security import "$work/identity.p12" -k "$KEYCHAIN" -P "$KEYCHAIN_PASSWORD" -T /usr/bin/codesign >/dev/null
  # Without this codesign asks for the key in a dialog, at every signing.
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
fi

# Signed as a copy and moved into place: a binary rewritten where it runs is
# killed by the kernel for its changed pages.
mkdir -p "$(dirname "$BIN")"
cp "$BUILT" "$BIN.new"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" --identifier "$LABEL" "$BIN.new" 2>&1 \
  | while IFS= read -r line; do log "  codesign: $line"; done
codesign --verify "$BIN.new" || fail "the signature of $BIN.new does not verify"
mv "$BIN.new" "$BIN"
log "installed $BIN, signed as $LABEL by $IDENTITY"

# KeepAlive on a crash only: an exit is the daemon saying it cannot run
# (events.log has why), and starting it again would say so every 10 s.
mkdir -p "$(dirname "$PLIST")" "$HOME/Library/Logs"
cat >"$PLIST.new" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- Written by $HERE/install.sh; edit it there. -->
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN</string>
    <string>serve</string>
    <string>--dwell</string>
    <string>$DWELL</string>
    <string>--log-root</string>
    <string>$LOG_ROOT</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>Crashed</key>
    <true/>
  </dict>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>StandardErrorPath</key>
  <string>$HOME/Library/Logs/windowd.stderr.log</string>
</dict>
</plist>
PLIST
mv "$PLIST.new" "$PLIST"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
# bootout returns before the job is gone, and a bootstrap into that fails.
for _ in $(seq 50); do
  launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break
  sleep 0.1
done
launchctl bootstrap "$DOMAIN" "$PLIST" || fail "launchd did not take $PLIST"
for _ in $(seq 50); do
  launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -q 'state = running' && break
  sleep 0.1
done
launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -q 'state = running' \
  || fail "windowd is not running: see $HOME/Library/Logs/windowd.stderr.log and the newest $LOG_ROOT/*_windowd/events.log"
log "windowd runs under launchd as $LABEL"
log "its log: the newest $LOG_ROOT/*_windowd/events.log"
