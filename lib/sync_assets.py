#!/usr/bin/env python3
"""Downloads the missing assets that page.json files refer to (--sync-assets).

Usage: lib/sync_assets.py --conf <config> [--page-dirs-from <file>] [--dry-run]

Run from the repo root; run.sh does this. One reader thread walks the
page.json files and works out where each asset goes, asking lib/asset_hooks.sh
for the adapter's hooks. Assets already on disk are skipped. Each URL is
fetched at most once, however many posts refer to it, and is then stored at
every place they need it.

Fetches are queued per site (the last two labels of the host name, so that
i1.example.com and i2.example.com count as one): one request at a time per
site with ASSET_DELAY seconds between them, and up to ASSET_JOBS sites at a
time. A temporary failure (no response, HTTP 429 or 5xx) is retried
ASSET_RETRIES times, ASSET_RETRY_DELAY seconds apart or after the server's
Retry-After, holding back the whole site meanwhile. A host whose connections
fail ASSET_HOST_FAILURE_LIMIT times in a row, or whose name does not resolve,
is given up on for the rest of the run.

Downloads go to OUTPUT_DIR/.asset-staging and are moved into place only once
complete and checked, so an interrupted run never leaves a partial file where
an asset belongs.
"""
import argparse
import collections
import datetime
import errno
import fcntl
import heapq
import http.client
import itertools
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import assets  # noqa: E402

USER_AGENT = "forum-backupper"
URL_SAFE_CHARS = ":/?&=%#+,;@~!$'()*[]"
MAX_RETRY_AFTER = 300
CONNECT_TIMEOUT = 15
IDLE_TIMEOUT = 60
CHUNK = 65536
STATUS_INTERVAL = 15
WAYBACK_BASE = "https://web.archive.org"
WAYBACK_LANE = "archive.org"
SECOND_LEVEL = {"co", "com", "net", "org", "ac", "gov", "edu", "ne", "or", "go"}

if sys.stdout.isatty():
    RED, GREEN, YELLOW, RESET = "\033[0;31m", "\033[0;32m", "\033[0;33m", "\033[0m"
else:
    RED = GREEN = YELLOW = RESET = ""

print_lock = threading.Lock()


def say(text, stream=None):
    with print_lock:
        print(text, file=stream or sys.stdout, flush=True)


def warn(color, message):
    say("%sWarning: %s%s" % (color, message, RESET if color else ""), sys.stderr)


# --- Config and adapter hooks -------------------------------------------------

