[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Processes

Search by process name, PID or Linux user. The list initially puts the busiest processes first and refreshes every five seconds.

![Process list sorted by CPU with PID, Linux user, memory and status](../screenshots/processes.png)

## Trace a busy worker

1. Click **CPU** or **Memory** to sort. Click the same heading again to reverse the order. Use **Pause** if a row keeps moving. The programs on the server keep running.
2. Select a row to inspect it. Check the user and PID, especially when several workers have the same name.
3. Enable **Process tree** to follow parent and child processes. Collapse unrelated branches and search for the worker. Switching views clears the selection.
4. Choose **Continue** to resume polling. If systemd manages the worker, check its unit in **Services** and inspect the journal for a restart loop.

## Request termination

Select **Terminate** only after checking the server and PID. Confirmation sends `SIGTERM` to the selected process. PID 1 is excluded. The app checks the process again before sending the signal. If the process has changed or exited, refresh the list with **⌘R** and check the new entry. The SSH account needs permission to signal the target.

## Related guides

[Overview](../overview/README.md) · [Services](../services/README.md) · [Logs](../logs/README.md)
