#!/usr/bin/env python3
# Tide's Bluetooth pairing agent (services/BtAgent.qml runs it while there's an
# adapter). Devices that pair with a code (keyboards, phones) need one: BlueZ asks the
# agent to show the code, confirm it, or ask for one. Each question goes to the shell as
# one JSON line on stdout, and the answer comes back as one JSON line on stdin:
#   out: {"id": 3, "kind": "confirm", "device": "Keyboard K380", "code": "123456"}
#        kind: confirm (does the device show this code?), pin / passkey (type the code
#        the device shows), display (type this code on the device; no answer),
#        authorize (allow this device to pair?), cancel (BlueZ gave up)
#   in:  {"id": 3, "ok": true, "value": "0000"}
import json, sys, threading
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

PATH = "/org/tide/bt_agent"
XML = """<node><interface name="org.bluez.Agent1">
  <method name="Release"/>
  <method name="RequestPinCode"><arg type="o" direction="in"/><arg type="s" direction="out"/></method>
  <method name="DisplayPinCode"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
  <method name="RequestPasskey"><arg type="o" direction="in"/><arg type="u" direction="out"/></method>
  <method name="DisplayPasskey"><arg type="o" direction="in"/><arg type="u" direction="in"/><arg type="q" direction="in"/></method>
  <method name="RequestConfirmation"><arg type="o" direction="in"/><arg type="u" direction="in"/></method>
  <method name="RequestAuthorization"><arg type="o" direction="in"/></method>
  <method name="AuthorizeService"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
  <method name="Cancel"/>
</interface></node>"""

bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
pending = {}          # id -> (invocation, kind)
next_id = [0]
ADAPTER = "org.bluez.Adapter1"
DEVICE = "org.bluez.Device1"


def prop(proxy, name):
    value = proxy.get_cached_property(name)
    return value.unpack() if value is not None else None


def allow_reconnect(manager, path):
    # Connectable is adapter-wide. Leave power, discovery and trust alone.
    adapter = manager.get_interface(path, ADAPTER)
    if not adapter or not prop(adapter, "Powered") or prop(adapter, "Connectable") is not False:
        return  # Older BlueZ versions may not expose this setting.
    for obj in manager.get_objects():
        device = obj.get_interface(DEVICE)
        if (device and prop(device, "Adapter") == path and prop(device, "Paired")
                and not prop(device, "Blocked")):
            adapter.call("org.freedesktop.DBus.Properties.Set",
                         GLib.Variant("(ssv)", (ADAPTER, "Connectable", GLib.Variant("b", True))),
                         Gio.DBusCallFlags.NONE, 3000, None, reconnect_done)
            break


def reconnect_done(proxy, result):
    try:
        proxy.call_finish(result)
    except GLib.Error as error:
        print("bt-agent: cannot enable incoming connections: " + error.message, file=sys.stderr)


def watch_reconnect():
    manager = Gio.DBusObjectManagerClient.new_sync(
        bus, Gio.DBusObjectManagerClientFlags.DO_NOT_AUTO_START, "org.bluez", "/", None, None, None)
    scheduled = set()

    def check(path):
        scheduled.discard(path)
        allow_reconnect(manager, path)
        return False

    def schedule(proxy):
        if proxy.get_interface_name() == ADAPTER:
            path = proxy.get_object_path()
        elif proxy.get_interface_name() == DEVICE and prop(proxy, "Paired"):
            path = prop(proxy, "Adapter")
        else:
            return
        if path and path not in scheduled:
            scheduled.add(path)
            GLib.idle_add(check, path)

    def added(manager, obj):
        for proxy in obj.get_interfaces():
            schedule(proxy)

    def changed(manager, obj, proxy, changes, invalidated):
        # Ignore traffic such as signal strength, battery and manual disconnects.
        if any(changes.lookup_value(key, None) is not None for key in ("Powered", "Paired", "Blocked")):
            schedule(proxy)

    manager.connect("object-added", added)
    manager.connect("interface-added", lambda m, obj, proxy: schedule(proxy))
    manager.connect("interface-proxy-properties-changed", changed)
    # Re-register the pairing agent if bluetoothd restarts.
    manager.connect("notify::name-owner", lambda *_: loop.quit())
    for obj in manager.get_objects():
        added(manager, obj)
    return manager


