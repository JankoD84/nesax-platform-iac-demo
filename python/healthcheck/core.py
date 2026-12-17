"""Health checks and JSON report construction."""

from __future__ import annotations

import shutil
import socket
import subprocess
from collections.abc import Callable, Sequence
from dataclasses import asdict, dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Literal

Status = Literal["ok", "warning", "critical"]
ServiceRunner = Callable[..., subprocess.CompletedProcess[str]]
_STATUS_WEIGHT: dict[Status, int] = {"ok": 0, "warning": 1, "critical": 2}


@dataclass(frozen=True)
class CheckResult:
    """Result of one health check."""

    name: str
    status: Status
    message: str
    details: dict[str, Any]

    def to_dict(self) -> dict[str, Any]:
        """Return a JSON-serializable representation."""
        return asdict(self)


def _status_for_percentage(value: float, warning: float, critical: float) -> Status:
    if not 0 <= warning < critical <= 100:
        raise ValueError("Thresholds must satisfy 0 <= warning < critical <= 100")
    if value >= critical:
        return "critical"
    if value >= warning:
        return "warning"
    return "ok"


def check_disk(path: str = "/", warning: float = 80, critical: float = 90) -> CheckResult:
    """Check disk usage for a mounted path."""
    usage = shutil.disk_usage(path)
    if usage.total <= 0:
        raise ValueError(f"Disk reports a non-positive size: {path}")
    used_percent = usage.used / usage.total * 100
    status = _status_for_percentage(used_percent, warning, critical)
    return CheckResult(
        name=f"disk:{path}",
        status=status,
        message=f"Disk usage for {path} is {used_percent:.1f}%",
        details={
            "path": path,
            "total_bytes": usage.total,
            "used_bytes": usage.used,
            "free_bytes": usage.free,
            "used_percent": round(used_percent, 2),
        },
    )


def parse_meminfo(text: str) -> dict[str, int]:
    """Parse Linux /proc/meminfo and convert kB values to bytes."""
    values: dict[str, int] = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 2 or not parts[0].endswith(":"):
            continue
        value = int(parts[1])
        if len(parts) >= 3 and parts[2] == "kB":
            value *= 1024
        values[parts[0][:-1]] = value
    return values


def read_meminfo(path: Path = Path("/proc/meminfo")) -> dict[str, int]:
    """Read memory counters from Linux procfs."""
    return parse_meminfo(path.read_text(encoding="utf-8"))


def check_memory(warning: float = 80, critical: float = 90) -> CheckResult:
    """Check memory usage based on MemTotal and MemAvailable."""
    values = read_meminfo()
    total = values["MemTotal"]
    available = values.get(
        "MemAvailable",
        values.get("MemFree", 0) + values.get("Buffers", 0) + values.get("Cached", 0),
    )
    if total <= 0:
        raise ValueError("MemTotal must be positive")
    if available < 0 or available > total:
        raise ValueError("MemAvailable must be between zero and MemTotal")
    used = total - available
    used_percent = used / total * 100
    status = _status_for_percentage(used_percent, warning, critical)
    return CheckResult(
        name="memory",
        status=status,
        message=f"Memory usage is {used_percent:.1f}%",
        details={
            "total_bytes": total,
            "available_bytes": available,
            "used_bytes": used,
            "used_percent": round(used_percent, 2),
        },
    )


def check_service(name: str, runner: ServiceRunner = subprocess.run) -> CheckResult:
    """Check a systemd service without changing its state."""
    if not name.strip():
        raise ValueError("Service name must not be empty")
    try:
        completed = runner(
            ["systemctl", "is-active", name],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return CheckResult(
            name=f"service:{name}",
            status="critical",
            message=f"Unable to query service {name}: {type(exc).__name__}",
            details={"service": name, "error": type(exc).__name__},
        )

    state = completed.stdout.strip() or completed.stderr.strip() or "unknown"
    status: Status = "ok" if completed.returncode == 0 else "critical"
    return CheckResult(
        name=f"service:{name}",
        status=status,
        message=f"Service {name} is {state}",
        details={"service": name, "state": state, "returncode": completed.returncode},
    )


def overall_status(checks: Sequence[CheckResult]) -> Status:
    """Aggregate checks using the highest severity."""
    if not checks:
        return "ok"
    return max(checks, key=lambda check: _STATUS_WEIGHT[check.status]).status


def run_checks(
    disk_path: str,
    services: Sequence[str],
    warning: float,
    critical: float,
) -> list[CheckResult]:
    """Run disk, memory, and requested service checks."""
    checks = [
        check_disk(disk_path, warning, critical),
        check_memory(warning, critical),
    ]
    checks.extend(check_service(service) for service in services)
    return checks


def build_report(checks: Sequence[CheckResult]) -> dict[str, Any]:
    """Build the versioned JSON health report."""
    return {
        "schema_version": 1,
        "generated_at": datetime.now(UTC).isoformat(),
        "hostname": socket.gethostname(),
        "overall_status": overall_status(checks),
        "checks": [check.to_dict() for check in checks],
    }
