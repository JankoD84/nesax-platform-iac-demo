"""Command-line interface for the health checker."""

from __future__ import annotations

import argparse
import json
import sys
from collections.abc import Sequence

from healthcheck.core import build_report, run_checks

EXIT_CODES = {"ok": 0, "warning": 1, "critical": 2}
ERROR_EXIT_CODE = 3


def build_parser() -> argparse.ArgumentParser:
    """Create the CLI argument parser."""
    parser = argparse.ArgumentParser(description="Run read-only infrastructure health checks.")
    parser.add_argument("--disk-path", default="/", help="Mounted path to check (default: /).")
    parser.add_argument(
        "--service",
        action="append",
        default=[],
        metavar="NAME",
        help="systemd service to check; repeat for multiple services.",
    )
    parser.add_argument("--warning", type=float, default=80, help="Warning usage threshold.")
    parser.add_argument("--critical", type=float, default=90, help="Critical usage threshold.")
    parser.add_argument("--pretty", action="store_true", help="Pretty-print JSON output.")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    """Run checks, print JSON, and return a monitoring-friendly exit code."""
    args = build_parser().parse_args(argv)
    try:
        checks = run_checks(args.disk_path, args.service, args.warning, args.critical)
        report = build_report(checks)
    except (KeyError, OSError, ValueError) as exc:
        error = {"schema_version": 1, "overall_status": "error", "error": str(exc)}
        print(json.dumps(error, sort_keys=True), file=sys.stderr)
        return ERROR_EXIT_CODE

    print(json.dumps(report, indent=2 if args.pretty else None, sort_keys=True))
    return EXIT_CODES[report["overall_status"]]
