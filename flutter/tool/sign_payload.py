#!/usr/bin/env python3
"""Publisher tool for Gaamtachi signed files (clinical settings, clinic list).

Needs:  pip install cryptography

  Make a key pair (do this once, on a trusted machine; keep the private file offline):
      python3 tool/sign_payload.py --generate-key --key-file signing.key

  Sign a file:
      python3 tool/sign_payload.py --key-file signing.key --key-id k1 \
          --type clinical-config --version 2 --input config.json \
          [--expires-in-days 365] [--effective-from 2026-12-01T00:00:00Z] \
          [--issued-at 2026-10-25T00:00:00Z] --output clinical-config.signed.json

  Check a signed file against a public key (independent of the app):
      python3 tool/sign_payload.py --verify clinical-config.signed.json --public-key <64 hex chars> --key-id k1

Types the app accepts: "clinical-config", "clinic-directory".
The signed bytes are the domain prefix + the exact payload bytes, so the output
does not depend on how any JSON is formatted. Keep the domain in step with
lib/security/signed_envelope.dart.
"""
import argparse
import base64
import json
import sys
from datetime import datetime, timedelta, timezone

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

DOMAIN = b"gaamtachi-signed-v1\n"
TYPES = ("clinical-config", "clinic-directory")


def iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_time(text: str) -> datetime:
    dt = datetime.fromisoformat(text.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        raise SystemExit(f"time needs a zone, e.g. 2026-12-01T00:00:00Z: {text}")
    return dt


def dart_bytes(raw: bytes) -> str:
    return "[" + ", ".join(str(b) for b in raw) + "]"


def public_raw(key: Ed25519PrivateKey) -> bytes:
    return key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def generate(path: str) -> None:
    key = Ed25519PrivateKey.generate()
    seed = key.private_bytes(serialization.Encoding.Raw, serialization.PrivateFormat.Raw, serialization.NoEncryption())
    with open(path, "x") as f:  # refuses to overwrite an existing key
        f.write(seed.hex() + "\n")
    pub = public_raw(key)
    print(f"Private key written to {path}. Keep it offline and back it up; it cannot be recovered.")
    print(f"Public key (hex): {pub.hex()}")
    print("Paste into lib/security/trusted_keys.dart:")
    print(f"  TrustedKey('k1', {dart_bytes(pub)}),")


def load_key(path: str) -> Ed25519PrivateKey:
    with open(path) as f:
        return Ed25519PrivateKey.from_private_bytes(bytes.fromhex(f.read().strip()))


def sign(args) -> dict:
    if args.type not in TYPES:
        raise SystemExit(f"--type must be one of {TYPES}")
    if args.version < 1:
        raise SystemExit("--version must be 1 or higher, and higher than the last one you published")
    with open(args.input, encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        raise SystemExit("the input file must be a JSON object")
    if args.type == "clinic-directory" and data.get("version") != args.version:
        raise SystemExit("for clinic-directory the file's own \"version\" must equal --version")
    issued = parse_time(args.issued_at) if args.issued_at else datetime.now(timezone.utc)
    body = {"type": args.type, "version": args.version, "issuedAt": iso(issued)}
    if args.effective_from:
        body["effectiveFrom"] = iso(parse_time(args.effective_from))
    if args.expires_in_days:
        body["expiresAt"] = iso(issued + timedelta(days=args.expires_in_days))
    body["data"] = data
    payload = json.dumps(body, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    key = load_key(args.key_file)
    sig = key.sign(DOMAIN + payload)
    return {
        "keyId": args.key_id,
        "payload": base64.b64encode(payload).decode(),
        "signature": base64.b64encode(sig).decode(),
    }


def verify(path: str, public_hex: str, key_id: str, expected_type: str | None) -> None:
    with open(path, encoding="utf-8") as f:
        env = json.load(f)
    if env.get("keyId") != key_id:
        raise SystemExit("key id does not match")
    payload = base64.b64decode(env["payload"], validate=True)
    sig = base64.b64decode(env["signature"], validate=True)
    if len(sig) != 64:
        raise SystemExit("bad signature length")
    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(public_hex)).verify(sig, DOMAIN + payload)
    except InvalidSignature:
        raise SystemExit("SIGNATURE DOES NOT MATCH")
    body = json.loads(payload)
    if expected_type and body.get("type") != expected_type:
        raise SystemExit(f"wrong type: {body.get('type')}")
    print(f"OK  type={body['type']} version={body['version']} issuedAt={body['issuedAt']}"
          f" effectiveFrom={body.get('effectiveFrom')} expiresAt={body.get('expiresAt')}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--generate-key", action="store_true")
    ap.add_argument("--key-file")
    ap.add_argument("--key-id", default="k1")
    ap.add_argument("--type")
    ap.add_argument("--version", type=int)
    ap.add_argument("--input")
    ap.add_argument("--output")
    ap.add_argument("--issued-at")
    ap.add_argument("--effective-from")
    ap.add_argument("--expires-in-days", type=int)
    ap.add_argument("--verify")
    ap.add_argument("--public-key")
    a = ap.parse_args()

    if a.generate_key:
        if not a.key_file:
            sys.exit("--key-file is required")
        return generate(a.key_file)
    if a.verify:
        if not a.public_key:
            sys.exit("--public-key is required")
        return verify(a.verify, a.public_key, a.key_id, a.type)
    for need in ("key_file", "type", "version", "input"):
        if getattr(a, need) in (None, ""):
            sys.exit(f"--{need.replace('_', '-')} is required")
    out = json.dumps(sign(a), indent=2)
    if a.output:
        with open(a.output, "w", encoding="utf-8") as f:
            f.write(out + "\n")
        print(f"Wrote {a.output}")
    else:
        print(out)


if __name__ == "__main__":
    main()
