[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Docker

The **Containers** tab lists published ports, health, CPU and memory. Select a row to inspect the container and its latest logs. Statistics are sampled while Docker or a container inspector is open. Up to 60 recent samples per container stay in memory.

![Running containers with published ports, CPU, memory and the MySQL inspector](../screenshots/docker.png)

## Run or inspect a container

1. Check that the SSH account can access Docker. Install missing components through [Packages](../packages/README.md) if offered.
2. Choose **Containers → Create container** or use the plus beside an image. Set the name, image, network, restart policy, TCP/UDP ports, named volumes, variables and command. Each command line represents one argument.
3. Check port bindings. New bindings default to server loopback (`127.0.0.1`). Clearing this option exposes the port on all IPv4 interfaces. Review the summary before creating the container. Docker may pull the image and create volumes.
4. Verify the state and health check. A failed start can leave a stopped container. Open its logs, use its shell or select **Container files** in **⋯** for read-only access to directories and UTF-8 previews up to 512 KB.

The globe opens a published HTTP or HTTPS port on the server’s address. A port bound only to remote loopback needs a separate way to reach it.

## Compose projects

Use the server’s `docker compose` plugin, Python 3 and an account with access to the project files.

1. Select a discovered project or choose **Open project** and enter its name and absolute YAML path. **New project** offers Nginx and Redis templates or a YAML file from the Mac. Supply referenced files and environment files separately on the server.
2. Edit the YAML or `.env`. The editor displays raw text, including secrets. Validate the draft against the project’s other files, then review the diff. Saving checks `docker compose config --quiet` again and attempts to undo the write if validation fails.
3. Choose **Start / apply** to deploy the saved project. Inspect service status and logs. Pulling images, restarting and stopping services are separate actions.

Updating Compose uses `up -d --pull always --wait` with a wait of up to 120 seconds. Updating one service adds `--no-deps`. A failed Compose deployment has no automatic rollback.

## Images and standalone updates

- In **Images**, check tags against their registries. An unavailable registry or incomplete manifest leaves the result unknown.
- **⋯ → Update container** pulls the tag and skips replacement if the image ID is unchanged. Applying environment variable changes recreates the container with its current image. Variable values are hidden until revealed. These operations need Python 3 and access to the server’s local Docker socket.
- The old instance stays stopped under a name ending in `-vm-old-…` with auto-restart disabled. If it was running, VaultMonitor starts the replacement, checks it for up to 120 seconds and attempts to return to the previous instance on failure. Verify the application before removing the old container.

**Back up application data first.** A replacement reuses volumes and bind mounts. Returning to the previous container cannot undo writes there, including database migrations. Changes in the old writable layer stay with that instance.

## Clean up

Review **Volumes** and **Networks** before opening **Containers → Clean up**. Select individual resources and verify the estimates. An unused volume may still contain needed data. Removing a container loses its writable layer. The app checks the selection against a fresh inventory before removing anything. Refresh if an object changed.

## Related guides

[Files](../files/README.md) · [Logs](../logs/README.md) · [Change History](../history/README.md) · [Network](../network/README.md) · [Web Servers](../web-servers/README.md)
