from __future__ import annotations

import json

import pytest
from healthcheck.cli import main
from healthcheck.core import CheckResult


def test_cli_outputs_json_and_success_exit_code(
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    checks = [CheckResult("disk:/", "ok", "healthy", {"used_percent": 10})]
    monkeypatch.setattr("healthcheck.cli.run_checks", lambda *args: checks)
    monkeypatch.setattr("healthcheck.core.socket.gethostname", lambda: "demo-host")

    exit_code = main([])

    assert exit_code == 0
    output = json.loads(capsys.readouterr().out)
    assert output["overall_status"] == "ok"
    assert output["hostname"] == "demo-host"
    assert output["checks"][0]["name"] == "disk:/"


def test_cli_returns_warning_exit_code(
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    checks = [CheckResult("memory", "warning", "high", {})]
    monkeypatch.setattr("healthcheck.cli.run_checks", lambda *args: checks)

    assert main(["--pretty"]) == 1
    assert json.loads(capsys.readouterr().out)["overall_status"] == "warning"


def test_cli_returns_error_exit_code_and_json_stderr(
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    def fail_checks(*args: object) -> None:
        raise OSError("demo failure")

    monkeypatch.setattr("healthcheck.cli.run_checks", fail_checks)

    assert main([]) == 3
    captured = capsys.readouterr()
    assert captured.out == ""
    assert json.loads(captured.err)["overall_status"] == "error"
