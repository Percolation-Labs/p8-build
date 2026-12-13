"""Reaching origin: a connection that died while the machine slept is given up after a limit, and a slow one is left alone."""
from __future__ import annotations

import os, re

SILENT = 30                       # the seconds a connection may carry nothing before it counts as dead

NETWORK = ("fetch", "push")       # the Git commands of the tool that talk to origin

DEAD = re.compile(r"Operation too slow|timed out|Timeout, server|not responding", re.I)  # how Git and ssh say that nothing came

SSH_URL = re.compile(r"ssh://|[^/:]+:(?!/)|[^/:]+@[^/:]+:")  # ssh://host/path, host:path and user@host:/path

def limit_http() -> None:
    """Git gives up an HTTP transfer that moves less than a byte a second for the limit. A person who set their own
    limit in the environment keeps it."""
    os.environ.setdefault("GIT_HTTP_LOW_SPEED_LIMIT", "1")
    os.environ.setdefault("GIT_HTTP_LOW_SPEED_TIME", str(SILENT))

def over_ssh(url: str) -> bool:
    """Whether Git reaches this address through ssh."""
    return bool(SSH_URL.match(url))

def ssh_with_limit(chosen: str) -> str | None:
    """The ssh command a person chose, or plain ssh, told to give up a host that is silent for the limit. None when
    they chose another program, which may not take the options of ssh, so it runs as they wrote it."""
    command = chosen.strip() or "ssh"
    if os.path.basename(command.split()[0]) != "ssh":
        return None
    return "%s -o ConnectTimeout=%d -o ServerAliveInterval=%d -o ServerAliveCountMax=3" % (command, SILENT, SILENT // 3)
