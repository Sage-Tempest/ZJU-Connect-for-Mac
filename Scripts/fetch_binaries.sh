#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BIN_DIR="$ROOT_DIR/Resources/Binaries"
mkdir -p "$BIN_DIR"

ZJU_CONNECT_VERSION="v1.3.1"
ZJU_CONNECT_URL="https://github.com/Mythologyli/zju-connect/releases/download/${ZJU_CONNECT_VERSION}/zju-connect-darwin-arm64.zip"
ZJU_CONNECT_SHA256="aeb150545c0e1db39c4b06cf46f91493d0531d99f640e2732a42fe511a9a2139"

WEBLOGIN_VERSION="v1.0.3"
WEBLOGIN_URL="https://github.com/Mythologyli/zju-web-login/releases/download/${WEBLOGIN_VERSION}/weblogin-macOS-arm64"
WEBLOGIN_SHA256="cad33b66ce411ba9ac8bc7f1195fd23556891be39fd77fd4915157e7d9bb1a58"

verify_sha256() {
  local file="$1"
  local expected="$2"
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    echo "SHA256 mismatch for $file" >&2
    echo "  expected: $expected" >&2
    echo "  actual  : $actual" >&2
    return 1
  fi
}

if [[ ! -x "$BIN_DIR/zju-connect" ]] || ! verify_sha256 "$BIN_DIR/zju-connect" "$ZJU_CONNECT_SHA256" 2>/dev/null; then
  echo "==> Downloading zju-connect ${ZJU_CONNECT_VERSION} (darwin-arm64)..."
  TMP_ZIP="$(mktemp /tmp/zju-connect-XXXXXX.zip)"
  curl -fsSL "$ZJU_CONNECT_URL" -o "$TMP_ZIP"
  unzip -o "$TMP_ZIP" -d "$BIN_DIR/" >/dev/null
  rm -f "$TMP_ZIP"
  chmod +x "$BIN_DIR/zju-connect"
  verify_sha256 "$BIN_DIR/zju-connect" "$ZJU_CONNECT_SHA256"
  echo "    Verified zju-connect OK"
else
  echo "==> zju-connect already present and verified"
fi

if [[ ! -x "$BIN_DIR/weblogin" ]] || ! verify_sha256 "$BIN_DIR/weblogin" "$WEBLOGIN_SHA256" 2>/dev/null; then
  echo "==> Downloading zju-web-login ${WEBLOGIN_VERSION} (macOS-arm64)..."
  curl -fsSL "$WEBLOGIN_URL" -o "$BIN_DIR/weblogin"
  chmod +x "$BIN_DIR/weblogin"
  verify_sha256 "$BIN_DIR/weblogin" "$WEBLOGIN_SHA256"
  echo "    Verified weblogin OK"
else
  echo "==> weblogin already present and verified"
fi