def out(d):
    sys.stdout.write(json.dumps(d) + "\n")
    sys.stdout.flush()


def device_prop(path, name):
    try:
        v = bus.call_sync("org.bluez", path, "org.freedesktop.DBus.Properties", "Get",
                          GLib.Variant("(ss)", ("org.bluez.Device1", name)), GLib.VariantType("(v)"),
                          Gio.DBusCallFlags.NONE, 2000, None)
        return v.unpack()[0]
    except GLib.Error:
        return None


def device_name(path):
    return device_prop(path, "Alias") or device_prop(path, "Name") or path.rsplit("/", 1)[-1]


def ask(inv, kind, path, code=""):
    next_id[0] += 1
    pending[next_id[0]] = (inv, kind)
    out({"id": next_id[0], "kind": kind, "device": device_name(path), "code": code})


def reject(inv):
    inv.return_dbus_error("org.bluez.Error.Rejected", "Rejected")


def on_call(conn, sender, path, iface, method, params, inv):
    a = params.unpack()
    if method == "RequestConfirmation":
        ask(inv, "confirm", a[0], "%06d" % a[1])
    elif method == "RequestPinCode":
        ask(inv, "pin", a[0])
    elif method == "RequestPasskey":
        ask(inv, "passkey", a[0])
    elif method == "RequestAuthorization":
        ask(inv, "authorize", a[0])
    elif method == "DisplayPinCode":
        out({"id": 0, "kind": "display", "device": device_name(a[0]), "code": a[1]})
        inv.return_value(None)
    elif method == "DisplayPasskey":
        out({"id": 0, "kind": "display", "device": device_name(a[0]), "code": "%06d" % a[1]})
        inv.return_value(None)
    elif method == "AuthorizeService":
        # a paired device asking for a service (audio, input): yes; anything else: no
        if device_prop(a[0], "Paired"):
            inv.return_value(None)
        else:
            reject(inv)
    elif method == "Cancel":
        for i, (v, _) in list(pending.items()):
            reject(v)
            del pending[i]
        out({"id": 0, "kind": "cancel"})
        inv.return_value(None)
    else:            # Release
        inv.return_value(None)


def answer(line):
    try:
        d = json.loads(line)
    except ValueError:
        return False
    inv, kind = pending.pop(d.get("id"), (None, None))
    if inv is None:
        return False
    if not d.get("ok"):
        reject(inv)
    elif kind == "pin":
        v = str(d.get("value", ""))[:16]
        inv.return_value(GLib.Variant("(s)", (v,))) if v else reject(inv)
    elif kind == "passkey":
        try:
            inv.return_value(GLib.Variant("(u)", (int(d.get("value", "")) % 1000000,)))
        except ValueError:
            reject(inv)
    else:
        inv.return_value(None)
    return False


def read_stdin():
    for line in sys.stdin:
        GLib.idle_add(answer, line)
    GLib.idle_add(loop.quit)


node = Gio.DBusNodeInfo.new_for_xml(XML)
bus.register_object(PATH, node.interfaces[0], on_call, None, None)
try:
    for m, args in (("RegisterAgent", GLib.Variant("(os)", (PATH, "KeyboardDisplay"))),
                    ("RequestDefaultAgent", GLib.Variant("(o)", (PATH,)))):
        bus.call_sync("org.bluez", "/org/bluez", "org.bluez.AgentManager1", m, args, None,
                      Gio.DBusCallFlags.NONE, 5000, None)
except GLib.Error as e:
    print("bt-agent: " + e.message, file=sys.stderr)
    sys.exit(1)

loop = GLib.MainLoop()
try:
    bluez = watch_reconnect()
except GLib.Error as error:
    print("bt-agent: cannot watch adapters: " + error.message, file=sys.stderr)
threading.Thread(target=read_stdin, daemon=True).start()
loop.run()
