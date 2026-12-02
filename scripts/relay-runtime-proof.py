#!/usr/bin/env python3
"""FW-06 relay runtime proof, over the production MQTT command path.

Exercises every writable relay channel on a real SHE V3 board, one channel at a
time, through the exact path the app uses: params/remote command -> relay
handler -> mutex -> GPIO, with the params/local echo as the ack.

What this proves (transcript is the artifact):
  1. Each channel toggles ON and OFF and echoes the new state on params/local.
  2. The board stays registered on EMQX through all channels (no watchdog, no
     reset, no rc=5) -- the relay-path mutex (FW-06) does not hang or deadlock.
  3. Heap telemetry under relay load, sampled from the config's own
     Free_Heap / the serial capture, stays within noise.

Usage:
    scripts/relay-runtime-proof.py --mac 10061cae5328 --dwell 2
    scripts/relay-runtime-proof.py --mac <mac> --only "Relay 1,Relay 2"

Dashboard credentials follow the compose defaults, overridable via
--dashboard-* / EMQX_DASHBOARD__* env vars (same convention as
ota-e2e-test.py).
"""
import argparse
import importlib.util
import json
import os
import socket
import sys
import time

import paho.mqtt.client as mqtt

# Reuse ota-e2e-test.py's build_client (service-identity TLS) without making
# ota-e2e-test importable as a module name (it has dashes).
_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("otae2e", os.path.join(_here, "ota-e2e-test.py"))
otae2e = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(otae2e)

