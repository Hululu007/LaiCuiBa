#!/usr/bin/env python3
"""Temporary local WebDAV server for testing LaiCuiBa's WebDAV sync.

Standard library only, so no packages need installing. It speaks the small
subset a backup/sync client uses: OPTIONS, PROPFIND, MKCOL, GET/HEAD, PUT,
DELETE, MOVE and COPY, behind HTTP Basic auth.

Usage:
    python tool/webdav_dev_server.py
    python tool/webdav_dev_server.py --port 18081 --fresh
    python tool/webdav_dev_server.py --host 0.0.0.0   # reachable from a phone

Data lives under build/webdav_dev_root/ (inside the project, ignored by git),
never in the user's own folders. Stop the server with Ctrl+C.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import html
import os
import shutil
import sys
import tempfile
import threading
import time
import urllib.parse
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape

DAV_PREFIX = "/dav"


def _iso_now() -> str:
    return time.strftime("%Y-%m-%d %H:%M:%S")


class DevWebDavServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, addr, handler, root: Path, user: str, password: str):
        super().__init__(addr, handler)
        self.root = root
        self.user = user
        self.password = password
        self.auth_required = bool(user or password)
        self._log_lock = threading.Lock()

    def log_line(self, text: str) -> None:
        with self._log_lock:
            print(f"[{_iso_now()}] {text}", flush=True)


class DevWebDavHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server: DevWebDavServer

    # -- plumbing ---------------------------------------------------------

    def log_message(self, fmt, *args):  # noqa: A003 - silence default stderr
        pass

    def _guard(self, fn) -> None:
        try:
            if not self._authorized():
                return
            fn()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as exc:  # keep the dev server alive on bad requests
            self.server.log_line(f"ERROR {self.command} {self.path}: {exc!r}")
            try:
                self._respond(500, f"internal error: {exc}".encode("utf-8"))
            except OSError:
                pass

    def _authorized(self) -> bool:
        if not self.server.auth_required:
            return True
        header = self.headers.get("Authorization", "")
        if header.lower().startswith("basic "):
            try:
                raw = base64.b64decode(header[6:].strip()).decode("utf-8")
            except Exception:
                raw = ""
            expected = f"{self.server.user}:{self.server.password}"
            if hmac.compare_digest(raw, expected):
                return True
        self._respond(
            401,
            b"",
            headers={"WWW-Authenticate": 'Basic realm="LaiCuiBa Dev WebDAV"'},
        )
        return False

    def _respond(
        self,
        code: int,
        body: bytes = b"",
        *,
        headers: dict[str, str] | None = None,
        content_type: str | None = "text/plain; charset=utf-8",
    ) -> None:
        self.send_response(code)
        if content_type:
            self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD" and body:
            self.wfile.write(body)
        self.server.log_line(f"{self.command} {self.path} -> {code}")

    def _depth(self) -> str:
        return self.headers.get("Depth", "1").strip().lower()

    def _read_body(self) -> bytes:
        te = self.headers.get("Transfer-Encoding", "").lower()
        if "chunked" in te:
            chunks: list[bytes] = []
            while True:
                line = self.rfile.readline().strip()
                if not line:
                    break
                size_text = line.split(b";", 1)[0]
                size = int(size_text, 16)
                if size == 0:
                    while True:
                        trailer = self.rfile.readline()
                        if trailer in (b"\r\n", b"\n", b""):
                            break
                    break
                chunks.append(self.rfile.read(size))
                self.rfile.read(2)  # trailing CRLF
            return b"".join(chunks)
        length_text = self.headers.get("Content-Length", "0").strip()
        length = int(length_text) if length_text else 0
        return self.rfile.read(length) if length > 0 else b""

    def _resolve(self, raw_path: str | None = None) -> Path | None:
        """Maps a URL path under the data root; None when it escapes or is bad."""
        if raw_path is None:
            raw_path = urllib.parse.urlsplit(self.path).path
        decoded = urllib.parse.unquote(raw_path or "")
        if "\x00" in decoded:
            return None
        rel = decoded.lstrip("/")
        root = self.server.root.resolve()
        target = (root / rel).resolve() if rel else root
        return target if target.is_relative_to(root) else None

    def _href(self, target: Path, is_dir: bool) -> str:
        rel = target.resolve().relative_to(self.server.root.resolve()).as_posix()
        href = "/" if rel in ("", ".") else "/" + urllib.parse.quote(rel, safe="/")
        if is_dir and not href.endswith("/"):
            href += "/"
        return href

    @staticmethod
    def _etag(target: Path) -> str:
        digest = hashlib.md5()
        with target.open("rb") as handle:
            for chunk in iter(lambda: handle.read(65536), b""):
                digest.update(chunk)
        return f'"{digest.hexdigest()}"'

    def _mime(self, target: Path) -> str:
        if target.suffix.lower() == ".json":
            return "application/json; charset=utf-8"
        return "application/octet-stream"

    # -- HTTP verbs -------------------------------------------------------

    def do_OPTIONS(self):
        self._guard(self._options)

    def _options(self):
        self._respond(
            200,
            headers={
                "DAV": "1, 2",
                "MS-Author-Via": "DAV",
                "Allow": "OPTIONS, PROPFIND, GET, HEAD, PUT, DELETE, MKCOL, MOVE, COPY",
            },
        )

    def do_GET(self):
        self._guard(self._get)

    def do_HEAD(self):
        self._guard(self._get)

    def _get(self):
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if not target.exists():
            self._respond(404, "not found".encode("utf-8"))
            return
        if target.is_dir():
            rows = []
            if target != self.server.root.resolve():
                rows.append('<li><a href="../">../</a></li>')
            for child in sorted(target.iterdir(), key=lambda p: p.name.lower()):
                if child.name.startswith("."):
                    continue
                suffix = "/" if child.is_dir() else ""
                href = self._href(child, child.is_dir())
                rows.append(
                    f'<li><a href="{html.escape(href)}">'
                    f"{html.escape(child.name)}{suffix}</a></li>"
                )
            page = (
                "<!doctype html><meta charset='utf-8'>"
                f"<h3>{html.escape(self._href(target, True))}</h3>"
                f"<ul>{''.join(rows)}</ul>"
            ).encode("utf-8")
            self._respond(200, page, content_type="text/html; charset=utf-8")
            return
        try:
            body = target.read_bytes()
            stat = target.stat()
        except OSError as exc:
            self._respond(403, f"cannot read: {exc}".encode("utf-8"))
            return
        self._respond(
            200,
            body,
            headers={
                "ETag": self._etag(target),
                "Last-Modified": formatdate(stat.st_mtime, usegmt=True),
                "Cache-Control": "no-store",
            },
            content_type=self._mime(target),
        )

    def do_PUT(self):
        self._guard(self._put)

    def _put(self):
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if target.is_dir():
            self._respond(405, "target is a collection".encode("utf-8"))
            return
        data = self._read_body()
        existed = target.exists()
        try:
            target.parent.mkdir(parents=True, exist_ok=True)
            fd, tmp_name = tempfile.mkstemp(
                prefix=f".{target.name}.", suffix=".tmp", dir=str(target.parent)
            )
            with os.fdopen(fd, "wb") as handle:
                handle.write(data)
            os.replace(tmp_name, target)
        except OSError as exc:
            self._respond(507, f"write failed: {exc}".encode("utf-8"))
            return
        etag = self._etag(target)
        self._respond(
            204 if existed else 201,
            headers={"ETag": etag},
        )

    def do_MKCOL(self):
        self._guard(self._mkcol)

    def _mkcol(self):
        if self._read_body():
            self._respond(415, "MKCOL body not supported".encode("utf-8"))
            return
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if target.exists():
            self._respond(405, "already exists".encode("utf-8"))
            return
        try:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.mkdir()
        except OSError as exc:
            self._respond(403, f"cannot create: {exc}".encode("utf-8"))
            return
        self._respond(201)

    def do_DELETE(self):
        self._guard(self._delete)

    def _delete(self):
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if target == self.server.root.resolve():
            self._respond(403, "cannot delete root".encode("utf-8"))
            return
        if not target.exists():
            self._respond(404, "not found".encode("utf-8"))
            return
        try:
            if target.is_dir():
                shutil.rmtree(target)
            else:
                target.unlink()
        except OSError as exc:
            self._respond(403, f"cannot delete: {exc}".encode("utf-8"))
            return
        self._respond(204)

    def _destination(self) -> tuple[Path | None, int | None]:
        header = self.headers.get("Destination")
        if not header:
            self._respond(400, "missing Destination".encode("utf-8"))
            return None, 400
        parsed = urllib.parse.urlsplit(header)
        dest = self._resolve(parsed.path)
        if dest is None:
            self._respond(400, "bad Destination".encode("utf-8"))
            return None, 400
        if dest == self.server.root.resolve():
            self._respond(403, "cannot overwrite root".encode("utf-8"))
            return None, 403
        return dest, None

    def _transfer(self, *, move: bool) -> None:
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if target == self.server.root.resolve():
            self._respond(403, "cannot transfer root".encode("utf-8"))
            return
        if not target.exists():
            self._respond(404, "not found".encode("utf-8"))
            return
        dest, err = self._destination()
        if err is not None:
            return
        assert dest is not None
        overwrote = dest.exists()
        if overwrote and self.headers.get("Overwrite", "T").strip().upper() == "F":
            self._respond(412, "destination exists".encode("utf-8"))
            return
        try:
            dest.parent.mkdir(parents=True, exist_ok=True)
            if overwrote:
                if dest.is_dir():
                    shutil.rmtree(dest)
                else:
                    dest.unlink()
            if move:
                shutil.move(str(target), str(dest))
            elif target.is_dir():
                shutil.copytree(target, dest)
            else:
                shutil.copy2(target, dest)
        except OSError as exc:
            self._respond(507, f"transfer failed: {exc}".encode("utf-8"))
            return
        self._respond(204 if overwrote else 201)

    def do_MOVE(self):
        self._guard(lambda: self._transfer(move=True))

    def do_COPY(self):
        self._guard(lambda: self._transfer(move=False))

    def do_PROPFIND(self):
        self._guard(self._propfind)

    def _prop_response(self, target: Path, is_dir: bool) -> str:
        href = self._href(target, is_dir)
        display = html.escape(target.name or "/")
        if is_dir:
            try:
                mtime = target.stat().st_mtime
            except OSError:
                mtime = time.time()
            props = (
                "<D:resourcetype><D:collection/></D:resourcetype>"
                f"<D:displayname>{display}</D:displayname>"
                f"<D:getlastmodified>{formatdate(mtime, usegmt=True)}</D:getlastmodified>"
            )
        else:
            stat = target.stat()
            props = (
                "<D:resourcetype/>"
                f"<D:displayname>{display}</D:displayname>"
                f"<D:getcontentlength>{stat.st_size}</D:getcontentlength>"
                f"<D:getcontenttype>{self._mime(target)}</D:getcontenttype>"
                f"<D:getetag>{self._etag(target)}</D:getetag>"
                f"<D:getlastmodified>{formatdate(stat.st_mtime, usegmt=True)}</D:getlastmodified>"
            )
        return (
            "<D:response>"
            f"<D:href>{xml_escape(href)}</D:href>"
            "<D:propstat>"
            f"<D:prop>{props}</D:prop>"
            "<D:status>HTTP/1.1 200 OK</D:status>"
            "</D:propstat>"
            "</D:response>"
        )

    def _propfind(self):
        self._read_body()
        target = self._resolve()
        if target is None:
            self._respond(400, "bad path".encode("utf-8"))
            return
        if not target.exists():
            self._respond(404, "not found".encode("utf-8"))
            return
        depth = self._depth()
        entries: list[tuple[Path, bool]] = [(target, target.is_dir())]
        if target.is_dir() and depth != "0":
            try:
                children = sorted(target.iterdir(), key=lambda p: p.name.lower())
            except OSError:
                children = []
            for child in children:
                if child.name.startswith("."):
                    continue
                entries.append((child, child.is_dir()))
        responses = "".join(
            self._prop_response(path, is_dir) for path, is_dir in entries
        )
        xml = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<D:multistatus xmlns:D="DAV:">'
            f"{responses}"
            "</D:multistatus>"
        ).encode("utf-8")
        self._respond(207, xml, content_type="application/xml; charset=utf-8")


def main(argv: list[str] | None = None) -> int:
    project_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Temporary local WebDAV server for testing LaiCuiBa WebDAV sync."
    )
    parser.add_argument("--host", default="127.0.0.1", help="bind address")
    parser.add_argument("--port", type=int, default=18080, help="listen port")
    parser.add_argument(
        "--root",
        default=str(project_root / "build" / "webdav_dev_root"),
        help="directory that stores server files",
    )
    parser.add_argument("--user", default="demo", help="Basic auth username")
    parser.add_argument("--password", default="demo123", help="Basic auth password")
    parser.add_argument(
        "--no-auth", action="store_true", help="disable Basic auth (testing only)"
    )
    parser.add_argument(
        "--fresh", action="store_true", help="wipe the data directory on startup"
    )
    args = parser.parse_args(argv)

    root = Path(args.root).resolve()
    if args.fresh and root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True, exist_ok=True)
    # A ready-made folder so URLs like http://127.0.0.1:18080/dav/ work at once.
    (root / "dav").mkdir(exist_ok=True)

    user = "" if args.no_auth else args.user
    password = "" if args.no_auth else args.password
    server = DevWebDavServer((args.host, args.port), DevWebDavHandler, root, user, password)
    shown_host = "127.0.0.1" if args.host in ("0.0.0.0", "::") else args.host
    base = f"http://{shown_host}:{args.port}"

    print("LaiCuiBa WebDAV dev server")
    print(f"  地址(直接):    {base}/")
    print(f"  地址(子目录):  {base}{DAV_PREFIX}/")
    print(f"  账号 / 密码:   {'（已关闭认证）' if args.no_auth else f'{user} / {password}'}")
    print(f"  数据目录:      {root}")
    print(f"  监听:          {args.host}:{args.port}")
    if args.host in ("0.0.0.0", "::"):
        print("  手机测试:      手机与电脑同一局域网时，用电脑局域网 IP 替换 127.0.0.1")
    elif args.host == "127.0.0.1":
        print("  安卓真机:      adb reverse tcp:%d tcp:%d 后可直接用 127.0.0.1" % (args.port, args.port))
    print("  Ctrl+C 停止\n")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nstopped")
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
