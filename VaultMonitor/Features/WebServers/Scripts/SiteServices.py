"""Generate and start only the processes reviewed for this website."""

UNIT_DIR = Path("/etc/systemd/system")


def systemctl(*args):
    checked(["systemctl", "--no-ask-password", *args], "SERVICE")


class SiteServices:
    def __init__(self, plan, *, render_only=False):
        self.files, self.enabled = {}, []
        self.group = "vaultmonitor-" + plan.domain
        self.supervised = plan.opt.get("processManager", "systemd") == "supervisor"
        commands = {}
        env = {}
        if plan.kind == "node":
            commands["node"] = str(NODE_BINARY) + " " + plan.opt["entry"]
            env = dict(NODE_ENV="production", HOST="127.0.0.1", PORT=plan.opt["port"])
        elif plan.kind == "laravel":
            cli = str(PHP_BIN / ("php" + plan.version)) + " artisan "
            if plan.opt.get("queue", True):
                commands["queue"] = cli + "queue:work --sleep=3 --tries=3 --max-time=3600"
            if plan.opt.get("scheduler", True):
                commands["scheduler"] = cli + ("schedule:work" if self.supervised else "schedule:run")
        if not commands:
            return
        # Refuse to start a second copy under another manager.
        config = SUPERVISOR_DIR / (self.group + ".conf")
        if not render_only:
            config_require(not os.path.lexists(config), "SUPERVISOR_EXISTS")
            for name in commands:
                unit = self.group + "-" + name
                for suffix in ((".service", ".timer") if name == "scheduler" else (".service",)):
                    config_require(not any(os.path.lexists(folder / (unit + suffix)) for folder in
                                   (UNIT_DIR, Path("/usr/lib/systemd/system"), Path("/run/systemd/system"))), "SERVICE")
        if self.supervised:
            if not render_only:
                config_require(shutil.which("supervisorctl") and supervisor_running(), "SUPERVISOR")
            programs = []
            for name, command in commands.items():
                program = self.group + "-" + name
                self.enabled.append(program)
                environment = dict(USER=plan.user, HOME=str(plan.root), **env)
                variables = ",".join(f'{key}="{value}"' for key, value in environment.items())
                programs.append(f"""[program:{program}]
directory={plan.root}
command={command}
user={plan.user}
environment={variables}
autostart=true
autorestart=true
startsecs=1
stopasgroup=true
killasgroup=true
stopwaitsecs={3600 if name == "queue" else 10}
""")
            programs.append(f"[group:{self.group}]\nprograms={','.join(self.enabled)}\n")
            self.files[config] = "\n".join(programs)
        else:
            for name, command in commands.items():
                self.systemd_unit(plan, name, command, env)

    def systemd_unit(self, plan, name, command, env):
        unit = self.group + "-" + name
        timer = name == "scheduler"
        environment = "Environment=" + " ".join(f"{key}={value}" for key, value in env.items()) + "\n" if env else ""
        group = f"Group={plan.pool_identity.gid}\n" if plan.pool_identity else ""
        startup = "Type=oneshot\n" if timer else "Restart=always\nRestartSec=5\n\n[Install]\nWantedBy=multi-user.target\n"
        self.files[UNIT_DIR / (unit + ".service")] = f"""[Unit]
Description=VaultMonitor {plan.domain} {name}
After=network.target

[Service]
User={plan.user}
{group}WorkingDirectory={plan.root}
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
{environment}ExecStart={command}
{startup}"""
        if timer:
            self.files[UNIT_DIR / (unit + ".timer")] = """[Unit]
Description=Run the Laravel scheduler every minute

[Timer]
OnCalendar=*-*-* *:*:00
AccuracySec=1s

[Install]
WantedBy=timers.target
"""
        self.enabled.append(unit + (".timer" if timer else ".service"))

    def activate(self, setup):
        if not self.files:
            return
        if self.supervised:
            setup.undo.callback(supervisorctl, "reread")
        else:
            setup.undo.callback(systemctl, "daemon-reload")
        for path, data in self.files.items():
            setup.install(path, data)
        if self.supervised:
            # Never run a global 'update' or restart unrelated programs.
            changes = supervisorctl("reread").splitlines()
            config_require(self.group + ": available" in changes, "SUPERVISOR_EXISTS")
            added = supervisorctl("add", self.group).splitlines()
            config_require(self.group + ": added process group" in added, "SUPERVISOR_EXISTS")
            setup.undo.callback(self.remove_group)
            self.check_group()
        else:
            systemctl("daemon-reload")
            for unit in self.enabled:
                setup.undo.callback(systemctl, "disable", "--now", unit)
                systemctl("enable", "--now", unit)
                systemctl("is-active", "--quiet", unit)

    def check_group(self):
        expected = {self.group + ":" + name for name in self.enabled}
        for _ in range(20):
            rows = supervisor_processes(self.group + ":*")
            if {row["id"] for row in rows if row["state"] == "RUNNING"} == expected:
                return
            if any(row["state"] in ("FATAL", "STOPPED") for row in rows):
                break
            time.sleep(0.25)
        config_require(False, "SUPERVISOR_START")

    def remove_group(self):
        # A failed startup can leave some members stopped already.
        supervisorctl("stop", self.group + ":*", check=False, timeout=120)
        supervisorctl("remove", self.group)
