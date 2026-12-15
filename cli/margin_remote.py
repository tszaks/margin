#!/usr/bin/env python3
"""Margin's optional SSH and MCP companion. Python 3.9+, standard library only."""

import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import secrets
import shlex
import stat
import subprocess
import sys
import tempfile
from urllib.parse import quote, urlencode

MAX_BYTES = 1024 * 1024
EXTENSIONS = {".md", ".markdown", ".mdown", ".mkd", ".mkdn", ".txt", ".text"}
VERSIONS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
FIELDS = {
    "path": {"type": "string", "description": "Path relative to the shared folder."},
    "line": {"type": "integer", "minimum": 1},
    "column": {"type": "integer", "minimum": 1},
    "text": {"type": "string", "description": "Full UTF-8 document text, LF newlines."},
    "revision": {"type": "string", "description": "Revision returned by margin_read."},
}
# The CLI and MCP share the same argument checks and capability gates.
TOOLS = {
    "list": ("List documents and folders. Omit path for the shared folder.", (), ("path",)),
    "read": ("Read saved text and its revision. Unsaved typing is excluded.", ("path",), ()),
    "current": ("Show shared Margin tabs, front cursor and selection.", (), ()),
    "open": ("Show a document in Margin at a 1-based position.", ("path",), ("line", "column")),
    "create": ("Create a new document in an existing folder.", ("path", "text"), ()),
    "write": ("Replace a document only if the saved revision matches.",
              ("path", "text", "revision"), ()),
}


def parts(path):
    names = path.split("/")
    if any(not name or name.startswith(".") or "\0" in name for name in names):
        raise ValueError("Use a relative path without hidden names, . or ..")
    return names


def document(path):
    names = parts(path)
    if Path(names[-1]).suffix.lower() not in EXTENSIONS:
        raise ValueError("Expected a Markdown or plain text file")
    return names


def regular(info):
    return stat.S_ISREG(info.st_mode) and info.st_nlink == 1


def read_bytes(folder, name):
    # Check before opening to avoid devices and FIFOs, then recheck the actual descriptor.
    if not regular(os.stat(name, dir_fd=folder, follow_symlinks=False)):
        raise ValueError("Expected a regular file without links")
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=folder)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(fd)
        if not regular(info):
            raise ValueError("Expected a regular file without links")
        data = stream.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES or b"\0" in data:
        raise ValueError("Only UTF-8 text up to 1 MiB is supported")
    return data, info


def revision(data):
    return hashlib.sha256(data).hexdigest()


def normalize(text):
    return text.replace("\r\n", "\n").replace("\r", "\n")


def encoded(text, original):
    if "\0" in text:
        raise ValueError("Text contains NUL")
    endings = {s for s in (b"\n", b"\r") if s in original.replace(b"\r\n", b"")}
    if b"\r\n" in original:
        endings.add(b"\r\n")
    if len(endings) > 1:
        raise ValueError("Refusing to rewrite mixed line endings")
    ending = endings.pop() if endings else b"\n"
    bom = b"\xef\xbb\xbf" if original.startswith(b"\xef\xbb\xbf") else b""
    data = bom + normalize(text).encode("utf-8").replace(b"\n", ending)
    if len(data) > MAX_BYTES:
        raise ValueError("Document exceeds 1 MiB")
    return data


def save(folder, name, text, expected):
    # Serialize cooperating writers across atomic renames. The OS releases the lock on close.
    fcntl.flock(folder, fcntl.LOCK_EX)
    original, mode = b"", 0o600
    if expected is not None:
        original, info = read_bytes(folder, name)
        if revision(original) != expected:
            raise ValueError("File changed. Read it again before editing.")
        original.decode("utf-8")
        mode = info.st_mode & 0o777
    data = encoded(text, original)
    temp = ".margin-" + secrets.token_hex(16)
    fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=folder)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fchmod(fd, mode)
            os.fsync(fd)
        if expected is None:
            # Linking fails if the destination already exists, even if it is a dangling symlink.
            os.link(temp, name, src_dir_fd=folder, dst_dir_fd=folder)
        else:
            if read_bytes(folder, name)[0] != original:
                raise ValueError("File changed during the write. Read it again.")
            os.replace(temp, name, src_dir_fd=folder, dst_dir_fd=folder)
            temp = None
    finally:
        if temp is not None:
            os.unlink(temp, dir_fd=folder)
    return {"revision": revision(data)}


def show(editor, path, line=None, column=None):
    query = {"path": str(path)}
    if line is not None:
        query["line"] = line
    if column is not None:
        query["column"] = column
    url = "margin://open?" + urlencode(query, quote_via=quote, safe="/")
    app = os.environ.get("MARGIN_APP")
    if not app and editor.parent.name == "Resources":
        app = str(editor.parents[2])
    target = ["-a", app] if app else ["-b", "com.szakacsmedia.margin"]
    subprocess.run(["/usr/bin/open", *target, url], check=True,
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, timeout=15)


