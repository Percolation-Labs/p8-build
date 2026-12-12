import time
from typing import Any


class SystemClock:
    def now(self) -> float:
        return time.time()


class MemoryLog:
    def __init__(self) -> None:
        self.events: list[tuple[str, dict[str, Any]]] = []

    def event(self, name: str, **fields: Any) -> None:
        self.events.append((name, fields))
