#!/usr/bin/env bash
set -euo pipefail

PRINTER="${MAKERBOT_IP:-http://10.0.0.100}"
CLIENT_ID="MakerWare"
CLIENT_SECRET="secret"

# Check dependencies
for cmd in curl jq; do
  command -v "$cmd" &>/dev/null || { echo "Error: $cmd is required"; exit 1; }
done

# --- Step 1: Authenticate with the printer ---
echo "Requesting authorization from printer at $PRINTER ..."
RESP=$(curl -sf "$PRINTER/auth?response_type=code&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET")
ANSWER_CODE=$(echo "$RESP" | jq -r '.answer_code')

if [ -z "$ANSWER_CODE" ] || [ "$ANSWER_CODE" = "null" ]; then
  echo "Error: Failed to get answer_code from printer."
  echo "Response: $RESP"
  exit 1
fi

echo ""
echo ">>> Press the knob/button on your MakerBot+ to authorize <<<"
echo ""

# --- Step 2: Poll until user accepts on the printer ---
while true; do
  RESP=$(curl -sf "$PRINTER/auth?response_type=answer&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&answer_code=$ANSWER_CODE")
  ANSWER=$(echo "$RESP" | jq -r '.answer')

  case "$ANSWER" in
    accepted)
      AUTH_CODE=$(echo "$RESP" | jq -r '.code')
      echo "Authorized!"
      break
      ;;
    pending)
      sleep 2
      ;;
    *)
      echo "Authorization failed: $ANSWER"
      exit 1
      ;;
  esac
done

# --- Step 3: List .makerbot files and ask user to pick one ---
echo ""
FILES=()
while IFS= read -r -d '' f; do
  FILES+=("$f")
done < <(find . -maxdepth 1 -name '*.makerbot' -print0 | sort -z)

if [ ${#FILES[@]} -eq 0 ]; then
  echo "No .makerbot files found in current directory."
  exit 1
fi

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
echo "Selected: $FILENAME"

# --- Step 4: Get a PUT token and upload ---
echo ""
echo "Obtaining upload token..."
RESP=$(curl -sf "$PRINTER/auth?response_type=token&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&context=put&auth_code=$AUTH_CODE")
PUT_TOKEN=$(echo "$RESP" | jq -r '.access_token')

if [ -z "$PUT_TOKEN" ] || [ "$PUT_TOKEN" = "null" ]; then
  echo "Error: Failed to get PUT token."
  echo "Response: $RESP"
  exit 1
fi

# URL-encode the filename for HTTP requests
ENCODED_FILENAME=$(python3 -c "import urllib.parse; print(urllib.parse.quote('$FILENAME'))")

echo "Uploading $FILENAME to printer..."
UPLOAD_RESP=$(curl -sf -X PUT \
  --data-binary "@$FILE" \
  -H "Content-Type: application/octet-stream" \
  "$PRINTER/things/$ENCODED_FILENAME?token=$PUT_TOKEN")
echo "Upload response: $UPLOAD_RESP"

# --- Step 5: Get a JSON-RPC token and start the print ---
echo ""
echo "Obtaining print control token..."
RESP=$(curl -sf "$PRINTER/auth?response_type=token&client_id=$CLIENT_ID&client_secret=$CLIENT_SECRET&context=jsonrpc&auth_code=$AUTH_CODE")
RPC_TOKEN=$(echo "$RESP" | jq -r '.access_token')

if [ -z "$RPC_TOKEN" ] || [ "$RPC_TOKEN" = "null" ]; then
  echo "Warning: Could not get JSON-RPC token. File was uploaded but print must be started manually."
  echo "Response: $RESP"
  exit 0
fi

echo "Starting print via JSON-RPC..."

# Extract host from PRINTER URL
PRINTER_HOST=$(echo "$PRINTER" | sed 's|http[s]*://||' | sed 's|/.*||' | sed 's|:.*||')
echo "Connecting to $PRINTER_HOST:9999..."

{
  # Handshake
  printf '{"jsonrpc":"2.0","id":"1","method":"handshake","params":{}}\n'
  sleep 1

  # Authenticate
  printf '{"jsonrpc":"2.0","id":"2","method":"authenticate","params":{"access_token":"%s"}}\n' "$RPC_TOKEN"
  sleep 1

  # Start print
  printf '{"jsonrpc":"2.0","id":"3","method":"print","params":{"filepath":"/home/things/%s","transfer_wait":false}}\n' "$ENCODED_FILENAME"
  sleep 1

  # Confirm build plate cleared
  printf '{"jsonrpc":"2.0","id":"4","method":"process_method","params":{"method":"build_plate_cleared"}}\n'
  sleep 2
} | nc -w 5 "$PRINTER_HOST" 9999 | while IFS= read -r line; do
  echo "  Printer: $line"
done

echo ""
echo "Done! Print job sent for: $FILENAME"
