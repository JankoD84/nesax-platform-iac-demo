from __future__ import annotations

import subprocess
from types import SimpleNamespace
from unittest.mock import Mock

import pytest
from healthcheck.core import (
    CheckResult,
    check_disk,
    check_memory,
    check_service,
    overall_status,
    parse_meminfo,
)


def test_check_disk_ok(monkeypatch: pytest.MonkeyPatch) -> None:
    disk_usage = Mock(return_value=SimpleNamespace(total=1000, used=400, free=600))
    monkeypatch.setattr("healthcheck.core.shutil.disk_usage", disk_usage)

    result = check_disk("/demo")

    assert result.status == "ok"
    assert result.details["used_percent"] == 40.0
    disk_usage.assert_called_once_with("/demo")


def test_check_disk_warning(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(
        "healthcheck.core.shutil.disk_usage",
        Mock(return_value=SimpleNamespace(total=1000, used=850, free=150)),
    )

    assert check_disk().status == "warning"


def test_check_disk_critical(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(
        "healthcheck.core.shutil.disk_usage",
        Mock(return_value=SimpleNamespace(total=1000, used=950, free=50)),
    )

    assert check_disk().status == "critical"


def test_parse_meminfo_converts_kib_to_bytes() -> None:
    values = parse_meminfo("MemTotal:       1024 kB\nHugePages_Total:       2\n")

    assert values["MemTotal"] == 1024 * 1024
    assert values["HugePages_Total"] == 2


def test_check_memory_uses_available_memory(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(
        "healthcheck.core.read_meminfo",
        Mock(return_value={"MemTotal": 1000, "MemAvailable": 50}),
    )

    result = check_memory()

    assert result.status == "critical"
    assert result.details["used_percent"] == 95.0


def test_check_memory_rejects_inconsistent_values(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(
        "healthcheck.core.read_meminfo",
        Mock(return_value={"MemTotal": 1000, "MemAvailable": 1001}),
    )

    with pytest.raises(ValueError, match="MemAvailable"):
        check_memory()


def test_check_service_active() -> None:
    runner = Mock(return_value=subprocess.CompletedProcess([], 0, "active\n", ""))

    result = check_service("demo.service", runner=runner)

    assert result.status == "ok"
    assert result.details["state"] == "active"
    runner.assert_called_once_with(
        ["systemctl", "is-active", "demo.service"],
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )


def test_check_service_inactive() -> None:
    runner = Mock(return_value=subprocess.CompletedProcess([], 3, "inactive\n", ""))

    assert check_service("demo.service", runner=runner).status == "critical"


def test_check_service_query_failure() -> None:
    runner = Mock(side_effect=FileNotFoundError("systemctl"))

    result = check_service("demo.service", runner=runner)

    assert result.status == "critical"
    assert result.details["error"] == "FileNotFoundError"


def test_overall_status_uses_highest_severity() -> None:
    checks = [
        CheckResult("ok-check", "ok", "ok", {}),
        CheckResult("critical-check", "critical", "critical", {}),
        CheckResult("warning-check", "warning", "warning", {}),
    ]

    assert overall_status(checks) == "critical"


def test_invalid_thresholds_are_rejected() -> None:
    with pytest.raises(ValueError, match="Thresholds"):
        check_disk(warning=90, critical=80)
