import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import margin_remote as remote


class WorkspaceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / "notes"
        self.root.mkdir()
        self.file = self.root / "plan.md"
        self.file.write_bytes(b"\xef\xbb\xbfhello\r\n")
        self.workspace = remote.Workspace(self.root, write=True, editor=None)

    def test_write_requires_current_revision_and_preserves_format(self):
        doc = self.workspace.call("read", {"path": "plan.md"})
        self.assertEqual(doc["text"], "hello\n")
        change = {"path": "plan.md", "revision": doc["revision"], "text": "new\n"}
        self.workspace.call("write", change)
        self.assertEqual(self.file.read_bytes(), b"\xef\xbb\xbfnew\r\n")
        self.file.write_text("external save")
        with self.assertRaisesRegex(ValueError, "changed"):
            self.workspace.call("write", change)
        self.assertEqual(self.file.read_text(), "external save")

    def test_creation_never_overwrites_and_write_is_opt_in(self):
        request = {"path": "new.txt", "text": "first"}
        with self.assertRaises(ValueError):
            remote.Workspace(self.root, write=False, editor=None).call("create", request)
        self.workspace.call("create", request)
        with self.assertRaises((ValueError, FileExistsError)):
            self.workspace.call("create", dict(request, text="second"))
        self.assertEqual((self.root / "new.txt").read_text(), "first")

    def test_paths_and_non_documents(self):
        outside = self.root.parent / "private.txt"
        outside.write_text("private")
        (self.root / "link.txt").symlink_to(outside)
        (self.root / "dir").symlink_to(self.root.parent)
        os.link(outside, self.root / "hard.txt")
        os.mkfifo(self.root / "pipe.md")
        for path in ("../private.txt", str(outside), "link.txt", "dir/private.txt",
                     "hard.txt", "pipe.md", "a.py", ".git/index.md", "a\x00b.md"):
            with self.subTest(path=path), self.assertRaises((ValueError, OSError)):
                self.workspace.call("read", {"path": path})
        with self.assertRaises((ValueError, OSError)):
            self.workspace.call("create", {"path": "dir/new.md", "text": "no"})
        self.assertFalse((self.root.parent / "new.md").exists())

    def test_editor_state_is_filtered_and_open_uses_exact_url(self):
        editor = Path("/Applications/Margin.app/Contents/Resources/margin")
        workspace = remote.Workspace(self.root, write=False, editor=editor)
        hidden = {"path": str(self.root) + "-other/secret.md", "selection": {"text": "secret"}}
        visible = {"path": str(self.file), "name": "plan.md"}
        state = {"running": True, "front": hidden, "open": [visible, hidden, {"path": None}]}
        with patch.object(remote.subprocess, "check_output", return_value=json.dumps(state)):
            result = workspace.call("current", {})
            self.assertNotIn("secret", json.dumps(result))
            self.assertIsNone(result["front"])
            self.assertEqual(result["open"], [{"path": "plan.md", "name": "plan.md"}])
        special = self.root / "a & ?#.md"
        special.touch()
        with patch.object(remote.subprocess, "run") as run:
            workspace.call("open", {"path": special.name, "line": 2, "column": 3})
            self.assertIn("a%20%26%20%3F%23.md&line=2&column=3", run.call_args.args[0][-1])
        for args in ({"line": True}, {"line": -1}, {"column": 2}, {"extra": 1}):
            with self.assertRaises(ValueError):
                workspace.call("open", dict(args, path="plan.md"))

    def test_mcp_over_pipes(self):
        requests = [
            {"id": 0, "method": "initialize", "params": {"protocolVersion": "2025-11-25",
             "clientInfo": {"name": "test", "version": "1"}, "capabilities": {}}},
            {"method": "notifications/initialized"},
            {"id": "list", "method": "tools/list"},
            {"id": 2, "method": "tools/call", "params": {"name": "margin_read",
             "arguments": {"path": "plan.md"}}},
            {"id": 3, "method": "tools/call", "params": {"name": "margin_write", "arguments": {}}},
            {"id": 4, "method": "ping"},
        ]
        payload = "\n".join(json.dumps(dict(req, jsonrpc="2.0")) for req in requests) + "\n"
        output = subprocess.check_output([sys.executable, "-I", remote.__file__, "--root",
                                          self.root, "--headless", "mcp"], text=True, input=payload)
        replies = [json.loads(line) for line in output.splitlines()]
        self.assertEqual([r["id"] for r in replies], [0, "list", 2, 3, 4])
        self.assertEqual({t["name"] for t in replies[1]["result"]["tools"]},
                         {"margin_read", "margin_list"})
        content = replies[2]["result"]["content"][0]["text"]
        self.assertEqual(json.loads(content)["text"], "hello\n")
        self.assertIn("error", replies[3])
        self.assertEqual(replies[4]["result"], {})

    def test_edit_sends_only_after_confirmation_and_keeps_conflicted_copy(self):
        copy = self.root.parent / "plan.md"
        opts = ["vm", "team's folder", "plan.md"]
        read = self.workspace.call("read", {"path": "plan.md"})

        def save_local(editor, path):
            path.write_text("my edit")
            self.file.write_text("new save")

        def upload(command, input, check):
            argv = shlex.split(command[-1])
            self.assertEqual(argv[3:], ["--root", opts[1], "--write", "write", "--",
                                        "plan.md", read["revision"]])
            self.workspace.call("write", {"path": argv[-2], "revision": argv[-1],
                                          "text": input.decode()})

        with patch.object(remote, "local_editor", return_value=Path("/example/margin")), \
             patch.object(sys.stdin, "isatty", return_value=True), \
             patch.object(remote.tempfile, "mkdtemp", return_value=str(copy.parent)), \
             patch.object(remote.subprocess, "check_output", return_value=json.dumps(read)), \
             patch.object(remote, "show", side_effect=save_local), \
             patch.object(remote.subprocess, "run", side_effect=upload) as send, \
             patch("builtins.input", side_effect=["", "send"]):
            remote.edit(*opts)
            send.assert_not_called()
            with self.assertRaisesRegex(ValueError, "changed"):
                remote.edit(*opts)
            send.assert_called_once()
        self.assertEqual(copy.read_text(), "my edit")
        self.assertEqual(self.file.read_text(), "new save")

    def test_refuses_unsafe_rewrites_and_leaves_original(self):
        for data in (b"mixed\r\nand\n", b"\xff\xfe", b"binary\x00", b"x" * (remote.MAX_BYTES + 1)):
            self.file.write_bytes(data)
            with self.assertRaises(ValueError):
                self.workspace.call("write", {"path": "plan.md", "text": "replacement",
                                              "revision": remote.revision(data)})
            self.assertEqual(self.file.read_bytes(), data)
        self.assertEqual(list(self.root.iterdir()), [self.file])

    def test_remote_command_quotes_untrusted_names(self):
        path = "a 'b' # $(echo text).md"
        args = ["--root", "my notes", "open", "--", path, "42"]
        cmd = remote.ssh_command("vm", args)
        self.assertEqual(shlex.split(cmd[-1])[3:], args)
        with self.assertRaises(ValueError):
            remote.ssh_command("-F", args)

    def test_mcp_rejects_calls_before_ready_and_handles_bad_parameters(self):
        server = remote.Server(self.workspace)
        req = {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}
        self.assertIn("error", server.handle(req))
        init = server.handle(dict(req, method="initialize", params={"protocolVersion": "future"}))
        self.assertEqual(init["result"]["protocolVersion"], remote.VERSIONS[0])
        self.assertIsNone(server.handle({"jsonrpc": "2.0", "method": "notifications/initialized"}))
        self.assertIn("error", server.handle(dict(req, params=[])))
        call = dict(req, method="tools/call", params={"name": "margin_read",
                                                       "arguments": {"path": "../secret.md"}})
        self.assertTrue(server.handle(call)["result"]["isError"])
        self.assertIn("result", server.handle(req))


if __name__ == "__main__":
    unittest.main()
