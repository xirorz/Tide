#!/usr/bin/env python3
# Wireless device batteries straight from the kernel (/sys/class/power_supply, scope
# Device), every 2 seconds, printing one JSON line only when something changes.
# UPower reads the same files but only on its own slow poll, so a headset that was
# just switched on took about a minute to show up in the bar.
import json, os, re, subprocess, sys, time

ROOT = "/sys/class/power_supply"


def read(path, name):
    try:
        with open(os.path.join(path, name)) as f:
            return f.read().strip()
    except OSError:
        return ""


def hid_uevent(path):
    """Read KEY=VALUE fields from power_supply's backing HID device uevent."""
    info = {}
    try:
        with open(os.path.join(path, "device", "uevent")) as f:
            for line in f:
                if "=" in line:
                    k, v = line.strip().split("=", 1)
                    info[k] = v
    except OSError:
        pass
    return info


def kind(dev, model):
    s = (dev + " " + model).lower()
    if re.search(r"headset|headphone|void|arctis|cloud|buds|earbuds|nova|barracuda", s):
        return "headset"
    if re.search(r"mouse|hidpp|g502|g pro|deathadder|viper|basilisk|mx master", s):
        return "mouse"
    if re.search(r"controller|gamepad|dualsense|dualshock|xbox|joy-?con|8bitdo|ps-controller|sony", s):
        return "controller"
    if re.search(r"keyboard|kbd", s):
        return "keyboard"
    if re.search(r"phone", s):
        return "phone"
    return ""


# Charging. Some headsets (Corsair Void) don't report their level while they charge:
# they say 100% the moment they're plugged in, or keep the level they had when the
# cable went in. While a device charges and its number doesn't climb believably, its
# level is estimated from when charging started, its last level on battery and how fast
# it charges (learned from its own past charges; 30% an hour until then), marked
# "estimated" and never past 99% until the device says it's full. When it's charged
# (it says so, or the estimate gets there) a notification says so.
# Kept across restarts in ~/.cache/tide/peripherals.json.
KEEP = os.path.expanduser("~/.cache/tide/peripherals.json")
DEFAULT_RATE = 30.0          # percent an hour
MIN_RATE = 5.0               # discard bogus multi-day offline rates
MAX_RATE = 120.0
MAX_CHARGE_GAP_S = 120.0     # drop active charge if absent from sysfs > 2 min
STALE_FREEZE_H = 0.4         # wait ~24 min before treating an unchanged reading as frozen
STEP_TOLERANCE = 10          # allows coarse 5-10% steps and minor ADC bounce
RECENT_DISCHARGE_S = 600.0   # 10 min window for recognizing an immediate plug-in voltage jump
state = {}
levels = {}
level_ts = {}
charges = {}
rates = {}
_NOTIFIERS = []


def load_state():
    global state, levels, level_ts, charges, rates
    try:
        with open(KEEP) as f:
            loaded = json.load(f)
    except (OSError, ValueError):
        loaded = {}
    if "levels" not in loaded:     # the first version kept only the levels
        loaded = {"levels": {k: v for k, v in loaded.items() if isinstance(v, int)}}
    state = loaded
    levels = state["levels"]                      # last level on battery
    level_ts = state.setdefault("level_ts", {})   # timestamp of last battery reading
    charges = state.setdefault("charges", {})     # charging now: start time, start level, reported then
    rates = state.setdefault("rates", {})         # learned percent per hour
    dirty = False
    bad_rates = [k for k, v in rates.items()
                 if not isinstance(v, (int, float)) or not (MIN_RATE <= v <= MAX_RATE)]
    if bad_rates:
        for k in bad_rates:
            del rates[k]
        dirty = True
    for c in charges.values():
        start = c.get("start")
        if start is None:
            continue
        elapsed_h = max(0.0, (c.get("seen", c.get("t", 0)) - c.get("t", 0)) / 3600)
        max_plausible = start + STEP_TOLERANCE + elapsed_h * MAX_RATE
        if c.get("high", start) > max_plausible:
            c["high"] = start
            c["live"] = False
            c["spiked"] = True
            c["told"] = False
            dirty = True
    if dirty:
        keep()


def keep():
    tmp = f"{KEEP}.{os.getpid()}.tmp"
    try:
        os.makedirs(os.path.dirname(KEEP) or ".", exist_ok=True)
        with open(tmp, "w") as f:
            json.dump(state, f)
        os.replace(tmp, KEEP)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def prune_charges(present_devs, seen_full=None, now=None):
    """Drop active charging records once a device stays absent past MAX_CHARGE_GAP_S."""
    if now is None:
        now = time.time()
    dropped = False
    for dev, c in list(charges.items()):
        if dev in present_devs:
            continue
        last_seen = c.get("seen", c.get("t", 0))
        if now - last_seen > MAX_CHARGE_GAP_S:
            del charges[dev]
            if seen_full is not None:
                seen_full.discard(dev)
            dropped = True
    if dropped:
        keep()


NAMES = {"headset": "Headset", "mouse": "Mouse", "controller": "Controller", "keyboard": "Keyboard", "phone": "Phone"}


def reap_notifiers():
    _NOTIFIERS[:] = [p for p in _NOTIFIERS if p.poll() is None]


