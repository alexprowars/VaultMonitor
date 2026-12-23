[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Cron

**Crontab** edits the SSH user’s own jobs. **systemd timers** shows system schedules and the services they trigger. Check the server’s time zone when comparing a schedule with logs shown in Mac time.

![Active systemd timers, linked services, next runs and boot settings](../screenshots/cron.png)

## Schedule a command

1. Choose **Crontab → Add Job**. Pick a preset such as **Every 15 minutes** or enter a schedule such as `30 2 * * *` for 02:30 daily.
2. Enter one line with the command and absolute paths. For example, `/opt/jobs/backup-db` must already exist and be executable by this account.
3. Check **Job enabled**, review the schedule and save. Use the pause button to disable a job without losing its command. You can edit or delete individual rows.

Editing requires a UTF-8 crontab. If another process changed it, refresh and reapply your edit to the current version.

## Inspect or adjust a timer

Select a timer to see its service, last and next runs, calendar and startup status. Use **Service logs** for the job’s output and **Timer logs** for scheduling events. Starting or stopping the timer and changing its boot setting are separate actions.

The pencil opens **Calendar schedule**. VaultMonitor checks the expression with `systemd-analyze calendar` and writes an `OnCalendar` override to `/etc/systemd/system/<unit>.timer.d/90-vaultmonitor.conf`. **Restore Original** clears VaultMonitor’s override, leaving the underlying schedule in effect. Use **VM → Backups** to manage the backup job itself.

## Related guides

[Services](../services/README.md) · [Logs](../logs/README.md) · [Virtual machines](../vm/README.md)
