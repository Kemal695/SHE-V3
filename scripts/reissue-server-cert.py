#!/usr/bin/env python3
"""Re-sign ONLY the EMQX server certificate so it covers the host's current IPs.

Why this exists
---------------
mbedtls on the device validates the broker's certificate against the SAN list
(CN alone is not enough, and `skip_cert_common_name_check` is NOT set in
she_mqtt.c). Every time the dev machine's DHCP lease changes, the broker's cert
no longer matches the address in the device's NVS, and every device fails the
handshake with BAD_CERT / CN mismatch while the broker looks perfectly healthy.

The symptom is indistinguishable from "broker is down": devices go offline, the
app shows nothing, and provisioning appears to fail. It has cost hours, seven
times, because the SAN list was maintained by hand in bootstrap-ca.sh.

What this does NOT do
---------------------
It does not touch the CA, the intermediate, or any device certificate. It signs
a fresh server cert with the existing intermediate, so nothing needs
re-provisioning. That is the whole point: re-running bootstrap-ca.sh would
regenerate the CA and invalidate every device cert in the field.

Usage
-----
    python scripts/reissue-server-cert.py            # detect, sign, restart
    python scripts/reissue-server-cert.py --dry-run  # show the SAN list only
    python scripts/reissue-server-cert.py --add 192.168.1.42

Exit codes: 0 success, 1 failure (nothing is restarted on failure).
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

CA_CONTAINER = "she-step-ca"
EMQX_CONTAINERS = ("she-emqx-1", "she-emqx-2", "she-emqx-3")
CERT_DIR = "/ca-certs-output"
LIVE_DIR = "/etc/emqx/certs"
# The step-ca container's cert directory (override with STEP_CERTS_DIR when
# the CA host mounts it elsewhere).
STEP_CERTS_DIR = os.environ.get("STEP_CERTS_DIR", "/home/step/certs")
INTERMEDIATE = f"{STEP_CERTS_DIR}/intermediate_ca.crt"
INTERMEDIATE_KEY = f"{STEP_CERTS_DIR}/intermediate_ca_key.pem"
CA_PASSWORD_FILE = "/provisioner-password.txt"

# Names the cert must always carry: internal DNS names, localhost, and the
# wildcard the docs reference.
FIXED_SANS = (
    "emqx-1", "emqx-2", "emqx-3", "localhost", "she.et", "*.she.et",
)

IPV4_RE = re.compile(r"\b(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\b")


def run(cmd: list[str], *, check: bool = True) -> str:
    p = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8",
                       errors="replace")
    if check and p.returncode != 0:
        raise RuntimeError(f"command failed ({p.returncode}): {' '.join(cmd)}\n"
                           f"{(p.stderr or p.stdout or '').strip()[:400]}")
    return (p.stdout or "") + (p.stderr or "")


def host_ipv4s() -> list[str]:
    """LAN addresses of this machine, excluding loopback and virtual adapters.

    Parsed line-wise from `ipconfig` and only from lines that name an IPv4
    *address*. A naive "every dotted quad in the output" scan also picks up
    subnet masks (255.255.240.0) and the default gateway, and signing a
    certificate for a netmask is meaningless.

    172.16/12 is excluded because Docker and WSL live there (172.17.0.1,
    172.27.x.x) and a SAN for a container bridge address is useless to a device
    on the LAN. 169.254/16 is link-local autoconfiguration.
    """
    out = run(["ipconfig"], check=False)
    found: list[str] = []
    for line in out.splitlines():
        # "IPv4 Address. . . . . . . . . . . : 192.168.1.110" (and the localised
        # "IPv4 地址 . . . . . . . . . . . . : ..." form) — both contain "IPv4".
        if "IPv4" not in line:
            continue
        low = line.lower()
        if "subnet" in low or "gateway" in low or "掩码" in line or "网关" in line:
            continue
        m = IPV4_RE.search(line)
        if not m:
            continue
        ip = m.group(1)
        if ip.startswith(("127.", "169.254.", "255.")):
            continue
        second = int(ip.split(".")[1])
        if ip.startswith("172.") and 16 <= second <= 31:
            continue
        if ip not in found:
            found.append(ip)
    return found


def existing_ips() -> list[str]:
    """IPs already present in the live cert, so a re-sign never drops one.

    Dropping an address would silently break any device still provisioned with
    it, which is exactly the failure this script exists to prevent.
    """
    out = run(["docker", "exec", EMQX_CONTAINERS[0], "openssl", "x509",
               "-in", f"{LIVE_DIR}/server.crt", "-noout", "-ext",
               "subjectAltName"], check=False)
    ips = [m.group(1) for m in (IPV4_RE.search(x) for x in
                                re.findall(r"IP Address:[0-9.]+", out)) if m]
    # Re-extract cleanly: the line is "IP Address:1.2.3.4, IP Address:5.6.7.8".
    ips = re.findall(r"IP Address:([0-9.]+)", out)
    return [ip for ip in ips if ip != "127.0.0.1"]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--add", action="append", default=[],
                    help="extra SAN to include (repeatable)")
    args = ap.parse_args()

    detected = host_ipv4s()
    kept = existing_ips()
    if not detected:
        print("ERROR: could not detect any LAN IPv4 address on this host.")
        return 1

    ips: list[str] = []
    for ip in ["127.0.0.1", *kept, *detected, *args.add]:
        if ip not in ips:
            ips.append(ip)

    sans = [*FIXED_SANS, *ips]
    print("current host IP(s):", ", ".join(detected) or "(none)")
    print("carried over     :", ", ".join(kept) or "(none)")
    print("SANs to sign     :", ", ".join(sans))

    if args.dry_run:
        print("\n--dry-run: nothing changed.")
        return 0

    # Back up first: a bad cert means the broker serves a handshake nothing
    # trusts, and the old one is the only fast way back.
    run(["docker", "exec", CA_CONTAINER, "sh", "-c",
         f"cp {CERT_DIR}/server.crt {CERT_DIR}/server.crt.bak && "
         f"cp {CERT_DIR}/server.key {CERT_DIR}/server.key.bak"])
    print("\nbacked up server.crt / server.key")

    cmd = ["docker", "exec", CA_CONTAINER, "step", "certificate", "create",
           "emqx.she.internal",
           f"{CERT_DIR}/server.crt", f"{CERT_DIR}/server.key",
           "--profile", "leaf", "--kty", "RSA", "--size", "2048",
           "--not-after", "8760h",
           "--ca", INTERMEDIATE, "--ca-key", INTERMEDIATE_KEY,
           "--ca-password-file", CA_PASSWORD_FILE,
           # No --password-file: an encrypted key with an empty passphrase is
           # what broke every handshake at ServerHello once before.
           "--no-password", "--insecure", "--force"]
    for san in sans:
        cmd += ["--san", san]

    run(cmd)
    print("signed new server cert")

    # EMQX reads the cert when the listener starts, so a restart is required.
    # `restart` is enough — no need to recreate the containers.
    for c in EMQX_CONTAINERS:
        run(["docker", "restart", c])
    print("restarted:", ", ".join(EMQX_CONTAINERS))

    out = run(["docker", "exec", EMQX_CONTAINERS[0], "openssl", "x509",
               "-in", f"{LIVE_DIR}/server.crt", "-noout", "-ext",
               "subjectAltName"], check=False)
    print("\nlive cert SANs now:")
    print("  " + " ".join(out.split()))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001 - CLI: report, do not traceback
        print(f"FAILED: {exc}")
        sys.exit(1)
