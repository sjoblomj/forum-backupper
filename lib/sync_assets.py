#!/usr/bin/env python3
"""Downloads the missing assets that page.json files refer to (--sync-assets).

Usage: lib/sync_assets.py --conf <config> [--page-dirs-from <file> | --retry-log <file>] [--dry-run]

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

With --retry-log, the assets come from a failure log of an earlier run
instead: each one whose file is still missing is tried on its live URL again
and then in the Wayback Machine. What is still missing is written to a new
log next to the given one, which can be retried in turn.

Downloads go to OUTPUT_DIR/.asset-staging and are moved into place only once
complete and checked, so an interrupted run never leaves a partial file where
an asset belongs.

Every URL the pages use whose file is on disk is listed in
OUTPUT_DIR/assets-manifest.jsonl (see Manifest), once per spelling.
--backfill-manifest only does that listing, without downloading.
"""
import argparse
import collections
import datetime
import errno
import functools
import hashlib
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
WAYBACK_MAX_DELAY = 120  # seconds; how far the archive's pace is slowed down
WAYBACK_SPEEDUP = 0.9  # pace factor after each request that was not throttled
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
    """One JSON object per line; --retry-log reads it back."""

    def __init__(self, adapter, directory="log", suffix=""):
        self.path = None
        self.adapter = adapter
        self.directory = directory
        self.suffix = suffix
        self.lock = threading.Lock()

    def add(self, page_json, post_id, url, target, http_status, issue):
        with self.lock:
            if self.path is None:
                self.path = os.path.join(self.directory, "assets-%s%s-%d.log" % (
                    self.adapter, self.suffix, time.time()))
                os.makedirs(self.directory, exist_ok=True)
            with open(self.path, "a", encoding="utf-8", errors="surrogateescape") as f:
                json.dump({
                    "timestamp": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
                    "page_json": page_json, "post_id": post_id, "url": url,
                    "filename_disk": target, "http_status": http_status, "issue": issue,
                }, f, ensure_ascii=False)
                f.write("\n")


# --- Manifest -----------------------------------------------------------------

MANIFEST_NAME = "assets-manifest.jsonl"


def file_digest(path):
    """Returns (size, sha256 hex) of a file."""
    h = hashlib.sha256()
    size = 0
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(CHUNK), b""):
            h.update(chunk)
            size += len(chunk)
    return size, h.hexdigest()


class Manifest:
    """OUTPUT_DIR/assets-manifest.jsonl: one JSON object per line linking a
    URL that posts use to the file on disk that holds it. Each (url, path)
    pair is listed once; a file that several spellings of a URL lead to
    (http://example.com/a.gif and http://www.example.com/a.gif, say) has a
    line for each. Lines are only ever appended, across runs. `source` is
    where the bytes came from (the Wayback snapshot for archived assets), or
    null when the file was already on disk and that is not known. `path` is
    relative to OUTPUT_DIR."""

    def __init__(self, output_dir):
        self.output_dir = output_dir
        self.path = os.path.join(output_dir, MANIFEST_NAME)
        self.lock = threading.Lock()
        self.added = 0
        self.known = set()  # (url, path)
        try:
            with open(self.path, encoding="utf-8", errors="surrogateescape") as f:
                for line in f:
                    try:
                        entry = json.loads(line)
                        self.known.add((entry["url"], entry["path"]))
                    except (ValueError, KeyError, TypeError):
                        continue  # e.g. a line cut short by a crash
        except FileNotFoundError:
            pass

    def relpath(self, target):
        return os.path.relpath(target, self.output_dir)

    def has(self, url, target):
        with self.lock:
            return (url, self.relpath(target)) in self.known

    def add(self, url, source, target, page_json, post_id, size, sha256):
        """Lists url for target, unless it already is."""
        key = (url, self.relpath(target))
        entry = {
            "timestamp": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
            "url": url, "source": source, "path": self.relpath(target),
            "page_json": self.relpath(page_json) if page_json else "", "post_id": post_id,
            "size": size, "sha256": sha256,
        }
        line = json.dumps(entry, ensure_ascii=False) + "\n"
        with self.lock:
            if key in self.known:
                return
            with open(self.path, "a", encoding="utf-8", errors="surrogateescape") as f:
                f.write(line)
            self.known.add(key)
            self.added += 1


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
        self.source = None  # the URL the stored bytes came from
        self.digest = None  # (size, sha256) of the stored bytes
        self.failure = None  # (http_status, issue)
        self.live_failure = None  # (http_status, issue) when falling back to Wayback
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

    def _lane(self, key):
        lane = self.lanes.get(key)
        if lane is None:
            lane = self.lanes[key] = Lane(key)
        return lane

    def submit(self, job):
        with self.cv:
            lane = self._lane(job.lane)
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
        """With requeue, the job goes back into its lane: first in line if it
        is the lane it came from, else last (it has moved to another lane)."""
        with self.cv:
            lane.busy = False
            lane.ready_at = time.monotonic() + pause
            if requeue and job.lane == lane.key:
                lane.queue.appendleft(job)
            elif requeue:
                target = self._lane(job.lane)
                target.queue.append(job)
                self._schedule(target)
            else:
                self.unfinished -= 1
            self._schedule(lane)
            self.cv.notify_all()

    def counts(self):
        """Returns (jobs not yet finished, sites with a request in flight,
        sites with work queued that are waiting for their next turn)."""
        with self.cv:
            downloading = waiting = 0
            for lane in self.lanes.values():
                if lane.busy:
                    downloading += 1
                elif lane.queue:
                    waiting += 1
            return self.unfinished, downloading, waiting


