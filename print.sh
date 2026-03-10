#!/usr/bin/env bash
set -euo pipefail

CLIENT_ID="MakerWare"
CLIENT_SECRET="secret"
CONFIG_FILE="$HOME/.makerbotprint"

# Check dependencies
for cmd in curl jq python3; do
  command -v "$cmd" &>/dev/null || { echo "Error: $cmd is required"; exit 1; }
done

# --- Load or create settings ---
load_config() {
  if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
  fi
}

save_config() {
  cat > "$CONFIG_FILE" <<CONF
PRINTER_IP="$PRINTER_IP"
AUTH_CODE="$AUTH_CODE"
CONF
  chmod 600 "$CONFIG_FILE"
}

load_config

# Prompt for printer IP if not saved
if [ -z "${PRINTER_IP:-}" ]; then
  read -rp "Printer IP address [10.0.0.100]: " INPUT_IP
  PRINTER_IP="${INPUT_IP:-10.0.0.100}"
fi

PRINTER="http://$PRINTER_IP"
PRINTER_HOST="$PRINTER_IP"

# --- Token helper: get a token for a given context, re-auth if needed ---
get_token() {
  local context="$1"

  # Try existing auth code first
  if [ -n "${AUTH_CODE:-}" ]; then
    RESP=$(curl -sf "$PRINTER/auth?response_type=token&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&context=$context&auth_code=$AUTH_CODE" 2>/dev/null || true)
    TOKEN=$(echo "$RESP" | jq -r '.access_token // empty' 2>/dev/null || true)
    if [ -n "$TOKEN" ]; then
      echo "$TOKEN"
      return 0
    fi
    echo "(Saved auth code expired, re-authenticating...)" >&2
  fi

  # Need fresh authentication
  authenticate
  RESP=$(curl -sf "$PRINTER/auth?response_type=token&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&context=$context&auth_code=$AUTH_CODE")
  TOKEN=$(echo "$RESP" | jq -r '.access_token // empty' 2>/dev/null || true)
  if [ -n "$TOKEN" ]; then
    echo "$TOKEN"
    return 0
  fi

  echo "Error: Failed to get $context token." >&2
  echo "Response: $RESP" >&2
  return 1
}

authenticate() {
  echo "Requesting authorization from printer at $PRINTER ..." >&2
  RESP=$(curl -sf "$PRINTER/auth?response_type=code&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET")
  ANSWER_CODE=$(echo "$RESP" | jq -r '.answer_code')

  if [ -z "$ANSWER_CODE" ] || [ "$ANSWER_CODE" = "null" ]; then
    echo "Error: Failed to reach printer at $PRINTER" >&2
    echo "Response: $RESP" >&2
    exit 1
  fi

  echo "" >&2
  echo ">>> Press the knob/button on your MakerBot+ to authorize <<<" >&2
  echo "" >&2

  while true; do
    RESP=$(curl -sf "$PRINTER/auth?response_type=answer&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&answer_code=$ANSWER_CODE")
    ANSWER=$(echo "$RESP" | jq -r '.answer')

    case "$ANSWER" in
      accepted)
        AUTH_CODE=$(echo "$RESP" | jq -r '.code')
        echo "Authorized!" >&2
        save_config
        return 0
        ;;
      pending)
        sleep 2
        ;;
      *)
        echo "Authorization failed: $ANSWER" >&2
        exit 1
        ;;
    esac
  done
}

# --- List .makerbot files and ask user to pick one ---
FILES=()
while IFS= read -r -d '' f; do
  FILES+=("$f")
done < <(find . -maxdepth 1 -name '*.makerbot' -print0 | sort -z)

if [ ${#FILES[@]} -eq 0 ]; then
  echo "No .makerbot files found in current directory."
  exit 1
fi

echo ""
echo "Available .makerbot files:"
for i in "${!FILES[@]}"; do
  fname=$(basename "${FILES[$i]}")
  size=$(wc -c < "${FILES[$i]}" | tr -d ' ')
  echo "  $((i+1))) $fname  ($(( size / 1024 )) KB)"
done

echo ""
read -rp "Select file to print [1-${#FILES[@]}]: " CHOICE

if ! [[ "$CHOICE" =~ ^[0-9]+$ ]] || [ "$CHOICE" -lt 1 ] || [ "$CHOICE" -gt ${#FILES[@]} ]; then
  echo "Invalid selection."
  exit 1
fi

FILE="${FILES[$((CHOICE-1))]}"
FILENAME=$(basename "$FILE")
# Slugify: lowercase, replace non-alphanumeric (except dots/hyphens) with underscores, collapse multiples
UPLOAD_NAME=$(echo "$FILENAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/_/g' | sed 's/__*/_/g' | sed 's/^_//;s/_\./\./')
echo "Selected: $FILENAME -> $UPLOAD_NAME"

# --- Upload file ---
echo ""
echo "Obtaining upload token..."
PUT_TOKEN=$(get_token "put")

echo "Uploading $FILENAME to printer..."
UPLOAD_RESP=$(curl -sf -X PUT \
  --data-binary "@$FILE" \
  -H "Content-Type: application/octet-stream" \
  "$PRINTER/things/$UPLOAD_NAME?token=$PUT_TOKEN")
echo "Upload response: $UPLOAD_RESP"

# --- Start print via JSON-RPC ---
echo ""
echo "Obtaining print control token..."
RPC_TOKEN=$(get_token "jsonrpc")

echo "Starting print on $PRINTER_HOST:9999..."

{
  printf '{"jsonrpc":"2.0","id":"1","method":"handshake","params":{}}\n'
  sleep 1
  printf '{"jsonrpc":"2.0","id":"2","method":"authenticate","params":{"access_token":"%s"}}\n' "$RPC_TOKEN"
  sleep 1
  printf '{"jsonrpc":"2.0","id":"3","method":"print","params":{"filepath":"/home/things/%s","transfer_wait":false}}\n' "$UPLOAD_NAME"
  sleep 1
  printf '{"jsonrpc":"2.0","id":"4","method":"process_method","params":{"method":"build_plate_cleared"}}\n'
  sleep 2
} | nc -w 5 "$PRINTER_HOST" 9999 | while IFS= read -r line; do
  echo "  Printer: $line"
done

echo ""
echo "Done! Print job sent for: $FILENAME"
