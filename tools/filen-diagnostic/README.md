# CloudLocal Filen Diagnostic

A small Windows-friendly command-line utility to test Filen login, folder listing,
metadata decryption, chunk downloads and AES-GCM decryption without rebuilding
or reinstalling the Spotify IPA.

## Requirements

- Python 3.10+
- A Filen account using auth version 2 (same limitation as the current CloudLocal implementation)

## Run on Windows

1. Install Python from https://www.python.org/downloads/ if needed.
2. Open Command Prompt in this folder.
3. Run:

   \`py -m pip install -r requirements.txt\`

4. Run:

   \`py filen_diagnostic.py\`

Enter your Filen email, password and optional 2FA code when prompted. The password
is read with hidden input and credentials/tokens are not written to disk.

Choose folders to browse, then choose an audio file to download and decrypt.
Output is written to \`Filen-Test-Downloads\`.

## What it tests

The utility mirrors the current CloudLocal v2 login derivation, v2 metadata
decryption and v2/v3 AES-GCM chunk decryption. For each chunk it tries every
configured egest host and prints the HTTP status/body or transport error when
all hosts fail. It also checks the decrypted byte count against Filen metadata.

The printed BLAKE2b digest is diagnostic only; it is not represented as Filen's
official BLAKE3 file hash. No audio files are uploaded or modified in Filen.

## Limitations

This is a diagnostic reproduction of CloudLocal, not a replacement client.
It currently supports auth v2 and file chunk encryption versions 2 and 3.
It does not support legacy chunk encryption version 1 or auth version 3.
