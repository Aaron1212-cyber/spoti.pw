#!/usr/bin/env python3
"""CloudLocal Filen diagnostic downloader.

Tests the same v2 login, metadata decryption and v2/v3 chunk decryption used by
CloudLocal, without building or installing Spotify. Credentials are never saved.
"""
from __future__ import annotations

import base64
import getpass
import hashlib
import json
import os
import re
import sys
import time
from pathlib import Path
from urllib.parse import quote

import requests
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
from cryptography.hazmat.primitives import hashes

API = "https://gateway.filen.io/v3"
HOSTS = [
    "egest.filen.io", "egest.filen.net", "egest.filen-1.net",
    "egest.filen-2.net", "egest.filen-3.net", "egest.filen-4.net",
    "egest.filen-5.net", "egest.filen-6.net",
]
AUDIO = {".mp3", ".m4a", ".m4p", ".m4r", ".m4v", ".mp4", ".3gp",
         ".3g2", ".mov", ".aac", ".wav", ".aiff", ".flac", ".ogg", ".opus"}

session = requests.Session()
session.headers.update({"User-Agent": "CloudLocal-Filen-Diagnostic/1.0"})


def pbkdf2(password: str, salt: str, rounds: int, length: int) -> bytes:
    kdf = PBKDF2HMAC(algorithm=hashes.SHA512(), length=length,
                     salt=salt.encode(), iterations=rounds)
    return kdf.derive(password.encode())


def hexstr(data: bytes) -> str:
    return data.hex()


def derive_login(password: str, salt: str) -> tuple[str, str]:
    derived = pbkdf2(password, salt, 200_000, 64)
    master = hexstr(derived[:32])
    login_half = hexstr(derived[32:])
    login_password = hashlib.sha512(login_half.encode()).hexdigest()
    return login_password, master


def transformed_key(key: str) -> bytes:
    return pbkdf2(key, key, 1, 32)


def decrypt_metadata(value: str, keys: list[str]) -> str:
    version = value[:3]
    if version == "002":
        nonce = value[3:15].encode()
        key_candidates = [transformed_key(k) for k in reversed(keys)]
        payload = base64.b64decode(value[15:])
    elif version == "003":
        nonce = bytes.fromhex(value[3:27])
        key_candidates = [bytes.fromhex(k) for k in reversed(keys)]
        payload = base64.b64decode(value[27:])
    else:
        raise ValueError(f"Unsupported metadata encryption version: {version}")
    if len(payload) < 16:
        raise ValueError("Encrypted metadata payload is shorter than its GCM tag")
    ciphertext, tag = payload[:-16], payload[-16:]
    for key in key_candidates:
        try:
            return AESGCM(key).decrypt(nonce, ciphertext + tag, None).decode("utf-8")
        except Exception:
            pass
    raise ValueError("Metadata decryption failed with all account master keys")


def api(path: str, token: str | None = None, body: dict | None = None) -> dict:
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    method = "POST" if body is not None else "GET"
    response = session.request(method, f"{API}/{path}", headers=headers,
                               json=body, timeout=30)
    try:
        payload = response.json()
    except Exception:
        payload = {"raw": response.text[:1000]}
    if not response.ok:
        raise RuntimeError(f"API {path}: HTTP {response.status_code}: {payload}")
    if payload.get("status") is False:
        raise RuntimeError(f"API {path}: {payload.get('message')} ({payload.get('code')})")
    return payload.get("data") or payload


def login(email: str, password: str, two_factor: str) -> tuple[str, list[str]]:
    info = api("auth/info", body={"email": email})
    if int(info.get("authVersion", 0)) != 2:
        raise RuntimeError(f"Account authVersion is {info.get('authVersion')}; this diagnostic currently mirrors CloudLocal's v2 implementation only.")
    login_password, master = derive_login(password, info["salt"])
    data = api("login", body={
        "email": email, "password": login_password,
        "twoFactorCode": two_factor or "XXXXXX", "authVersion": 2
    })
    token = data.get("apiKey")
    if not token:
        raise RuntimeError("Login response did not contain apiKey.")
    # Mirror CloudLocal: submit an encrypted master key, then decrypt the returned key list.
    nonce = b"".join(os.urandom(1) for _ in range(12))
    nonce_text = base64.urlsafe_b64encode(nonce).decode()[:12]
    # Filen v2 metadata nonce is 12 printable ASCII characters.
    nonce = nonce_text.encode()
    sealed = AESGCM(transformed_key(master)).encrypt(nonce, master.encode(), None)
    encrypted_master = "002" + nonce.decode() + base64.b64encode(sealed).decode()
    key_data = api("user/masterKeys", token, {"masterKeys": encrypted_master})
    encoded = key_data.get("keys") or data.get("masterKeys")
    if encoded:
        plain = decrypt_metadata(encoded, [master])
        keys = [x for x in plain.split("|") if x]
    else:
        keys = [master]
    print("Login successful. Master-key material retrieved.")
    return token, keys


def decode_item_name(encrypted: str, keys: list[str]) -> str:
    try:
        clear = decrypt_metadata(encrypted, keys)
        try:
            obj = json.loads(clear)
            return obj.get("name", clear) if isinstance(obj, dict) else clear
        except json.JSONDecodeError:
            return clear
    except Exception:
        return encrypted


