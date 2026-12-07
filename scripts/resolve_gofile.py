#!/usr/bin/env python3
"""Resolve a gofile.io/d/<code> share link to a direct download link.

Flow (verified against gofile's public web flow):
  1. POST https://api.gofile.io/accounts          -> guest token
  2. GET  https://gofile.io/js/wt.obf.js          -> run generateWT() via node -> wt
  3. GET  https://api.gofile.io/contents/<code>?wt=<wt>  (Bearer token)
  4. Pick the largest file child -> its "link" is the direct URL.
     Downloads must send cookie: accountToken=<token>

Usage:
  resolve_gofile.py <gofile-url> [--prefer-ext .apk,.zip]
Prints one JSON object: {"link","token","name","size","md5"}
Exit code non-zero on failure (message on stderr).
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"


def http(url, method="GET", headers=None, data=None, timeout=60, retries=3):
    last_err = None
    for attempt in range(retries):
        req = urllib.request.Request(url, method=method, data=data)
        req.add_header("User-Agent", UA)
        req.add_header("Accept", "application/json, text/javascript, */*")
        for k, v in (headers or {}).items():
            req.add_header(k, v)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except Exception as e:  # transient network/read timeouts: retry
            last_err = e
    raise last_err


def guest_token():
    body = http("https://api.gofile.io/accounts", method="POST", data=b"")
    data = json.loads(body)
    token = data.get("data", {}).get("token")
    if not token:
        raise RuntimeError(f"guest token failed: {body[:200]!r}")
    return token


def website_token():
    override = os.environ.get("GOFILE_WT")
    if override:
        return override
    js = http("https://gofile.io/js/wt.obf.js").decode("utf-8", "replace")
    # Node harness for wt.obf.js. NOTE: process.argv[1] is this runner file
    # itself; the wt source path is process.argv[2]. (Eval'ing argv[1] makes
    # the runner eval itself recursively -> RangeError: Maximum call stack.)
    # Browser-global stubs (minimal, documented): window/self point at the
    # global object; navigator/location/document are inert stand-ins in case
    # the obfuscated script probes them. The script is executed with
    # vm.runInThisContext (script semantics) instead of eval, and
    # generateWT is resolved from global/window/module scopes; async
    # results are awaited.
    runner = (
        "const fs = require('fs');\n"
        "const vm = require('vm');\n"
        "globalThis.window = globalThis;\n"
        "globalThis.self = globalThis;\n"
        "globalThis.navigator = { userAgent: 'Mozilla/5.0', language: 'en-US' };\n"
        "globalThis.location = { href: 'https://gofile.io/', hostname: 'gofile.io', protocol: 'https:' };\n"
        "globalThis.document = { cookie: '', location: globalThis.location };\n"
        "const code = fs.readFileSync(process.argv[2], 'utf8');\n"
        "vm.runInThisContext(code, { filename: 'wt.obf.js' });\n"
        "(async () => {\n"
        "  const fn = globalThis.generateWT || globalThis.window.generateWT ||\n"
        "             (typeof generateWT === 'function' ? generateWT : null) ||\n"
        "             (module.exports && module.exports.generateWT);\n"
        "  if (typeof fn !== 'function') { console.error('generateWT not found'); process.exit(3); }\n"
        "  const wt = await fn();\n"
        "  console.log(String(wt).trim());\n"
        "})().catch(e => { console.error(String(e && e.stack || e)); process.exit(4); });\n"
    )
    with tempfile.TemporaryDirectory() as td:
        wt_path = os.path.join(td, "wt.obf.js")
        run_path = os.path.join(td, "run.js")
        with open(wt_path, "w", encoding="utf-8") as f:
            f.write(js)
        with open(run_path, "w", encoding="utf-8") as f:
            f.write(runner)
        out = subprocess.run(
            ["node", run_path, wt_path], capture_output=True, text=True, timeout=30
        )
    wt = out.stdout.strip().splitlines()[-1].strip() if out.stdout.strip() else ""
    if out.returncode != 0 or not re.fullmatch(r"[0-9a-fA-F]{16,}", wt):
        raise RuntimeError(f"wt generation failed: rc={out.returncode} err={out.stderr[:300]}")
    return wt


def contents(code, token, wt):
    body = http(
        f"https://api.gofile.io/contents/{code}?wt={wt}",
        headers={"Authorization": f"Bearer {token}"},
    )
    return json.loads(body)


def pick_file(data, prefer_ext):
    node = data.get("data", {})
    # Single-file content: the node itself is the file.
    if node.get("type") == "file" and node.get("link"):
        return node
    children = node.get("children", {})
    if isinstance(children, dict):
        children = list(children.values())
    files = [c for c in children if c.get("type") == "file" and c.get("link")]
    if not files and node.get("link"):
        files = [node]
    if not files:
        raise RuntimeError(f"no downloadable file in contents: {json.dumps(data)[:300]}")
    if prefer_ext:
        exts = [e.strip().lower() for e in prefer_ext.split(",") if e.strip()]
        preferred = [f for f in files if any(f.get("name", "").lower().endswith(e) for e in exts)]
        if preferred:
            files = preferred
    files.sort(key=lambda f: f.get("size", 0), reverse=True)
    return files[0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--prefer-ext", default="")
    args = ap.parse_args()

    m = re.search(r"gofile\.io/d/([A-Za-z0-9]+)", args.url)
    if not m:
        print(f"not a gofile /d/ link: {args.url}", file=sys.stderr)
        return 2
    code = m.group(1)

    token = guest_token()
    last_err = None
    for attempt in range(2):
        try:
            wt = website_token()
            data = contents(code, token, wt)
            if data.get("status") != "ok":
                raise RuntimeError(f"contents status={data.get('status')}")
            f = pick_file(data, args.prefer_ext)
            print(json.dumps({
                "link": f["link"],
                "token": token,
                "name": f.get("name", ""),
                "size": f.get("size", 0),
                "md5": f.get("md5", ""),
            }))
            return 0
        except Exception as e:  # retry once with a fresh wt/token
            last_err = e
            token = guest_token()
    print(f"resolve failed: {last_err}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
