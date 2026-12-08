"""Annotate Larecs compile fixtures reported as known failures in GitHub CI."""

import re
import sys
from pathlib import Path


def escape_command(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def annotate_known_failures(log: Path) -> None:
    root = Path(__file__).resolve().parents[1]
    fixtures = root / "test" / "compile"
    fixture = None
    with log.open(encoding="utf-8", errors="replace") as stream:
        for raw_line in stream:
            line = re.sub(r"\x1b\[[0-9;]*m", "", raw_line.rstrip("\r\n"))
            heading = re.fullmatch(r"=== (.+) ===", line)
            if heading:
                fixture = (root / heading[1]).resolve()
                continue
            if not line.startswith("result: "):
                continue
            result = line.removeprefix("result: ")
            if (
                result.startswith("KNOWN-FAILURE ")
                and fixture is not None
                and fixture.is_relative_to(fixtures)
                and fixture.suffix == ".mojo"
                and fixture.is_file()
            ):
                reason = result.removeprefix("KNOWN-FAILURE ")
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
            fixture = None


if __name__ == "__main__":
    annotate_known_failures(Path(sys.argv[1]))
