#!/usr/bin/python3 -I
"""A stand-in desktop notification server for tests/jump.test.sh: owns
org.freedesktop.Notifications on the bus it's given (the test's private one),
writes each Notify call as a JSON line to <log>, answers id 7, and touches
<log>.ready once it owns the name. Usage: notify-server.py <log>"""
import json
import sys

from gi.repository import Gio, GLib

XML = """<node><interface name="org.freedesktop.Notifications"><method name="Notify">
<arg type="s" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="in"/>
<arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="as" direction="in"/>
<arg type="a{sv}" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="out"/>
</method></interface></node>"""
log = sys.argv[1]


def call(conn, sender, path, iface, method, params, invocation):
    app, replaces, icon, summary, body, actions, hints, timeout = params.unpack()
    with open(log, "a") as f:
        f.write(json.dumps({"app": app, "replaces": replaces, "icon": icon, "summary": summary, "body": body,
                            "actions": actions, "hints": hints, "timeout": timeout}) + "\n")
    invocation.return_value(GLib.Variant("(u)", (7,)))


node = Gio.DBusNodeInfo.new_for_xml(XML)


def on_bus(conn, name):
    conn.register_object("/org/freedesktop/Notifications", node.interfaces[0], call, None, None)


def on_name(conn, name):
    open(log + ".ready", "w").close()


Gio.bus_own_name(Gio.BusType.SESSION, "org.freedesktop.Notifications", Gio.BusNameOwnerFlags.NONE, on_bus, on_name, None)
GLib.MainLoop().run()