def notify(k, text):
    reap_notifiers()
    try:
        p = subprocess.Popen(["notify-send", "-a", "Tide", "-i", "battery-full-charged", "--",
                              NAMES.get(k, "Device") + " charged", text],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        _NOTIFIERS.append(p)
    except OSError:
        pass


def charging_level(dev, k, reported, full, now=None):
    """(percent, estimated) for a device on its charger."""
    if now is None:
        now = time.time()
    c = charges.get(dev)
    if c is None:
        prev_lvl = levels.get(dev)
        prev_t = level_ts.get(dev, 0)
        recent_discharge = prev_lvl is not None and (now - prev_t) <= RECENT_DISCHARGE_S
        if recent_discharge and reported > prev_lvl + 5:
            # Trust recent battery level over immediate plug-in voltage jump
            start = prev_lvl
        elif reported >= 95:
            start = prev_lvl if (prev_lvl is not None and prev_lvl < 95) else None
        else:
            # Preserve actual non-100 reading after long idle (e.g. off-PC charging)
            start = reported
        c = charges[dev] = {
            "t": now,
            "seen": now,
            "start": start,
            "reported": reported,
            "high": start if start is not None else 0,
            "live": False,
            "spiked": False,
            "told": False,
        }
        keep()
    c["seen"] = now
    hours = max(0.0, (now - c["t"]) / 3600)
    start = c.get("start")
    high = c.get("high", start if start is not None else 0)
    max_believable = (start + STEP_TOLERANCE + hours * MAX_RATE) if start is not None else 100.0
    believable = reported <= max_believable
    dirty = False
    if start is not None and not believable:
        if not c.get("spiked") or c.get("live"):
            c["spiked"] = True
            c["live"] = False
            dirty = True
    elif not c.get("spiked") and reported < 100 and reported > high:
        high = reported
        c["high"] = high
        c["live"] = True
        dirty = True
    if dirty:
        keep()
    spiked = bool(c.get("spiked"))
    live = bool(c.get("live"))
    full_believable = full and (start is None or 100 <= max_believable)
    if full_believable:
        pct, est = 100, False
    elif start is not None and (spiked or (reported == 100 and high < 90)):
        pct = min(99, int(start + hours * rates.get(dev, DEFAULT_RATE)))
        est = True
    elif reported == 100:
        pct, est = 100, (start is None and not live)
    elif live or hours < STALE_FREEZE_H or start is None:
        pct, est = reported, False
    else:
        pct = min(99, int(start + hours * rates.get(dev, DEFAULT_RATE)))
        est = True
    if not c["told"] and (full_believable or (pct >= 99 and est) or pct >= 100):
        c["told"] = True
        keep()
        notify(k, "Fully charged." if full_believable or not est else "Should be fully charged by now.")
    return pct, est


def unplugged(dev, reading, now=None):
    """Off the charger: learn how fast it charged from where it got to."""
    c = charges.pop(dev, None)
    if c is None:
        return
    if now is None:
        now = time.time()
    hours = (now - c["t"]) / 3600
    start = c.get("start")
    delta = (reading - start) if start is not None else 0
    rate = (delta / hours) if hours > 0 else 0
    if start is not None and 0.25 < hours <= 12.0 and delta > 5 and MIN_RATE <= rate <= MAX_RATE:
        old = rates.get(dev)
        rates[dev] = round(rate if old is None else (old + rate) / 2, 1)
    keep()


def scan_once(now=None, seen_full=None):
    """Poll sysfs once, returning current battery records and updating cached charge state."""
    if now is None:
        now = time.time()
    if seen_full is None:
        seen_full = set()
    out = []
    present_devs = set()
    try:
        names = sorted(os.listdir(ROOT))
    except OSError:
        names = []
    for name in names:
        p = os.path.join(ROOT, name)
        if read(p, "scope") != "Device" or read(p, "type") != "Battery":
            continue
        if read(p, "present") == "0":
            continue
        cap = read(p, "capacity")
        if not cap.isdigit():
            continue
        raw_model = read(p, "model_name")
        model = raw_model or hid_uevent(p).get("HID_NAME", "")
        k = kind(name, model)
        if not k:
            continue
        # what's kept is keyed by the device (its model, and serial when it has one),
        # not the kernel's name for it, which changes when it's plugged in again
        serial = read(p, "serial_number")
        dev = raw_model + ("#" + serial if serial else "") if raw_model else name
        present_devs.add(dev)
        moved = False
        for d in (levels, level_ts, charges, rates):
            if name in d and name != dev:
                d.setdefault(dev, d[name]); del d[name]; moved = True
        if moved:
            keep()
        status = read(p, "status")
        reported = int(cap)
        charging = status == "Charging"
        full = status == "Full"
        if charging or (full and dev in charges):
            if full and dev not in seen_full:
                seen_full.add(dev)
                c = charges.get(dev)
                if c and c.get("start") is not None:
                    hours = (now - c["t"]) / 3600
                    delta = 100 - c["start"]
                    rate = (delta / hours) if hours > 0 else 0
                    if 0.25 < hours <= 12.0 and delta >= 10 and MIN_RATE <= rate <= MAX_RATE:
                        old = rates.get(dev)
                        rates[dev] = round(rate if old is None else (old + rate) / 2, 1)
                        keep()
            pct, estimated = charging_level(dev, k, reported, full, now=now)
        else:
            seen_full.discard(dev)
            unplugged(dev, reported, now=now)
            pct, estimated = reported, False
            if not full:
                level_ts[dev] = now
                if levels.get(dev) != pct:
                    levels[dev] = pct
                    keep()
        out.append({"id": name, "kind": k, "model": model, "percent": pct,
                    "charging": charging or full and dev in charges, "full": pct >= 100 and (charging or full),
                    "estimated": estimated})
    prune_charges(present_devs, seen_full=seen_full, now=now)
    return out


def main():
    load_state()
    last = None
    seen_full = set()
    while True:
        reap_notifiers()
        out = scan_once(seen_full=seen_full)
        line = json.dumps(out)
        if line != last:
            print(line, flush=True)
            last = line
        time.sleep(2)


if __name__ == "__main__":
    main()
