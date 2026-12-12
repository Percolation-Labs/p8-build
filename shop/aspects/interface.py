"""Aspect contracts. Aspects cut across every module and are passed in, never imported as globals."""
from typing import Any, Protocol


class Clock(Protocol):
    def now(self) -> float:
        """Seconds since the epoch."""
        ...


class Log(Protocol):
    def event(self, name: str, **fields: Any) -> None:
        """Record one named event with its fields."""
        ...
