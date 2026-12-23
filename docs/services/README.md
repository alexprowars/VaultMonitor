[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Services

Use the **systemd** tab for operating system services. Choose **Supervisor** for individual programs such as a queue worker or scheduler.

![MySQL service selected with its main PID, memory, CPU and recent log entries in the inspector](../screenshots/services.png)

## Check a systemd unit

1. Search for a name such as `mysql` or a status such as `failed`. The list refreshes every 15 seconds.
2. Select the row. The inspector shows the current state, elapsed time, main PID, memory, CPU and recent events when available. Open the full log for context.
3. Use the row controls to start, stop or restart the unit. Check the target before confirming. Stopping a database can interrupt dependent applications.
4. Use the power icon separately to change startup at boot. Its tooltip shows the current boot setting. Some units have no configurable startup action.

## Supervisor

![Queue, scheduler and other Supervisor programs with their states and PIDs](../screenshots/supervisor.png)

**Services → Supervisor** lists programs managed by Supervisor, including programs configured outside VaultMonitor. Search by group, process name, PID or status. Select a row to inspect the process, or open **Logs** to see the last 16 KB of stdout or stderr. The list refreshes every 10 seconds. Start, stop and restart require confirmation and target one process. If its state or PID changes before confirmation, refresh the list and retry.

The Supervisor tab uses Python 3 and `supervisorctl -c /etc/supervisor/supervisord.conf`. The SSH user needs access to the Supervisor control socket. If Supervisor is missing, the tab offers installation through APT.

## Related guides

[Processes](../processes/README.md) · [Logs](../logs/README.md) · [Web Servers](../web-servers/README.md) · [Packages](../packages/README.md)
