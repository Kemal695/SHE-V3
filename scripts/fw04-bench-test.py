#!/usr/bin/env python3
"""FW-04 bench checklist, tests 1-4 (Wave-13 README).

Publishes malformed ota/url payloads to the device and captures ota/status.
All four are rejected by parse_ota_payload() BEFORE any download, so the
device stays on its slot and keeps working throughout.

  1. {"version":1, ...}            number version   -> not a string
  2. http:// url (else valid)      plaintext scheme -> not https://
  3. secure_version: -1 (else valid)                -> out of range
  4. sig omitted (else valid)                       -> missing

Expected per test: ota/status with status=failed, error=OTA_INVALID_PAYLOAD;
device stays connected between tests (checked via EMQX dashboard API).
"""
import importlib.util
import json
import os
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SCRIPT = os.path.join(REPO, "scripts", "ota-e2e-test.py")

spec = importlib.util.spec_from_file_location("ota_e2e_test", SCRIPT)
ota = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ota)

import paho.mqtt.client as mqtt  # noqa: E402  (after module load, same env)

MAC = "10061cae5328"
BASE = f"she/00000000/69b4294f/unassigned/{MAC}"
TOPIC_URL = f"{BASE}/ota/url"
TOPIC_STATUS = f"{BASE}/ota/status"

# Real image + signature (valid everywhere except where a test breaks it).
IMAGE = os.path.join(REPO, "firmware", "v3", "build", "she-firmware.bin")
SIG, SIZE = ota.sign_image(IMAGE)
URL_HTTPS = "https://192.168.1.21:8000/she-firmware.bin"
URL_HTTP = "http://192.168.1.21:8000/she-firmware.bin"

TESTS = [
    ("1 number-version", json.dumps({
        "version": 1, "url": URL_HTTPS, "sig": SIG, "size": SIZE,
        "secure_version": 1})),
    ("2 http-url", json.dumps({
        "version": "w13-fw0408-bad-scheme", "url": URL_HTTP, "sig": SIG,
        "size": SIZE, "secure_version": 1})),
    ("3 secure-version-neg", json.dumps({
        "version": "w13-fw0408-neg", "url": URL_HTTPS, "sig": SIG,
        "size": SIZE, "secure_version": -1})),
    ("4 sig-missing", json.dumps({
        "version": "w13-fw0408-nosig", "url": URL_HTTPS, "size": SIZE,
        "secure_version": 1})),
]

received = []          # (test, elapsed, msg)
current_test = None


def on_connect(c, u, flags, rc):
    print(f"[+0.0s] connect rc={rc}", flush=True)
    c.subscribe(TOPIC_STATUS, qos=1)


def on_message(c, u, m):
    received.append((current_test, time.time() - t0, m.payload.decode(errors="replace")))
    print(f"[+{time.time()-t0:6.1f}s] RX {m.payload.decode(errors='replace')}", flush=True)


def board_connected():
    try:
        return ota.emqx_device_connected(MAC, "http://127.0.0.1:18083",
                                         "admin", "ChangeMeLocal")
    except Exception as e:
        print(f"  (dashboard check failed: {e})", flush=True)
        return None


def main() -> int:
    global current_test, t0
    t0 = time.time()
    client = ota.build_client(f"she-backend-pub-fw04-bench-{MAC}")
    client.on_connect = on_connect
    client.on_message = on_message
    client.connect("127.0.0.1", 8883, 30)
    client.loop_start()

    # wait for SUBACK
    for _ in range(50):
        time.sleep(0.1)
        if any(s == (None,) for s in []) or client.is_connected():
            break

    results = []
    for name, payload in TESTS:
        current_test = name
        n_before = len([r for r in received if r[0] == name])
        print(f"--- TEST {name}: publish", flush=True)
        info = client.publish(TOPIC_URL, payload, qos=1)
        info.wait_for_publish(10)
        # wait up to 25 s for a status message for THIS test
        got = None
        deadline = time.time() + 25
        while time.time() < deadline:
            got = [r for r in received if r[0] == name and len(r) == 3]
            if len(got) > n_before:
                break
            time.sleep(0.5)
        alive = board_connected()
        msg = got[-1][2] if len(got) > n_before else "(NO STATUS RECEIVED)"
        results.append((name, msg, alive))
        print(f"  device still connected: {alive}", flush=True)
        time.sleep(2)

    client.disconnect()
    client.loop_stop()

    print("=" * 60)
    print("FW-04 BENCH RESULTS")
    for name, msg, alive in results:
        print(f"  {name}: {msg} | connected_after={alive}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
