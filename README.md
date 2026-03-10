# makerbot-cli

A command-line tool to upload and print `.makerbot` files to a MakerBot Replicator+ (5th gen) over the local network.

## Why?

The MakerBot Print desktop app had trouble connecting to the printer on macOS — it repeatedly asked for authentication, immediately lost the connection, and asked again in an endless loop. This script is a workaround that talks directly to the printer's local network API, bypassing the broken desktop software entirely.

## Install

```sh
curl -o print.sh https://raw.githubusercontent.com/bartTC/makerbot-cli/main/print.sh && chmod +x print.sh
```

### Requirements

- `curl`
- `jq` — install with `brew install jq`
- `nc` (netcat) — preinstalled on macOS
- `python3` — preinstalled on macOS

## Step 1: Prepare a print file

The MakerBot desktop software is discontinued but still needed to slice STL files.

1. Open **MakerBot Print**
2. Go to **Add a Printer** → **Add an Unconnected Printer** → **Replicator 5th Gen**
3. Import and arrange your STL file
4. Choose **Export** to generate a `.makerbot` file
5. Save it in the same directory as `print.sh`

## Step 2: Print

```sh
./print.sh
```

On first run you'll be prompted for the printer's IP address. Settings and auth tokens are saved to `~/.makerbotprint` so subsequent runs skip the setup. If the saved token expires, you'll automatically be asked to press the knob on the printer again.

### Example

```
❯ ./print.sh
Requesting authorization from printer at http://10.0.0.100 ...

>>> Press the knob/button on your MakerBot+ to authorize <<<

Authorized!

Available .makerbot files:
  1) MR_Box_100x25x68mm.makerbot  (1593 KB)

Select file to print [1-1]: 1
Selected: MR_Box_100x25x68mm.makerbot

Obtaining upload token...
Uploading MR_Box_100x25x68mm.makerbot to printer...
Upload response: <h1>BirdWing FastCGI</h1>
Successfully uploaded file /things/MR_Box_100x25x68mm.makerbot?token=rdnBUgHSoEMLiindUPfIurgEqXXdIdlk

Obtaining print control token...
Starting print via JSON-RPC...

Done! Print job sent for: MR_Box_100x25x68mm.makerbot
```

## How it works

The MakerBot+ exposes a local HTTP API for authentication and file upload, and a JSON-RPC interface on port 9999 for printer control. The script handles the full OAuth-like auth flow, uploads via HTTP PUT, and triggers the print via JSON-RPC.

## Settings

Settings are stored in `~/.makerbotprint`. To reset, simply delete the file:

```sh
rm ~/.makerbotprint
```
