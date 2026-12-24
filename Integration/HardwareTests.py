"""Offline Linux hardware fixtures. No probes against the development Mac."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[1] / "VaultMonitor/Features/Servers/Scripts/HardwareTool.py"
worker = {"__name__": "offline"}
exec(compile(source.read_text(), str(source), "exec"), worker)


class HardwareTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        worker.update(SYS=self.root / "sys", PROC=self.root / "proc", output=lambda *args: "")

    def write(self, name, data):
        file = self.root / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(data)
        return file

    def test_cpu_memory_and_firmware(self):
        self.write("proc/cpuinfo", "model name : Test processor\n")
        self.write("proc/meminfo", "MemTotal: 1048576 kB")
        self.write("sys/class/dmi/id/board_vendor", "Vendor")
        self.write("sys/class/dmi/id/bios_version", "123")
        cpu = "sys/devices/system/cpu/"
        for i in [0, 1]:
            self.write(cpu + "cpu%d/topology/core_id" % i, "0")
        self.write(cpu + "cpu0/cache/index0/size", "32K")
        self.write(cpu + "cpu0/cache/index0/level", "1")
        self.write(cpu + "cpufreq/policy0/scaling_cur_freq", "3200000")
        self.write(cpu + "cpufreq/policy0/scaling_governor", "ondemand")
        self.write(cpu + "cpufreq/policy0/scaling_available_governors", "powersave ondemand")
        rows = worker["inventory"]("cpu")
        self.assertEqual(rows[1]["value"], "1")
        self.assertEqual(rows[3]["value"], "32K")
        self.assertIn("3200 MHz", rows[4]["value"])
        self.assertIn("powersave", rows[4]["detail"])
        self.assertEqual([x["value"] for x in worker["inventory"]("board")], ["Vendor", "123"])
        text = """
Handle 1
Physical Memory Array
	Error Correction Type: Multi-bit ECC
Handle 2
Memory Device
	Locator: DIMM1
	Size: 16 GB
	Type: DDR4
	Configured Memory Speed: 3200 MT/s
Handle 3
Memory Device
	Locator: DIMM2
	Size: No Module Installed
"""
        with patch.dict(worker, output=lambda *args: text):
            rows = worker["inventory"]("memory")
        self.assertEqual([x["title"] for x in rows], ["RAM", "ECC", "DIMM1", "DIMM2"])
        self.assertIn("3200 MT/s", rows[2]["value"])

    def test_sensor_units_and_missing_values(self):
        chip = "sys/class/hwmon/hwmon0/"
        for key, value in {"name": "coretemp", "temp1_input": "45000", "temp2_input": "err",
                           "in1_input": "1100", "fan1_input": "2000", "power1_average": "12250000"}.items():
            self.write(chip + key, value)
        self.assertEqual({x["value"] for x in worker["inventory"]("sensors")}, {"45 °C", "1.1 V", "2000 RPM"})
        self.assertEqual(worker["inventory"]("power")[0]["value"], "12.25 W")
        self.assertEqual(worker["inventory"]("gpu"), [])

    def test_gpu_and_processes(self):
        def query(*args):
            if args[0] != "nvidia-smi":
                return ""
            if args[1].startswith("--query-gpu="):
                return "00000000:03:00.0, GPU-A, 58, 60 W, 123 MiB, 4096 MiB, 12 %\n"
            return "00000000:03:00.0, 345, process, 80 MiB\n"
        with patch.dict(worker, output=query):
            rows = worker["inventory"]("gpu")
        self.assertEqual(rows[0]["title"], "0000:03:00.0")
        self.assertIn("58 °C", rows[0]["detail"])
        self.assertIn("4096 MiB", rows[0]["detail"])
        self.assertEqual(rows[1]["title"], "PID 345")

    def test_device_trees(self):
        for bus, ids, key in [("pci", ["0000:00:00.0", "0000:01:00.0"], "vendor"),
                              ("usb", ["usb1", "1-1", "1-1.1"], "idVendor")]:
            base = self.root / "sys/bus" / bus / "devices"
            base.mkdir(parents=True)
            folder = "sys/devices/" + bus
            for name in ids:
                folder += "/" + name
                target = self.write(folder + "/" + key, "1234").parent
                (base / name).symlink_to(target)
            rows = worker["inventory"](bus)
            self.assertEqual([x["title"] for x in rows], ids)
            self.assertEqual([x["depth"] for x in rows], list(range(len(ids))))


if __name__ == "__main__":
    unittest.main()
