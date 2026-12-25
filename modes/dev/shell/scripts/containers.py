#!/usr/bin/env python3
"""Container runtime (docker / podman) and systemd unit status helper for Tide widgets."""
import json
import re
import shutil
import subprocess
import sys

UNIT_RE = re.compile(r"^[A-Za-z0-9@._:-]+$")
TARGET_RE = re.compile(r"^[A-Za-z0-9._-]+$")


def run_cmd(cmd, timeout=3):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except Exception:
        return None


def read_containers():
    runtime = "docker" if shutil.which("docker") else ("podman" if shutil.which("podman") else "none")
    if runtime == "none":
        return "none", False, []

    if runtime == "docker":
        res = run_cmd(["docker", "ps", "-a", "--format", "{{json .}}"], timeout=3)
        if not res or res.returncode != 0:
            return runtime, False, []
        rows = []
        for line in res.stdout.splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                d = json.loads(line)
            except Exception:
                continue
            name = str(d.get("Names") or d.get("ID") or "").strip().split(",")[0]
            state = str(d.get("State") or "").strip().lower()
            rows.append({
                "id": str(d.get("ID") or name),
                "name": name,
                "image": str(d.get("Image") or ""),
                "state": state or "unknown",
                "status": str(d.get("Status") or state or ""),
                "running": state == "running",
            })
    else:
        res = run_cmd(["podman", "ps", "-a", "--format", "json"], timeout=3)
        if not res or res.returncode != 0:
            return runtime, False, []
        rows = []
        try:
            items = json.loads(res.stdout or "[]")
        except Exception:
            items = []
        if isinstance(items, list):
            for d in items:
                if not isinstance(d, dict):
                    continue
                names = d.get("Names") or []
                name = str(names[0] if isinstance(names, list) and names else (d.get("Name") or d.get("Id") or "")).strip()
                state = str(d.get("State") or "").strip().lower()
                rows.append({
                    "id": str(d.get("Id") or d.get("ID") or name)[:12],
                    "name": name,
                    "image": str(d.get("Image") or ""),
                    "state": state or "unknown",
                    "status": str(d.get("Status") or state or ""),
                    "running": state == "running",
                })

    rows.sort(key=lambda r: (not r["running"], r["name"].lower()))
    return runtime, True, rows


def query_unit(raw_unit: str):
    spec = raw_unit.strip()
    if not spec:
        return None
    forced_scope = ""
    unit = spec
    if spec.startswith("user:"):
        forced_scope = "user"
        unit = spec[5:]
    elif spec.startswith("system:"):
        forced_scope = "system"
        unit = spec[7:]
    if not unit or not UNIT_RE.match(unit):
        return None

    def _show(user_scope: bool):
        cmd = ["systemctl"] + (["--user"] if user_scope else []) + ["show", "-p", "LoadState,ActiveState", "--value", unit]
        res = run_cmd(cmd, timeout=2)
        if not res or res.returncode != 0:
            return "not-found", "unknown"
        lines = [ln.strip() for ln in res.stdout.splitlines()]
        load_state = lines[0] if len(lines) > 0 else "not-found"
        active_state = lines[1] if len(lines) > 1 else "inactive"
        return load_state, active_state

    if forced_scope == "user":
        _, active = _show(True)
        scope = "user"
    elif forced_scope == "system":
        _, active = _show(False)
        scope = "system"
    else:
        load_u, active_u = _show(True)
        if load_u != "not-found":
            scope, active = "user", active_u
        else:
            _, active = _show(False)
            scope = "system"

    return {
        "unit": spec,
        "name": unit.removesuffix(".service"),
        "scope": scope,
        "state": active or "inactive",
        "active": active == "active",
    }


def cmd_status(raw_units: str):
    try:
        units = json.loads(raw_units) if raw_units else []
        if not isinstance(units, list):
            units = []
    except Exception:
        units = []

    runtime, daemon_up, containers = read_containers()
    services = []
    for u in units:
        if not isinstance(u, str):
            continue
        info = query_unit(u)
        if info:
            services.append(info)

    print(json.dumps({
        "runtime": runtime,
        "daemonUp": daemon_up,
        "containers": containers,
        "services": services,
    }))
    return 0


def cmd_act(runtime: str, action: str, target: str) -> int:
    if runtime not in ("docker", "podman"):
        return 1
    if action not in ("start", "stop", "restart"):
        return 1
    if not TARGET_RE.match(target) or not shutil.which(runtime):
        return 1
    res = run_cmd([runtime, action, target], timeout=15)
    return res.returncode if res is not None else 1


def main(argv):
    if len(argv) >= 1 and argv[0] == "status":
        return cmd_status(argv[1] if len(argv) > 1 else "[]")
    if len(argv) >= 4 and argv[0] == "act":
        return cmd_act(argv[1], argv[2], argv[3])
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