class Workspace:
    def __init__(self, root, write, editor):
        self.root = Path(root).resolve(strict=True)
        if not self.root.is_dir() or self.root == self.root.parent:
            raise ValueError("Choose a specific existing workspace folder")
        self.editor = editor
        self.tools = {"list", "read"}
        if editor:
            self.tools.update(("current", "open"))
        if write:
            self.tools.update(("create", "write"))

    @contextmanager
    def directory(self, names):
        # Resolve each component from an already open parent, never through a symlink.
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        folder = os.open(self.root, flags)
        try:
            for name in names:
                child = os.open(name, flags, dir_fd=folder)
                os.close(folder)
                folder = child
            yield folder
        finally:
            os.close(folder)

    def shared(self, entry):
        if not entry or not entry.get("path"):
            return None
        try:
            path = str(Path(entry["path"]).relative_to(self.root))
            *parents, name = document(path)
            with self.directory(parents) as folder:
                if regular(os.stat(name, dir_fd=folder, follow_symlinks=False)):
                    return dict(entry, path=path)
        except (OSError, ValueError):
            pass
        return None

    def current(self):
        raw = subprocess.check_output([self.editor, "current"], stdin=subprocess.DEVNULL, timeout=10)
        state = json.loads(raw)
        return {"running": state["running"], "front": self.shared(state.get("front")),
                "open": [item for doc in state.get("open", []) if (item := self.shared(doc))]}

    def call(self, name, args):
        if name not in self.tools:
            raise ValueError("Tool unavailable. Writes require --write and editor controls need a Mac.")
        _, required, optional = TOOLS[name]
        if not set(required) <= args.keys() <= set(required + optional):
            raise ValueError("Missing or unexpected arguments")
        for key, value in args.items():
            if FIELDS[key]["type"] == "integer":
                if type(value) is not int or not 1 <= value <= 2147483647:
                    raise ValueError("Positions must be positive integers")
            elif not isinstance(value, str):
                raise ValueError(f"{key} must be a string")
        if "column" in args and "line" not in args:
            raise ValueError("column requires line")
        if name == "current":
            return self.current()
        if name == "list":
            with self.directory(parts(args["path"]) if "path" in args else []) as folder:
                files, folders = [], []
                with os.scandir(folder) as entries:
                    for entry in entries:
                        if entry.name.startswith("."):
                            continue
                        if entry.is_dir(follow_symlinks=False):
                            folders.append(entry.name)
                        elif Path(entry.name).suffix.lower() in EXTENSIONS and regular(
                                entry.stat(follow_symlinks=False)):
                            files.append(entry.name)
                return {"files": sorted(files), "folders": sorted(folders)}

        path = args["path"]
        *parents, filename = document(path)
        with self.directory(parents) as folder:
            if name in ("create", "write"):
                return save(folder, filename, args["text"], args.get("revision"))
            if name == "read":
                data, _ = read_bytes(folder, filename)
                return {"text": normalize(data.decode("utf-8-sig")), "revision": revision(data)}
            if not regular(os.stat(filename, dir_fd=folder, follow_symlinks=False)):
                raise ValueError("Expected a regular file without links")
            show(self.editor, self.root / path, args.get("line"), args.get("column"))
            return {"requested": path}


def tool_schema(name):
    description, required, optional = TOOLS[name]
    schema = {"type": "object", "required": list(required), "additionalProperties": False,
              "properties": {key: FIELDS[key] for key in required + optional}}
    return {"name": "margin_" + name, "description": description, "inputSchema": schema}


def failure(code, message, request_id=None):
    return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}


class Server:
    def __init__(self, workspace):
        self.workspace = workspace
        self.phase = "start"

    def handle(self, message):
        if (not isinstance(message, dict) or message.get("jsonrpc") != "2.0"
                or not isinstance(message.get("method"), str)):
            return failure(-32600, "Invalid request")
        method, params = message["method"], message.get("params", {})
        if "id" not in message:
            if method == "notifications/initialized" and self.phase == "initializing":
                self.phase = "ready"
            return None
        rid = message["id"]
        if type(rid) not in (int, str):
            return failure(-32600, "Invalid request id")
        if not isinstance(params, dict):
            return failure(-32602, "Expected object parameters", rid)
        if method == "ping":
            result = {}
        elif method == "initialize" and self.phase == "start":
            version = params.get("protocolVersion")
            if not isinstance(version, str):
                return failure(-32602, "Missing protocolVersion", rid)
            result = {"protocolVersion": version if version in VERSIONS else VERSIONS[0],
                      "serverInfo": {"name": "margin", "version": "1.1.0"},
                      "capabilities": {"tools": {}}}
            self.phase = "initializing"
        elif self.phase != "ready":
            return failure(-32002, "Complete initialization first", rid)
        elif method == "tools/list":
            result = {"tools": [tool_schema(name) for name in sorted(self.workspace.tools)]}
        elif method == "tools/call":
            name, args = params.get("name"), params.get("arguments", {})
            if (not isinstance(name, str) or not name.startswith("margin_")
                    or name[7:] not in self.workspace.tools or not isinstance(args, dict)):
                return failure(-32602, "Unknown tool or invalid arguments", rid)
            try:
                value = self.workspace.call(name[7:], args)
                result = {"content": [{"type": "text", "text": json.dumps(value)}]}
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                result = {"isError": True, "content": [{"type": "text", "text": str(exc)}]}
        else:
            return failure(-32601, "Unknown method", rid)
        return {"jsonrpc": "2.0", "id": rid, "result": result}

    def serve(self):
        while True:
            line = sys.stdin.buffer.readline(8 * MAX_BYTES)
            if not line:
                return
            if not line.endswith(b"\n") and len(line) == 8 * MAX_BYTES:
                print(json.dumps(failure(-32600, "Message too large")), flush=True)
                return
            try:
                reply = self.handle(json.loads(line.decode("utf-8")))
            except (ValueError, RecursionError):
                reply = failure(-32700, "Parse error")
            if reply is not None:
                print(json.dumps(reply), flush=True)