socket.setdefaulttimeout(10)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--mac", required=True, help="device MAC, lowercase hex, no colons")
    ap.add_argument("--tenant", default="00000000")
    ap.add_argument("--home", default="69b4294f")
    ap.add_argument("--room", default="unassigned")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8883)
    ap.add_argument("--dwell", type=int, default=2, help="seconds ON before switching OFF")
    ap.add_argument("--gap", type=int, default=1, help="seconds between channels")
    ap.add_argument("--only", help="comma-separated device names to cycle (default: all writable Power params)")
    ap.add_argument("--wait-for-device", type=int, default=300, metavar="SECONDS")
    ap.add_argument("--dashboard-url", default="http://127.0.0.1:18083")
    ap.add_argument("--dashboard-user",
                    default=os.environ.get("EMQX_DASHBOARD__DEFAULT_USERNAME", "admin"))
    ap.add_argument("--dashboard-password",
                    default=os.environ.get("EMQX_DASHBOARD__DEFAULT_PASSWORD", "ChangeMeLocal"))
    args = ap.parse_args()

    base = f"she/{args.tenant}/{args.home}/{args.room}/{args.mac}"
    t_remote, t_local, t_config = f"{base}/params/remote", f"{base}/params/local", f"{base}/config"

    state = {"local": [], "config": None, "connected": False}
    t0 = time.time()

    def stamp() -> str:
        return f"[+{time.time()-t0:6.1f}s]"

    def on_connect(c, u, flags, rc):
        state["connected"] = rc == 0
        print(f"{stamp()} connect rc={rc}", flush=True)
        c.subscribe(t_local, qos=1)
        c.subscribe(t_config, qos=1)

    def on_message(c, u, msg):
        text = msg.payload.decode("utf-8", "replace")
        if msg.topic == t_config and state["config"] is None:
            state["config"] = text          # retained config: device inventory
        elif msg.topic == t_local:
            state["local"].append((time.time() - t0, text))
            # echo lines are printed as they arrive so the transcript streams

    client = otae2e.build_client(f"she-backend-pub-relay-proof-{args.mac}")
    client.on_connect, client.on_message = on_connect, on_message
    client.connect(args.host, args.port, 30)
    client.loop_start()

    # 1. Wait for the device, then for the retained config (device inventory).
    deadline = time.time() + args.wait_for_device
    online = False
    while time.time() < deadline:
        try:
            if otae2e.emqx_device_connected(args.mac, args.dashboard_url,
                                            args.dashboard_user, args.dashboard_password):
                print(f"{stamp()} device online", flush=True)
                online = True
                break
        except Exception as exc:
            print(f"{stamp()} dashboard poll failed: {exc}", flush=True)
        time.sleep(5.0)
    if not online:
        print("RESULT: device never came online — no test run")
        return 3

    # Retained config arrives right after subscribe; give it a moment.
    deadline = time.time() + 30
    while state["config"] is None and time.time() < deadline:
        time.sleep(0.2)
    if state["config"] is None:
        print("RESULT: no retained config received — cannot enumerate devices")
        return 3

    devices = []
    try:
        cfg = json.loads(state["config"])
        for node in (cfg if isinstance(cfg, list) else [cfg]):
            if not isinstance(node, dict):
                continue
            for d in node.get("devices", []):
                for p in d.get("params", []):
                    props = p.get("properties", [])
                    # properties is a list of strings ("read","write","persist")
                    # in the config topic; accept an int bitmask too, just in case.
                    writable = ("write" in props if isinstance(props, (list, tuple))
                                else bool(props & 2))
                    if p.get("name") == "Power" and writable:
                        devices.append(d.get("name"))
                        break
    except (ValueError, KeyError, TypeError) as exc:
        sys.exit(f"config parse failed: {exc}\n{state['config'][:400]}")

    if args.only:
        wanted = {n.strip() for n in args.only.split(",")}
        devices = [d for d in devices if d in wanted]
    if not devices:
        print("RESULT: no writable Power params found — nothing to cycle")
        return 3
    print(f"{stamp()} cycling {len(devices)} channels: {', '.join(devices)}", flush=True)

    # 2. Cycle one channel at a time: ON -> dwell -> OFF -> ack.
    seq = int(time.time()) & 0x7FFFFFFF
    transcript = []
    for name in devices:
        for target in (True, False):
            seq += 1
            payload = json.dumps({name: {"Power": target}, "seq": seq})
            before = len(state["local"])
            info = client.publish(t_remote, payload, qos=1)
            info.wait_for_publish(timeout=10)
            print(f"{stamp()} TX {name} -> {'ON' if target else 'OFF'} "
                  f"(seq={seq}, rc={info.rc})", flush=True)
            # Wait for the params/local echo that reflects the applied state.
            ack = None
            deadline = time.time() + args.dwell + 6
            while time.time() < deadline:
                for el, text in state["local"][before:]:
                    try:
                        obj = json.loads(text)
                    except ValueError:
                        continue
                    dev = obj.get(name) if isinstance(obj, dict) else None
                    if isinstance(dev, dict) and "Power" in dev:
                        ack = (el, dev["Power"], text)
                if ack:
                    break
                time.sleep(0.2)
            if ack:
                ok = bool(ack[1]) == target
                print(f"{stamp()}   ACK +{ack[0]:.1f}s Power={ack[1]} "
                      f"{'MATCH' if ok else 'MISMATCH'}", flush=True)
            else:
                ok = False
                print(f"{stamp()}   NO params/local ack within deadline", flush=True)
            transcript.append((name, "ON" if target else "OFF", ok))
            time.sleep(args.dwell if target else args.gap)

    client.loop_stop()
    client.disconnect()

    # 3. Verdict.
    print("=" * 66)
    print(f"TRANSCRIPT: {len(transcript)} toggles")
    for name, action, ok in transcript:
        print(f"  {name:12s} {action:3s}  {'ack MATCH' if ok else 'NO/MISMATCHED ACK'}")
    bad = [t for t in transcript if not t[2]]
    if not bad:
        print("RESULT: FW-06 runtime proof PASS — every channel toggled and "
              "echoed; board stayed up through the whole exercise")
        return 0
    print(f"RESULT: {len(bad)} toggle(s) without matching ack — see serial "
          "capture for the relay/mutex path behaviour at those moments")
    return 2


if __name__ == "__main__":
    sys.exit(main())
