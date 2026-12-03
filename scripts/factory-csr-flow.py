#!/usr/bin/env python3
"""
FW-01 factory workstation half of the on-chip keygen flow (ADR-014, D4).

The legacy flow (issue-device-cert.py + build-device-nvs.py) generated the
device's ECDSA P-256 keypair ON THIS MACHINE and flashed it into the fctry
NVS partition — so the private key sat on every factory workstation disk.
The canonical flow (V3-FACTORY-OPS §3, CANONICAL-DECISIONS P0-1) keeps the
key on the device: the ESP32 generates it on-chip, emits a CSR over the
USB-serial console, step-ca signs, and only the signed cert comes back.
This script drives that console flow end-to-end:

  1. open the device console (UART0 behind the CH340/FT232 bridge)
  2. SHE-KEYGEN HELLO     -> fw version, MAC, slot state; MAC is cross-checked
                            against --expect-mac (the PCB barcode scan) BEFORE
                            anything is signed — a mismatched CN would issue a
                            cert that can never authenticate
  3. SHE-KEYGEN KEYGEN    -> device generates + persists the P-256 key on-chip
  4. SHE-KEYGEN CSR       -> device emits the PKCS#10 CSR (CN = normalized MAC)
  5. CSR CN is verified locally, then POSTed to the backend's
     /internal/ca/sign-and-register (same endpoint issue-device-cert.py uses;
     the backend forwards to step-ca and records device_certs)
  6. the returned cert is written back over the console
     (SHE-KEYGEN CERT BEGIN + PEM) — the device refuses it unless its public
     key matches the stored private key
  7. SHE-KEYGEN STATUS    -> must report state=COMPLETE

NO PRIVATE KEY IS EVER READ, STORED, OR TRANSMITTED by this script. The only
files written are the CSR and the cert (both public) under --out, for the
batch manifest. The legacy workstation flow still works for re-provisioning
boards already flashed that way — see issue-device-cert.py (documented as
LEGACY).

Usage:
  factory-csr-flow.py --port COM3 [--baud 115200]
                      [--expect-mac 10:06:1C:AE:53:28]
                      [--api http://host:8080] [--tenant UUID] [--ca UUID]
                      [--out scripts/device-certs] [--reset]

Requires: pyserial (any IDF python env has it), cryptography (to check the
CSR CN before signing — same dependency as issue-device-cert.py).
"""
import argparse
import json
import pathlib
import re
import socket
import sys
import time
import urllib.request

import serial

PREFIX = "SHE-KEYGEN"
HELLO_TIMEOUT_S = 20.0     # boot + BLE stack bring-up can take a few seconds
CMD_TIMEOUT_S = 60.0       # on-chip P-256 keygen + CSR is ~1s; huge margin
CERT_STEP_TIMEOUT_S = 30.0


def detect_lan_ip():
    """Primary LAN IPv4, or None. Same rationale as issue-device-cert.py:
    never bake a one-bench IP into a factory tool."""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.connect(("8.8.8.8", 80))   # no packets sent; picks the route
            return s.getsockname()[0]
        finally:
            s.close()
    except OSError:
        return None


def normalize_mac(mac: str) -> str:
    """Firmware format: lowercase, no separators. 10:06:1C:AE:53:28 -> 10061cae5328
    (identical rule to the firmware's fk_normalize_mac + issue-device-cert.py)."""
    clean = re.sub(r"[^0-9a-fA-F]", "", mac)
    if len(clean) != 12:
        raise SystemExit(f"MAC must be 12 hex digits, got {len(clean)} from {mac!r}")
    return clean.lower()


class Console:
    """Line-oriented wrapper over the SHE-KEYGEN console protocol."""

    def __init__(self, port: str, baud: int):
        # dsrdtr/rtscts MUST stay off: asserting them can hold the CH340's
        # reset line (see scripts/_boot_capture.py + FIRMWARE-BUILD-FLASH §4).
        self.ser = serial.Serial(port, baud, timeout=0.5,
                                 dsrdtr=False, rtscts=False)
        self.ser.reset_input_buffer()

    def close(self):
        self.ser.close()

    def lines(self, duration_s: float):
        """Yield decoded lines for up to duration_s (ignores boot-log noise)."""
        deadline = time.time() + duration_s
        buf = b""
        while time.time() < deadline:
            chunk = self.ser.read(256)
            if chunk:
                buf += chunk
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    yield raw.decode("utf-8", "replace").rstrip("\r")
        if buf:
            yield buf.decode("utf-8", "replace").rstrip("\r")

    def read_until(self, starts, timeout_s: float):
        """First line starting with any prefix in `starts` (tuple of str)."""
        for line in self.lines(timeout_s):
            for p in starts:
                if line.startswith(p):
                    return line
        return None

    def send(self, line: str):
        self.ser.write((line + "\n").encode())


