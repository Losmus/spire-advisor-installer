#!/usr/bin/env python3
"""Generate an RSA-2048 keypair for signing checksums.json.

Outputs:
  1. Private key PEM (add to GitHub Actions Secret: CHECKSUMS_SIGNING_KEY)
  2. Public key PEM (embed in install.sh)
  3. Public key XML (embed in install.ps1)
"""
import base64
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def find_openssl() -> str:
    found = shutil.which("openssl")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\Git\usr\bin\openssl.exe",
        r"C:\Program Files\Git\mingw64\bin\openssl.exe",
        r"C:\Program Files (x86)\Git\usr\bin\openssl.exe",
    ):
        if Path(candidate).is_file():
            return candidate
    raise SystemExit("Error: 'openssl' not found on PATH or in standard Git for Windows locations.")


def _read_der_len(buf: bytes, idx: int) -> tuple[int, int]:
    first = buf[idx]
    idx += 1
    if first < 0x80:
        return first, idx
    nbytes = first & 0x7F
    val = int.from_bytes(buf[idx : idx + nbytes], "big")
    return val, idx + nbytes


def _read_der_tlv(buf: bytes, idx: int, expected_tag: int) -> tuple[bytes, int]:
    if buf[idx] != expected_tag:
        raise ValueError(f"Expected DER tag 0x{expected_tag:02x}, got 0x{buf[idx]:02x}")
    length, idx = _read_der_len(buf, idx + 1)
    return buf[idx : idx + length], idx + length


def spki_pem_to_rsa_xml(pem_text: str) -> str:
    b64 = "".join(
        line.strip()
        for line in pem_text.splitlines()
        if line.strip() and not line.strip().startswith("-----")
    )
    spki = base64.b64decode(b64)
    seq, _ = _read_der_tlv(spki, 0, 0x30)
    _, pos = _read_der_tlv(seq, 0, 0x30)  # AlgorithmIdentifier
    bit_str, _ = _read_der_tlv(seq, pos, 0x03)
    if bit_str[0] != 0:
        raise ValueError("Unexpected BIT STRING unused bits")
    rsa_pub, _ = _read_der_tlv(bit_str[1:], 0, 0x30)
    mod_bytes, pos2 = _read_der_tlv(rsa_pub, 0, 0x02)
    exp_bytes, _ = _read_der_tlv(rsa_pub, pos2, 0x02)
    mod_bytes = mod_bytes.lstrip(b"\x00")
    exp_bytes = exp_bytes.lstrip(b"\x00")
    mod_b64 = base64.b64encode(mod_bytes).decode("ascii")
    exp_b64 = base64.b64encode(exp_bytes).decode("ascii")
    return f"<RSAKeyValue><Modulus>{mod_b64}</Modulus><Exponent>{exp_b64}</Exponent></RSAKeyValue>"


def main() -> None:
    openssl_bin = find_openssl()
    with tempfile.TemporaryDirectory() as tmp:
        priv = Path(tmp) / "private.pem"
        pub = Path(tmp) / "public.pem"
        subprocess.run([openssl_bin, "genrsa", "-out", str(priv), "2048"], check=True)
        subprocess.run([openssl_bin, "rsa", "-in", str(priv), "-pubout", "-out", str(pub)], check=True)

        priv_pem = priv.read_text(encoding="utf-8")
        pub_pem = pub.read_text(encoding="utf-8")
        pub_xml = spki_pem_to_rsa_xml(pub_pem)

        print("=== 1. GitHub Secret: CHECKSUMS_SIGNING_KEY (KEEP PRIVATE!) ===")
        print(priv_pem)
        print("=== 2. Embed in install.sh (CHECKSUMS_PUBLIC_KEY_PEM) ===")
        print(pub_pem)
        print("=== 3. Embed in install.ps1 ($CHECKSUMS_PUBLIC_KEY_XML) ===")
        print(pub_xml)


if __name__ == "__main__":
    main()
