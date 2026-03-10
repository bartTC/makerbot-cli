# makerbot-print

Print to a MakerBot+ (5th gen) over the local network from the command line.

## How it works

The MakerBot+ exposes a local HTTP API for authentication and file upload, and a JSON-RPC interface on port 9999 for printer control. The script handles the full flow:

1. **Authenticate** via the printer's `/auth` endpoint (OAuth-like flow)
2. **You press the knob** on the printer to approve
3. **Pick a `.makerbot` file** from the current directory
4. **Upload** the file via HTTP PUT
5. **Start the print** via JSON-RPC

## Requirements

- `curl`
- `jq` — install with `brew install jq`
- `nc` (netcat) — preinstalled on macOS
- `python3` — for URL-encoding filenames

## Usage

Place your `.makerbot` files in any directory, then run:

```sh
./print.sh
```

To use a different printer IP (default is `10.0.0.100`):

```sh
MAKERBOT_IP=http://192.168.1.50 ./print.sh
```

## Notes

- The upload token is **one-time use** — each print requires pressing the knob to re-authorize.
- The `.makerbot` file must be sliced for your specific printer model. Use MakerBot Print or MakerBot CloudPrint to slice STL files with the correct printer profile.

## License

MIT