class Syncer:
    """With wayback_fallback, an asset that cannot be had from its live URL is
    then looked for in the Wayback Machine (--retry-log)."""

    def __init__(self, settings, hooks, dry_run, log=None, wayback_fallback=False, record_only=False):
        self.s = settings
        self.record_only = record_only  # only list what is on disk (--backfill-manifest)
        self.hooks = hooks
        self.dry_run = dry_run
        self.wayback_fallback = wayback_fallback
        self.total_pages = None
        self.stop = threading.Event()
        self.scheduler = Scheduler(self.stop)
        self.log = log or FailureLog(settings.adapter)
        self.staging = None if dry_run else Staging(settings.output_dir)
        self.manifest = None if dry_run else Manifest(settings.output_dir)
        self.jobs = {}  # (url, wayback, expects_image) -> Job
        self.claimed = set()  # targets some job will write
        # Other URLs that lead to a claimed target, to list in the manifest
        # once the file is stored. listing_lock makes storing a file and
        # listing it one step, so a URL is never listed with a null source
        # just before its own download would list it.
        self.aliases = collections.defaultdict(list)  # target -> [(url, page_json, post_id)]
        self.stored_here = {}  # target -> (source, (size, sha256)) of files this run stored
        self.listing_lock = threading.Lock()
        self.host_failures = collections.Counter()
        self.dead_hosts = {}
        self.dead_lock = threading.Lock()
        # Seconds between requests to the archive. Only one is in flight at a
        # time (they share a lane), so this needs no lock.
        self.wayback_pace = settings.wayback_delay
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
            post_id, url, expects_image = row[0], row[2], row[7]
            resolved = assets.resolve_url(url, self.s.base_url)
            self.list_url(resolved, target, json_file, post_id)
            if target in self.claimed or os.path.isfile(target) or self.record_only:
                continue
            self.claimed.add(target)
            wayback = self.hooks.use_wayback(resolved)
            self.add_target(resolved, wayback, expects_image, target, json_file, post_id)

    def list_url(self, url, target, json_file, post_id):
        """Lists url for target in the manifest: now if the file is on disk,
        or once this run has stored it if a job is to."""
        if self.manifest is None or self.manifest.has(url, target):
            return
        with self.listing_lock:
            if target in self.stored_here:
                origin, digest = self.stored_here[target]
                self.manifest.add(url, origin, target, json_file, post_id, *digest)
            elif os.path.isfile(target):
                self.manifest.add(url, None, target, json_file, post_id, *file_digest(target))
            elif target in self.claimed:
                self.aliases[target].append((url, json_file, post_id))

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
        for json_file in page_jsons:
            if self.stop.is_set():
                break
            self.read_page(json_file)
            self.count("pages")

    def read_failure_log(self, entries):
        for entry in entries:
            if self.stop.is_set():
                return
            url, target = entry["url"], entry["filename_disk"]
            self.list_url(url, target, entry.get("page_json", ""), entry.get("post_id", ""))
            if target in self.claimed:
                continue
            self.claimed.add(target)
            self.add_target(url, self.hooks.use_wayback(url), logged_image(entry), target,
                            entry.get("page_json", ""), entry.get("post_id", ""))

    def _reading(self, read, args):
        try:
            read(*args)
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
        if job.wayback:
            return self.run_wayback(job), False
        with self.dead_lock:
            dead = self.dead_hosts.get(job.host)
        if dead:
            return self.give_up_direct(job, "", dead, "skipping %s: %s" % (job.url, dead), RED, 0.0)
        job.attempts += 1
        return self.run_direct(job)

    def give_up_direct(self, job, http_status, issue, message, color, pause):
        """Fails a job whose live URL did not work, or with wayback_fallback
        moves it to the Wayback Machine's lane. Returns what run_job does."""
        if not self.wayback_fallback:
            self.fail(job, http_status, issue, message, color)
            return pause, False
        say("  %s: %s; trying the Wayback Machine" % (job.url, issue or "HTTP %s" % http_status))
        job.live_failure = (http_status, issue or "HTTP %s" % http_status)
        job.wayback = True
        job.lane = WAYBACK_LANE
        return pause, True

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
                problem = self.body_problem(job, body)
                if problem:
                    return self.give_up_direct(job, str(response.status), problem,
                                               "asset at %s: %s" % (job.url, problem), YELLOW, self.s.delay)
                self.succeed(job, body, job.url)
                return self.s.delay, False
            if transient(response) and not dead and job.attempts <= self.s.retries:
                pause = self.retry_pause(response)
                say("  %s: %s; trying again in %gs (attempt %d of %d)" % (
                    job.url, response.error, pause, job.attempts + 1, self.s.retries + 1))
                return pause, True
            if response.status is not None:
                return self.give_up_direct(job, str(response.status), "",
                                           "asset unavailable at %s (HTTP %d)" % (job.url, response.status),
                                           RED, self.s.delay)
            return self.give_up_direct(job, "", response.error,
                                       "failed to download %s: %s" % (job.url, response.error),
                                       RED, self.s.delay)
        finally:
            remove_quietly(body)

    def wayback_request(self, url, destination):
        """One request to the archive, retried while the failure is temporary.
        The worker holds the archive lane meanwhile, so it paces itself."""
        for attempt in range(1, self.s.retries + 2):
            if self.stop.wait(self.wayback_pace):
                raise Stopped()
            self.count("requests")
            response = fetch(url, destination, self.s.wayback_timeout, self.stop)
            self.adjust_wayback_pace(response)
            if not transient(response) or attempt > self.s.retries:
                return response
            if self.stop.wait(self.retry_pause(response)):
                raise Stopped()
        return response

    def adjust_wayback_pace(self, response):
        """The archive answers HTTP 429 or 503, or refuses connections, when
        it is asked too often, and blocks for longer if that goes on. So each
        such answer doubles the time between requests, up to
        WAYBACK_MAX_DELAY, and every other answer eases it back towards
        WAYBACK_DELAY."""
        base = self.s.wayback_delay
        old = self.wayback_pace
        if transient(response):
            self.wayback_pace = min(max(old * 2, base, 1.0), max(WAYBACK_MAX_DELAY, base))
            if self.wayback_pace > old:
                warn(YELLOW, "the Wayback Machine is throttling or overloaded (%s); "
                             "now waiting %gs between its requests" % (response.error, self.wayback_pace))
        elif old > base:
            self.wayback_pace = max(base, old * WAYBACK_SPEEDUP)
            if self.wayback_pace == base or old - base < 0.5:
                self.wayback_pace = base
                say("The Wayback Machine is answering normally again; back to %gs between its requests" % base)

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

            bad_body = None
            for timestamp in sorted(captures, reverse=True)[:self.s.wayback_snapshots]:
                snapshot = "%s/web/%sid_/%s" % (self.s.wayback_base, timestamp, job.url)
                response = self.wayback_request(snapshot, body)
                if response.error:
                    continue
                bad_body = self.body_problem(job, body)
                if bad_body:
                    continue
                if len(digests) > 1:
                    issue = "wayback snapshots differ (%d distinct payloads); kept latest" % len(digests)
                    warn(YELLOW, "wayback snapshots differ for %s (%d distinct 200-OK payloads); kept latest"
                         % (job.url, len(digests)))
                    for target, json_file, post_id in job.targets:
                        self.log.add(json_file, post_id, job.url, target, "200", issue)
                self.succeed(job, body, snapshot)
                return 0.0
            if bad_body:
                self.fail(job, "200", bad_body, "wayback asset at %s: %s" % (job.url, bad_body), YELLOW)
            else:
                self.fail(job, "", "all wayback snapshots failed",
                          "all wayback snapshots failed for %s" % job.url, RED)
            return 0.0
        finally:
            remove_quietly(body)

    def body_problem(self, job, path):
        """Returns why a downloaded file is not the asset, or None if it is."""
        with open(path, "rb") as f:
            data = f.read(4096)
        if job.expects_image:
            return None if assets.looks_like_image(data) else "did not look like image data"
        # Other attachments can be anything, including HTML, so only one
        # named as an image can be told to be wrong.
        if assets.looks_like_html(data) and any(
                target.lower().endswith(assets.IMAGE_EXTENSIONS) for target, _, _ in job.targets):
            return "got an HTML page instead of the image"
        return None

    # --- Outcomes ---

    def succeed(self, job, body, source):
        with job.lock:
            job.source = source
            job.digest = file_digest(body)
            targets = list(job.targets)
            stored = self.store(body, targets, job, keep_source=False)
            job.stored = stored
            job.state = "done" if stored else "failed"
            if not stored:
                job.failure = ("", "could not store the file")
        if stored:
            self.count("from wayback" if job.wayback else "from live", len(targets))

    def store(self, source, targets, job, keep_source):
        """Stores source at each target; returns one that now holds it."""
        stored = None
        for number, (target, json_file, post_id) in enumerate(targets, 1):
            try:
                with self.listing_lock:
                    if os.path.isfile(target):
                        # Put there by someone else: its bytes may not be ours.
                        origin, digest = None, file_digest(target)
                    else:
                        self.staging.install(source, target, keep_source or number < len(targets))
                        say("%sDownloaded %s%s" % (GREEN, target, RESET))
                        origin, digest = job.source, job.digest
                        self.stored_here[target] = (origin, digest)
                    self.manifest.add(job.url, origin, target, json_file, post_id, *digest)
                    for url, alias_json, alias_post in self.aliases.pop(target, []):
                        self.manifest.add(url, origin, target, alias_json, alias_post, *digest)
                stored = stored or target
                self.count("stored")
            except OSError as e:
                warn(RED, "could not store %s: %s" % (target, e))
                self.log.add(json_file, post_id, job.url, target, "", "could not store: %s" % e)
                self.count("failed")
        return stored

    def fail(self, job, http_status, issue, message, color):
        warn(color, message)
        if job.live_failure:
            # Keep the live status: the Wayback Machine's says little.
            http_status, live_issue = job.live_failure
            issue = "live: %s; wayback: %s" % (live_issue, issue.replace("wayback ", "", 1))
        with job.lock:
            job.state = "failed"
            job.failure = (http_status, issue)
            targets = list(job.targets)
        for target, json_file, post_id in targets:
            self.log.add(json_file, post_id, job.url, target, http_status, issue)
        self.count("failed", len(targets))

    # --- Running ---

    def status_line(self):
        unfinished, downloading, waiting = self.scheduler.counts()
        with self.stats_lock:
            s = dict(self.stats)
        pages = ("%d/%d pages read, " % (s.get("pages", 0), self.total_pages)
                 if self.total_pages is not None else "")
        slowed = ("; Wayback slowed to %.1fs between requests" % self.wayback_pace
                  if self.wayback_pace > self.s.wayback_delay else "")
        return ("Assets: %s%d missing assets from %d URLs; "
                "%d stored, %d failed, %d URLs to go "
                "(%d sites downloading, %d waiting for their next turn)%s" % (
                    pages, s.get("missing", 0), s.get("urls", 0),
                    s.get("stored", 0), s.get("failed", 0), unfinished, downloading, waiting, slowed))

    def run(self, read, *args):
        """Calls read(*args), which hands assets to add_target (read_all does
        so for page.json files), while the workers download them."""
        if self.dry_run:
            read(*args)
            say("%d missing assets from %d URLs" % (self.stats["missing"], self.stats["urls"]))
            return
        reader = threading.Thread(target=self._reading, args=(read, args), daemon=True)
        workers = [threading.Thread(target=self.worker, daemon=True) for _ in range(self.s.jobs)]
        reader.start()
        for w in workers:
            w.start()
        next_status = time.monotonic() + STATUS_INTERVAL
        while any(w.is_alive() for w in workers):
            for w in workers:
                w.join(timeout=1)
                if time.monotonic() >= next_status:
                    say(self.status_line())
                    next_status = time.monotonic() + STATUS_INTERVAL
        reader.join()
        say(self.status_line())
        if self.manifest.added:
            say("Listed %d new URL(s) in %s" % (self.manifest.added, self.manifest.path))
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