def hard_reset(con: Console):
    """DTR/RTS pulse into RUN mode (classic CH340 polarity — see
    scripts/_boot_capture.py; some clone boards wire it the other way, in
    which case press EN by hand and skip --reset)."""
    con.ser.setDTR(False)   # IO0 = HIGH (normal boot, not download)
    con.ser.setRTS(True)    # EN  = LOW  (assert reset)
    time.sleep(0.25)
    con.ser.setRTS(False)   # EN  = HIGH (release -> boot)
    time.sleep(0.1)


def main() -> int:
    here = pathlib.Path(__file__).parent
    ap = argparse.ArgumentParser(
        description="FW-01 on-chip keygen flow: CSR from device -> step-ca -> cert to device")
    ap.add_argument("--port", required=True, help="device console, e.g. COM3 or /dev/ttyUSB0")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--api", default=None,
                    help="backend base URL (default $SHE_API_BASE or http://<LAN-IP>:8080)")
    ap.add_argument("--tenant", default="00000000-0000-0000-0000-000000000001")
    ap.add_argument("--ca", default="00000000-0000-0000-0000-000000000001")
    ap.add_argument("--expect-mac", default=None,
                    help="MAC scanned from the PCB barcode — cross-checked against the "
                         "device before signing (V3-FACTORY-OPS: MACs are scanned, not typed)")
    ap.add_argument("--out", default=str(here / "device-certs"),
                    help="where to store the CSR + cert copies (both public)")
    ap.add_argument("--reset", action="store_true",
                    help="pulse DTR/RTS to reboot the board first (classic CH340 polarity)")
    args = ap.parse_args()

    api = args.api or f"http://{detect_lan_ip() or '127.0.0.1'}:8080"

    con = Console(args.port, args.baud)
    try:
        if args.reset:
            print(f"resetting board on {args.port} ...")
            hard_reset(con)

        # ---- 1. HELLO: identity + slot state --------------------------------
        hello = None
        print("waiting for SHE-KEYGEN HELLO (board must run FW-01 firmware) ...")
        for attempt in range(3):
            con.send(f"{PREFIX} HELLO")
            hello = con.read_until((f"{PREFIX} HELLO",), HELLO_TIMEOUT_S)
            if hello:
                break
        if not hello:
            print(f"ERROR: no {PREFIX} HELLO on {args.port} — is this an FW-01 build, "
                  f"and is the board booted into its factory state?", file=sys.stderr)
            return 1
        print(f"  {hello}")

        m = re.search(r"mac=([0-9a-f]{12})", hello)
        if not m:
            print("ERROR: HELLO carried no usable mac= — device has no MAC source "
                  "(neither fctry device_mac nor eFuse).", file=sys.stderr)
            return 1
        cn = m.group(1)

        if args.expect_mac:
            expect_cn = normalize_mac(args.expect_mac)
            if cn != expect_cn:
                print(f"ERROR: device reports mac={cn} but the PCB barcode scanned "
                      f"{expect_cn} — refusing to sign (wrong-unit cert).", file=sys.stderr)
                return 1
            print(f"  mac matches the PCB barcode scan: {cn}")

        state = re.search(r"state=(EMPTY|KEYED|COMPLETE)", hello)
        state = state.group(1) if state else "?"

        # ---- 2. KEYGEN (no-op if the device already has a key) --------------
        if state == "COMPLETE":
            print("device slot already COMPLETE — nothing to do "
                  "(re-provision via the reflash recovery flow).")
            return 0

        con.send(f"{PREFIX} KEYGEN")
        reply = con.read_until((f"{PREFIX} KEYGEN",), CMD_TIMEOUT_S)
        print(f"  {reply}")
        keygen_ok = reply and (
            reply.startswith(f"{PREFIX} KEYGEN OK") or "ALREADY" in reply)
        if not keygen_ok:
            print("ERROR: on-chip keygen failed on the device.", file=sys.stderr)
            return 1

        # ---- 3. CSR ----------------------------------------------------------
        con.send(f"{PREFIX} CSR")
        begin = con.read_until((f"{PREFIX} CSR BEGIN",), CMD_TIMEOUT_S)
        if not begin:
            print("ERROR: device did not start the CSR.", file=sys.stderr)
            return 1
        pem_lines = []
        for line in con.lines(CMD_TIMEOUT_S):
            if line.startswith(f"{PREFIX} CSR END"):
                break
            if line.startswith("-----"):
                pem_lines.append(line)
            elif line:                       # tolerate nothing else mid-PEM
                print(f"ERROR: junk inside CSR stream: {line!r}", file=sys.stderr)
                return 1
        csr_pem = "\n".join(pem_lines) + "\n"
        if "BEGIN CERTIFICATE REQUEST" not in csr_pem or len(pem_lines) < 3:
            print("ERROR: CSR PEM incomplete.", file=sys.stderr)
            return 1
        print(f"  CSR received ({len(pem_lines)} PEM lines)")

        # ---- 4. verify the CSR CN before asking the CA to sign --------------
        # Defense against a mismatched fctry image: EMQX auth requires
        # clientid == cn, and the client_id is derived from the same MAC — a
        # CSR with any other CN would burn a device_certs row for a cert that
        # can never authenticate.
        from cryptography import x509
        from cryptography.x509.oid import NameOID
        csr = x509.load_pem_x509_csr(csr_pem.encode())
        csr_cns = csr.subject.get_attributes_for_oid(NameOID.COMMON_NAME)
        if not csr_cns or csr_cns[0].value != cn:
            got = csr_cns[0].value if csr_cns else "<none>"
            print(f"ERROR: CSR CN is {got!r}, expected {cn!r} — device identity and "
                  f"CSR subject disagree. Do not sign.", file=sys.stderr)
            return 1
        print(f"  CSR CN verified: {cn}")

        # ---- 5. sign + register (same endpoint as issue-device-cert.py) -----
        body = json.dumps({
            "csr_pem": csr_pem, "cn": cn,
            "tenant_id": args.tenant, "ca_id": args.ca,
        }).encode()
        req = urllib.request.Request(
            f"{api}/internal/ca/sign-and-register",
            data=body, headers={"Content-Type": "application/json"}, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                resp = json.loads(r.read())
        except urllib.error.HTTPError as e:
            print("HTTP error:", e.status, e.read().decode()[:800], file=sys.stderr)
            return 1
        except Exception as e:
            print("request failed:", e, file=sys.stderr)
            return 1
        data = resp.get("data", {})
        cert_pem = data.get("cert_pem")
        if not cert_pem:
            print("no cert_pem in response:", json.dumps(resp)[:800], file=sys.stderr)
            return 1
        print(f"  signed by step-ca: serial={data.get('serial')} "
              f"expires={data.get('expires_at')}")

        # step-ca returns CRLF line endings. The device console trims CR, but
        # normalize here too — CRLF inside the stored NVS PEM is exactly the
        # -0x6C00 mTLS breakage issue-device-cert.py documents.
        cert_pem = cert_pem.replace("\r\n", "\n").replace("\r", "\n").strip() + "\n"

        # ---- 6. return the cert to the device --------------------------------
        con.send(f"{PREFIX} CERT BEGIN")
        ready = con.read_until((f"{PREFIX} CERT READY", f"{PREFIX} CERT ERR"),
                               CERT_STEP_TIMEOUT_S)
        if not ready or "ERR" in ready:
            print(f"ERROR: device refused the CERT receive: {ready}", file=sys.stderr)
            return 1
        for pem_line in cert_pem.strip().splitlines():
            con.send(pem_line)
        reply = con.read_until((f"{PREFIX} CERT OK", f"{PREFIX} CERT ERR"),
                               CERT_STEP_TIMEOUT_S)
        print(f"  {reply}")
        if not reply or not reply.startswith(f"{PREFIX} CERT OK"):
            print("ERROR: device did not accept the cert "
                  "(key mismatch / parse failure — see the device log).", file=sys.stderr)
            return 1

        # ---- 7. confirm + archive public artifacts ---------------------------
        con.send(f"{PREFIX} STATUS")
        status = con.read_until((f"{PREFIX} STATUS",), CMD_TIMEOUT_S)
        print(f"  {status}")
        if not status or "state=COMPLETE" not in status:
            print("ERROR: final STATUS is not COMPLETE.", file=sys.stderr)
            return 1

        outdir = pathlib.Path(args.out)
        outdir.mkdir(parents=True, exist_ok=True)
        (outdir / f"{cn}.csr.pem").write_text(csr_pem, encoding="utf-8")
        (outdir / f"{cn}.cert.pem").write_text(cert_pem, encoding="utf-8")

        print()
        print(f"node         : {cn}")
        print(f"serial       : {data.get('serial')}")
        print(f"fingerprint  : {data.get('fingerprint')}")
        print(f"expires_at   : {data.get('expires_at')}")
        print(f"wrote        : {outdir / f'{cn}.csr.pem'} (public)")
        print(f"wrote        : {outdir / f'{cn}.cert.pem'} (public)")
        print("private key  : ON-CHIP ONLY — never read, stored, or transmitted")
        return 0
    finally:
        con.close()


if __name__ == "__main__":
    raise SystemExit(main())
