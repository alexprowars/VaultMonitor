[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Hardware and Problem Center

## Hardware

Select **Hardware** in the sidebar or the connected server’s menu. Live readings use SSH and Python 3. Only the open category is queried. Search filters device names and readings.

| Tab | Available data |
| --- | --- |
| Processor | Model, architecture, physical cores, logical CPUs, caches, current frequency, limits and available cpufreq governors |
| Memory | Usable RAM, DIMM slots, manufacturer, size, type, speed and ECC information. Slot details require dmidecode and DMI access |
| GPU | Temperature, power, VRAM and load where the driver reports them. Process information covers NVIDIA compute clients via nvidia-smi and accessible DRM clients in /proc |
| Motherboard | Vendor, model, board revision, system and BIOS information |
| Sensors | Thermal zones, hwmon temperatures, fan speeds and voltages |
| PCIe and USB | Device trees, addresses, drivers and guest assignments where libvirt is available |
| Power draw | Individual hwmon and readable RAPL sources, which can overlap |

Select a guest in a PCIe or USB row to open its settings filtered by address. Review ownership and confirm there. PCIe checks cover the entire IOMMU group. See [Virtual machines](../vm/README.md).

For temperature and power history, open [Overview → Monitoring](../overview/README.md#live-and-historical-charts). Install or update the [agent](../settings/README.md#install-the-optional-monitoring-agent) to 1.2.0 or later. It reads sysfs attributes available to the service account. Each sample records peak CPU temperature and the highest reading on each recognized GPU and disk. Charts average samples per interval. Missing hwmon support or restricted counters can leave channels unavailable even when the SSH account sees a live reading. A response includes up to 48 channels.

## Problem Center

Open this page for the current connection. Select a row to inspect the relevant service, container, website, VM or resource. Repairs require a separate action.

- Host checks flag root filesystem usage at 90% (failure at 97%), temperatures at 85 °C and CPU or RAM usage at 95% for three consecutive samples.
- systemd checks report failed services. Docker checks cover unhealthy, restarting and dead containers and nonzero exits.
- Nginx checks cover link conflicts, inactive PHP-FPM pools, TLS issues and certificates with 30 days or less remaining. HTTP probes follow the switch in the sites list.
- libvirt checks cover crashed machines and visible daily jobs without a matching backup on the scheduled volume in the last 36 hours. Job visibility requires root. The installed monitoring agent is checked for health.

Checks refresh while the page is open. Read errors appear under **Unavailable checks**. Missing components are skipped.
