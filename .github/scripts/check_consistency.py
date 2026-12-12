#!/usr/bin/env python3
"""Verify shared constants, RSA public key, and CLI flags match between install.ps1 and install.sh."""
from __future__ import annotations

import base64
import re
import sys
from pathlib import Path


def _read_asn1_tlv(buf: bytes, offset: int) -> tuple[int, bytes, int]:
    tag = buf[offset]
    offset += 1
    length = buf[offset]
    offset += 1
    if length & 0x80:
        num_bytes = length & 0x7F
        length = int.from_bytes(buf[offset : offset + num_bytes], "big")
        offset += num_bytes
    value = buf[offset : offset + length]
    return tag, value, offset + length


def _rsa_modulus_exponent_from_pem(pem: str) -> tuple[bytes, bytes]:
    b64 = "".join(line.strip() for line in pem.splitlines() if line and not line.startswith("-----"))
    spki = base64.b64decode(b64)
    tag, spki_body, _ = _read_asn1_tlv(spki, 0)
    if tag != 0x30:
        raise ValueError("Expected SPKI SEQUENCE")
    _, _, pos = _read_asn1_tlv(spki_body, 0)  # AlgorithmIdentifier
    tag, bit_string, _ = _read_asn1_tlv(spki_body, pos)
    if tag != 0x03 or not bit_string or bit_string[0] != 0:
        raise ValueError("Expected BIT STRING containing RSAPublicKey")
    tag, rsa_body, _ = _read_asn1_tlv(bit_string[1:], 0)
    if tag != 0x30:
        raise ValueError("Expected RSAPublicKey SEQUENCE")
    tag, modulus, pos = _read_asn1_tlv(rsa_body, 0)
    if tag != 0x02:
        raise ValueError("Expected INTEGER modulus")
    tag, exponent, _ = _read_asn1_tlv(rsa_body, pos)
    if tag != 0x02:
        raise ValueError("Expected INTEGER exponent")
    return modulus.lstrip(b"\x00"), exponent.lstrip(b"\x00")


def _rsa_modulus_exponent_from_xml(xml: str) -> tuple[bytes, bytes]:
    m = re.search(r"<Modulus>([^<]+)</Modulus>", xml)
    e = re.search(r"<Exponent>([^<]+)</Exponent>", xml)
    if not m or not e:
        raise ValueError("Missing <Modulus> or <Exponent> in XML public key")
    return base64.b64decode(m.group(1)).lstrip(b"\x00"), base64.b64decode(e.group(1)).lstrip(b"\x00")


def _extract_single(pattern: str, text: str, label: str) -> str:
    m = re.search(pattern, text, flags=re.MULTILINE | re.DOTALL)
    if not m:
        raise ValueError(f"Could not find {label}")
    return m.group(1)


def main() -> int:
    repo_root = Path(__file__).resolve().parents[2]
    ps1 = (repo_root / "install.ps1").read_text(encoding="utf-8")
    sh = (repo_root / "install.sh").read_text(encoding="utf-8")

    errors: list[str] = []

    # 1. BUILTIN_MIRRORS (order matters)
    ps1_mirrors_block = _extract_single(r"\$BUILTIN_MIRRORS\s*=\s*@\(([^)]*)\)", ps1, "ps1 $BUILTIN_MIRRORS")
    ps1_mirrors = re.findall(r'"([^"]+)"', ps1_mirrors_block)
    sh_mirrors_block = _extract_single(r'^BUILTIN_MIRRORS="([^"]+)"', sh, "sh BUILTIN_MIRRORS")
    sh_mirrors = sh_mirrors_block.split()
    if ps1_mirrors != sh_mirrors:
        errors.append(f"BUILTIN_MIRRORS mismatch:\n  ps1: {ps1_mirrors}\n  sh:  {sh_mirrors}")

    # 2. HF_WEIGHTS_MIRRORS (compare unique URL set)
    ps1_hf_urls = set(re.findall(r"https://(?:hf-mirror\.com|huggingface\.co)/[^\s\"']+", ps1))
    sh_hf_urls = set(re.findall(r"https://(?:hf-mirror\.com|huggingface\.co)/[^\s\"']+", sh))
    if not ps1_hf_urls or ps1_hf_urls != sh_hf_urls:
        errors.append(f"HF_WEIGHTS_MIRRORS mismatch:\n  ps1: {sorted(ps1_hf_urls)}\n  sh:  {sorted(sh_hf_urls)}")

    # 3. Shared scalar constants
    for name in ("CHECKSUMS_RAW_URL", "CHECKSUMS_SIG_RAW_URL", "MIN_MANIFEST_GENERATED_AT"):
        ps1_val = _extract_single(rf'\${name}\s*=\s*"([^"]+)"', ps1, f"ps1 ${name}")
        sh_val = _extract_single(rf'^{name}="([^"]+)"', sh, f"sh {name}")
        if ps1_val != sh_val:
            errors.append(f"{name} mismatch:\n  ps1: {ps1_val}\n  sh:  {sh_val}")

    # 4. RSA-2048 public key (compare decoded modulus & exponent)
    ps1_xml = _extract_single(r'\$CHECKSUMS_PUBLIC_KEY_XML\s*=\s*"([^"]+)"', ps1, "ps1 $CHECKSUMS_PUBLIC_KEY_XML")
    sh_pem = _extract_single(r'^CHECKSUMS_PUBLIC_KEY_PEM="(-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----)"', sh, "sh CHECKSUMS_PUBLIC_KEY_PEM")
    if _rsa_modulus_exponent_from_xml(ps1_xml) != _rsa_modulus_exponent_from_pem(sh_pem):
        errors.append("RSA public key mismatch between install.ps1 XML and install.sh PEM")

    # 5. CLI option names (excluding sh-only -h/--help)
    ps1_param_block = _extract_single(r"\bparam\((.*?)\n\)", ps1, "ps1 param()")
    ps1_flags = set(re.findall(r"\$([a-z][a-z0-9]*)\b", ps1_param_block))
    sh_case_block = _extract_single(r'while \[ \$# -gt 0 \]; do(.*?)done', sh, "sh arg parser loop")
    sh_flags = set(re.findall(r"--([a-z][a-z0-9-]*)\)", sh_case_block)) - {"help"}
    if ps1_flags != sh_flags:
        errors.append(
            "CLI flag names mismatch:\n"
            f"  only in ps1: {sorted(ps1_flags - sh_flags)}\n"
            f"  only in sh:  {sorted(sh_flags - ps1_flags)}"
        )

    if errors:
        print("Cross-script consistency check FAILED:", file=sys.stderr)
        for err in errors:
            print(f"- {err}", file=sys.stderr)
        return 1

    print("Cross-script consistency check passed (mirrors, HF URLs, manifest constants, RSA key, CLI flags).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