def read_failure_log(path):
    """Returns the entries of a failure log whose file is still missing, and
    the number of those that have no URL to try."""
    entries, no_url, seen = [], 0, set()
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        for number, line in enumerate(f, 1):
            try:
                entry = json.loads(line)
                key = (entry["url"], entry["filename_disk"])
            except (ValueError, KeyError, TypeError):
                warn("", "skipping bad line %s:%d" % (path, number))
                continue
            if key in seen or os.path.isfile(entry["filename_disk"]):
                continue
            seen.add(key)
            if entry["url"]:
                entries.append(entry)
            else:
                no_url += 1
    return entries, no_url


@functools.lru_cache(maxsize=256)
def attachment_names(page_json):
    """Returns the on-disk names of the attachments in a page.json."""
    try:
        with open(page_json, encoding="utf-8") as f:
            posts = json.load(f).get("posts") or []
    except (OSError, ValueError, AttributeError):
        return frozenset()
    return frozenset(
        a.get("filename_disk")
        for post in posts if isinstance(post, dict)
        for a in (post.get("content") or {}).get("attachments") or []
        if isinstance(a, dict)
    )


def logged_image(entry):
    """A failure log does not say what kind an asset is, but its name and
    page do: attachments are named as such or listed in the page."""
    name = os.path.basename(entry["filename_disk"])
    if re.match(r"^.*-attachment-[0-9a-f]{10}-", name):
        return False
    return name not in attachment_names(entry.get("page_json", ""))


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
    parser.add_argument("--retry-log", metavar="FILE",
                        help="retry the assets in a failure log of an earlier run, "
                             "on their live URL and then in the Wayback Machine")
    parser.add_argument("--backfill-manifest", action="store_true",
                        help="add the assets already on disk to %s, without downloading" % MANIFEST_NAME)
    parser.add_argument("--dry-run", action="store_true",
                        help="only list the assets that would be downloaded")
    args = parser.parse_args()
    if args.page_dirs_from and args.retry_log:
        parser.error("--page-dirs-from and --retry-log cannot be used together")
    if args.backfill_manifest and (args.retry_log or args.dry_run):
        parser.error("--backfill-manifest cannot be used with --retry-log or --dry-run")
    return args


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
        if args.retry_log:
            return retry(settings, hooks, args)
        if args.page_dirs_from:
            with open(args.page_dirs_from, "rb") as f:
                dirs = [assets._s(d) for d in f.read().split(b"\0") if d]
            page_jsons = [os.path.join(d, "page.json") for d in dirs]
        else:
            say("Looking for page.json files under %s ..." % settings.output_dir)
            page_jsons = find_page_jsons(settings.output_dir)
            if not page_jsons:
                say("No page.json files found under %s" % settings.output_dir, sys.stderr)
                return 1
            say("Found %d page.json files" % len(page_jsons))

        if args.backfill_manifest:
            return backfill_manifest(settings, hooks, page_jsons)
        syncer = Syncer(settings, hooks, args.dry_run)
        syncer.total_pages = len(page_jsons)
        if not run_syncer(syncer, syncer.read_all, page_jsons):
            return 130
        return 1 if syncer.bad_pages else 0
    finally:
        hooks.close()