def list_folder(uuid: str, token: str, keys: list[str]) -> tuple[list[dict], list[dict]]:
    data = api("dir/content", token, {"uuid": uuid})
    folders = []
    for raw in data.get("folders", []):
        if raw.get("uuid"):
            folders.append({"uuid": raw["uuid"], "name": decode_item_name(raw.get("name", ""), keys)})
    files = []
    for raw in data.get("uploads", []):
        try:
            meta = json.loads(decrypt_metadata(raw["metadata"], keys))
            item = dict(raw)
            item.update(meta)
            item["uuid"] = raw["uuid"]
            item["version"] = int(raw.get("version", 2))
            item["chunks"] = int(raw.get("chunks", 0))
            item["bucket"] = raw.get("bucket", "")
            item["region"] = raw.get("region", "")
            files.append(item)
        except Exception as exc:
            print(f"  [metadata warning] {raw.get('uuid', '?')}: {exc}")
    return folders, files


def download_file(item: dict, token: str, output: Path) -> None:
    version = int(item.get("version", 2))
    if version not in (2, 3):
        raise RuntimeError(f"CloudLocal's current chunk decryptor supports v2/v3 here; file reports version {version}.")
    file_key = item.get("key", "")
    if version == 2:
        key = file_key.encode()
    else:
        if not re.fullmatch(r"[0-9a-fA-F]{64}", file_key):
            raise RuntimeError("Version 3 file key is not 64 hex characters.")
        key = bytes.fromhex(file_key)
    if len(key) != 32:
        raise RuntimeError(f"Unexpected AES-GCM key length: {len(key)} bytes.")
    count = int(item.get("chunks", 0))
    if count <= 0:
        raise RuntimeError("File has no chunks.")
    output.parent.mkdir(parents=True, exist_ok=True)
    digest = hashlib.blake2b(digest_size=32)  # diagnostic only; not claimed to be Filen's BLAKE3 hash
    total = 0
    with output.open("wb") as target:
        for index in range(count):
            url_path = "/".join(quote(str(item[k]), safe="") for k in ("region", "bucket", "uuid"))
            url = f"https://{HOSTS[index % len(HOSTS)]}/{url_path}/{index}"
            last_error = None
            encrypted = None
            for host in HOSTS:
                url = f"https://{host}/{url_path}/{index}"
                try:
                    response = session.get(url, headers={"Authorization": "Bearer " + token},
                                           timeout=45)
                    if not response.ok:
                        body = response.text[:500]
                        last_error = f"{host}: HTTP {response.status_code}: {body}"
                        if response.status_code not in (408, 429) and response.status_code < 500:
                            continue
                        continue
                    encrypted = response.content
                    if len(encrypted) < 28:
                        last_error = f"{host}: HTTP 200 but chunk is only {len(encrypted)} bytes"
                        encrypted = None
                        continue
                    break
                except requests.RequestException as exc:
                    last_error = f"{host}: {type(exc).__name__}: {exc}"
            if encrypted is None:
                raise RuntimeError(f"Chunk {index + 1}/{count} failed on every host. Last error: {last_error}")
            try:
                clear = AESGCM(key).decrypt(encrypted[:12], encrypted[12:], None)
            except Exception as exc:
                raise RuntimeError(f"Chunk {index + 1}/{count} downloaded ({len(encrypted)} bytes) but AES-GCM decryption failed: {exc}") from exc
            target.write(clear)
            digest.update(clear)
            total += len(clear)
            print(f"\rDownloaded/decrypted chunk {index + 1}/{count} ({total:,} bytes)", end="", flush=True)
    print()
    expected = item.get("size")
    if expected is not None and int(expected) != total:
        raise RuntimeError(f"File size mismatch: metadata says {expected}, downloaded {total}. Output retained for inspection: {output}")
    print(f"Saved: {output}")
    print(f"Bytes: {total:,}")
    print(f"Diagnostic BLAKE2b-256: {digest.hexdigest()}")


def browse(uuid: str, token: str, keys: list[str], output_dir: Path) -> None:
    while True:
        folders, files = list_folder(uuid, token, keys)
        entries = [("folder", x) for x in folders] + [
            ("file", x) for x in files
            if Path(x.get("name", "")).suffix.lower() in AUDIO
            or str(x.get("mime", "")).lower().startswith("audio/")
        ]
        print("\nFolder contents:")
        for i, (kind, item) in enumerate(entries, 1):
            suffix = "/" if kind == "folder" else f"  [{item.get('size', '?')} bytes, v{item.get('version')}, {item.get('chunks')} chunks]"
            print(f"  {i}. {item.get('name', 'unnamed')}{suffix}")
        print("  0. Go back / exit")
        choice = input("Select an item to inspect/download: ").strip()
        if choice == "0":
            return
        if not choice.isdigit() or not (1 <= int(choice) <= len(entries)):
            print("Invalid selection.")
            continue
        kind, item = entries[int(choice) - 1]
        if kind == "folder":
            browse(item["uuid"], token, keys, output_dir)
            continue
        safe_name = Path(item.get("name") or f"{item['uuid']}.audio").name
        try:
            download_file(item, token, output_dir / safe_name)
        except Exception as exc:
            print(f"\nDOWNLOAD TEST FAILED: {exc}")


def main() -> int:
    print("CloudLocal Filen Diagnostic — credentials are used only for this run.\n")
    email = input("Filen email: ").strip()
    password = getpass.getpass("Filen password: ")
    two_factor = input("2FA code (press Enter if not enabled): ").strip()
    try:
        token, keys = login(email, password, two_factor)
        root = api("user/baseFolder", token)
        root_uuid = root.get("uuid")
        if not root_uuid:
            raise RuntimeError("Filen did not return a base-folder UUID.")
        out = Path("Filen-Test-Downloads").resolve()
        print(f"Download output folder: {out}")
        browse(root_uuid, token, keys, out)
        print("\nDiagnostic session finished.")
        return 0
    except KeyboardInterrupt:
        print("\nCancelled.")
        return 130
    except Exception as exc:
        print(f"\nDIAGNOSTIC FAILED: {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