class Hooks:
    """Client for lib/asset_hooks.sh, with the answers cached."""

    def __init__(self, conf):
        self.proc = subprocess.Popen(
            ["bash", "./lib/asset_hooks.sh", conf],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.cache = {}

    def ask(self, kind, a="", b="", c=""):
        request = b"".join(assets._b(x) + b"\0" for x in (kind, a, b, c))
        self.proc.stdin.write(request)
        self.proc.stdin.flush()
        reply = bytearray()
        while True:
            byte = self.proc.stdout.read(1)
            if not byte:
                raise RuntimeError("lib/asset_hooks.sh stopped answering")
            if byte == b"\0":
                return assets._s(bytes(reply))
            reply += byte

    def cached(self, key, *request):
        if key not in self.cache:
            self.cache[key] = self.ask(*request)
        return self.cache[key]

    def var(self, name, default=""):
        return self.cached(("var", name), "var", name) or default

    def avatar_relpath(self, post_id, profile_id, url):
        return self.cached(("avatar", profile_id, url), "avatar", post_id, profile_id, url)

    def image_relpath(self, post_id, url):
        return self.cached(("image", url), "image", post_id, url)

    def use_wayback(self, url):
        return self.cached(("wayback", url), "wayback", url) == "1"

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            self.proc.kill()


def number(hooks, names, default, kind=float):
    for name in names:
        value = hooks.var(name)
        if value:
            try:
                return kind(value)
            except ValueError:
                raise SystemExit("%s must be a number, not %r" % (name, value))
    return default


class Settings:
    def __init__(self, hooks):
        self.output_dir = hooks.var("OUTPUT_DIR")
        self.base_url = hooks.var("BASE_URL")
        self.adapter = hooks.var("ADAPTER", "unknown")
        self.jobs = max(1, number(hooks, ["ASSET_JOBS"], 8, int))
        self.delay = number(hooks, ["ASSET_DELAY"], 1)
        self.wayback_delay = number(hooks, ["WAYBACK_DELAY", "DELAY"], 1)
        self.retries = max(0, number(hooks, ["ASSET_RETRIES"], 2, int))
        self.retry_delay = number(hooks, ["ASSET_RETRY_DELAY"], 30)
        self.host_failure_limit = max(1, number(hooks, ["ASSET_HOST_FAILURE_LIMIT"], 3, int))
        self.fetch_timeout = number(hooks, ["ASSET_FETCH_TIMEOUT"], None)
        self.wayback_timeout = number(hooks, ["ASSET_FETCH_TIMEOUT", "WAYBACK_FETCH_TIMEOUT"], 60)
        self.wayback_snapshots = max(1, number(hooks, ["ASSET_WAYBACK_SNAPSHOTS"], 5, int))
        self.from_date = hooks.var("FROM_DATE")
        self.to_date = hooks.var("TO_DATE")
        self.wayback_base = hooks.var("ASSET_WAYBACK_BASE", WAYBACK_BASE).rstrip("/")


# --- Failure log --------------------------------------------------------------

class FailureLog:
    """Same format as before, so that tools/retry-failed-assets.py reads it."""

    def __init__(self, adapter):
        self.path = None
        self.adapter = adapter
        self.lock = threading.Lock()

    def add(self, page_json, post_id, url, target, http_status, issue):
        with self.lock:
            if self.path is None:
                self.path = "log/assets-%s-%d.log" % (self.adapter, time.time())
                os.makedirs("log", exist_ok=True)
            with open(self.path, "a", encoding="utf-8", errors="surrogateescape") as f:
                json.dump({
                    "timestamp": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
                    "page_json": page_json, "post_id": post_id, "url": url,
                    "filename_disk": target, "http_status": http_status, "issue": issue,
                }, f, ensure_ascii=False)
                f.write("\n")


# --- Staging and storing ------------------------------------------------------

class Staging:
    """OUTPUT_DIR/.asset-staging holds files being downloaded. It is on the
    same file system as the assets, so a finished file is moved into place
    in one step. A lock keeps two runs from sharing it; whatever is in it
    when a run starts was left by an interrupted run and is removed."""

    def __init__(self, output_dir):
        self.dir = os.path.join(output_dir, ".asset-staging")
        os.makedirs(self.dir, exist_ok=True)
        self.lock_fd = os.open(self.dir, os.O_RDONLY)
        try:
            fcntl.flock(self.lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("Another --sync-assets run is using %s" % output_dir)
        for name in os.listdir(self.dir):
            path = os.path.join(self.dir, name)
            shutil.rmtree(path) if os.path.isdir(path) else os.remove(path)
        self.counter = itertools.count()
        self.outside = set()  # temporary files outside the staging dir
        self.outside_lock = threading.Lock()

    def new_path(self):
        return os.path.join(self.dir, "%d.part" % next(self.counter))

    def install(self, source, target, keep_source):
        """Puts a copy of source (or source itself) at target, atomically."""
        os.makedirs(os.path.dirname(target) or ".", exist_ok=True)
        if keep_source:
            staged = self.new_path()
            shutil.copyfile(source, staged)
            sync_file(staged)
            source = staged
        try:
            os.replace(source, target)
        except OSError as e:
            if e.errno != errno.EXDEV:
                raise
            # A target on another file system: copy next to it, then rename.
            temporary = os.path.join(os.path.dirname(target), ".asset-%d.part" % next(self.counter))
            with self.outside_lock:
                self.outside.add(temporary)
            try:
                shutil.copyfile(source, temporary)
                sync_file(temporary)
                os.replace(temporary, target)
            finally:
                with self.outside_lock:
                    self.outside.discard(temporary)
                remove_quietly(temporary)
                remove_quietly(source)

    def cleanup(self):
        with self.outside_lock:
            for path in list(self.outside):
                remove_quietly(path)
        shutil.rmtree(self.dir, ignore_errors=True)


def sync_file(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def remove_quietly(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


# --- HTTP ---------------------------------------------------------------------

Response = collections.namedtuple("Response", "status error retry_after connect_failed")


class Stopped(Exception):
    pass


def _connection_class(base, idle_timeout):
    """base, but with the socket timeout raised from the connect timeout to
    idle_timeout once connected, so a dead host is given up on sooner than a
    slow download."""
    class Connection(base):
        def connect(self):
            super().connect()
            self.sock.settimeout(idle_timeout)
    return Connection


class _HTTPHandler(urllib.request.HTTPHandler):
    def __init__(self, idle_timeout):
        super().__init__()
        self.connection = _connection_class(http.client.HTTPConnection, idle_timeout)

    def http_open(self, req):
        return self.do_open(self.connection, req)


class _HTTPSHandler(urllib.request.HTTPSHandler):
    def __init__(self, idle_timeout):
        super().__init__()
        self.connection = _connection_class(http.client.HTTPSConnection, idle_timeout)

    def https_open(self, req):
        return self.do_open(self.connection, req, context=self._context)


def fetch(url, destination, timeout, stop):
    """Downloads url into the file destination. Returns a Response whose error
    is None on an HTTP 2xx with the whole body read. timeout caps the request
    as a whole; None leaves only the connect and idle timeouts."""
    deadline = time.monotonic() + timeout if timeout else None
    cap = timeout or float("inf")
    opener = urllib.request.build_opener(_HTTPHandler(min(IDLE_TIMEOUT, cap)),
                                         _HTTPSHandler(min(IDLE_TIMEOUT, cap)))
    request = urllib.request.Request(
        urllib.parse.quote(url, safe=URL_SAFE_CHARS), headers={"User-Agent": USER_AGENT})
    connected = False
    try:
        with opener.open(request, timeout=min(CONNECT_TIMEOUT, cap)) as response:
            connected = True
            with open(destination, "wb") as f:
                while True:
                    if stop.is_set():
                        raise Stopped()
                    if deadline is not None and time.monotonic() > deadline:
                        raise socket.timeout("timed out after %gs" % timeout)
                    chunk = response.read(CHUNK)
                    if not chunk:
                        break
                    f.write(chunk)
                f.flush()
                os.fsync(f.fileno())
            return Response(response.status, None, None, False)
    except urllib.error.HTTPError as e:
        retry_after = e.headers.get("Retry-After") if e.headers else None
        e.close()
        return Response(e.code, "HTTP %d" % e.code, retry_after, False)
    except urllib.error.URLError as e:
        reason = e.reason
        if isinstance(reason, socket.gaierror):
            text = "Could not resolve host: %s" % urllib.parse.urlparse(url).hostname
        elif isinstance(reason, OSError) and reason.strerror:
            text = reason.strerror
        else:
            text = str(reason)
        return Response(None, text, None, True)
    except Stopped:
        raise
    except (http.client.HTTPException, OSError, ValueError) as e:
        return Response(None, str(e) or type(e).__name__, None, not connected)


def transient(response):
    return response.error is not None and (
        response.status is None or response.status == 429 or response.status >= 500)


def lane_of(url):
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    if re.fullmatch(r"[\d.]+", host) or ":" in host:  # IPv4 or IPv6
        return host
    labels = host.split(".")
    if len(labels) >= 3 and len(labels[-1]) == 2 and labels[-2] in SECOND_LEVEL:
        return ".".join(labels[-3:])
    return ".".join(labels[-2:])


# --- Jobs and scheduling ------------------------------------------------------

class Job:
    """One URL to fetch, and every place it is to be stored."""

    def __init__(self, url, wayback, expects_image):
        self.url = url
        self.wayback = wayback
        self.expects_image = expects_image
        self.host = (urllib.parse.urlparse(url).hostname or "").lower()
        self.lane = WAYBACK_LANE if wayback else lane_of(url)
        self.targets = []  # (target, page_json, post_id)
        self.attempts = 0
        self.state = "pending"
        self.stored = None
        self.failure = None  # (http_status, issue)
        self.lock = threading.Lock()


class Lane:
    def __init__(self, key):
        self.key = key
        self.queue = collections.deque()
        self.busy = False
        self.scheduled = False
        self.ready_at = 0.0


class Scheduler:
    """Hands out jobs so that each lane has at most one in flight."""

    def __init__(self, stop):
        self.cv = threading.Condition()
        self.lanes = {}
        self.heap = []  # (ready_at, seq, lane) for idle lanes with work
        self.seq = itertools.count()
        self.unfinished = 0
        self.reading = True
        self.stop = stop

    def _schedule(self, lane):
        if lane.queue and not lane.busy and not lane.scheduled:
            lane.scheduled = True
            heapq.heappush(self.heap, (lane.ready_at, next(self.seq), lane))
            self.cv.notify()

    def submit(self, job):
        with self.cv:
            lane = self.lanes.get(job.lane)
            if lane is None:
                lane = self.lanes[job.lane] = Lane(job.lane)
            lane.queue.append(job)
            self.unfinished += 1
            self._schedule(lane)

    def reading_done(self):
        with self.cv:
            self.reading = False
            self.cv.notify_all()

    def take(self):
        with self.cv:
            while True:
                if self.stop.is_set() or (not self.reading and self.unfinished == 0):
                    self.cv.notify_all()
                    return None, None
                if self.heap:
                    ready_at, _, lane = self.heap[0]
                    wait = ready_at - time.monotonic()
                    if wait <= 0:
                        heapq.heappop(self.heap)
                        lane.scheduled = False
                        lane.busy = True
                        return lane, lane.queue.popleft()
                    self.cv.wait(wait)
                else:
                    self.cv.wait()

    def release(self, lane, job, pause, requeue=False):
        with self.cv:
            lane.busy = False
            lane.ready_at = time.monotonic() + pause
            if requeue:
                lane.queue.appendleft(job)
            else:
                self.unfinished -= 1
            self._schedule(lane)
            self.cv.notify_all()

    def counts(self):
        with self.cv:
            return self.unfinished, sum(1 for lane in self.lanes.values() if lane.busy)


class Syncer:
    def __init__(self, settings, hooks, dry_run):
        self.s = settings
        self.hooks = hooks
        self.dry_run = dry_run
        self.stop = threading.Event()
        self.scheduler = Scheduler(self.stop)
        self.log = FailureLog(settings.adapter)
        self.staging = None if dry_run else Staging(settings.output_dir)
        self.jobs = {}  # (url, wayback, expects_image) -> Job
        self.claimed = set()  # targets some job will write
        self.host_failures = collections.Counter()
        self.dead_hosts = {}
        self.dead_lock = threading.Lock()
        self.stats = collections.Counter()
        self.stats_lock = threading.Lock()
        self.bad_pages = 0

    def count(self, key, n=1):
        with self.stats_lock:
            self.stats[key] += n

    # --- Reading ---

    def rows(self, json_file, page):
        """Yields (post_id, kind, url, profile_id, filename_orig, filename_disk,
        storage, expects_image, page_subdir) like the old jq query did."""
        for post in page.get("posts") or []:
            if not isinstance(post, dict):
                continue
            meta = post.get("post") or {}
            post_id = jq_str(meta.get("id"))
            subdir = jq_alt(meta.get("page")) or jq_alt(meta.get("chain"))
            author = post.get("author") or {}
            content = post.get("content") or {}
            avatar = author.get("avatar_url")
            if avatar and isinstance(avatar, str):
                profile_id = jq_alt(author.get("profile_id"))
                yield post_id, "avatar", avatar, profile_id, "", "", "assets", True, subdir
            for image in content.get("images") or []:
                if isinstance(image, str):
                    storage = "assets" if image.startswith("/") and not image.startswith("//") else "post"
                    yield post_id, "image", image, "", "", "", storage, True, subdir
            for attachment in content.get("attachments") or []:
                if isinstance(attachment, dict) and isinstance(attachment.get("url"), str):
                    yield (post_id, "attachment", attachment["url"], "",
                           jq_alt(attachment.get("filename_orig")), jq_alt(attachment.get("filename_disk")),
                           "post", False, subdir)

    def target_of(self, json_file, row):
        post_id, kind, url, profile_id, filename_orig, filename_disk, storage, _, subdir = row
        relpath = ""
        if kind == "avatar":
            relpath = self.hooks.avatar_relpath(post_id, profile_id, url)
        elif kind == "image":
            relpath = self.hooks.image_relpath(post_id, url)
        if relpath:
            return "%s/%s" % (self.s.output_dir, relpath)
        if storage == "assets":
            return "%s/%s" % (self.s.output_dir, assets.assets_relpath(url))
        if kind == "attachment" and filename_disk:
            name = filename_disk
        else:
            name = assets.post_local_filename(post_id, kind, url, filename_orig)
        page_dir = os.path.dirname(json_file)
        return "%s%s/%s" % (page_dir, "/" + subdir if subdir else "", name)

    def read_page(self, json_file):
        try:
            with open(json_file, encoding="utf-8") as f:
                page = json.load(f)
            if not isinstance(page, dict) or not isinstance(page.get("posts"), list):
                raise ValueError("no posts list")
        except FileNotFoundError:
            say("Page JSON not found: %s" % json_file, sys.stderr)
            self.bad_pages += 1
            return
        except (OSError, ValueError) as e:
            say("Invalid page JSON: %s (%s)" % (json_file, e), sys.stderr)
            self.bad_pages += 1
            return

        for row in self.rows(json_file, page):
            if self.stop.is_set():
                return
            self.count("references")
            target = self.target_of(json_file, row)
            if target in self.claimed or os.path.isfile(target):
                continue
            self.claimed.add(target)
            post_id, url, expects_image = row[0], row[2], row[7]
            resolved = assets.resolve_url(url, self.s.base_url)
            wayback = self.hooks.use_wayback(resolved)
            self.add_target(resolved, wayback, expects_image, target, json_file, post_id)

    def add_target(self, url, wayback, expects_image, target, json_file, post_id):
        self.count("missing")
        key = (url, wayback, expects_image)
        job = self.jobs.get(key)
        if job is None:
            job = self.jobs[key] = Job(url, wayback, expects_image)
            job.targets.append((target, json_file, post_id))
            self.count("urls")
            if self.dry_run:
                say("%s%s\n  -> %s" % ("[wayback] " if wayback else "", url, target))
            else:
                self.scheduler.submit(job)
            return
        if self.dry_run:
            say("%s\n  -> %s (same download)" % (url, target))
            return
        with job.lock:
            if job.state == "pending":
                job.targets.append((target, json_file, post_id))
                return
            state, stored, failure = job.state, job.stored, job.failure
        if state == "done":
            self.store(stored, [(target, json_file, post_id)], job, keep_source=True)
        else:
            self.log.add(json_file, post_id, url, target, *failure)
            self.count("failed")

    def read_all(self, page_jsons):
        try:
            for number, json_file in enumerate(page_jsons, 1):
                if self.stop.is_set():
                    break
                self.read_page(json_file)
                self.count("pages")
        except Exception as e:  # noqa: BLE001 - the run must not hang
            say("Error while reading pages: %s" % e, sys.stderr)
            self.bad_pages += 1
        finally:
            self.scheduler.reading_done()

    # --- Fetching ---

    def worker(self):
        while True:
            lane, job = self.scheduler.take()
            if job is None:
                return
            pause, requeue = 0.0, False
            try:
                pause, requeue = self.run_job(job)
            except Stopped:
                pass
            except Exception as e:  # noqa: BLE001 - one bad asset must not stop the rest
                self.fail(job, "", "internal error: %s" % e, "unexpected error for %s: %s" % (job.url, e), RED)
            finally:
                self.scheduler.release(lane, job, pause, requeue)

    def run_job(self, job):
        """Returns (seconds before the lane's next request, whether to retry)."""
        with self.dead_lock:
            dead = self.dead_hosts.get(job.host)
        if dead:
            self.fail(job, "", dead, "skipping %s: %s" % (job.url, dead), RED)
            return 0.0, False
        job.attempts += 1
        if job.wayback:
            return self.run_wayback(job), False
        return self.run_direct(job)

    def note_connection(self, job, response):
        """Tracks failed connections per host. Returns the reason the host is
        now given up on, or None."""
        with self.dead_lock:
            if not response.connect_failed:
                self.host_failures[job.host] = 0
                return None
            self.host_failures[job.host] += 1
            if self.host_failures[job.host] >= self.s.host_failure_limit:
                reason = "host unreachable (%s)" % response.error
                if job.host not in self.dead_hosts:
                    self.dead_hosts[job.host] = reason
                    warn(YELLOW, "giving up on %s for this run: %s" % (job.host, response.error))
                return reason
            return None

    def retry_pause(self, response):
        pause = self.s.retry_delay
        if response.retry_after and response.retry_after.isdigit():
            pause = max(pause, min(int(response.retry_after), MAX_RETRY_AFTER))
        return pause

    def run_direct(self, job):
        body = self.staging.new_path()
        try:
            self.count("requests")
            response = fetch(job.url, body, self.s.fetch_timeout, self.stop)
            dead = self.note_connection(job, response)
            if response.error is None:
                if job.expects_image and not file_looks_like_image(body):
                    self.fail(job, str(response.status), "did not look like image data",
                              "asset at %s did not look like image data" % job.url, YELLOW)
                else:
                    self.succeed(job, body)
                return self.s.delay, False
            if transient(response) and not dead and job.attempts <= self.s.retries:
                pause = self.retry_pause(response)
                say("  %s: %s; trying again in %gs (attempt %d of %d)" % (
                    job.url, response.error, pause, job.attempts + 1, self.s.retries + 1))
                return pause, True
            if response.status is not None:
                self.fail(job, str(response.status), "",
                          "asset unavailable at %s (HTTP %d)" % (job.url, response.status), RED)
            else:
                self.fail(job, "", response.error,
                          "failed to download %s: %s" % (job.url, response.error), RED)
            return self.s.delay, False
        finally:
            remove_quietly(body)

    def wayback_request(self, url, destination):
        """One request to the archive, retried while the failure is temporary.
        The worker holds the archive lane meanwhile, so it paces itself."""
        for attempt in range(1, self.s.retries + 2):
            if self.stop.wait(self.s.wayback_delay):
                raise Stopped()
            self.count("requests")
            response = fetch(url, destination, self.s.wayback_timeout, self.stop)
            if not transient(response) or attempt > self.s.retries:
                return response
            if self.stop.wait(self.retry_pause(response)):
                raise Stopped()
        return response

    def run_wayback(self, job):
        """Fetches the newest good capture of job.url from the Wayback Machine."""
        query = {"url": job.url, "fl": "timestamp,digest", "filter": "statuscode:200", "output": "text"}
        if self.s.from_date:
            query["from"] = self.s.from_date
        if self.s.to_date:
            query["to"] = self.s.to_date
        body = self.staging.new_path()
        try:
            response = self.wayback_request(
                "%s/cdx/search/cdx?%s" % (self.s.wayback_base, urllib.parse.urlencode(query)), body)
            if response.error:
                self.fail(job, "", "wayback lookup failed: %s" % response.error,
                          "wayback lookup failed for %s: %s" % (job.url, response.error), RED)
                return 0.0
            with open(body, "rb") as f:
                lines = f.read().decode("ascii", "ignore").splitlines()
            captures = {}
            for line in lines:
                fields = line.split()
                if len(fields) >= 1 and re.fullmatch(r"\d{14}", fields[0]):
                    captures[fields[0]] = fields[1] if len(fields) > 1 else ""
            if not captures:
                self.fail(job, "", "no wayback snapshots", "no wayback snapshots for %s" % job.url, YELLOW)
                return 0.0
            digests = {d for d in captures.values() if d}

            problem = None
            for timestamp in sorted(captures, reverse=True)[:self.s.wayback_snapshots]:
                response = self.wayback_request(
                    "%s/web/%sid_/%s" % (self.s.wayback_base, timestamp, job.url), body)
                if response.error:
                    problem = problem or "all wayback snapshots failed"
                    continue
                if job.expects_image and not file_looks_like_image(body):
                    problem = "did not look like image data"
                    continue
                if len(digests) > 1:
                    issue = "wayback snapshots differ (%d distinct payloads); kept latest" % len(digests)
                    warn(YELLOW, "wayback snapshots differ for %s (%d distinct 200-OK payloads); kept latest"
                         % (job.url, len(digests)))
                    for target, json_file, post_id in job.targets:
                        self.log.add(json_file, post_id, job.url, target, "200", issue)
                self.succeed(job, body)
                return 0.0
            if problem == "did not look like image data":
                self.fail(job, "200", problem, "wayback asset at %s did not look like image data" % job.url, YELLOW)
            else:
                self.fail(job, "", problem, "all wayback snapshots failed for %s" % job.url, RED)
            return 0.0
        finally:
            remove_quietly(body)

    # --- Outcomes ---

    def succeed(self, job, body):
        with job.lock:
            targets = list(job.targets)
            stored = self.store(body, targets, job, keep_source=False)
            job.stored = stored
            job.state = "done" if stored else "failed"
            if not stored:
                job.failure = ("", "could not store the file")

    def store(self, source, targets, job, keep_source):
        """Stores source at each target; returns one that now holds it."""
        stored = None
        for number, (target, json_file, post_id) in enumerate(targets, 1):
            try:
                if not os.path.isfile(target):
                    self.staging.install(source, target, keep_source or number < len(targets))
                    say("%sDownloaded %s%s" % (GREEN, target, RESET))
                stored = stored or target
                self.count("stored")
            except OSError as e:
                warn(RED, "could not store %s: %s" % (target, e))
                self.log.add(json_file, post_id, job.url, target, "", "could not store: %s" % e)
                self.count("failed")
        return stored

    def fail(self, job, http_status, issue, message, color):
        warn(color, message)
        with job.lock:
            job.state = "failed"
            job.failure = (http_status, issue)
            targets = list(job.targets)
        for target, json_file, post_id in targets:
            self.log.add(json_file, post_id, job.url, target, http_status, issue)
        self.count("failed", len(targets))

    # --- Running ---

    def status_line(self, total_pages):
        unfinished, active = self.scheduler.counts()
        with self.stats_lock:
            s = dict(self.stats)
        return ("Assets: %d/%d pages read, %d missing assets from %d URLs; "
                "%d stored, %d failed, %d URLs to go (%d sites active)" % (
                    s.get("pages", 0), total_pages, s.get("missing", 0), s.get("urls", 0),
                    s.get("stored", 0), s.get("failed", 0), unfinished, active))

    def run(self, page_jsons):
        if self.dry_run:
            self.read_all(page_jsons)
            say("%d missing assets from %d URLs" % (self.stats["missing"], self.stats["urls"]))
            return
        reader = threading.Thread(target=self.read_all, args=(page_jsons,), daemon=True)
        workers = [threading.Thread(target=self.worker, daemon=True) for _ in range(self.s.jobs)]
        reader.start()
        for w in workers:
            w.start()
        next_status = time.monotonic() + STATUS_INTERVAL
        while any(w.is_alive() for w in workers):
            for w in workers:
                w.join(timeout=1)
                if time.monotonic() >= next_status:
                    say(self.status_line(len(page_jsons)))
                    next_status = time.monotonic() + STATUS_INTERVAL
        reader.join()
        say(self.status_line(len(page_jsons)))
        if self.log.path:
            say("Assets that could not be downloaded are listed in %s" % self.log.path)

    def interrupt(self):
        self.stop.set()
        with self.scheduler.cv:
            self.scheduler.cv.notify_all()


def jq_str(value):
    """The string `jq -r` prints for a JSON value."""
    if value is None:
        return "null"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, str):
        return value
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return json.dumps(value)


def jq_alt(value):
    """jq -r of `value // ""`."""
    return "" if value is None or value is False else jq_str(value)


def file_looks_like_image(path):
    with open(path, "rb") as f:
        return assets.looks_like_image(f.read(4096))


def find_page_jsons(output_dir):
    found = []
    for directory, subdirs, files in os.walk(output_dir):
        subdirs[:] = sorted(d for d in subdirs if d != ".asset-staging")
        if "page.json" in files:
            found.append(os.path.join(directory, "page.json"))
    return found


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--conf", required=True, help="the forum's config file")
    parser.add_argument("--page-dirs-from", metavar="FILE",
                        help="NUL-separated page directories to read, instead of all of OUTPUT_DIR")
    parser.add_argument("--dry-run", action="store_true",
                        help="only list the assets that would be downloaded")
    return parser.parse_args()


def main():
    args = parse_args()
    sys.stdout.reconfigure(errors="surrogateescape")
    sys.stderr.reconfigure(errors="surrogateescape")
    hooks = Hooks(args.conf)
    try:
        settings = Settings(hooks)
        if not settings.output_dir or not os.path.isdir(settings.output_dir):
            say("Output dir not found: %s" % settings.output_dir, sys.stderr)
            return 1
        if args.page_dirs_from:
            with open(args.page_dirs_from, "rb") as f:
                dirs = [assets._s(d) for d in f.read().split(b"\0") if d]
            page_jsons = [os.path.join(d, "page.json") for d in dirs]
        else:
            page_jsons = find_page_jsons(settings.output_dir)
            if not page_jsons:
                say("No page.json files found under %s" % settings.output_dir, sys.stderr)
                return 1

        syncer = Syncer(settings, hooks, args.dry_run)
        signal.signal(signal.SIGTERM, signal.default_int_handler)
        try:
            syncer.run(page_jsons)
        except KeyboardInterrupt:
            syncer.interrupt()
            say("Interrupted; removing unfinished downloads", sys.stderr)
            return 130
        finally:
            if syncer.staging:
                syncer.staging.cleanup()
        return 1 if syncer.bad_pages else 0
    finally:
        hooks.close()


if __name__ == "__main__":
    sys.exit(main())
