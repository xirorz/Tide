"""Run with python3 -I tests/bluetooth-reconnect.py. Requires dbus-python and PyGObject."""
import os
from pathlib import Path
import subprocess
import sys
import time
import unittest
import warnings

import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

AGENT = Path(__file__).resolve().parents[1] / "modes/dev/shell/scripts/bt-agent.py"
ADAPTER = "org.bluez.Adapter1"
DEVICE = "org.bluez.Device1"
PROPS = "org.freedesktop.DBus.Properties"
MANAGER = "org.freedesktop.DBus.ObjectManager"


class BlueZ(dbus.service.Object):
    @dbus.service.method(MANAGER, out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        return self.objects

    @dbus.service.signal(MANAGER, signature="oa{sa{sv}}")
    def InterfacesAdded(self, path, interfaces):
        self.objects[path] = interfaces


class AgentManager(dbus.service.Object):
    @dbus.service.method("org.bluez.AgentManager1", in_signature="os")
    def RegisterAgent(self, path, capability):
        self.capability = capability

    @dbus.service.method("org.bluez.AgentManager1", in_signature="o")
    def RequestDefaultAgent(self, path):
        self.default = path


class Adapter(dbus.service.Object):
    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, interface, name, value):
        self.calls.append((interface, name, value))
        self.PropertiesChanged(interface, {name: value}, [])

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, interface, values, invalidated):
        pass


def pump(seconds):
    context = GLib.MainContext.default()
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        context.iteration(False)
        time.sleep(.005)


class Reconnect(unittest.TestCase):
    def test_adapters(self):
        warnings.filterwarnings("ignore", category=DeprecationWarning, module="gi.events")
        DBusGMainLoop(set_as_default=True)
        bus = dbus.SessionBus()
        name = dbus.service.BusName("org.bluez", bus, do_not_queue=True)
        root = BlueZ(name, "/")
        agent = AgentManager(name, "/org/bluez")
        root.objects = {}
        adapters = []
        devices = {}
        for index in range(7):
            path = f"/org/bluez/hci{index}"
            adapter = Adapter(name, path)
            adapter.calls = []
            adapters.append(adapter)
            props = {"Powered": index != 1}
            if index != 2:
                props["Connectable"] = index == 3
            root.objects[path] = {ADAPTER: props}
            if index != 6:
                devices[index] = Adapter(name, path + "/dev_test")
                root.objects[path + "/dev_test"] = {DEVICE: {
                    "Adapter": dbus.ObjectPath(path), "Paired": index != 4,
                    "Blocked": index == 5, "Trusted": False}}

        with subprocess.Popen([sys.executable, "-I", AGENT], stdin=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True,
                              env=dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=os.environ["DBUS_SESSION_BUS_ADDRESS"])) as proc:
            try:
                pump(.6)
                self.assertEqual(agent.capability, "KeyboardDisplay")
                self.assertEqual(agent.default, "/org/tide/bt_agent")
                enabled = [(ADAPTER, "Connectable", True)]
                self.assertEqual([a.calls for a in adapters], [enabled, [], [], [], [], [], []])
                adapters[1].PropertiesChanged(ADAPTER, {"Powered": True}, [])
                path = "/org/bluez/hci6"
                root.InterfacesAdded(path + "/dev_new", {DEVICE: {
                    "Adapter": dbus.ObjectPath(path), "Paired": True, "Blocked": False}})
                pump(.3)
                self.assertEqual([a.calls for a in adapters],
                                 [enabled, enabled, [], [], [], [], enabled])
                devices[4].PropertiesChanged(DEVICE, {"Paired": True}, [])
                devices[5].PropertiesChanged(DEVICE, {"Blocked": False}, [])
                adapters[0].PropertiesChanged(ADAPTER, {"Connectable": False}, [])
                devices[0].PropertiesChanged(DEVICE, {"Connected": False}, [])
                pump(.3)
                self.assertEqual([a.calls for a in adapters],
                                 [enabled, enabled, [], [], enabled, enabled, enabled])
                self.assertIsNone(proc.poll())
            finally:
                proc.stdin.close()
                proc.wait(timeout=4)
                errors = proc.stderr.read()
                if errors:
                    print(errors, file=sys.stderr)
            self.assertEqual(errors, "")
            self.assertEqual(proc.returncode, 0)


if __name__ == "__main__":
    if sys.argv[1:] != ["--private-bus"]:
        sys.exit(subprocess.call(["dbus-run-session", "--", sys.executable, "-I",
                                  __file__, "--private-bus"]))
    unittest.main(argv=sys.argv[:1])
