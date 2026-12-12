#!/usr/bin/env python3
"""Auto-disconnect idle Bluetooth controllers so they power off automatically.

Reads non-exclusively from /dev/input/event* (user in the 'input' group; Python
stdlib only) for BUS_BLUETOOTH (0x0005) gamepads, ignoring motion-sensor and
touchpad sub-devices and applying stick hysteresis to ignore micro-drift.
"""
import ctypes
import dataclasses
import fcntl
import glob
import os
import re
import select
import signal
import struct
import subprocess
import sys
import time

EV_KEY = 1
EV_ABS = 3
HAT_CODES = {16, 17}
ANALOG_CODES = {0, 1, 2, 3, 4, 5}
EVENT_FMT = "llHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)
EVIOCGABS_BASE = 0x80184540  # _IOR('E', 0x40 + code, struct input_absinfo)
MAC_RE = re.compile(r"^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$")


@dataclasses.dataclass
class PadState:
    ev_name: str
    dev_path: str
    name: str
    mac: str
    fd: int
    last_active: float
    spans: dict
    anchors: dict


def _read_text(path):
    try:
        with open(path) as fh:
            return fh.read().strip()
    except OSError:
        return ""


def _bits(dev, kind):
    n = 0
    for word in _read_text(f"/sys/class/input/{dev}/device/capabilities/{kind}").split():
        n = (n << 64) | int(word, 16)
    return n


def is_bluetooth_pad(dev):
    """Return (name, mac) for a main Bluetooth gamepad node, else None."""
    bustype = _read_text(f"/sys/class/input/{dev}/device/id/bustype").lower()
    if bustype != "0005":
        return None
    name = _read_text(f"/sys/class/input/{dev}/device/name")
    low = name.lower()
    if not name or any(bad in low for bad in ("ydotool", "virtual", "motion sensors", "touchpad")):
        return None
    uniq = _read_text(f"/sys/class/input/{dev}/device/uniq")
    if not MAC_RE.match(uniq):
        return None
    has_south = bool((_bits(dev, "key") >> 304) & 1)
    has_axes = bool(_bits(dev, "abs") & ((1 << 0) | (1 << 16)))
    if not (has_south and has_axes):
        return None
    return name, uniq.upper()


def discover_candidates():
    """Return sorted [(ev_name, dev_path, name, mac)] for live Bluetooth pads."""
    found = []
    for sys_path in sorted(glob.glob("/sys/class/input/event*")):
        ev_name = os.path.basename(sys_path)
        info = is_bluetooth_pad(ev_name)
        if info:
            found.append((ev_name, f"/dev/input/{ev_name}", info[0], info[1]))
    return found


def read_abs_spans(fd):
    spans = {}
    for code in ANALOG_CODES | HAT_CODES:
        try:
            buf = bytearray(24)
            fcntl.ioctl(fd, EVIOCGABS_BASE + code, buf)
            _, mn, mx, _, _, _ = struct.unpack("6i", buf)
            if mx > mn:
                spans[code] = mx - mn
        except OSError:
            pass
    return spans


def handle_event(pad: PadState, typ: int, code: int, val: int, now: float) -> bool:
    """Process one evdev event. Returns True when it counts as real user activity."""
    if typ == EV_KEY:
        if val in (0, 1):
            pad.last_active = now
            return True
        return False
    if typ != EV_ABS:
        return False
    if code in HAT_CODES:
        prev = pad.anchors.get(code)
        pad.anchors[code] = val
        if prev is None or val != prev:
            pad.last_active = now
            return True
        return False
    if code in ANALOG_CODES:
        anchor = pad.anchors.get(code)
        if anchor is None:
            pad.anchors[code] = val
            return False
        span = pad.spans.get(code, 255)
        thresh = max(12, int(span * 0.12))
        if abs(val - anchor) >= thresh:
            pad.anchors[code] = val
            pad.last_active = now
            return True
    return False


