[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Security

Use **SSH logins** for recent authentication attempts and **Fail2Ban** for current blocks. App Lock on your Mac is in **Settings → Security**.

![Successful and unsuccessful SSH sign-ins with example addresses and timestamps](../screenshots/security.png)

## Check an SSH login

Open **SSH logins** and select **All**, **Successful** or **Unsuccessful**. Search for the account or source IP. The list uses the latest 1,000 SSH events and refreshes every 20 seconds. Broader journal entries are available in **Logs** if the SSH account can read them.

## Investigate a blocked address

1. Open **Fail2Ban**. If the tool is missing, review the installation offer. Login history works independently.
2. Choose a jail such as `sshd`. Compare its failure count and total bans with the list of currently blocked IPs. The selected jail refreshes every 15 seconds.
3. Search for the address and check the matching SSH events. Confirm the address and jail before choosing **Unblock**. Refresh to verify the result.

The SSH account needs access to `fail2ban-client`. An empty jail list can mean no filter is active. UFW rules are managed separately in **Network → Firewall**.

## Related guides

[Network](../network/README.md) · [Logs](../logs/README.md) · [Settings](../settings/README.md) · [Packages](../packages/README.md)
