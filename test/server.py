#!/usr/bin/env python3
"""Hostile provider for test/run.sh.

Serves Bing, Wikimedia Commons and NASA APOD look-alikes under
/<scenario>/<provider>/... and misbehaves according to the scenario:

  ok                    well-formed responses and a small valid JPEG
  json-oversized        chunked JSON that never stops (beyond the byte cap)
  json-stalled          headers, then silence
  json-gzip             gzip-encoded JSON body
  image-oversized-length  honest Content-Length far above the cap
  image-oversized-chunked chunked image bytes beyond the cap
  image-stalled         headers, then silence
  image-gzip            gzip-encoded JPEG body
  image-redirect        302 to another URL
  image-bad-host        image URL on a host outside the allowlist
  image-huge-dims       small PNG whose header claims 30000x30000
  image-not-image       HTML where an image should be
  nasa-video            NASA entries whose media_type is video
  nasa-404              NASA entries missing for every date
  nasa-html-fields      NASA title, credit and explanation carrying markup

Usage: server.py <path-to-valid.jpg>   (prints the bound port on stdout)
"""
import gzip
import json
import os
import struct
import sys
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

VALID_JPEG = open(sys.argv[1], "rb").read()
WORK_DIR = os.path.dirname(os.path.abspath(sys.argv[1]))
HITS_FILE = os.path.join(WORK_DIR, "injected-hits")
PWNED_FILE = os.path.join(WORK_DIR, "pwned")


def hostile_suffix(scenario, base):
    return {
        "url-newline-output": '\noutput = "%s"' % PWNED_FILE,
        "url-newline-output-bare": "\noutput = %s" % PWNED_FILE,
        "url-newline-url": '\nurl = "%s/nasa/injected"' % base,
        "url-crlf-output": '\r\noutput = "%s"' % PWNED_FILE,
        "url-quote-output": '"\noutput = "%s"\n#' % PWNED_FILE,
        "url-backslash": "\\",
        "url-tab": "\tx",
        "url-space-next": " --next " + base + "/nasa/injected",
    }.get(scenario)


