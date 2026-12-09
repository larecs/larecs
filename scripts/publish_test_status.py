"""Publish the Larecs test results on the PR conversation."""

import json
import os
import re
import subprocess
from pathlib import Path

MARKER = "<!-- larecs-test-status -->"
STEP_STATUS = {
    "success": "✅ Passed",
    "failure": "❌ Failed",
    "cancelled": "Cancelled",
    "skipped": "Skipped",
    "unknown": "Outcome unavailable",
}


def api(path: str, *args: str):
    return json.loads(
        subprocess.check_output(["gh", "api", path, *args], text=True)
    )


def step_conclusion(job: dict, name: str) -> str | None:
    for step in job["steps"]:
        if step["name"] != name:
            continue
        # Actions can leave a started step in progress after the job finishes.
        # The test steps have no continue-on-error, so a successful job proves
        # that a started test step passed.
        if step["conclusion"] is None and step["status"] == "in_progress":
            return "success" if job["conclusion"] == "success" else "unknown"
        return step["conclusion"]
    return None


def render_status(repository: str, run_id: str, head: str) -> str:
    jobs = {}
    job_pages = api(
        f"{repository}/actions/runs/{run_id}/jobs?filter=all", "--paginate", "--slurp"
    )
    for page in job_pages:
        for job in page["jobs"]:
            match = re.fullmatch(r"Build and test \(([^)]+)\)", job["name"])
            if match:
                platform = match[1]
                if (
                    platform not in jobs
                    or job["run_attempt"] > jobs[platform]["run_attempt"]
                ):
                    jobs[platform] = job

    url = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}"
    lines = [MARKER, "### Test status", ""]
    failures = set()
    compile_ran = False
    if jobs:
        lines += [
            "| Platform | Runtime tests | Compile fixtures |",
            "| --- | --- | --- |",
        ]
        for platform, job in sorted(jobs.items()):
            runtime = STEP_STATUS.get(step_conclusion(job, "Run tests"), "Not run")
            compile_result = step_conclusion(job, "Run compile tests")
            compile_status = STEP_STATUS.get(compile_result, "Not run")
            lines.append(
                f"| [{platform}]({job['html_url']}) | {runtime} | {compile_status} |"
            )
            if compile_result in {"success", "failure", "unknown"}:
                compile_ran = True
                pages = api(
                    f"{repository}/check-runs/{job['id']}/annotations",
                    "--paginate",
                    "--slurp",
                )
                for page in pages:
                    for annotation in page:
                        if (
                            annotation["title"] == "Known compile failure"
                            and annotation["annotation_level"] == "warning"
                            and re.fullmatch(
                                r"test/compile/[\w/.-]+\.mojo", annotation["path"]
                            )
                        ):
                            failures.add((annotation["path"], annotation["start_line"]))
    else:
        lines.append("The runtime and compile suites did not run.")

    if compile_ran:
        label = "known compile failure" if len(failures) == 1 else "known compile failures"
        prefix = "⚠️ " if failures else ""
        lines[3:3] = [f"**{prefix}{len(failures)} {label}**", ""]
        if failures:
            lines.append("")
        for path, number in sorted(failures):
            lines.append(f"- [`{path}`]({url}/blob/{head}/{path}#L{number})")
    lines += ["", f"[Workflow run]({url}/actions/runs/{run_id}) for `{head[:7]}`."]
    return "\n".join(lines)


def main() -> None:
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    number = event["pull_request"]["number"]
    head = event["pull_request"]["head"]["sha"]
    repository = f"repos/{os.environ['GITHUB_REPOSITORY']}"
    body = render_status(repository, os.environ["GITHUB_RUN_ID"], head)

    comments = f"{repository}/issues/{number}/comments"
    existing = next(
        (
            comment
            for page in api(comments, "--paginate", "--slurp")
            for comment in page
            if comment["user"]["login"] == "github-actions[bot]"
            and comment["body"].startswith(MARKER)
        ),
        None,
    )
    pr = api(f"{repository}/pulls/{number}")
    if pr["state"] != "open" or pr["head"]["sha"] != head:
        return
    if existing is None:
        api(comments, "--method", "POST", "-f", f"body={body}")
    elif existing["body"] != body:
        api(
            f"{repository}/issues/comments/{existing['id']}",
            "--method",
            "PATCH",
            "-f",
            f"body={body}",
        )


if __name__ == "__main__":
    main()
