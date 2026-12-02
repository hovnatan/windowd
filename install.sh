#!/usr/bin/env bash
#
# install.sh [--dwell <seconds>] [--log] -- build windowd, sign it, and start
# it under launchd (again):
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
#   --log              the daemon logs each action to
#                      ~/Library/Logs/windowd/<UTC day>.log, 30 days of them
#                      kept; without it, it keeps no log
#
# Both go into the launchd job as given: a later run without them goes back
# to the defaults.
#
# Safe to re-run: it is how an edit of the sources goes live. Run it in a
# terminal: it asks for the signing keychain's passphrase (below). The first
# run on a machine ends with macOS asking for the Accessibility permission
# (System Settings > Privacy & Security > Accessibility: switch windowd on);
# the daemon waits for it and starts work by itself.
#
# The signature is what keeps that permission across rebuilds. macOS ties it
# to the binary's signature, and an unsigned build's is its hash: every
# rebuild would be a stranger, switched on in Settings and refused all the
# same. So the binary is signed with a certificate of this machine's own,
# made here on the first run and kept in a keychain of its own,
# ~/Library/Keychains/windowd-signing.keychain-db.
#
# That keychain has a passphrase of its own, chosen on the first run and
# asked for at every later one; it is locked again when the script ends.
# Whoever can sign as this certificate gets the permission without a word
# from macOS, so the key is not left open to every program that runs as you.
# `security` asks for the passphrase on the terminal itself: it is never in
# this script's hands, its arguments or its environment. What this does not
# cover: a program that can edit these sources has what it wrote signed by
# you at the next install.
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
LOG_ARGUMENT=
while [ $# -gt 0 ]; do
  case $1 in
    --dwell)
      [ $# -ge 2 ] && [ -n "$2" ] || fail "--dwell needs seconds"
      DWELL=$2
      shift 2
      ;;
    --log)
      LOG_ARGUMENT="
    <string>--log</string>"
      shift
      ;;
    *) fail "unknown argument \"$1\"; usage: $0 [--dwell <seconds>] [--log]" ;;
  esac
done

[ "$(uname)" = Darwin ] || fail "windowd is for macOS; this is $(uname)"
command -v swift >/dev/null || fail "swift is missing: install Xcode's command line tools (xcode-select --install)"

LABEL=com.hovnatan.windowd
BIN="$HOME/.local/bin/windowd"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
KEYCHAIN="$HOME/Library/Keychains/windowd-signing.keychain-db"
IDENTITY=windowd-local-signing
DOMAIN="gui/$(id -u)"

(: </dev/tty) 2>/dev/null \
  || fail "no terminal to type the signing keychain's passphrase at: run $0 in a terminal window of your own"

log "building"
swift build -c release --package-path "$HERE" 2>&1 | while IFS= read -r line; do log "  $line"; done
BUILT="$HERE/.build/release/windowd"
[ -x "$BUILT" ] || fail "the build left no $BUILT"

# A keychain whose making did not finish holds no usable key, and would pass
# for a finished one at the next run.
work=
making=
finish() {
  [ -z "$work" ] || rm -rf "$work"
  if [ -n "$making" ]; then
    security delete-keychain "$KEYCHAIN"
  elif [ -f "$KEYCHAIN" ]; then
    security lock-keychain "$KEYCHAIN"
  fi
}
trap finish EXIT

if [ ! -f "$KEYCHAIN" ]; then
  log "making this machine's signing certificate in $KEYCHAIN"
  log "choose its passphrase: every later install asks for it"
  work=$(mktemp -d)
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
  # The PKCS#12 only carries the key from openssl to the keychain, beside
  # the same key in the clear, both gone when the script ends: its password
  # guards nothing, and `security` reads none that is empty.
  /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
    -out "$work/identity.p12" -passout pass:transport -name "$IDENTITY"
  security create-keychain "$KEYCHAIN"
  making=1
  security import "$work/identity.p12" -k "$KEYCHAIN" -P transport -T /usr/bin/codesign >/dev/null
  # Without this codesign asks for the key in a dialog, at every signing.
  log "the passphrase once more, for codesign to use the key without a dialog"
  security set-key-partition-list -S apple-tool:,apple: -s "$KEYCHAIN" >/dev/null
  making=
else
  security unlock-keychain "$KEYCHAIN" \
    || fail "$KEYCHAIN did not unlock; if its passphrase is lost: security delete-keychain $KEYCHAIN, run this again, and switch windowd on in Accessibility once more"
fi

# Signed as a copy and moved into place: a binary rewritten where it runs is
# killed by the kernel for its changed pages.
mkdir -p "$(dirname "$BIN")"
cp "$BUILT" "$BIN.new"
codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" --identifier "$LABEL" "$BIN.new" 2>&1 \
  | while IFS= read -r line; do log "  codesign: $line"; done
codesign --verify "$BIN.new" || fail "the signature of $BIN.new does not verify"
mv "$BIN.new" "$BIN"
log "installed $BIN, signed as $LABEL by $IDENTITY"

# KeepAlive on a crash only: an exit is the daemon saying it cannot run
# (windowd.stderr.log has why), and starting it again would say so every 10 s.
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
    <string>$DWELL</string>$LOG_ARGUMENT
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
  || fail "windowd is not running: see $HOME/Library/Logs/windowd.stderr.log"
log "windowd runs under launchd as $LABEL"
if [ -n "$LOG_ARGUMENT" ]; then
  log "its log: $HOME/Library/Logs/windowd/$(date -u +%Y-%m-%d).log"
else
  log "it keeps no log (--log turns one on); errors go to $HOME/Library/Logs/windowd.stderr.log"
fi
