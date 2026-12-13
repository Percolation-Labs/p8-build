"""Reaching origin: a connection that died while the machine slept is given up after a limit, and a slow one is left alone."""
from __future__ import annotations

import os, re

SILENT = 30                       # the seconds a connection may carry nothing before it counts as dead

NETWORK = ("fetch", "push")       # the Git commands of the tool that talk to origin

DEAD = re.compile(r"Operation too slow|timed out|Timeout, server|not responding", re.I)  # how Git and ssh say that nothing came

# What the tool's own fetches and pushes leave out, on those calls only and never in anyone's configuration: the
# housekeeping Git starts after a fetch (a maintenance or a gc process), and the round of negotiation a push makes
# before it sends. The tool moves a few small objects at a time, so each is a start of Git that buys nothing.
OWN = ("-c", "maintenance.auto=false", "-c", "gc.auto=0", "-c", "push.negotiate=false")

CHANNELS = "refs/heads/p8-"       # the branches of the tool's own channels: the board, the signal. None is the trunk.

SSH_URL = re.compile(r"ssh://|[^/:]+:(?!/)|[^/:]+@[^/:]+:")  # ssh://host/path, host:path and user@host:/path

def limit_http() -> None:
    """Git gives up an HTTP transfer that moves less than a byte a second for the limit. A person who set their own
    limit in the environment keeps it."""
    os.environ.setdefault("GIT_HTTP_LOW_SPEED_LIMIT", "1")
    os.environ.setdefault("GIT_HTTP_LOW_SPEED_TIME", str(SILENT))

def channels_only(a: tuple[str, ...]) -> bool:
    """Whether a push writes on origin nothing but the tool's own channels, each named in full."""
    named = [x for x in a[1:] if not x.startswith("-")][1:]  # what follows the remote
    written = [x.lstrip("+").rpartition(":")[2] for x in named]
    return bool(written) and all(w.startswith(CHANNELS) for w in written)

SECTION = re.compile(r'\s*\[\s*(\S+)(?:\s+"((?:[^"\\]|\\.)*)")?\s*\]')  # [remote "origin"], as Git's config writes it

URL = re.compile(r"\s*url\s*=\s*([^\s;#]+)\s*$", re.I)  # a url = line with a plain value

def origin_in(config: str) -> str | None:
    """The address a config file gives the remote origin, where Git would use it as written. None when the file does
    not say, or rewrites addresses (insteadOf), since only Git then knows: the caller asks Git."""
    inside, found = False, None
    for line in config.splitlines():
        head = SECTION.match(line)
        inside = bool(head and head.group(1).lower() == "remote" and head.group(2) == "origin") if head else inside
        url = URL.match(line) if inside else None
        found = found or (url.group(1) if url else None)
    return None if "insteadof" in config.lower() else found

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