def local_editor():
    if sys.platform != "darwin":
        return None
    sibling = Path(__file__).resolve().with_name("margin")
    installed = Path("/Applications/Margin.app/Contents/Resources/margin")
    return next((p for p in (sibling, installed) if os.access(p, os.X_OK)), None)


def ssh_command(host, args):
    if not host or host.startswith("-") or any(c.isspace() for c in host):
        raise ValueError("Use an SSH hostname or alias")
    # SSH passes its command through the login shell. Document text always travels on stdin.
    command = shlex.join(["python3", "-I", ".local/bin/margin_remote.py", *args])
    return ["ssh", "-T", "-o", "BatchMode=yes", "--", host, command]


def edit(host, root, path):
    editor = local_editor()
    if not editor or not host or not sys.stdin.isatty():
        raise ValueError("edit needs a Mac terminal, Margin and --host")
    filename = document(path)[-1]
    read = ssh_command(host, ["--root", root, "read", "--", path])
    doc = json.loads(subprocess.check_output(read, stdin=subprocess.DEVNULL))
    # Leave the copy in place even after a conflict or a lost connection.
    copy = Path(tempfile.mkdtemp(prefix="margin-")) / filename
    copy.write_bytes(doc["text"].encode("utf-8"))
    print(f"Local copy at {copy}")
    show(editor, copy)
    if input("Save and close the document in Margin. Type send to upload it: ") != "send":
        return
    text = copy.read_bytes()
    if text == doc["text"].encode("utf-8"):
        print("No changes.")
        return
    write = ssh_command(host, ["--root", root, "--write", "write", "--", path, doc["revision"]])
    subprocess.run(write, input=text, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, help="existing folder on the target")
    parser.add_argument("--host", help="SSH alias for a target with ~/.local/bin/margin_remote.py")
    parser.add_argument("--write", action="store_true", help="enable create, write and edit")
    parser.add_argument("--headless", action="store_true", help="disable Mac editor tools")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("mcp", help="serve MCP over standard input and output")
    commands.add_parser("edit", help="edit a remote copy in local Margin").add_argument("path")
    for name, (description, required, optional) in TOOLS.items():
        sub = commands.add_parser(name, help=description)
        for key in required + optional:
            if key != "text":
                sub.add_argument(key, nargs="?" if key in optional else None,
                                 type=int if key in ("line", "column") else str)
        if "text" in required:
            sub.description = "Reads the full document from standard input."
    opts = parser.parse_args()
    if opts.command == "edit":
        if not opts.write:
            parser.error("edit requires --write")
        return edit(opts.host, opts.root, opts.path)
    if opts.command in ("create", "write") and (not opts.write or sys.stdin.isatty()):
        parser.error("provide --write and pipe the full text on stdin")
    arguments = {key: value for key, value in vars(opts).items() if key in FIELDS and value is not None}
    if opts.host:
        args = ["--root", opts.root]
        if opts.write:
            args.append("--write")
        if opts.headless:
            args.append("--headless")
        args.append(opts.command)
        if arguments:
            args.extend(["--", *map(str, arguments.values())])
        command = ssh_command(opts.host, args)
        if opts.command not in ("mcp", "create", "write"):
            command.insert(1, "-n")
        os.execvp("ssh", command)
    workspace = Workspace(opts.root, opts.write, None if opts.headless else local_editor())
    if opts.command == "mcp":
        return Server(workspace).serve()
    if opts.command in ("create", "write"):
        data = sys.stdin.buffer.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            parser.error("Document exceeds 1 MiB")
        arguments["text"] = data.decode("utf-8")
    print(json.dumps(workspace.call(opts.command, arguments)))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError, EOFError) as error:
        sys.exit(f"margin: {error}")
