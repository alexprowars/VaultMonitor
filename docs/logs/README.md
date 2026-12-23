[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Logs

Read the system journal or follow one service, timer or container. The timestamps in this view use your Mac’s clock and time zone.

![System journal with the source, timestamp, highlighted error and subsequent recovery](../screenshots/logs.png)

## Isolate an incident

1. Select **System Journal** and filter by service, or use **All system logs** for events across units. The journal starts with up to 300 entries and follows new ones.
2. Turn on **Errors only** for journal priority `err` and more severe entries. Turn it off again to see what happened before and after the error. Search filters the entries already loaded.
3. Right-click an entry and choose **Details** to inspect the message, source and priority. On a service entry, the same menu can restrict the view to that service.
4. Turn off **Auto-scroll** to keep your place while events arrive. **Pause** stops the stream. Resuming starts from the latest entries. The view holds up to 1,500 events.

## Other sources

Open logs from a systemd unit in **Services**, or choose the timer or its associated service in **Cron**. From **Docker**, open a container’s logs to follow the last 250 lines and new output. Container streams do not carry journal priorities.

If the stream stops, check the SSH connection and the account’s access to `journalctl` or Docker. Clear the search and service filter before concluding that there are no events.

## Related guides

[Services](../services/README.md) · [Docker](../docker/README.md) · [Cron](../cron/README.md) · [Security](../security/README.md)
