[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Overview

Start here after connecting. The cards summarize CPU, memory, disk space and network traffic. Rates need two readings. Missing temperature and GPU readings depend on the hardware and tools available to the SSH account.

![CPU, memory, disk, network and GPU readings with CPU and network charts](../screenshots/overview-light.png)

## Customize the dashboard

1. Click **Customize**. Choose **This server only** for the current profile or **Shared layout** for all profiles without a custom layout.
2. Click **Add widget** to browse the 24 widget types. You can add the same type more than once, for example to compare network traffic over two different time ranges.
3. Drag a widget by its header onto another widget to reorder them. The size menu also includes widget settings and move commands. Click the minus button to remove a widget.
4. Click **Done** to save changes on this Mac or **Cancel** to discard them.

S takes one quarter of a wide grid, M takes half, and L and XL use the full width. XL adds height. Narrow windows switch from four columns to two. **Reset** returns a server to the shared layout or restores the original app layout when editing the shared layout. Click **Done** to confirm the reset.

The original layout shows CPU, memory, disk, network, the processor and disk summary, available GPUs and two charts. The library also offers swap, CPU temperature, load average, logical CPU usage and charts for memory, disk throughput and IOPS. All use the same host readings.

**Services** and **Docker Containers** are optional. The app starts polling the lists after you save the layout. Multiple copies of the same table share one feed. Use the widget menu to filter rows by state or choose favorite services and containers.

## Host and VM summaries

![Seven additional dashboard widgets with sample data](../screenshots/dashboard-widgets-en.png)

| Widget | What it shows |
| --- | --- |
| Server information | OS, kernel version, hostname, uptime and logical CPU count. |
| Resource summary | CPU, memory, root filesystem usage and combined network throughput. |
| Traffic totals | Bytes received and sent over 1, 5 or 15 minutes. Coverage shows the fraction measured during this session. Pin a range in the widget menu. |
| CPU heatmap | Each cell represents a logical CPU. Hover for its exact utilization. |
| Disk activity | Read and write rates and total IOPS per device. Hover over IOPS to see the breakdown. |
| Power draw | Watts over the past hour for one sensor. Requires VaultMonitor Agent 1.2 or newer and an accessible sensor. Pin a sensor in the widget menu. |
| Virtual machines | State, CPU, host process memory (RSS) and network throughput. Click a row to open the VM overview. Filters and favorites are available. |

The first five widgets reuse live host readings. Once you save the layout, the Power draw widget refreshes the shared agent history every minute. The Virtual machines widget requests the inventory every 10 seconds when libvirt and python3-libvirt are available. Copies of each widget share the same data. Rates and CPU utilization require two samples.

## Investigate a spike

1. Pick a time range at the top of the dashboard and compare the CPU peak with network traffic. In edit mode, you can pin an individual chart to 1, 5 or 15 minutes. Expand the core display to check whether a single core is busy.
2. Check load averages over 1, 5 and 15 minutes. Compare the disk’s used capacity with the current read and write rates.
3. If you added either table, select a service or container to see its inspector. Use the arrow in the panel header for the full list. Open **Processes** to identify a busy PID, or press **⌘J** to run a command alongside the charts.

## Live and historical charts

Choose **Overview → Monitoring** for the host. For a guest, click its name or charts in **VM → Machines** to open **Overview**. **Now** shows live SSH samples from the current session, up to five minutes for the host and the most recent 60 samples for a VM. These charts still work without an agent. With the agent installed, all five dashboard charts can share the same recent history.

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
