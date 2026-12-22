"""Read-only libvirt sampler, embedded in the Go binary. No per-guest commands."""
import json
import os
import sys
import libvirt as lv


def collect(conn):
    mask = (lv.VIR_DOMAIN_STATS_CPU_TOTAL | lv.VIR_DOMAIN_STATS_BALLOON |
            lv.VIR_DOMAIN_STATS_BLOCK | lv.VIR_DOMAIN_STATS_INTERFACE)
    result = []
    flags = lv.VIR_CONNECT_GET_ALL_DOMAINS_STATS_ACTIVE
    for domain, data in conn.getAllDomainStats(mask, flags):
        try:
            state, _, limit, cpus, cpu = domain.info()
            if state == lv.VIR_DOMAIN_SHUTOFF:
                continue
            devices = {}
            for kind in ("block", "net"):
                for i in range(data.get(kind + ".count", 0)):
                    prefix = f"{kind}.{i}."
                    key = kind + ":" + data.get(prefix + "name", str(i))
                    devices[key] = [data.get(prefix + field, -1) for field in
                                    ("rd.bytes", "wr.bytes", "rx.bytes", "tx.bytes", "rd.reqs", "wr.reqs")]
            result.append(dict(ID=domain.UUIDString(), Boot=domain.ID(), CPUs=cpus,
                               CPU=data.get("cpu.time", cpu), Memory=data.get("balloon.rss", -1) * 1024,
                               Limit=limit * 1024, Devices=devices))
        except lv.libvirtError as exc:
            if exc.get_error_code() != lv.VIR_ERR_NO_DOMAIN:
                raise
    return result


if __name__ == "__main__":
    lv.registerErrorHandler(lambda *_: None, None)
    for line in sys.stdin:
        if line != "sample\n":
            break
        try:
            # Release the connection between ticks so an idle socket-activated
            # libvirtd can shut down and a daemon restart needs no special handling.
            socket = next((path for path in ("/run/libvirt/virtqemud-sock-ro", "/run/libvirt/libvirt-sock-ro")
                           if os.path.exists(path)), None)
            if not socket:
                break
            connection = lv.openReadOnly("qemu+unix:///system?socket=" + socket)
            try:
                samples = collect(connection)
            finally:
                connection.close()
        except lv.libvirtError:
            samples = None
        print(json.dumps(samples), flush=True)
