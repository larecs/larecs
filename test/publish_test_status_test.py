"""Verify the PR report when GitHub leaves test step conclusions stale."""

import unittest
from unittest.mock import patch

from scripts import publish_test_status


class PublishTestStatusTest(unittest.TestCase):
    def test_started_runtime_and_compile_steps_in_failed_job(self):
        repository = "repos/larecs/larecs"
        jobs = [{
            "jobs": [{
                "id": 42,
                "name": "Build and test (ubuntu-latest)",
                "html_url": "https://github.com/larecs/larecs/actions/runs/1/job/42",
                "run_attempt": 1,
                "conclusion": "failure",
                "steps": [
                    {"name": name, "status": "in_progress", "conclusion": None}
                    for name in ("Run tests", "Run compile tests")
                ],
            }],
        }]
        with (
            patch.dict(publish_test_status.os.environ, {
                "GITHUB_SERVER_URL": "https://github.com",
                "GITHUB_REPOSITORY": "larecs/larecs",
            }),
            patch.object(publish_test_status, "api", side_effect=[jobs, [[]]]),
        ):
            body = publish_test_status.render_status(repository, "1", "abc1234")

        self.assertIn("| Outcome unavailable | Outcome unavailable |", body)