def run_syncer(syncer, read, *args):
    """Returns False if the run was interrupted."""
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        syncer.run(read, *args)
        return True
    except KeyboardInterrupt:
        syncer.interrupt()
        say("Interrupted; removing unfinished downloads", sys.stderr)
        return False
    finally:
        if syncer.staging:
            syncer.staging.cleanup()


def backfill_manifest(settings, hooks, page_jsons):
    """Lists every URL that page.json files use whose file is on disk but
    which is not in the manifest yet, with a null source: where the file
    came from is not known. Downloads nothing. (A normal run does this too,
    as it reads the pages.) Holds the staging lock, so it does not run
    alongside a --sync-assets run of the same OUTPUT_DIR."""
    syncer = Syncer(settings, hooks, dry_run=False, record_only=True)
    try:
        syncer.read_all(page_jsons)
    finally:
        syncer.staging.cleanup()
    say("Added %d URL(s) to %s" % (syncer.manifest.added, syncer.manifest.path))
    return 1 if syncer.bad_pages else 0


def retry(settings, hooks, args):
    try:
        entries, no_url = read_failure_log(args.retry_log)
    except OSError as e:
        say("Cannot read failure log: %s" % e, sys.stderr)
        return 1
    say("%d missing asset(s) to try again from %s" % (len(entries), args.retry_log))
    if no_url:
        warn(YELLOW, "%d missing asset(s) have no URL and cannot be tried; "
                     "a run without a failure log logs them again" % no_url)
    if not entries:
        return 0
    log = FailureLog(settings.adapter, os.path.dirname(args.retry_log) or ".", "-retry")
    syncer = Syncer(settings, hooks, args.dry_run, log=log, wayback_fallback=True)
    if not run_syncer(syncer, syncer.read_failure_log, entries):
        return 130
    if not args.dry_run:
        say("Found %d on the live URL and %d in the Wayback Machine; %d still missing" % (
            syncer.stats["from live"], syncer.stats["from wayback"], syncer.stats["failed"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