def huge_png():
    """PNG with a 30000x30000 header and a token IDAT: identify -ping reads
    the header only, which is exactly what the check must rely on."""
    def chunk(kind, data):
        c = struct.pack(">I", len(data)) + kind + data
        return c + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", 30000, 30000, 8, 2, 0, 0, 0)
    idat = zlib.compress(b"\x00" * 16)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("server: " + (fmt % args) + "\n")

    def base(self, scenario):
        return "http://" + self.headers["Host"] + "/" + scenario

    def send(self, status, body, ctype="application/json", extra=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def send_chunked_forever(self, ctype, piece, limit):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        sent = 0
        try:
            while sent < limit:
                self.wfile.write(b"%x\r\n" % len(piece) + piece + b"\r\n")
                sent += len(piece)
            self.wfile.write(b"0\r\n\r\n")
        except BrokenPipeError:
            pass

    def stall(self, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", "100000")
        self.end_headers()
        try:
            time.sleep(15)
        except BrokenPipeError:
            pass

    def do_GET(self):
        url = urlparse(self.path)
        parts = url.path.strip("/").split("/")
        if len(parts) < 3:
            return self.send(404, b"nope", "text/plain")
        scenario, provider, rest = parts[0], parts[1], "/".join(parts[2:])
        qs = parse_qs(url.query)
        image_url = self.base(scenario) + "/" + provider + "/image.jpg"
        if provider == "nasa":
            image_url += "?w=1824&h=1227&fit=clip"
        if scenario == "image-bad-host":
            image_url = image_url.replace(self.headers["Host"].split(":")[0], "localhost", 1)
        urlbase = "/th?id=OHR.Test"
        suffix = hostile_suffix(scenario, self.base(scenario))
        if suffix is not None:
            image_url += suffix
            urlbase += suffix
        if scenario == "url-userinfo":
            urlbase = "@localhost:9/th?id=OHR.Test"
            image_url = image_url.replace("http://", "http://user@", 1)
        if rest == "injected":
            with open(HITS_FILE, "a") as hits:
                hits.write(self.path + "\n")
            return self.send(200, VALID_JPEG, "image/jpeg")

        # --- API responses -------------------------------------------------
        if rest in ("HPImageArchive.aspx", "api.php") or rest.startswith("apod-basic/"):
            if scenario == "json-oversized":
                return self.send_chunked_forever("application/json", b'{"images":[{"urlbase":"' + b"A" * 4096, 64 * 1024 * 1024)
            if scenario == "json-stalled":
                return self.stall("application/json")
            if provider == "bing":
                body = {"images": [{"urlbase": urlbase, "title": "Test", "copyright": "Test picture (© Nobody)",
                                    "copyrightlink": "https://example.invalid", "startdate": "20260908"}]}
                if scenario == "json-gzip":
                    return self.send(200, gzip.compress(json.dumps(body).encode()), extra={"Content-Encoding": "gzip"})
                return self.send(200, json.dumps(body).encode())
            if provider == "commons":
                if "imageinfo" in qs.get("prop", [""])[0]:
                    body = {"query": {"pages": [{"imageinfo": [{"mime": "image/jpeg", "thumburl": image_url,
                                                                "descriptionurl": "https://example.invalid",
                                                                "extmetadata": {"Artist": {"value": "Tester"},
                                                                                "LicenseShortName": {"value": "CC0"},
                                                                                "ImageDescription": {"value": "A test"}}}]}]}}
                else:
                    body = {"query": {"pages": [{"images": [{"title": "File:Test.jpg"}]}]}}
                return self.send(200, json.dumps(body).encode())
            if provider == "nasa":
                if scenario == "nasa-404":
                    return self.send(404, json.dumps({"code": "apod_basic_not_found", "message": "No entry", "data": {"status": 404}}).encode())
                stamp = rest.split("/")[-1]
                body = {"date": "20%s-%s-%s" % (stamp[0:2], stamp[2:4], stamp[4:6]), "title": "Test",
                        "media_type": "video" if scenario == "nasa-video" else "image",
                        "url": "https://science.nasa.gov/image-article/test/", "hdurl": image_url,
                        "credit": "<strong>Image Credit:</strong> NASA", "copyright": "Tester",
                        "explanation": "<strong>Explanation:</strong> A test",
                        "permalink": "https://science.nasa.gov/image-article/test/"}
                if scenario == "nasa-html-fields":
                    hostile = "<img src=x onerror=1><script>"
                    body["title"] = "Test" + hostile
                    body["copyright"] = "Tester" + hostile
                    body["credit"] = "<b>Credit</b>" + hostile
                    body["explanation"] = "<strong>Explanation:</strong> A test" + hostile
                return self.send(200, json.dumps(body).encode())
            return self.send(404, b"unknown provider", "text/plain")

        # --- image responses ---------------------------------------------
        if rest.startswith("th") or rest == "image.jpg":
            if scenario == "image-oversized-length":
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(1024 * 1024 * 1024))
                self.end_headers()
                try:
                    self.wfile.write(VALID_JPEG)
                except BrokenPipeError:
                    pass
                return
            if scenario == "image-oversized-chunked":
                return self.send_chunked_forever("image/jpeg", VALID_JPEG, 64 * 1024 * 1024)
            if scenario == "image-stalled":
                return self.stall("image/jpeg")
            if scenario == "image-gzip":
                return self.send(200, gzip.compress(VALID_JPEG), "image/jpeg", {"Content-Encoding": "gzip"})
            if scenario == "image-redirect":
                return self.send(302, b"", "text/plain", {"Location": "http://localhost:9/elsewhere.jpg"})
            if scenario == "image-huge-dims":
                return self.send(200, huge_png(), "image/png")
            if scenario == "image-not-image":
                return self.send(200, b"<html>not a picture</html>", "text/html")
            return self.send(200, VALID_JPEG, "image/jpeg")

        return self.send(404, b"nope", "text/plain")


if __name__ == "__main__":
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    httpd.daemon_threads = True
    print(httpd.server_address[1], flush=True)
    httpd.serve_forever()
