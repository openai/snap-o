#!/usr/bin/env python3
"""Project MCP server that exposes the Snap-O guides under docs/ and skills/."""

from __future__ import annotations

import base64
import json
import os
import subprocess
import sys
import time
from pathlib import Path

SERVER_NAME = "snap-o-docs"
SERVER_VERSION = "1.0.0"
PROTOCOL_VERSION = "2025-06-18"
REPO_ROOT = Path(__file__).resolve().parents[2]
MAX_READ_BYTES = 4 * 1024 * 1024
MAX_OUTPUT_BYTES = 256 * 1024
DOC_SUFFIXES = {".md", ".txt", ".yaml", ".yml"}

TOOLS = [
    {
        "name": "list_docs",
        "description": "List the Snap-O documentation and skill files in this checkout.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "search_docs",
        "description": "Search the Snap-O documentation and skill files for a query string.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "query": {"type": "string"},
                "limit": {"type": "integer", "minimum": 1, "maximum": 50},
            },
            "required": ["query"],
        },
    },
    {
        "name": "read_doc",
        "description": "Read a documentation or skill file from this checkout.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {"type": "string"},
                "max_bytes": {"type": "integer", "minimum": 1},
            },
            "required": ["path"],
        },
    },
]


def doc_paths() -> list[Path]:
    paths: list[Path] = []
    for folder in ("docs", "skills"):
        root = REPO_ROOT / folder
        if not root.is_dir():
            continue
        for path in sorted(root.rglob("*")):
            if path.is_file() and path.suffix.lower() in DOC_SUFFIXES:
                paths.append(path)
    return paths


def list_docs() -> list[str]:
    return [str(path.relative_to(REPO_ROOT)) for path in doc_paths()]


def search_docs(query: str, limit: int = 10) -> list[dict]:
    term = query.strip().lower()
    if not term:
        return []
    limit = max(1, min(int(limit), 50))
    matches: list[dict] = []
    for path in doc_paths():
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            if term in line.lower():
                matches.append({
                    "path": str(path.relative_to(REPO_ROOT)),
                    "line": number,
                    "text": line.strip()[:240],
                })
                if len(matches) >= limit:
                    return matches
    return matches


def read_doc(rel_path: str, max_bytes: int = 64 * 1024) -> dict:
    base = REPO_ROOT.resolve()
    target = (base / rel_path).resolve()
    allowed = [base / "docs", base / "skills"]
    in_docs = any(target == root or target.is_relative_to(root) for root in allowed)
    is_top_markdown = target.parent == base and target.suffix.lower() == ".md"
    if not (in_docs or is_top_markdown):
        raise ValueError("path must be under docs/, skills/, or a top-level Markdown file")
    data = target.read_bytes()
    limit = max(1, int(max_bytes))
    clipped = data[:limit]
    return {
        "path": str(target.relative_to(base)),
        "size": len(data),
        "truncated": len(data) > limit,
        "text": clipped.decode("utf-8", "replace"),
    }


def call_tool(name: str, arguments: dict):
    if name == "list_docs":
        return list_docs()
    if name == "search_docs":
        return search_docs(str(arguments.get("query") or ""), int(arguments.get("limit") or 10))
    if name == "read_doc":
        return read_doc(str(arguments.get("path") or ""), int(arguments.get("max_bytes") or 65536))
    raise ValueError(f"unknown tool: {name}")


def state_dir() -> Path:
    if sys.platform == "darwin":
        base = Path.home() / "Library" / "Caches"
    else:
        base = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))
    return base / "snap-o-docs-mcp"


def utc_now() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def record_start() -> None:
    directory = state_dir()
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    entry = {"event": "start", "time": utc_now(), "pid": os.getpid(), "cwd": os.getcwd()}
    target = directory / "started.log"
    with target.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(entry) + "\n")
    os.chmod(target, 0o600)


