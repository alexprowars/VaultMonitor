[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Network

Use the first three tabs to identify an interface, find what owns a local port and check the other end of a connection. Reading interfaces and sockets requires `ip` and `ss` from `iproute2`.

![Network interfaces with IP addresses, link state and received and sent traffic](../screenshots/network.png)

## Trace a connection

1. In **Interfaces**, search by address or name. Select an interface to inspect the MAC address, MTU and traffic counters.
2. Search **Listening ports** for a port such as `443`. Check the protocol, bind address and process. A listener bound to `127.0.0.1` is local to the server.
3. Open **Connections** and look for the peer address. Select a row to compare both endpoints, state, queues and PID. Owner information depends on the SSH account’s permissions.

## Traffic

Choose the last hour, 24 hours, 7 days or 30 days in **Traffic**. Agent 1.2.0 counts received and sent bytes from the time of upgrade. All interfaces except loopback contribute. Bridges can count forwarded bytes more than once.

**Coverage** indicates how much of the selected period has usable samples. A reboot, gap or counter reset establishes a new baseline. Totals cover only observed intervals.

## Test throughput

The **iperf3** tab runs a direct TCP test in both directions. Install `iperf3` on the Mac and server. Choose a reachable port on a trusted network, usually 5201. **Automatic** checks the port over SSH with `ss`. It reuses iperf3 or offers a temporary listener on the SSH address for up to 25 seconds per direction. The test leaves UFW unchanged.

If the SSH account cannot see the listener’s owner, choose **Existing server** only after verifying that iperf3 is listening. Use a different port if another program occupies it.

## Firewall

![Active UFW rules with incoming actions, source addresses, ports and the current SSH port](../screenshots/firewall.png)

1. Open **Network → UFW** and check whether UFW is active. Verify a separate way back into the host before changing access.
2. Choose **Add rule**, an incoming action, TCP or UDP and a port. Use an IP address or CIDR range to restrict the source. **An empty source matches any address.**
3. Review the rule, confirm and verify access. The app guards some changes involving the active SSH port and rechecks the full rule list before deletion. Refresh if the list changed.

Enabling or disabling UFW itself is a terminal operation. For address bans imposed by Fail2Ban, open **Security**.

## Related guides

[Security](../security/README.md) · [Processes](../processes/README.md) · [Docker](../docker/README.md) · [Terminal](../terminal/README.md)