def disconnect_mac(mac: str) -> bool:
    """Disconnect a Bluetooth device via bluetoothctl, falling back to BlueZ D-Bus."""
    try:
        res = subprocess.run(
            ["bluetoothctl", "disconnect", mac],
            capture_output=True, text=True, timeout=10,
        )
        out = (res.stdout + "\n" + res.stderr).lower()
        if res.returncode == 0 and "failed" not in out:
            return True
    except (OSError, subprocess.TimeoutExpired):
        pass

    dev_seg = "dev_" + mac.upper().replace(":", "_")
    hcis = sorted(os.path.basename(p) for p in glob.glob("/sys/class/bluetooth/hci*")) or ["hci0"]
    for hci in hcis:
        try:
            res = subprocess.run(
                [
                    "busctl", "call", "org.bluez",
                    f"/org/bluez/{hci}/{dev_seg}",
                    "org.bluez.Device1", "Disconnect",
                ],
                capture_output=True, text=True, timeout=10,
            )
            if res.returncode == 0:
                return True
        except (OSError, subprocess.TimeoutExpired):
            pass
    return False


def notify_off(name: str, minutes: int):
    try:
        subprocess.Popen(
            [
                "notify-send", "-a", "Tide", "-i", "input-gaming", "--",
                "Controller turned off",
                f"{name} disconnected after {minutes} min of inactivity.",
            ],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except OSError:
        pass


def check_idle(pads: dict, timeout_s: float, minutes: int, now: float,
               disconnect_fn=disconnect_mac, notify_fn=notify_off):
    """Disconnect any pad idle for >= timeout_s and drop it from pads."""
    expired = [fd for fd, p in pads.items() if (now - p.last_active) >= timeout_s]
    for fd in expired:
        pad = pads.pop(fd)
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        if disconnect_fn(pad.mac):
            notify_fn(pad.name, minutes)
            sys.stdout.write(f"disconnected {pad.mac} {pad.name}\n")
        else:
            sys.stdout.write(f"disconnect-failed {pad.mac} {pad.name}\n")
        sys.stdout.flush()


def main():
    try:
        minutes = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    except ValueError:
        minutes = 10
    if minutes <= 0:
        return 0
    timeout_s = minutes * 60.0
    stop = False

    def _stop(*_):
        nonlocal stop
        stop = True

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    orig_ppid = os.getppid()
    try:
        ctypes.CDLL("libc.so.6").prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    except OSError:
        pass
    if os.getppid() != orig_ppid:
        return 0

    pads = {}  # fd -> PadState
    next_scan = 0.0
    next_idle_check = 0.0
    try:
        while not stop:
            now = time.monotonic()
            if now >= next_scan:
                next_scan = now + 3.0
                live_paths = {p[1]: p for p in discover_candidates()}
                for fd in [f for f, p in pads.items() if p.dev_path not in live_paths]:
                    pads.pop(fd)
                    try:
                        os.close(fd)
                    except OSError:
                        pass
                open_paths = {p.dev_path for p in pads.values()}
                for ev_name, dev_path, name, mac in live_paths.values():
                    if dev_path in open_paths:
                        continue
                    try:
                        fd = os.open(dev_path, os.O_RDONLY | os.O_NONBLOCK)
                    except OSError:
                        continue
                    pads[fd] = PadState(
                        ev_name=ev_name, dev_path=dev_path, name=name, mac=mac,
                        fd=fd, last_active=now, spans=read_abs_spans(fd), anchors={},
                    )
                    sys.stdout.write(f"watching {mac} {name} (timeout {minutes}m)\n")
                    sys.stdout.flush()

            fds = list(pads.keys())
            if fds:
                try:
                    ready, _, _ = select.select(fds, [], [], 1.0)
                except (OSError, ValueError):
                    ready = []
                ev_now = time.monotonic()
                for fd in ready:
                    pad = pads.get(fd)
                    if not pad:
                        continue
                    while True:
                        try:
                            data = os.read(fd, EVENT_SIZE * 64)
                        except BlockingIOError:
                            break
                        except OSError:
                            pads.pop(fd, None)
                            try:
                                os.close(fd)
                            except OSError:
                                pass
                            break
                        if not data:
                            break
                        for off in range(0, len(data) - (len(data) % EVENT_SIZE), EVENT_SIZE):
                            _, _, typ, code, val = struct.unpack_from(EVENT_FMT, data, off)
                            handle_event(pad, typ, code, val, ev_now)
            else:
                time.sleep(1.0)

            chk_now = time.monotonic()
            if chk_now >= next_idle_check:
                next_idle_check = chk_now + 1.0
                check_idle(pads, timeout_s, minutes, chk_now)
    finally:
        for fd in list(pads.keys()):
            try:
                os.close(fd)
            except OSError:
                pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
