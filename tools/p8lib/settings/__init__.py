"""The choices a team makes. Skills read them, the tool enforces them.

Uses: gitio, record.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    config_path(root: str | None=None) -> str
        Where the settings of a project are kept.
    raw_config(root: str | None=None) -> Json
        The settings file as it is written, or nothing if the project has none.
    setting(key: str, root: str | None=None) -> Json
        The value of one setting, or its default.
    cmd_settings(a: Args) -> None
        Every setting with its value, what it means and what enforces it.
    cmd_set(a: Args) -> None
        Change one setting.
"""
from p8 import (  # noqa: F401
    PARAMS,
    config_path,
    raw_config,
    setting,
    cmd_settings,
    cmd_set)
