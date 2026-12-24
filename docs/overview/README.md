[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Overview

Start here after connecting. The cards summarize CPU, memory, disk space and network traffic. Rates need two readings. Missing temperature and GPU readings depend on the hardware and tools available to the SSH account.

![CPU, memory, disk, network and GPU readings with service and container lists](../screenshots/overview-light.png)

## Investigate a spike

1. Pick a time range above the CPU chart and compare the peak with network traffic. Expand the core display to check whether a single core is busy.
2. Check load averages over 1, 5 and 15 minutes. Compare the disk’s used capacity with the current read and write rates.
3. Select a service or container to see its inspector. Use the arrow in the panel header for the full list. Open **Processes** to identify a busy PID, or press **⌘J** to run a command alongside the charts.

## Live and historical charts

Choose **Overview → Monitoring** for the host. For a guest, click its name or charts in **VM → Machines** to open **Overview**. **Now** shows live SSH samples from the current session, up to five minutes for the host and the most recent 60 samples for a VM. These charts still work without an agent. The Overview CPU and network charts can also start with recent samples from the agent.

Install or update to **VaultMonitor Agent 1.2.0** in **Settings → Monitoring** to see historical data. Existing host CPU and RAM samples from 1.0 remain readable. Disk, network and per-VM charts begin with the first samples collected by 1.1. VM history follows the libvirt UUID across renames and remains available while the VM is off.

| Time range | Average per point |
| --- | --- |
| 1 hour | 1 minute |
| 24 hours | 5 minutes |
| 7 days | 30 minutes |
| 30 days | 2 hours |

Hover over a chart to inspect the same time across all charts. Switch the disk chart between bytes per second and IOPS. Host disk totals cover whole devices. Network totals include non-loopback interfaces, so traffic forwarded across a bridge can be counted on multiple interfaces. VM CPU is normalized by allocated vCPUs. RSS measures the resident memory of the VM process on the host. Missing readings leave gaps.

In **Overview → Monitoring**, select a historical range to see temperature and power readings below the other charts. If several sensors are available, use the chart title to switch between them. The agent collects these readings and traffic totals starting with version 1.2.0. Traffic totals also appear in [Network → Traffic](../network/README.md).

## Where history comes from

The agent combines saved samples with its pending batch when reading history. Opening a chart does not force a write. The app uses SSH and a local Unix socket with peer credential checks on the host. Root and the account that installed the agent through sudo can query the running service. Only root can read a stopped agent’s private database from the app. A shorter retention setting limits the available history.

See [Settings](../settings/README.md) for installation, retention and removal. The VM’s own **Overview** also includes a display preview and guest information. See [Virtual machines](../vm/README.md).

## Related guides

[Settings](../settings/README.md) · [Processes](../processes/README.md) · [Services](../services/README.md) · [Docker](../docker/README.md) · [Virtual machines](../vm/README.md)
