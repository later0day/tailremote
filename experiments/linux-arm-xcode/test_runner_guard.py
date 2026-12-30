"""Synthetic tests of the actual new runner guard; no SDK or setup execution."""
import copy
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parent
sys.path.insert(0, str(SOURCE))
import prepare

if Path(prepare.__file__).resolve() != SOURCE / "prepare.py":
    raise RuntimeError("The real versioned prepare.py must be loaded")

HEAD = "1" * 40
EVENT_MERGE = "2" * 40
PAYLOAD_MERGE = "3" * 40
TREE = "4" * 40
REPOSITORY = {"full_name": "later0day/tailremote", "private": False, "fork": True}


def pr_event():
    return {"repository": copy.deepcopy(REPOSITORY), "number": 4, "action": "synchronize",
            "pull_request": {"number": 4, "merge_commit_sha": PAYLOAD_MERGE,
                             "head": {"repo": copy.deepcopy(REPOSITORY),
                                      "ref": "experiment/linux-arm-xcode-20261231", "sha": HEAD},
                             "base": {"repo": copy.deepcopy(REPOSITORY),
                                      "ref": "fix/global-findings-20261229", "sha": "5" * 40}},
            "unselected": {"synthetic_private_value": "not-for-identity"}}


class RunnerGuardTests(unittest.TestCase):
    def invoke(self, payload=None, env_delta=None, actual_head=HEAD,
               system="Linux", arch="aarch64", release=None):
        if payload is None:
            payload = pr_event()
        with tempfile.TemporaryDirectory() as tmp:
            event_file = Path(tmp) / "event.json"
            event_file.write_text(json.dumps(payload))
            env = {"RUNNER_ENVIRONMENT": "github-hosted", "GITHUB_REPOSITORY": "later0day/tailremote",
                   "GITHUB_WORKSPACE": str(prepare.REPO), "GITHUB_EVENT_PATH": str(event_file),
                   "GITHUB_EVENT_NAME": "pull_request", "GITHUB_REF": "refs/pull/4/merge",
                   "GITHUB_SHA": EVENT_MERGE}
            env.update(env_delta or {})

            def git(*args, **kwargs):
                if args == ("git", "rev-parse", "HEAD"):
                    return actual_head
                if args == ("git", "rev-parse", "HEAD^{tree}"):
                    return TREE
                raise AssertionError("Unexpected subprocess: " + repr(args))

            with patch.dict(os.environ, env, clear=True), \
                 patch.object(prepare.platform, "system", return_value=system), \
                 patch.object(prepare.platform, "machine", return_value=arch), \
                 patch.object(prepare.platform, "freedesktop_os_release", return_value=release or {"ID": "ubuntu", "VERSION_ID": "24.04"}), \
                 patch.object(prepare, "command", side_effect=git):
                before = dict(os.environ)
                try:
                    return prepare.runner_guard()
                finally:
                    self.assertEqual(dict(os.environ), before, "Guard must not overwrite GitHub context")

    def test_pr4_synchronize_accepted_and_identity_distinguished(self):
        value = self.invoke()
        self.assertEqual(value["checkoutSHA"], HEAD)
        self.assertEqual(value["checkoutTree"], TREE)
        self.assertEqual(value["eventGithubSHA"], EVENT_MERGE)
        self.assertEqual(value["eventPayloadMergeSHA"], PAYLOAD_MERGE)
        self.assertNotIn("not-for-identity", json.dumps(value))
        self.assertNotIn("repository", value)

    def test_pr4_opened_accepted(self):
        event = pr_event(); event["action"] = "opened"
        self.assertEqual(self.invoke(event)["prNumber"], 4)

    def test_manual_exact_ref_and_sha_accepted(self):
        value = self.invoke({"repository": REPOSITORY}, {
            "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_SHA": HEAD,
            "GITHUB_REF": "refs/heads/experiment/linux-arm-xcode-20261231"})
        self.assertIsNone(value["prNumber"])
        self.assertEqual(value["checkoutSHA"], value["eventGithubSHA"])

    def test_wrong_pr_rejected(self):
        event = pr_event(); event["number"] = 5
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_wrong_inner_pr_number_rejected(self):
        event = pr_event(); event["pull_request"]["number"] = 5
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_unsubscribed_action_rejected(self):
        event = pr_event(); event["action"] = "reopened"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_push_or_target_event_rejected(self):
        for name in ("push", "pull_request_target", "create"):
            with self.subTest(name=name), self.assertRaises(RuntimeError):
                self.invoke(env_delta={"GITHUB_EVENT_NAME": name})

    def test_other_repository_env_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(env_delta={"GITHUB_REPOSITORY": "other/tailremote"})

    def test_other_event_repository_rejected(self):
        event = pr_event(); event["repository"]["full_name"] = "other/tailremote"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_private_repository_rejected(self):
        event = pr_event(); event["repository"]["private"] = True
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_external_fork_head_rejected(self):
        event = pr_event(); event["pull_request"]["head"]["repo"]["full_name"] = "external/tailremote"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_foreign_base_repository_rejected(self):
        event = pr_event(); event["pull_request"]["base"]["repo"]["full_name"] = "external/tailremote"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_head_branch_rejected(self):
        event = pr_event(); event["pull_request"]["head"]["ref"] = "main"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_base_branch_rejected(self):
        event = pr_event(); event["pull_request"]["base"]["ref"] = "main"
        with self.assertRaises(RuntimeError): self.invoke(event)

    def test_wrong_pr_ref_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(env_delta={"GITHUB_REF": "refs/pull/4/head"})

    def test_actual_checkout_mismatch_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(actual_head="6" * 40)

    def test_manual_wrong_ref_rejected(self):
        with self.assertRaises(RuntimeError):
            self.invoke({"repository": REPOSITORY}, {"GITHUB_EVENT_NAME": "workflow_dispatch",
                        "GITHUB_SHA": HEAD, "GITHUB_REF": "refs/heads/main"})

    def test_manual_sha_mismatch_rejected(self):
        with self.assertRaises(RuntimeError):
            self.invoke({"repository": REPOSITORY}, {"GITHUB_EVENT_NAME": "workflow_dispatch",
                        "GITHUB_SHA": EVENT_MERGE,
                        "GITHUB_REF": "refs/heads/experiment/linux-arm-xcode-20261231"})

    def test_non_arm_linux_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(arch="x86_64")

    def test_mac_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(system="Darwin", arch="arm64")

    def test_self_hosted_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(env_delta={"RUNNER_ENVIRONMENT": "self-hosted"})

    def test_other_ubuntu_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(release={"ID": "ubuntu", "VERSION_ID": "22.04"})

    def test_other_workspace_rejected(self):
        with self.assertRaises(RuntimeError): self.invoke(env_delta={"GITHUB_WORKSPACE": "/nonexistent/synthetic"})


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(RunnerGuardTests)
    expected = 23
    if suite.countTestCases() != expected:
        print("HOST_GUARD_RESULT: expected 23 explicitly loaded synthetic guard cases", file=sys.stderr)
        raise SystemExit(1)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    summary = {"suite": "host-only synthetic runner_guard", "expected": expected,
               "testsRun": result.testsRun, "failures": len(result.failures),
               "errors": len(result.errors), "skipped": len(result.skipped),
               "darwinXCTest": False, "nativeCTest": False}
    print("HOST_GUARD_RESULT: " + json.dumps(summary, sort_keys=True), flush=True)
    raise SystemExit(0 if result.testsRun == expected and not result.skipped and result.wasSuccessful() else 1)
