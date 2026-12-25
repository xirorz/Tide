#!/usr/bin/env python3
"""World clock helper for Tide widgets (Python stdlib zoneinfo only).

Usage:
  worldclock.py now <24h:0|1> '<json array of {label, tz}>'
  worldclock.py search <query>
"""
import json
import sys
from datetime import datetime
from zoneinfo import ZoneInfo, available_timezones


def fmt_offset(delta_minutes: int) -> str:
    if delta_minutes == 0:
        return "Same"
    sign = "+" if delta_minutes > 0 else "-"
    mins = abs(delta_minutes)
    if mins % 60 == 0:
        return f"{sign}{mins // 60}h"
    hours = mins / 60.0
    return f"{sign}{hours:.1f}h"


def cmd_now(use_24h: bool, raw_clocks: str):
    try:
        clocks = json.loads(raw_clocks)
        if not isinstance(clocks, list):
            clocks = []
    except Exception:
        clocks = []

    local_now = datetime.now().astimezone()
    local_utc_off = local_now.utcoffset()
    local_date = local_now.date()
    out = []
    for item in clocks:
        if not isinstance(item, dict):
            continue
        tz_name = str(item.get("tz", "")).strip()
        if not tz_name:
            continue
        try:
            zi = ZoneInfo(tz_name)
        except Exception:
            continue
        z_now = local_now.astimezone(zi)
        z_date = z_now.date()
        delta_days = (z_date - local_date).days
        if delta_days == 0:
            day = "Today"
        elif delta_days == 1:
            day = "Tomorrow"
        elif delta_days == -1:
            day = "Yesterday"
        else:
            day = z_now.strftime("%b %d")

        diff_min = 0
        if z_now.utcoffset() is not None and local_utc_off is not None:
            diff_min = int(round((z_now.utcoffset() - local_utc_off).total_seconds() / 60.0))

        label = str(item.get("label", "")).strip() or tz_name.rsplit("/", 1)[-1].replace("_", " ")
        out.append({
            "label": label,
            "tz": tz_name,
            "time": z_now.strftime("%H:%M") if use_24h else z_now.strftime("%-I:%M"),
            "ampm": "" if use_24h else z_now.strftime("%p"),
            "day": day,
            "offset": fmt_offset(diff_min),
            "tzAbbr": z_now.strftime("%Z"),
            "isDay": 6 <= z_now.hour < 20,
        })
    print(json.dumps(out))


def cmd_search(query: str):
    q = query.strip().lower()
    if not q:
        print("[]")
        return
    skip_prefixes = ("Etc/", "posix/", "right/", "SystemV/")
    matches = []
    for tz in available_timezones():
        if "/" not in tz or tz.startswith(skip_prefixes):
            continue
        pretty = tz.replace("_", " ")
        low = pretty.lower()
        city = pretty.rsplit("/", 1)[-1]
        city_low = city.lower()
        if q not in low:
            continue
        if city_low == q:
            score = 0
        elif city_low.startswith(q):
            score = 1
        elif q in city_low:
            score = 2
        else:
            score = 3
        region = pretty.rsplit("/", 1)[0].replace("/", " · ")
        matches.append((score, len(city), city, tz, region))
    matches.sort(key=lambda r: (r[0], r[1], r[2], r[3]))
    out = [
        {"label": m[2], "tz": m[3], "sub": f"{m[4]} ({m[3]})"}
        for m in matches[:8]
    ]
    print(json.dumps(out))


def main(argv):
    if len(argv) >= 2 and argv[0] == "search":
        cmd_search(" ".join(argv[1:]))
        return 0
    if len(argv) >= 3 and argv[0] == "now":
        cmd_now(argv[1] == "1", argv[2])
        return 0
    print("[]")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
