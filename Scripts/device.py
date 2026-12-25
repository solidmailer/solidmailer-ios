import json
import subprocess
import sys

kind = sys.argv[1]
devices = json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","-j"]))["devices"]
for runtime in sorted(devices,reverse=True):
    if ".iOS-" not in runtime:
        continue
    for device in devices[runtime]:
        name=device["name"]
        if {"phone":name.startswith("iPhone") and "Duo" not in name,
            "tablet":name.startswith("iPad"),"duo":"iPhone Duo" in name}[kind]:
            print(name,runtime,file=sys.stderr)
            print(device["deviceTypeIdentifier"],runtime)
            sys.exit(0)
sys.exit(f"No installed iOS simulator for {kind}")
