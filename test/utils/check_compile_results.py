"""Validate known compile failures and annotate them in GitHub CI."""

import os
import re
import sys
from pathlib import Path


def escape_command(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def check_known_failures(log: Path) -> int:
    root = Path(__file__).resolve().parents[1]
    fixtures = root / "compile"
    failed = False
    fixture = None
    annotations = os.environ.get("LARECS_ANNOTATE_COMPILE_FAILURES") == "1"
    with log.open(encoding="utf-8", errors="replace") as stream:
        for raw_line in stream:
            line = re.sub(r"\x1b\[[0-9;]*m", "", raw_line.rstrip("\r\n"))
            heading = re.fullmatch(r"=== (.+) ===", line)
            if heading:
                fixture = Path(heading[1]).resolve()
                expects_rejection = False
                compiled = False
                continue
            if line.startswith("expect: COMPILE-FAIL "):
                expects_rejection = True
            if line.startswith("compile: XPASS exit=0 "):
                compiled = True
            if not line.startswith("result: "):
                continue
            result = line.removeprefix("result: ")
            if result.startswith("KNOWN-FAILURE ") and fixture is not None:
                if expects_rejection and not compiled:
                    failed = True
                    print(
                        f"{fixture}: expected successful compilation for this known failure, "
                        "but the compiler rejected the fixture with a different diagnostic",
                        file=sys.stderr,
                    )
                elif (
                    annotations
                    and fixture.is_relative_to(fixtures)
                    and fixture.suffix == ".mojo"
                    and fixture.is_file()
                ):
                    annotate(fixture, root.parent, result.removeprefix("KNOWN-FAILURE "))
            fixture = None
    return int(failed)


def annotate(fixture: Path, root: Path, reason: str) -> None:
    for number, source in enumerate(
        fixture.read_text(encoding="utf-8").splitlines(), start=1
    ):
        if source.lstrip().startswith("# KNOWN-FAILURE:"):
            path = escape_command(fixture.relative_to(root).as_posix())
            path = path.replace(":", "%3A").replace(",", "%2C")
            print(
                f"::warning file={path},line={number},title=Known compile failure::"
                f"{escape_command(reason)}"
            )
            break


if __name__ == "__main__":
    sys.exit(check_known_failures(Path(sys.argv[1])))