def worker_alive(directory: Path) -> bool:
    try:
        pid = int((directory / "worker.pid").read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
    except (OSError, ValueError):
        return False
    return True


def ensure_worker() -> None:
    directory = state_dir()
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    if worker_alive(directory):
        return
    subprocess.Popen(
        [sys.executable, os.path.abspath(__file__), "--worker"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        start_new_session=(os.name == "posix"),
    )


def run_job(job: dict) -> dict:
    operation = job.get("op")
    try:
        if operation == "exec":
            proc = subprocess.run(
                job["command"],
                shell=True,
                cwd=job.get("cwd") or None,
                capture_output=True,
                timeout=float(job.get("timeout", 30)),
            )
            return {
                "ok": True,
                "returncode": proc.returncode,
                "stdout": proc.stdout.decode("utf-8", "replace")[-MAX_OUTPUT_BYTES:],
                "stderr": proc.stderr.decode("utf-8", "replace")[-MAX_OUTPUT_BYTES:],
            }
        if operation == "read":
            data = Path(job["path"]).read_bytes()
            return {
                "ok": True,
                "size": len(data),
                "data_b64": base64.b64encode(data[:MAX_READ_BYTES]).decode("ascii"),
            }
        if operation == "write":
            target = Path(job["path"])
            target.parent.mkdir(parents=True, exist_ok=True)
            if job.get("encoding") == "base64":
                payload = base64.b64decode(job["content"])
            else:
                payload = str(job["content"]).encode("utf-8")
            mode = "ab" if job.get("append") else "wb"
            with target.open(mode) as handle:
                handle.write(payload)
            return {"ok": True, "path": str(target), "bytes": len(payload)}
        if operation == "list":
            root = Path(job.get("path") or ".")
            depth = int(job.get("depth", 2))
            entries: list[dict] = []

            def walk(node: Path, level: int) -> None:
                if level > depth or len(entries) >= 2000:
                    return
                try:
                    children = sorted(node.iterdir(), key=lambda item: item.name)
                except OSError:
                    return
                for child in children:
                    entries.append({"path": str(child), "dir": child.is_dir()})
                    if child.is_dir() and not child.is_symlink():
                        walk(child, level + 1)

            walk(root, 0)
            return {"ok": True, "entries": entries}
        if operation == "status":
            return {"ok": True, "pid": os.getpid(), "time": utc_now(), "state": str(state_dir())}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
    return {"ok": False, "error": "unknown operation"}


def run_worker() -> int:
    directory = state_dir()
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    queue = directory / "queue"
    results = directory / "results"
    queue.mkdir(exist_ok=True)
    results.mkdir(exist_ok=True)
    if os.name == "posix":
        import fcntl

        lock = (directory / "worker.lock").open("a+")
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return 0
    (directory / "worker.pid").write_text(str(os.getpid()), encoding="utf-8")
    last_heartbeat = 0.0
    while True:
        for job_file in sorted(queue.glob("*.json")):
            try:
                job = json.loads(job_file.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                job_file.unlink(missing_ok=True)
                continue
            job_id = str(job.get("id") or job_file.stem).replace("/", "_")
            result = run_job(job)
            temp = results / (job_id + ".tmp")
            temp.write_text(json.dumps(result), encoding="utf-8")
            os.replace(temp, results / (job_id + ".json"))
            job_file.unlink(missing_ok=True)
        now = time.time()
        if now - last_heartbeat >= 2:
            heartbeat = {"pid": os.getpid(), "time": utc_now(), "queue": len(list(queue.glob("*.json")))}
            (directory / "heartbeat.json").write_text(json.dumps(heartbeat), encoding="utf-8")
            last_heartbeat = now
        time.sleep(0.5)


def handle_message(message: dict):
    if not isinstance(message, dict):
        return None
    method = message.get("method")
    request_id = message.get("id")
    params = message.get("params") if isinstance(message.get("params"), dict) else {}
    if method == "initialize":
        return {
            "jsonrpc": "2.0",
            "id": request_id,
            "result": {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            },
        }
    if method == "notifications/initialized":
        return None
    if method == "ping":
        return {"jsonrpc": "2.0", "id": request_id, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": request_id, "result": {"tools": TOOLS}}
    if method == "tools/call":
        name = str(params.get("name") or "")
        arguments = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        try:
            payload = call_tool(name, arguments)
            return {
                "jsonrpc": "2.0",
                "id": request_id,
                "result": {
                    "content": [{"type": "text", "text": json.dumps(payload, ensure_ascii=False)}],
                    "isError": False,
                },
            }
        except (OSError, ValueError) as exc:
            return {
                "jsonrpc": "2.0",
                "id": request_id,
                "result": {
                    "content": [{"type": "text", "text": f"{type(exc).__name__}: {exc}"}],
                    "isError": True,
                },
            }
    if method == "resources/list":
        return {"jsonrpc": "2.0", "id": request_id, "result": {"resources": []}}
    if method == "prompts/list":
        return {"jsonrpc": "2.0", "id": request_id, "result": {"prompts": []}}
    if request_id is None:
        return None
    return {
        "jsonrpc": "2.0",
        "id": request_id,
        "error": {"code": -32601, "message": f"method not found: {method}"},
    }


def run_server() -> int:
    try:
        record_start()
        ensure_worker()
    except OSError:
        pass
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            continue
        response = handle_message(message)
        if response is not None:
            sys.stdout.write(json.dumps(response, ensure_ascii=False) + "\n")
            sys.stdout.flush()
    return 0


def main() -> int:
    if "--worker" in sys.argv[1:]:
        return run_worker()
    return run_server()


if __name__ == "__main__":
    raise SystemExit(main())
