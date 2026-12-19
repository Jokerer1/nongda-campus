#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""农大校园 App 更新 / 反馈 / 统计 后端服务（仅 Python 3.6 标准库）。

监听 127.0.0.1:8790，由 nginx 以 /nongda/ 前缀反代。
"""

import base64
import copy
import hashlib
import hmac
import http.server
import json
import math
import os
import re
import shutil
import socketserver
import sqlite3
import sys
import threading
import time
import traceback
import urllib.parse
from datetime import datetime, timedelta, timezone

BASE_DIR = os.environ.get("NONGDA_BASE", "/opt/nongda")
DATA_DIR = os.path.join(BASE_DIR, "data")
FEEDBACK_DIR = os.path.join(DATA_DIR, "feedback")
LOG_DIR = os.path.join(BASE_DIR, "logs")
DB_PATH = os.path.join(DATA_DIR, "nongda.db")
VERSION_FILE = os.path.join(DATA_DIR, "version.json")
CONFIG_FILE = os.path.join(DATA_DIR, "config.json")
TOKEN_FILE = os.path.join(DATA_DIR, "admin_token")
LOG_FILE = os.path.join(LOG_DIR, "service.log")
HOST = "127.0.0.1"
PORT = int(os.environ.get("NONGDA_PORT", "8790"))
SERVICE_VERSION = "1.0.0"

TZ = timezone(timedelta(hours=8))
WRITE_LOCK = threading.Lock()
LOG_LOCK = threading.Lock()
_LOG_STATE = {"day": None}

DEFAULT_CONFIG = {
    "notice": None,
    "disabledFeatures": [],
    "minVersionCode": 1,
    "rollout": 100,
}
FEEDBACK_STATUSES = ("new", "processing", "fixed", "closed")
MAX_JSON_BYTES = 512 * 1024
MAX_FEEDBACK_BYTES = 8 * 1024 * 1024
MAX_EVENTS_PER_BATCH = 200
MAX_LOG_CHARS = 200 * 1024
MAX_IMAGE_B64 = int(1.5 * 1024 * 1024)

# 配额（防刷）：同设备 events 每 10 秒最多一批、每天封顶 2000 条；
# feedback 每设备每天 5 条、crash 每设备每天 20 条；超了静默丢弃。
EVENT_BATCH_INTERVAL_SEC = 10
QUOTA_DAY_EVENTS = 2000
QUOTA_DAY_FEEDBACK = 5
QUOTA_DAY_CRASH = 20
_EVENT_BATCH_AT = {}
_IP_DAY_COUNT = {}

PII_KEY_FILE = os.path.join(DATA_DIR, "pii.key")
PII_LOCK = threading.Lock()
_PII_KEY_MEM = {"key": None}


def _pii_key():
    key = _PII_KEY_MEM.get("key")
    if key:
        return key
    with PII_LOCK:
        key = _PII_KEY_MEM.get("key")
        if key:
            return key
        try:
            with open(PII_KEY_FILE, "rb") as f:
                key = f.read()
        except OSError:
            key = b""
        if len(key) != 32:
            key = os.urandom(32)
            try:
                os.makedirs(DATA_DIR, exist_ok=True)
                fd = os.open(PII_KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                with os.fdopen(fd, "wb") as f:
                    f.write(key)
                os.chmod(PII_KEY_FILE, 0o600)
            except OSError:
                pass
        _PII_KEY_MEM["key"] = key
        return key


def pii_encrypt(text):
    raw = str(text or "").encode("utf-8")
    if not raw:
        return ""
    key = _pii_key()
    nonce = os.urandom(12)
    stream = bytearray()
    ctr = 0
    while len(stream) < len(raw):
        stream.extend(hmac.new(key, b"enc" + nonce + ctr.to_bytes(4, "big"), hashlib.sha256).digest())
        ctr += 1
    ct = bytes(bytearray(raw[i] ^ stream[i] for i in range(len(raw))))
    tag = hmac.new(key, b"tag" + nonce + ct, hashlib.sha256).digest()
    return base64.b64encode(nonce + tag + ct).decode("ascii")


def pii_decrypt(blob):
    data = base64.b64decode(str(blob or ""))
    if len(data) < 44:
        raise ValueError("bad pii blob")
    nonce, tag, ct = data[:12], data[12:44], data[44:]
    key = _pii_key()
    want = hmac.new(key, b"tag" + nonce + ct, hashlib.sha256).digest()
    if not hmac.compare_digest(tag, want):
        raise ValueError("bad pii tag")
    stream = bytearray()
    ctr = 0
    while len(stream) < len(ct):
        stream.extend(hmac.new(key, b"enc" + nonce + ctr.to_bytes(4, "big"), hashlib.sha256).digest())
        ctr += 1
    return bytes(bytearray(ct[i] ^ stream[i] for i in range(len(ct)))).decode("utf-8")


def mask_student_id(v):
    v = (v or "").strip()
    if not v:
        return ""
    if len(v) <= 4:
        return "****"
    return "****" + v[-4:]


def mask_name(v):
    v = (v or "").strip()
    if not v:
        return ""
    return v[0] + "*" * max(1, min(3, len(v) - 1))


def _is_masked(v):
    v = (v or "").strip()
    return (not v) or ("*" in v)


def store_pii(conn, device_id, student_id, name):
    if not device_id or (not student_id and not name):
        return
    row = conn.execute("SELECT student_id_enc, name_enc FROM pii WHERE device_id = ?", (device_id,)).fetchone()
    sid_enc = row[0] if row else ""
    name_enc = row[1] if row else ""
    changed = False
    if student_id:
        old = ""
        if sid_enc:
            try:
                old = pii_decrypt(sid_enc)
            except Exception:
                old = ""
        if old != student_id:
            sid_enc = pii_encrypt(student_id)
            changed = True
    if name:
        old = ""
        if name_enc:
            try:
                old = pii_decrypt(name_enc)
            except Exception:
                old = ""
        if old != name:
            name_enc = pii_encrypt(name)
            changed = True
    if row is None:
        conn.execute("INSERT INTO pii(device_id, updated_at, student_id_enc, name_enc) VALUES (?,?,?,?)",
                     (device_id, fmt_dt(now_bj()), sid_enc, name_enc))
    elif changed:
        conn.execute("UPDATE pii SET updated_at = ?, student_id_enc = ?, name_enc = ? WHERE device_id = ?",
                     (fmt_dt(now_bj()), sid_enc, name_enc, device_id))


def migrate_pii(conn):
    for table in ("events", "devices", "feedback", "crashes"):
        rows = conn.execute("SELECT DISTINCT device_id, student_id, name FROM %s" % table).fetchall()
        for dev, sid, nm in rows:
            sid = (sid or "").strip()
            nm = (nm or "").strip()
            if _is_masked(sid) and _is_masked(nm):
                continue
            if dev:
                store_pii(conn, dev, "" if _is_masked(sid) else sid, "" if _is_masked(nm) else nm)
            conn.execute(
                "UPDATE %s SET student_id = ?, name = ? WHERE COALESCE(device_id,'') = ? "
                "AND COALESCE(student_id,'') = ? AND COALESCE(name,'') = ?" % table,
                (mask_student_id(sid), mask_name(nm), dev or "", sid, nm),
            )
    try:
        for fid in os.listdir(FEEDBACK_DIR):
            mp = os.path.join(FEEDBACK_DIR, fid, "meta.json")
            if not os.path.isfile(mp):
                continue
            try:
                with open(mp, "r", encoding="utf-8") as f:
                    meta = json.load(f)
            except Exception:
                continue
            sid = str(meta.get("studentId") or "").strip()
            nm = str(meta.get("name") or "").strip()
            if _is_masked(sid) and _is_masked(nm):
                continue
            dev = str(meta.get("deviceId") or "").strip()
            if dev:
                store_pii(conn, dev, "" if _is_masked(sid) else sid, "" if _is_masked(nm) else nm)
            meta["studentId"] = mask_student_id(sid)
            meta["name"] = mask_name(nm)
            write_json_file(mp, meta)
    except OSError:
        pass


def _http_ip(ip_or_headers):
    return (ip_or_headers or "").strip()


def _quota_count(conn, table, device_id, ip):
    today = day_str(now_bj())
    if device_id:
        row = conn.execute(
            "SELECT COUNT(*) FROM %s WHERE device_id = ? AND substr(created_at, 1, 10) = ?" % table,
            (device_id, today),
        ).fetchone()
        return row[0] if row else 0
    return _IP_DAY_COUNT.get((table, ip or "", today), 0)


def _quota_add_ip(table, ip):
    today = day_str(now_bj())
    k = (table, ip or "", today)
    _IP_DAY_COUNT[k] = _IP_DAY_COUNT.get(k, 0) + 1


# ----------------------------------------------------------------------------
# 时间 / 日志 / JSON 工具
# ----------------------------------------------------------------------------

def now_bj():
    return datetime.now(TZ)


def fmt_dt(dt):
    return dt.strftime("%Y-%m-%d %H:%M:%S")


def day_str(dt):
    return dt.strftime("%Y-%m-%d")


def ms_to_dt(ms):
    try:
        return datetime.fromtimestamp(float(ms) / 1000.0, TZ)
    except (ValueError, OverflowError, OSError):
        return now_bj()


def _rotate_log_if_needed(today):
    try:
        if os.path.exists(LOG_FILE):
            old_day = datetime.fromtimestamp(os.path.getmtime(LOG_FILE), TZ).strftime("%Y-%m-%d")
            if old_day != today:
                dst = LOG_FILE + "." + old_day
                if os.path.exists(dst):
                    os.remove(dst)
                os.replace(LOG_FILE, dst)
    except OSError:
        pass


def log_line(msg):
    now = now_bj()
    today = now.strftime("%Y-%m-%d")
    line = "[%s] %s\n" % (fmt_dt(now), msg)
    with LOG_LOCK:
        try:
            if not os.path.isdir(LOG_DIR):
                os.makedirs(LOG_DIR, exist_ok=True)
            prev = _LOG_STATE.get("day")
            if prev is None:
                _rotate_log_if_needed(today)
            elif prev != today:
                try:
                    if os.path.exists(LOG_FILE):
                        dst = LOG_FILE + "." + prev
                        if os.path.exists(dst):
                            os.remove(dst)
                        os.replace(LOG_FILE, dst)
                except OSError:
                    pass
            _LOG_STATE["day"] = today
            with open(LOG_FILE, "a", encoding="utf-8") as f:
                f.write(line)
        except OSError:
            pass


def _atomic_write(path, data, mode="w"):
    tmp = path + ".tmp.%d.%d" % (os.getpid(), threading.get_ident())
    if mode == "wb":
        with open(tmp, "wb") as f:
            f.write(data)
    else:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(data)
    os.replace(tmp, path)


def write_json_file(path, obj):
    _atomic_write(path, json.dumps(obj, ensure_ascii=False, indent=2))


def load_json_file(path, default):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except (IOError, OSError, ValueError):
        return copy.deepcopy(default)


def load_config():
    cfg = load_json_file(CONFIG_FILE, DEFAULT_CONFIG)
    if not isinstance(cfg, dict):
        cfg = copy.deepcopy(DEFAULT_CONFIG)
    out = copy.deepcopy(DEFAULT_CONFIG)
    notice = cfg.get("notice")
    if isinstance(notice, dict) and isinstance(notice.get("text"), str) and notice.get("text").strip():
        out["notice"] = {
            "id": str(notice.get("id") or ""),
            "text": str(notice.get("text") or ""),
        }
    else:
        out["notice"] = None
    df = cfg.get("disabledFeatures")
    if isinstance(df, list):
        out["disabledFeatures"] = [str(x) for x in df if str(x).strip()]
    try:
        out["minVersionCode"] = max(0, int(cfg.get("minVersionCode", 1)))
    except (TypeError, ValueError):
        out["minVersionCode"] = 1
    try:
        out["rollout"] = max(0, min(100, int(cfg.get("rollout", 100))))
    except (TypeError, ValueError):
        out["rollout"] = 100
    return out


def load_version():
    ver = load_json_file(VERSION_FILE, {})
    if not isinstance(ver, dict):
        ver = {}
    out = {
        "versionName": "",
        "versionCode": 0,
        "apkUrl": "",
        "sha256": "",
        "size": 0,
        "changelog": [],
        "mandatory": False,
        "rollout": 100,
        "publishedAt": "",
    }
    out.update(ver)
    try:
        out["versionCode"] = int(out.get("versionCode") or 0)
    except (TypeError, ValueError):
        out["versionCode"] = 0
    try:
        out["size"] = int(out.get("size") or 0)
    except (TypeError, ValueError):
        out["size"] = 0
    try:
        out["rollout"] = max(0, min(100, int(out.get("rollout", 100))))
    except (TypeError, ValueError):
        out["rollout"] = 100
    if not isinstance(out.get("changelog"), list):
        out["changelog"] = [str(out.get("changelog"))]
    out["mandatory"] = bool(out.get("mandatory"))
    return out


def load_token():
    try:
        with open(TOKEN_FILE, "r", encoding="utf-8") as f:
            return f.read().strip()
    except (IOError, OSError):
        return ""


def effective_rollout(ver, cfg):
    vr = int(ver.get("rollout", 100))
    cr = int(cfg.get("rollout", 100))
    return max(0, min(100, min(vr, cr)))


def rollout_bucket(device_id):
    h = hashlib.sha256((device_id or "").encode("utf-8")).hexdigest()
    return int(h[:8], 16) % 100


def trunc_str(v, maxlen):
    if v is None:
        return ""
    if not isinstance(v, str):
        v = str(v)
    return v[:maxlen]


def trunc_utf8(v, maxbytes):
    if v is None:
        return ""
    if not isinstance(v, str):
        v = str(v)
    raw = v.encode("utf-8", "replace")
    if len(raw) <= maxbytes:
        return v
    return raw[:maxbytes].decode("utf-8", "ignore")


def to_int(v, default=0):
    try:
        if isinstance(v, bool):
            return int(v)
        return int(v)
    except (TypeError, ValueError):
        return default


def percentile(sorted_vals, p):
    n = len(sorted_vals)
    if n == 0:
        return 0
    k = int(math.ceil(p / 100.0 * n)) - 1
    if k < 0:
        k = 0
    if k >= n:
        k = n - 1
    return sorted_vals[k]


# ----------------------------------------------------------------------------
# SQLite
# ----------------------------------------------------------------------------

SCHEMA = """
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts INTEGER NOT NULL,
    day TEXT NOT NULL,
    event TEXT NOT NULL,
    page TEXT,
    device_id TEXT NOT NULL,
    session_id TEXT,
    student_id TEXT,
    name TEXT,
    version_code INTEGER,
    version_name TEXT,
    ok INTEGER,
    ms INTEGER,
    props TEXT
);
CREATE INDEX IF NOT EXISTS idx_events_day ON events(day);
CREATE INDEX IF NOT EXISTS idx_events_dev_day ON events(device_id, day);
CREATE INDEX IF NOT EXISTS idx_events_event_day ON events(event, day);

CREATE TABLE IF NOT EXISTS devices (
    device_id TEXT PRIMARY KEY,
    first_seen TEXT NOT NULL,
    last_seen TEXT NOT NULL,
    version_code INTEGER DEFAULT 0,
    version_name TEXT DEFAULT '',
    model TEXT DEFAULT '',
    os TEXT DEFAULT '',
    android_sdk INTEGER DEFAULT 0,
    student_id TEXT DEFAULT '',
    name TEXT DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_devices_first ON devices(first_seen);
CREATE INDEX IF NOT EXISTS idx_devices_last ON devices(last_seen);

CREATE TABLE IF NOT EXISTS feedback (
    id TEXT PRIMARY KEY,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    device_id TEXT,
    session_id TEXT,
    version_name TEXT,
    version_code INTEGER,
    model TEXT,
    os TEXT,
    android_sdk INTEGER,
    student_id TEXT,
    name TEXT,
    page TEXT,
    title TEXT,
    content TEXT,
    contact TEXT,
    status TEXT DEFAULT 'new',
    reply TEXT DEFAULT '',
    has_log INTEGER DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_feedback_device ON feedback(device_id);
CREATE INDEX IF NOT EXISTS idx_feedback_status ON feedback(status);
CREATE INDEX IF NOT EXISTS idx_feedback_created ON feedback(created_at);

CREATE TABLE IF NOT EXISTS crashes (
    id TEXT PRIMARY KEY,
    created_at TEXT NOT NULL,
    client_id TEXT,
    device_id TEXT,
    session_id TEXT,
    version_name TEXT,
    version_code INTEGER,
    model TEXT,
    os TEXT,
    android_sdk INTEGER,
    student_id TEXT,
    name TEXT,
    page TEXT,
    message TEXT,
    stack TEXT,
    context TEXT
);
CREATE INDEX IF NOT EXISTS idx_crashes_client ON crashes(client_id);
CREATE INDEX IF NOT EXISTS idx_crashes_created ON crashes(created_at);

CREATE TABLE IF NOT EXISTS pii (
    device_id TEXT PRIMARY KEY,
    updated_at TEXT NOT NULL,
    student_id_enc TEXT DEFAULT '',
    name_enc TEXT DEFAULT ''
);
"""


def db_connect():
    conn = sqlite3.connect(DB_PATH, timeout=15)
    conn.execute("PRAGMA busy_timeout = 15000")
    return conn


def init_db():
    conn = db_connect()
    try:
        conn.execute("PRAGMA journal_mode = WAL")
        conn.executescript(SCHEMA)
        migrate_pii(conn)
        conn.commit()
    finally:
        conn.close()


def next_seq_id(conn, table, prefix):
    row = conn.execute(
        "SELECT id FROM %s WHERE id LIKE ? ORDER BY length(id) DESC, id DESC LIMIT 1" % table,
        (prefix + "%",),
    ).fetchone()
    n = 0
    if row:
        try:
            n = int(str(row[0]).rsplit("-", 1)[1])
        except (IndexError, ValueError):
            n = 0
    return "%s%04d" % (prefix, n + 1)


def upsert_device(conn, device_id, version_code=0, version_name="", model="", os_name="",
                  android_sdk=0, student_id="", name="", seen_dt=None):
    if not device_id:
        return
    store_pii(conn, device_id, student_id, name)
    student_id = mask_student_id(student_id)
    name = mask_name(name)
    seen = fmt_dt(seen_dt or now_bj())
    row = conn.execute(
        "SELECT first_seen, last_seen FROM devices WHERE device_id = ?", (device_id,)
    ).fetchone()
    if row is None:
        conn.execute(
            "INSERT INTO devices(device_id, first_seen, last_seen, version_code, version_name, model, os, android_sdk, student_id, name) "
            "VALUES (?,?,?,?,?,?,?,?,?,?)",
            (device_id, seen, seen, version_code, version_name, model, os_name,
             android_sdk, student_id, name),
        )
        return
    first_seen = row[0] if row[0] and row[0] <= seen else seen
    last_seen = row[1] if row[1] and row[1] >= seen else seen
    conn.execute(
        "UPDATE devices SET first_seen=?, last_seen=?, "
        "version_code = CASE WHEN ? > 0 THEN ? ELSE version_code END, "
        "version_name = CASE WHEN ? > 0 THEN ? ELSE version_name END, "
        "model = CASE WHEN ? != '' THEN ? ELSE model END, "
        "os = CASE WHEN ? != '' THEN ? ELSE os END, "
        "android_sdk = CASE WHEN ? > 0 THEN ? ELSE android_sdk END, "
        "student_id = CASE WHEN ? != '' THEN ? ELSE student_id END, "
        "name = CASE WHEN ? != '' THEN ? ELSE name END "
        "WHERE device_id = ?",
        (first_seen, last_seen,
         version_code, version_code,
         version_code, version_name,
         model, model,
         os_name, os_name,
         android_sdk, android_sdk,
         student_id, student_id,
         name, name,
         device_id),
    )


# ----------------------------------------------------------------------------
# 业务：客户端接口
# ----------------------------------------------------------------------------

def api_version(device_id, v):
    cfg = load_config()
    ver = load_version()
    code = int(ver.get("versionCode") or 0)
    eff_rollout = effective_rollout(ver, cfg)
    if code <= 0:
        eff_rollout = int(cfg.get("rollout", 100))
    bucket = rollout_bucket(device_id)
    has_update = bool(code > v and bucket < eff_rollout)
    mandatory = bool(ver.get("mandatory")) or (int(cfg.get("minVersionCode") or 0) > v)
    return {
        "ok": True,
        "hasUpdate": has_update,
        "versionName": ver.get("versionName", ""),
        "versionCode": code,
        "apkUrl": ver.get("apkUrl", ""),
        "sha256": ver.get("sha256", ""),
        "size": int(ver.get("size") or 0),
        "changelog": ver.get("changelog") or [],
        "mandatory": mandatory,
        "minVersionCode": int(cfg.get("minVersionCode") or 0),
        "rollout": eff_rollout,
        "publishedAt": ver.get("publishedAt", ""),
        "notice": cfg.get("notice"),
        "disabledFeatures": cfg.get("disabledFeatures") or [],
    }


def api_config(device_id):
    cfg = load_config()
    return {
        "ok": True,
        "notice": cfg.get("notice"),
        "disabledFeatures": cfg.get("disabledFeatures") or [],
        "minVersionCode": int(cfg.get("minVersionCode") or 0),
    }


def ingest_events(conn, body):
    items = body.get("items")
    if not isinstance(items, list):
        raise ApiError(400, "items required")
    if len(items) > MAX_EVENTS_PER_BATCH:
        raise ApiError(400, "too many items (max %d)" % MAX_EVENTS_PER_BATCH)
    device_id = trunc_str(body.get("deviceId"), 128).strip()
    if not device_id:
        raise ApiError(400, "deviceId required")
    session_id = trunc_str(body.get("sessionId"), 128)
    version_name = trunc_str(body.get("versionName"), 64)
    version_code = to_int(body.get("versionCode"), 0)
    if version_code < 0:
        version_code = 0
    model = trunc_str(body.get("model"), 128)
    os_name = trunc_str(body.get("os"), 128)
    android_sdk = to_int(body.get("androidSdk"), 0)
    student_id = trunc_str(body.get("studentId"), 64).strip()
    name = trunc_str(body.get("name"), 64).strip()
    sid_masked = mask_student_id(student_id)
    name_masked = mask_name(name)
    now_ms = int(time.time() * 1000)
    rows = []
    for it in items:
        if not isinstance(it, dict):
            continue
        e = trunc_str(it.get("e"), 64).strip()
        if not e:
            continue
        t = to_int(it.get("t"), 0)
        if t <= 0:
            t = now_ms
        elif t < 100000000000:
            t *= 1000
        if t < 946684800000 or t > 4102444800000:
            t = now_ms
        dt = ms_to_dt(t)
        page = it.get("page")
        if page is None:
            page = ""
        page = trunc_str(page, 64)
        props = it.get("props")
        if props is None:
            props = ""
        elif not isinstance(props, str):
            try:
                props = json.dumps(props, ensure_ascii=False)
            except (TypeError, ValueError):
                props = str(props)
        props = trunc_utf8(props, 32768)
        ok_val = None
        if "ok" in it and it.get("ok") is not None:
            ok_val = 1 if it.get("ok") else 0
        ms_val = None
        if it.get("ms") is not None:
            try:
                ms_val = int(it.get("ms"))
            except (TypeError, ValueError):
                ms_val = None
        rows.append((
            t, day_str(dt), e, page, device_id, session_id, sid_masked, name_masked,
            version_code, version_name, ok_val, ms_val, props,
        ))
    if not rows:
        raise ApiError(400, "no valid items")
    with WRITE_LOCK:
        now_mono = time.monotonic()
        last_at = _EVENT_BATCH_AT.get(device_id)
        if last_at is not None and (now_mono - last_at) < EVENT_BATCH_INTERVAL_SEC:
            return {"ok": True, "accepted": 0, "dropped": len(rows)}
        today = day_str(now_bj())
        row = conn.execute(
            "SELECT COUNT(*) FROM events WHERE device_id = ? AND day = ?", (device_id, today)
        ).fetchone()
        remaining = QUOTA_DAY_EVENTS - (row[0] if row else 0)
        if remaining <= 0:
            _EVENT_BATCH_AT[device_id] = now_mono
            return {"ok": True, "accepted": 0, "dropped": len(rows)}
        if len(rows) > remaining:
            rows = rows[:remaining]
        with conn:
            conn.executemany(
                "INSERT INTO events(ts, day, event, page, device_id, session_id, student_id, name, "
                "version_code, version_name, ok, ms, props) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                rows,
            )
            upsert_device(conn, device_id, version_code, version_name, model, os_name,
                          android_sdk, student_id, name)
        _EVENT_BATCH_AT[device_id] = now_mono
    return {"ok": True, "accepted": len(rows)}


def _safe_image_name(name, idx, raw, existing):
    base = os.path.basename(str(name or "")).strip()
    base = re.sub(r"[^A-Za-z0-9._-]", "_", base)
    if not base or base in (".", ".."):
        base = ""
    if base in ("meta.json", "log.txt"):
        base = ""
    if base and "." not in base:
        ext = _guess_ext(raw)
        base = base + ext
    if not base:
        base = "image%d%s" % (idx + 1, _guess_ext(raw))
    root, ext = os.path.splitext(base)
    i = 1
    cand = base
    while cand in existing:
        i += 1
        cand = "%s_%d%s" % (root, i, ext)
    return cand


def _guess_ext(raw):
    if raw[:8] == b"\x89PNG\r\n\x1a\n":
        return ".png"
    if raw[:3] == b"\xff\xd8\xff":
        return ".jpg"
    if raw[:6] in (b"GIF87a", b"GIF89a"):
        return ".gif"
    if raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        return ".webp"
    return ".bin"


def create_feedback(conn, body, ip=""):
    title = trunc_str(body.get("title"), 200).strip()
    content = trunc_str(body.get("content"), 20000).strip()
    if not title or not content:
        raise ApiError(400, "title and content required")
    log_text = body.get("log")
    if log_text is None:
        log_text = ""
    if not isinstance(log_text, str):
        log_text = str(log_text)
    if len(log_text.encode("utf-8", "replace")) > MAX_LOG_CHARS:
        raise ApiError(400, "log too large (max 200KB)")
    images = body.get("images")
    if images is None:
        images = []
    if not isinstance(images, list):
        raise ApiError(400, "images must be a list")
    if len(images) > 3:
        raise ApiError(400, "too many images (max 3)")
    decoded = []
    names = set()
    for idx, im in enumerate(images):
        if not isinstance(im, dict):
            raise ApiError(400, "bad image entry")
        b64 = im.get("dataBase64")
        if not isinstance(b64, str) or not b64.strip():
            raise ApiError(400, "image dataBase64 required")
        if b64.strip().startswith("data:") and "," in b64:
            b64 = b64.split(",", 1)[1]
        if len(b64) > MAX_IMAGE_B64:
            raise ApiError(400, "image base64 too large")
        try:
            raw = base64.b64decode(re.sub(r"\s+", "", b64), validate=True)
        except Exception:
            raise ApiError(400, "invalid base64 image")
        if not raw:
            raise ApiError(400, "empty image")
        if len(raw) > MAX_IMAGE_B64:
            raise ApiError(400, "image too large")
        fname = _safe_image_name(im.get("name"), idx, raw, names)
        names.add(fname)
        decoded.append((fname, raw))

    device_id = trunc_str(body.get("deviceId"), 128).strip()
    session_id = trunc_str(body.get("sessionId"), 128)
    version_name = trunc_str(body.get("versionName"), 64)
    version_code = to_int(body.get("versionCode"), 0)
    model = trunc_str(body.get("model"), 128)
    os_name = trunc_str(body.get("os"), 128)
    android_sdk = to_int(body.get("androidSdk"), 0)
    student_id = trunc_str(body.get("studentId"), 64).strip()
    name = trunc_str(body.get("name"), 64).strip()
    page = trunc_str(body.get("page"), 64)
    contact = trunc_str(body.get("contact"), 200)
    now = now_bj()
    created = fmt_dt(now)
    has_log = 1 if log_text.strip() else 0
    sid_masked = mask_student_id(student_id)
    name_masked = mask_name(name)

    with WRITE_LOCK:
        if _quota_count(conn, "feedback", device_id, ip) >= QUOTA_DAY_FEEDBACK:
            return {"ok": True, "id": "", "createdAt": created, "dropped": True}
        fid = next_seq_id(conn, "feedback", "FB-%s-" % now.strftime("%Y%m%d"))
        fdir = os.path.join(FEEDBACK_DIR, fid)
        try:
            if not os.path.isdir(FEEDBACK_DIR):
                os.makedirs(FEEDBACK_DIR, exist_ok=True)
            os.makedirs(fdir, exist_ok=True)
            meta = {
                "id": fid, "createdAt": created, "updatedAt": created,
                "deviceId": device_id, "sessionId": session_id,
                "versionName": version_name, "versionCode": version_code,
                "model": model, "os": os_name, "androidSdk": android_sdk,
                "studentId": sid_masked, "name": name_masked, "page": page,
                "title": title, "content": content, "contact": contact,
                "status": "new", "reply": "", "hasLog": bool(has_log),
                "images": [{"name": fn, "size": len(raw)} for fn, raw in decoded],
            }
            with open(os.path.join(fdir, "log.txt"), "w", encoding="utf-8") as f:
                f.write(log_text)
            for fn, raw in decoded:
                with open(os.path.join(fdir, fn), "wb") as f:
                    f.write(raw)
            write_json_file(os.path.join(fdir, "meta.json"), meta)
            with conn:
                conn.execute(
                    "INSERT INTO feedback(id, created_at, updated_at, device_id, session_id, version_name, "
                    "version_code, model, os, android_sdk, student_id, name, page, title, content, contact, "
                    "status, reply, has_log) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (fid, created, created, device_id, session_id, version_name, version_code,
                     model, os_name, android_sdk, sid_masked, name_masked, page, title, content,
                     contact, "new", "", has_log),
                )
                upsert_device(conn, device_id, version_code, version_name, model, os_name,
                              android_sdk, student_id, name, now)
        except Exception:
            try:
                shutil.rmtree(fdir, ignore_errors=True)
            except Exception:
                pass
            raise
        if not device_id:
            _quota_add_ip("feedback", ip)
    return {"ok": True, "id": fid, "createdAt": created}


def create_crash(conn, body, ip=""):
    client_id = trunc_str(body.get("clientId"), 128).strip()
    device_id = trunc_str(body.get("deviceId"), 128).strip()
    session_id = trunc_str(body.get("sessionId"), 128)
    version_name = trunc_str(body.get("versionName"), 64)
    version_code = to_int(body.get("versionCode"), 0)
    model = trunc_str(body.get("model"), 128)
    os_name = trunc_str(body.get("os"), 128)
    android_sdk = to_int(body.get("androidSdk"), 0)
    student_id = trunc_str(body.get("studentId"), 64).strip()
    name = trunc_str(body.get("name"), 64).strip()
    sid_masked = mask_student_id(student_id)
    name_masked = mask_name(name)
    page = trunc_str(body.get("page"), 64)
    message = trunc_utf8(body.get("message") or "", 2048)
    stack = trunc_utf8(body.get("stack") or "", 100 * 1024)
    ctx = body.get("context")
    if ctx is None:
        ctx = ""
    elif not isinstance(ctx, str):
        try:
            ctx = json.dumps(ctx, ensure_ascii=False)
        except (TypeError, ValueError):
            ctx = str(ctx)
    ctx = trunc_utf8(ctx, 8 * 1024)
    now = now_bj()
    created = fmt_dt(now)
    with WRITE_LOCK:
        with conn:
            if client_id:
                row = conn.execute(
                    "SELECT id FROM crashes WHERE client_id = ? LIMIT 1", (client_id,)
                ).fetchone()
                if row:
                    return {"ok": True, "id": row[0], "duplicate": True}
            if _quota_count(conn, "crashes", device_id, ip) >= QUOTA_DAY_CRASH:
                return {"ok": True, "id": "", "duplicate": False, "dropped": True}
            cid = next_seq_id(conn, "crashes", "CR-%s-" % now.strftime("%Y%m%d"))
            conn.execute(
                "INSERT INTO crashes(id, created_at, client_id, device_id, session_id, version_name, "
                "version_code, model, os, android_sdk, student_id, name, page, message, stack, context) "
                "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (cid, created, client_id, device_id, session_id, version_name, version_code,
                 model, os_name, android_sdk, sid_masked, name_masked, page, message, stack, ctx),
            )
            upsert_device(conn, device_id, version_code, version_name, model, os_name,
                          android_sdk, student_id, name, now)
            if not device_id:
                _quota_add_ip("crashes", ip)
    return {"ok": True, "id": cid, "duplicate": False}


def feedback_mine(conn, device_id, limit):
    if not device_id:
        return {"ok": True, "items": []}
    limit = max(1, min(limit, 200))
    rows = conn.execute(
        "SELECT id, created_at, title, status, reply, updated_at FROM feedback "
        "WHERE device_id = ? ORDER BY created_at DESC, id DESC LIMIT ?",
        (device_id, limit),
    ).fetchall()
    items = []
    for r in rows:
        items.append({
            "id": r[0], "createdAt": r[1], "title": r[2], "status": r[3],
            "reply": r[4] or "", "updatedAt": r[5],
        })
    return {"ok": True, "items": items}


# ----------------------------------------------------------------------------
# 业务：管理接口
# ----------------------------------------------------------------------------

def compute_stats(conn, days):
    now = now_bj()
    today_date = now.date()
    days = max(1, min(to_int(days, 7), 90))
    start_date = today_date - timedelta(days=days - 1)
    start_day = start_date.strftime("%Y-%m-%d")
    today = today_date.strftime("%Y-%m-%d")

    dau_map = {}
    for r in conn.execute(
        "SELECT day, COUNT(DISTINCT device_id), "
        "COUNT(DISTINCT CASE WHEN student_id IS NOT NULL AND student_id != '' THEN student_id END), "
        "COUNT(*) FROM events WHERE day >= ? AND day <= ? GROUP BY day",
        (start_day, today),
    ).fetchall():
        dau_map[r[0]] = (int(r[1]), int(r[2]), int(r[3]))
    dau = []
    for i in range(days):
        d = (start_date + timedelta(days=i)).strftime("%Y-%m-%d")
        dev, usr, ev = dau_map.get(d, (0, 0, 0))
        dau.append({"day": d, "devices": dev, "users": usr, "events": ev})
    dau_today = dau_map.get(today, (0, 0, 0))[0]
    users_today = dau_map.get(today, (0, 0, 0))[1]

    mau_start = (today_date - timedelta(days=29)).strftime("%Y-%m-%d")
    row = conn.execute(
        "SELECT COUNT(DISTINCT device_id) FROM events WHERE day >= ? AND day <= ?",
        (mau_start, today),
    ).fetchone()
    mau = int(row[0] or 0) if row else 0

    row = conn.execute(
        "SELECT COUNT(*) FROM devices WHERE first_seen >= ?", (today + " 00:00:00",)
    ).fetchone()
    new_devices_today = int(row[0] or 0) if row else 0

    versions = []
    for r in conn.execute(
        "SELECT version_code, MAX(version_name), COUNT(*) FROM devices "
        "WHERE version_code > 0 GROUP BY version_code ORDER BY version_code DESC"
    ).fetchall():
        versions.append({"versionCode": int(r[0]), "versionName": r[1] or "", "devices": int(r[2])})

    features = []
    for r in conn.execute(
        "SELECT page, COUNT(*) AS c FROM events WHERE event = 'page_open' AND day >= ? AND day <= ? "
        "AND page IS NOT NULL AND page != '' GROUP BY page ORDER BY c DESC LIMIT 50",
        (start_day, today),
    ).fetchall():
        features.append({"page": r[0], "opens": int(r[1])})

    vals = []
    for (p,) in conn.execute(
        "SELECT props FROM events WHERE event = 'app_open' AND day >= ? AND day <= ?",
        (start_day, today),
    ).fetchall():
        if not p:
            continue
        try:
            obj = json.loads(p)
        except (ValueError, TypeError):
            continue
        if not isinstance(obj, dict):
            continue
        c = obj.get("coldMs")
        if isinstance(c, bool) or not isinstance(c, (int, float)):
            continue
        if 0 <= c <= 600000:
            vals.append(float(c))
    vals.sort()
    startup = {
        "p50": int(round(percentile(vals, 50))),
        "p90": int(round(percentile(vals, 90))),
        "samples": len(vals),
    }

    err_map = {}
    for (p,) in conn.execute(
        "SELECT props FROM events WHERE event = 'api_error' AND day >= ? AND day <= ?",
        (start_day, today),
    ).fetchall():
        if not p:
            continue
        try:
            obj = json.loads(p)
        except (ValueError, TypeError):
            continue
        if not isinstance(obj, dict):
            continue
        api = str(obj.get("api") or "")
        code = str(obj.get("code") if obj.get("code") is not None else "")
        if not api and not code:
            continue
        key = (api, code)
        err_map[key] = err_map.get(key, 0) + 1
    errors = [
        {"api": k[0], "code": k[1], "count": v}
        for k, v in sorted(err_map.items(), key=lambda kv: (-kv[1], kv[0][0], kv[0][1]))[:30]
    ]

    row = conn.execute(
        "SELECT COUNT(*) FROM crashes WHERE substr(created_at, 1, 10) >= ? AND substr(created_at, 1, 10) <= ?",
        (start_day, today),
    ).fetchone()
    crashes = int(row[0] or 0) if row else 0

    new_fb = int(conn.execute("SELECT COUNT(*) FROM feedback WHERE status = 'new'").fetchone()[0] or 0)
    total_fb = int(conn.execute("SELECT COUNT(*) FROM feedback").fetchone()[0] or 0)
    feedback = {"new": new_fb, "total": total_fb}

    update_clicks = {"update_click": 0, "update_later": 0}
    for (p,) in conn.execute(
        "SELECT props FROM events WHERE event = 'action' AND day >= ? AND day <= ?",
        (start_day, today),
    ).fetchall():
        if not p:
            continue
        try:
            obj = json.loads(p)
        except (ValueError, TypeError):
            continue
        if not isinstance(obj, dict):
            continue
        nm = obj.get("name")
        if nm in update_clicks:
            update_clicks[nm] += 1

    # 留存（简化）：窗口内首次出现的设备为 cohort，
    # day1/day7 = 在 first_seen 日后第 1/7 天有任意事件的设备数 / cohort 设备数
    firsts = conn.execute(
        "SELECT device_id, substr(first_seen, 1, 10) FROM devices "
        "WHERE substr(first_seen, 1, 10) >= ? AND substr(first_seen, 1, 10) <= ?",
        (start_day, today),
    ).fetchall()
    active = set(conn.execute(
        "SELECT DISTINCT device_id, day FROM events WHERE day >= ? AND day <= ?",
        (start_day, today),
    ).fetchall())
    n = len(firsts)
    c1 = 0
    c7 = 0
    for dev_id, fday in firsts:
        try:
            fd = datetime.strptime(fday, "%Y-%m-%d").date()
        except ValueError:
            continue
        if (dev_id, (fd + timedelta(days=1)).strftime("%Y-%m-%d")) in active:
            c1 += 1
        if (dev_id, (fd + timedelta(days=7)).strftime("%Y-%m-%d")) in active:
            c7 += 1
    retention = {
        "day1": round(float(c1) / n, 4) if n else 0.0,
        "day7": round(float(c7) / n, 4) if n else 0.0,
        "cohort": n,
        "day1Devices": c1,
        "day7Devices": c7,
    }

    cfg = load_config()
    recent_notice = ""
    if cfg.get("notice"):
        recent_notice = cfg["notice"].get("text") or ""

    return {
        "ok": True,
        "days": days,
        "generatedAt": fmt_dt(now),
        "dau": dau,
        "dauToday": dau_today,
        "usersToday": users_today,
        "mau": mau,
        "newDevicesToday": new_devices_today,
        "versions": versions,
        "features": features,
        "startupMs": startup,
        "errors": errors,
        "crashes": crashes,
        "feedback": feedback,
        "updateClicks": update_clicks,
        "retention": retention,
        "recentNotice": recent_notice,
    }


def compute_users(conn, days, limit):
    now = now_bj()
    today_date = now.date()
    days = max(1, min(to_int(days, 7), 90))
    limit = max(1, min(to_int(limit, 200), 1000))
    start_day = (today_date - timedelta(days=days - 1)).strftime("%Y-%m-%d")
    today = today_date.strftime("%Y-%m-%d")
    rows = conn.execute(
        "SELECT device_id, student_id, name, version_code, version_name, ts, event, page "
        "FROM events WHERE day >= ? AND day <= ? ORDER BY ts ASC, id ASC",
        (start_day, today),
    ).fetchall()
    users = {}
    anon = {}
    for dev_id, sid, nm, vc, vn, ts, event, page in rows:
        sid = (sid or "").strip()
        nm = (nm or "").strip()
        if sid:
            u = users.get(sid)
            if u is None:
                u = {"studentId": sid, "name": "", "devices": set(), "events": 0,
                     "pages": {}, "lastTs": 0, "versionCode": 0}
                users[sid] = u
            if nm:
                u["name"] = nm
            if dev_id:
                u["devices"].add(dev_id)
            u["events"] += 1
            if event == "page_open" and page:
                u["pages"][page] = u["pages"].get(page, 0) + 1
            if ts and ts > u["lastTs"]:
                u["lastTs"] = ts
            if vc and vc > 0:
                u["versionCode"] = int(vc)
        else:
            a = anon.get(dev_id)
            if a is None:
                a = {"deviceId": dev_id, "events": 0, "lastTs": 0, "versionCode": 0}
                anon[dev_id] = a
            a["events"] += 1
            if ts and ts > a["lastTs"]:
                a["lastTs"] = ts
            if vc and vc > 0:
                a["versionCode"] = int(vc)

    items = []
    for u in users.values():
        pages = [{"page": p, "opens": c} for p, c in sorted(u["pages"].items(), key=lambda kv: -kv[1])]
        items.append({
            "studentId": u["studentId"],
            "name": u["name"],
            "deviceIds": sorted(u["devices"]),
            "devices": len(u["devices"]),
            "events": u["events"],
            "pages": pages,
            "lastSeen": fmt_dt(ms_to_dt(u["lastTs"])) if u["lastTs"] else "",
            "versionCode": u["versionCode"],
        })
    items.sort(key=lambda x: (-x["events"], x["studentId"]))
    items = items[:limit]

    anon_list = []
    for a in anon.values():
        anon_list.append({
            "deviceId": a["deviceId"],
            "events": a["events"],
            "lastSeen": fmt_dt(ms_to_dt(a["lastTs"])) if a["lastTs"] else "",
            "versionCode": a["versionCode"],
        })
    anon_list.sort(key=lambda x: (-x["events"], x["deviceId"]))
    anon_list = anon_list[:limit]
    return {
        "ok": True,
        "days": days,
        "items": items,
        "anonymousDevices": anon_list,
    }


def feedback_images_for(fid):
    fdir = os.path.join(FEEDBACK_DIR, fid)
    out = []
    try:
        names = sorted(os.listdir(fdir))
    except OSError:
        return out
    for fn in names:
        if fn in ("meta.json", "log.txt") or fn.endswith(".tmp") or fn.startswith("."):
            continue
        pm = os.path.join(fdir, fn)
        if os.path.isfile(pm):
            out.append(fn)
    return out


def feedback_row_to_item(row, with_admin_url=True):
    fid = row[0]
    images = []
    if with_admin_url:
        for fn in feedback_images_for(fid):
            images.append("/nongda/admin/attachment/%s/%s" % (fid, urllib.parse.quote(fn)))
    return {
        "id": fid,
        "createdAt": row[1],
        "updatedAt": row[2],
        "deviceId": row[3] or "",
        "versionName": row[4] or "",
        "versionCode": row[5] or 0,
        "model": row[6] or "",
        "os": row[7] or "",
        "studentId": row[8] or "",
        "name": row[9] or "",
        "page": row[10] or "",
        "title": row[11] or "",
        "content": row[12] or "",
        "contact": row[13] or "",
        "status": row[14] or "new",
        "reply": row[15] or "",
        "hasLog": bool(row[16]),
        "images": images,
    }


FEEDBACK_COLS = ("id, created_at, updated_at, device_id, version_name, version_code, model, os, "
                 "student_id, name, page, title, content, contact, status, reply, has_log")


def admin_feedback_list(conn, status, limit):
    limit = max(1, min(to_int(limit, 200), 1000))
    if status:
        rows = conn.execute(
            "SELECT " + FEEDBACK_COLS + " FROM feedback WHERE status = ? "
            "ORDER BY created_at DESC, id DESC LIMIT ?",
            (status, limit),
        ).fetchall()
    else:
        rows = conn.execute(
            "SELECT " + FEEDBACK_COLS + " FROM feedback ORDER BY created_at DESC, id DESC LIMIT ?",
            (limit,),
        ).fetchall()
    return {"ok": True, "items": [feedback_row_to_item(r) for r in rows]}


def admin_feedback_update(conn, fid, body):
    status = body.get("status")
    reply = body.get("reply")
    if status is not None and status not in FEEDBACK_STATUSES:
        raise ApiError(400, "invalid status")
    if reply is not None and not isinstance(reply, str):
        reply = str(reply)
    if reply is not None and len(reply) > 20000:
        raise ApiError(400, "reply too long")
    with WRITE_LOCK:
        row = conn.execute("SELECT status, reply FROM feedback WHERE id = ?", (fid,)).fetchone()
        if row is None:
            raise ApiError(400, "feedback not found")
        new_status = status if status is not None else row[0]
        new_reply = reply if reply is not None else (row[1] or "")
        updated = fmt_dt(now_bj())
        with conn:
            conn.execute(
                "UPDATE feedback SET status = ?, reply = ?, updated_at = ? WHERE id = ?",
                (new_status, new_reply, updated, fid),
            )
        # 同步 meta.json
        try:
            meta_path = os.path.join(FEEDBACK_DIR, fid, "meta.json")
            meta = load_json_file(meta_path, {})
            if isinstance(meta, dict):
                meta["status"] = new_status
                meta["reply"] = new_reply
                meta["updatedAt"] = updated
                write_json_file(meta_path, meta)
        except OSError:
            pass
    return {"ok": True}


def admin_feedback_attachments(fid):
    fdir = os.path.join(FEEDBACK_DIR, fid)
    log_text = ""
    try:
        with open(os.path.join(fdir, "log.txt"), "r", encoding="utf-8", errors="replace") as f:
            log_text = f.read()
    except OSError:
        log_text = ""
    images = [
        "/nongda/admin/attachment/%s/%s" % (fid, urllib.parse.quote(fn))
        for fn in feedback_images_for(fid)
    ]
    return {"ok": True, "log": log_text, "images": images}


def admin_crashes_list(conn, limit):
    limit = max(1, min(to_int(limit, 100), 500))
    rows = conn.execute(
        "SELECT id, created_at, client_id, student_id, name, device_id, version_name, version_code, "
        "model, os, page, message, stack, context FROM crashes ORDER BY created_at DESC, id DESC LIMIT ?",
        (limit,),
    ).fetchall()
    items = []
    for r in rows:
        items.append({
            "id": r[0], "createdAt": r[1], "clientId": r[2] or "", "studentId": r[3] or "",
            "name": r[4] or "", "deviceId": r[5] or "", "versionName": r[6] or "",
            "versionCode": r[7] or 0, "model": r[8] or "", "os": r[9] or "",
            "page": r[10] or "", "message": r[11] or "", "stack": r[12] or "",
            "context": r[13] or "",
        })
    return {"ok": True, "items": items}


def admin_config_save(body):
    with WRITE_LOCK:
        cfg = load_config()
        if "notice" in body:
            notice = body.get("notice")
            if notice is None:
                cfg["notice"] = None
            elif isinstance(notice, dict):
                text = notice.get("text")
                if text is None:
                    text = ""
                if not isinstance(text, str):
                    text = str(text)
                if text.strip():
                    cfg["notice"] = {"id": str(notice.get("id") or ""), "text": text}
                else:
                    cfg["notice"] = None
            else:
                raise ApiError(400, "notice must be object or null")
        if "disabledFeatures" in body:
            df = body.get("disabledFeatures")
            if df is None:
                df = []
            if not isinstance(df, list):
                raise ApiError(400, "disabledFeatures must be a list")
            seen = []
            for x in df:
                s = str(x).strip()
                if s and s not in seen:
                    seen.append(s)
            cfg["disabledFeatures"] = seen
        if "minVersionCode" in body:
            m = body.get("minVersionCode")
            if isinstance(m, bool) or not isinstance(m, int) or m < 0:
                raise ApiError(400, "minVersionCode must be a non-negative integer")
            cfg["minVersionCode"] = m
        if "rollout" in body:
            ro = body.get("rollout")
            if isinstance(ro, bool) or not isinstance(ro, int) or ro < 0 or ro > 100:
                raise ApiError(400, "rollout must be 0-100")
            cfg["rollout"] = ro
        try:
            os.makedirs(DATA_DIR, exist_ok=True)
            write_json_file(CONFIG_FILE, cfg)
        except OSError:
            raise ApiError(500, "failed to write config")
    out = {"ok": True}
    out.update(cfg)
    return out


def admin_version_save(body):
    cur = load_version()
    cur_code = int(cur.get("versionCode") or 0)
    version_code = body.get("versionCode")
    if isinstance(version_code, bool) or not isinstance(version_code, int):
        raise ApiError(400, "versionCode must be an integer")
    if version_code <= cur_code:
        raise ApiError(400, "versionCode must be greater than current published (%d)" % cur_code)
    if version_code <= 0 or version_code > 2000000000:
        raise ApiError(400, "invalid versionCode")
    version_name = trunc_str(body.get("versionName"), 64).strip()
    if not version_name:
        raise ApiError(400, "versionName required")
    apk_url = trunc_str(body.get("apkUrl"), 1024).strip()
    if not apk_url:
        raise ApiError(400, "apkUrl required")
    sha256 = trunc_str(body.get("sha256"), 128).strip().lower()
    if sha256 and not re.match(r"^[0-9a-f]{64}$", sha256):
        raise ApiError(400, "sha256 must be 64 hex chars")
    size = body.get("size", 0)
    if isinstance(size, bool) or not isinstance(size, int) or size < 0:
        raise ApiError(400, "size must be a non-negative integer")
    changelog = body.get("changelog", [])
    if changelog is None:
        changelog = []
    if not isinstance(changelog, list):
        raise ApiError(400, "changelog must be a list")
    changelog = [str(x) for x in changelog][:50]
    rollout = body.get("rollout", 100)
    if isinstance(rollout, bool) or not isinstance(rollout, int) or rollout < 0 or rollout > 100:
        raise ApiError(400, "rollout must be 0-100")
    mandatory = bool(body.get("mandatory", False))

    ver = {
        "versionName": version_name,
        "versionCode": version_code,
        "apkUrl": apk_url,
        "sha256": sha256,
        "size": size,
        "changelog": changelog,
        "mandatory": mandatory,
        "rollout": rollout,
        "publishedAt": fmt_dt(now_bj()),
    }
    with WRITE_LOCK:
        try:
            os.makedirs(DATA_DIR, exist_ok=True)
            write_json_file(VERSION_FILE, ver)
        except OSError:
            raise ApiError(500, "failed to write version")
    return {"ok": True}


# ----------------------------------------------------------------------------
# HTTP 服务
# ----------------------------------------------------------------------------

class ApiError(Exception):
    def __init__(self, status, message):
        Exception.__init__(self, message)
        self.status = status
        self.message = message


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "NongdaService/" + SERVICE_VERSION
    sys_version = ""
    timeout = 15

    # ---- 基础 ----
    def log_message(self, fmt, *args):
        pass

    def _client_ip(self):
        real = (self.headers.get("X-Real-IP") or "").strip()
        if real:
            return real
        return self.client_address[0] if self.client_address else ""

    def _send_bytes(self, data, ctype, status=200):
        self._status = status
        try:
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Connection", "close")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)
        finally:
            self.close_connection = True

    def _send_json(self, obj, status=200):
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self._send_bytes(data, "application/json; charset=utf-8", status)

    def _require_admin(self):
        token = load_token()
        got = self.headers.get("X-Nongda-Admin") or ""
        if not token or not hmac.compare_digest(got.encode("utf-8"), token.encode("utf-8")):
            raise ApiError(403, "forbidden")

    def _read_body(self, limit):
        length_hdr = self.headers.get("Content-Length")
        if length_hdr is None:
            raise ApiError(400, "Content-Length required")
        try:
            n = int(length_hdr)
        except (TypeError, ValueError):
            raise ApiError(400, "invalid Content-Length")
        if n < 0 or n > limit:
            raise ApiError(400, "body too large (max %d bytes)" % limit)
        data = self.rfile.read(n)
        if len(data) < n:
            raise ApiError(400, "incomplete body")
        return data

    def _read_json(self, limit):
        raw = self._read_body(limit)
        try:
            data = json.loads(raw.decode("utf-8"))
        except Exception:
            raise ApiError(400, "invalid json")
        if not isinstance(data, dict):
            raise ApiError(400, "json body must be an object")
        return data

    def _query(self):
        return urllib.parse.parse_qs(self._url.query, keep_blank_values=True)

    def _q(self, key, default=""):
        vals = self._query().get(key)
        return vals[0] if vals else default

    # ---- 入口 ----
    def do_GET(self):
        self._dispatch("GET")

    def do_POST(self):
        self._dispatch("POST")

    def _dispatch(self, method):
        started = time.time()
        self._status = 0
        self._url = urllib.parse.urlsplit(self.path)
        raw_path = urllib.parse.unquote(self._url.path)
        path = raw_path
        if path == "/nongda":
            path = "/"
        elif path.startswith("/nongda/"):
            path = path[len("/nongda"):]
        self._path = path
        try:
            self._route(method, path)
        except ApiError as e:
            try:
                self._send_json({"ok": False, "error": e.message}, e.status)
            except Exception:
                pass
        except Exception:
            log_line("ERROR %s %s\n%s" % (method, self.path, traceback.format_exc()))
            try:
                self._send_json({"ok": False, "error": "internal error"}, 500)
            except Exception:
                pass
        log_line("%s %s -> %s %.1fms" % (method, raw_path[:200], self._status, (time.time() - started) * 1000.0))

    def _route(self, method, path):
        if method == "GET":
            self._route_get(path)
        elif method == "POST":
            self._route_post(path)
        else:
            raise ApiError(400, "method not allowed")

    # ---- GET ----
    def _route_get(self, path):
        if path in ("/admin", "/admin/"):
            self._send_bytes(ADMIN_HTML.encode("utf-8"), "text/html; charset=utf-8")
            return
        if path == "/":
            self._send_bytes(
                b'<!DOCTYPE html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=/nongda/admin"><a href="/nongda/admin">/nongda/admin</a>',
                "text/html; charset=utf-8")
            return
        if path == "/api/admin/health":
            self._send_json({"ok": True, "version": SERVICE_VERSION})
            return
        if path == "/api/version":
            self._send_json(api_version(self._q("d"), to_int(self._q("v"), 0)))
            return
        if path == "/api/config":
            self._send_json(api_config(self._q("d")))
            return

        # 以下管理接口需要 token
        if path.startswith("/api/admin/") or path.startswith("/admin/attachment/"):
            self._require_admin()

        m = re.match(r"^/api/admin/feedback/([^/]+)/attachments$", path)
        if m:
            fid = m.group(1)
            conn = db_connect()
            try:
                row = conn.execute("SELECT id FROM feedback WHERE id = ?", (fid,)).fetchone()
            finally:
                conn.close()
            if row is None:
                raise ApiError(400, "feedback not found")
            self._send_json(admin_feedback_attachments(fid))
            return

        m = re.match(r"^/admin/attachment/([^/]+)/([^/]+)$", path)
        if m:
            fid, fname = m.group(1), m.group(2)
            if not re.match(r"^[A-Za-z0-9_-]+$", fid):
                raise ApiError(400, "bad id")
            if fname not in feedback_images_for(fid) or "/" in fname or "\\" in fname:
                raise ApiError(400, "attachment not found")
            fpath = os.path.join(FEEDBACK_DIR, fid, fname)
            ext = os.path.splitext(fname)[1].lower()
            ctype = {
                ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
                ".gif": "image/gif", ".webp": "image/webp",
            }.get(ext, "application/octet-stream")
            try:
                with open(fpath, "rb") as f:
                    data = f.read()
            except OSError:
                raise ApiError(400, "attachment not found")
            self._send_bytes(data, ctype)
            return

        if path == "/api/admin/stats":
            conn = db_connect()
            try:
                self._send_json(compute_stats(conn, self._q("days", "7")))
            finally:
                conn.close()
            return
        if path == "/api/admin/users":
            conn = db_connect()
            try:
                self._send_json(compute_users(conn, self._q("days", "7"), self._q("limit", "200")))
            finally:
                conn.close()
            return
        if path == "/api/admin/feedback":
            conn = db_connect()
            try:
                self._send_json(admin_feedback_list(conn, self._q("status"), self._q("limit", "200")))
            finally:
                conn.close()
            return
        if path == "/api/admin/crashes":
            conn = db_connect()
            try:
                self._send_json(admin_crashes_list(conn, self._q("limit", "100")))
            finally:
                conn.close()
            return
        if path == "/api/admin/config":
            cfg = load_config()
            out = {"ok": True}
            out.update(cfg)
            out["version"] = load_version()
            self._send_json(out)
            return
        if path == "/api/admin/version":
            self._send_json({"ok": True, "version": load_version()})
            return
        if path == "/api/admin/pii":
            reveal = self.headers.get("X-Nongda-Reveal") or ""
            token = load_token()
            if not token or not hmac.compare_digest(reveal.encode("utf-8"), token.encode("utf-8")):
                raise ApiError(403, "reveal not authorized")
            dev = self._q("deviceId").strip()
            if not dev:
                raise ApiError(400, "deviceId required")
            conn = db_connect()
            try:
                row = conn.execute(
                    "SELECT updated_at, student_id_enc, name_enc FROM pii WHERE device_id = ?", (dev,)
                ).fetchone()
            finally:
                conn.close()
            if row is None:
                raise ApiError(400, "no pii")
            try:
                sid = pii_decrypt(row[1]) if row[1] else ""
                nm = pii_decrypt(row[2]) if row[2] else ""
            except Exception:
                raise ApiError(500, "pii decrypt failed")
            self._send_json({"ok": True, "deviceId": dev, "studentId": sid, "name": nm, "updatedAt": row[0]})
            return
        if path == "/api/feedback/mine":
            conn = db_connect()
            try:
                self._send_json(feedback_mine(conn, self._q("deviceId").strip(), to_int(self._q("limit", "50"), 50)))
            finally:
                conn.close()
            return
        raise ApiError(400, "not found")

    # ---- POST ----
    def _route_post(self, path):
        if path == "/api/events":
            body = self._read_json(MAX_JSON_BYTES)
            conn = db_connect()
            try:
                self._send_json(ingest_events(conn, body))
            finally:
                conn.close()
            return
        if path == "/api/feedback":
            body = self._read_json(MAX_FEEDBACK_BYTES)
            conn = db_connect()
            try:
                self._send_json(create_feedback(conn, body, self._client_ip()))
            finally:
                conn.close()
            return
        if path == "/api/crash":
            body = self._read_json(MAX_JSON_BYTES)
            conn = db_connect()
            try:
                self._send_json(create_crash(conn, body, self._client_ip()))
            finally:
                conn.close()
            return

        if path.startswith("/api/admin/"):
            self._require_admin()

        if path == "/api/admin/config":
            body = self._read_json(MAX_JSON_BYTES)
            self._send_json(admin_config_save(body))
            return
        if path == "/api/admin/version":
            body = self._read_json(MAX_JSON_BYTES)
            self._send_json(admin_version_save(body))
            return
        m = re.match(r"^/api/admin/feedback/([^/]+)$", path)
        if m:
            body = self._read_json(MAX_JSON_BYTES)
            conn = db_connect()
            try:
                self._send_json(admin_feedback_update(conn, m.group(1), body))
            finally:
                conn.close()
            return
        raise ApiError(400, "not found")


ADMIN_HTML = r'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>农大校园 · 运营看板</title>
<style>
:root { --paper:#f7f5ef; --ink:#1f1f1c; --muted:#77736a; --line:#d9d3c4; --accent:#2f5d3a; --accent2:#8a3324; }
* { box-sizing:border-box; }
body { margin:0; background:var(--paper); color:var(--ink); font-family:-apple-system,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif; font-size:14px; line-height:1.5; }
header { display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:10px; padding:14px 20px; border-bottom:1px solid var(--line); background:#fbfaf5; }
.brand { font-size:18px; font-weight:700; letter-spacing:1px; }
.brand span { font-weight:400; color:var(--muted); font-size:13px; margin-left:6px; letter-spacing:0; }
.tok { display:flex; align-items:center; gap:8px; }
input, select, textarea, button { font:inherit; color:inherit; }
input, select, textarea { background:#fff; border:1px solid var(--line); padding:5px 8px; border-radius:3px; }
input:focus, textarea:focus, select:focus { outline:1px solid var(--accent); }
button { background:#fff; border:1px solid var(--line); padding:5px 12px; border-radius:3px; cursor:pointer; }
button:hover { border-color:var(--accent); color:var(--accent); }
button.primary { background:var(--accent); border-color:var(--accent); color:#fff; }
nav#tabs { display:flex; gap:4px; padding:10px 20px 0; border-bottom:1px solid var(--line); background:#fbfaf5; flex-wrap:wrap; }
nav#tabs button { border:1px solid transparent; border-bottom:none; background:transparent; padding:7px 14px; border-radius:3px 3px 0 0; }
nav#tabs button.on { background:var(--paper); border-color:var(--line); color:var(--accent); font-weight:600; position:relative; top:1px; }
main { padding:16px 20px 40px; max-width:1280px; }
.panel { display:none; }
.panel.on { display:block; }
h3 { font-size:14px; margin:18px 0 8px; padding-left:8px; border-left:3px solid var(--accent); }
.muted { color:var(--muted); font-size:12px; }
.err { color:var(--accent2); font-size:12px; }
.toolbar { display:flex; flex-wrap:wrap; align-items:center; gap:10px; margin-bottom:12px; }
.cards { display:grid; grid-template-columns:repeat(auto-fill,minmax(150px,1fr)); gap:10px; }
.card { background:#fff; border:1px solid var(--line); border-radius:3px; padding:10px 12px; }
.card .k { color:var(--muted); font-size:12px; }
.card .v { font-size:22px; font-weight:600; font-variant-numeric:tabular-nums; margin-top:2px; }
table { border-collapse:collapse; width:100%; background:#fff; border:1px solid var(--line); }
th, td { border-bottom:1px solid var(--line); padding:5px 8px; text-align:left; vertical-align:top; }
th { background:#f1eee4; font-weight:600; font-size:12px; color:#55524a; white-space:nowrap; }
td.num, th.num { text-align:right; font-variant-numeric:tabular-nums; }
td.empty { text-align:center; color:var(--muted); padding:14px; }
.cols { display:grid; grid-template-columns:repeat(auto-fit,minmax(320px,1fr)); gap:6px 20px; }
.split { display:grid; grid-template-columns:minmax(280px,1fr) minmax(320px,1.2fr); gap:16px; }
@media (max-width:820px) { .split { grid-template-columns:1fr; } }
.list { max-height:70vh; overflow:auto; border:1px solid var(--line); background:#fff; }
.list .row { padding:8px 10px; border-bottom:1px solid var(--line); cursor:pointer; }
.list .row:hover { background:#f3f1e8; }
.list .row.sel { background:#eef3ea; }
.detail { border:1px solid var(--line); background:#fff; padding:12px; }
.detail textarea { width:100%; }
.tag { display:inline-block; padding:0 6px; border-radius:2px; font-size:12px; border:1px solid var(--line); }
.tag.new { color:var(--accent2); border-color:var(--accent2); }
.tag.processing { color:#8a6d1f; border-color:#b99a3a; }
.tag.fixed { color:var(--accent); border-color:var(--accent); }
.tag.closed { color:var(--muted); }
.form { display:grid; grid-template-columns:160px 1fr; gap:8px 12px; max-width:760px; align-items:start; margin-bottom:8px; }
.form label { color:#55524a; padding-top:4px; }
.form input[type=text], .form input[type=number], .form textarea, .form input:not([type]) { width:100%; }
pre { background:#f1eee4; border:1px solid var(--line); padding:8px; overflow:auto; font-size:12px; white-space:pre-wrap; word-break:break-all; margin:6px 0; }
.imgs img { max-width:160px; max-height:160px; border:1px solid var(--line); margin:4px 4px 0 0; }
.crash { border:1px solid var(--line); background:#fff; margin-bottom:8px; }
.crash .head { padding:8px 10px; cursor:pointer; display:flex; gap:10px; flex-wrap:wrap; align-items:baseline; }
.crash .body { display:none; padding:0 10px 10px; }
.crash.open .body { display:block; }
.kv { display:grid; grid-template-columns:80px 1fr; gap:2px 10px; font-size:13px; }
.kv .k { color:var(--muted); }
</style>
</head>
<body>
<header>
  <div class="brand">农大校园<span>运营看板</span></div>
  <div class="tok">
    <input id="tokenInput" type="password" placeholder="管理 Token" autocomplete="off" style="width:190px">
    <button id="saveTokenBtn">保存</button>
    <span id="tokState" class="muted"></span>
  </div>
</header>
<nav id="tabs">
  <button data-tab="overview" class="on">总览</button>
  <button data-tab="users">用户</button>
  <button data-tab="feedback">反馈</button>
  <button data-tab="crashes">崩溃</button>
  <button data-tab="config">灰度与公告</button>
</nav>
<main>
  <section id="tab-overview" class="panel on">
    <div class="toolbar">
      <label>统计窗口 <select id="ovDays"><option value="7">近 7 天</option><option value="14">近 14 天</option><option value="30">近 30 天</option></select></label>
      <button id="ovRefresh">刷新</button>
      <span class="muted" id="ovMsg"></span>
    </div>
    <div class="cards" id="ovCards"></div>
    <div class="muted" id="ovNotice"></div>
    <h3>DAU 趋势</h3>
    <div id="ovDau"></div>
    <div class="cols">
      <div><h3>功能排行（page_open）</h3><div id="ovFeatures"></div></div>
      <div><h3>版本分布</h3><div id="ovVersions"></div></div>
      <div><h3>启动耗时</h3><div id="ovStartup"></div></div>
      <div><h3>错误排行（api_error）</h3><div id="ovErrors"></div></div>
      <div><h3>更新点击</h3><div id="ovUpdate"></div></div>
      <div><h3>留存</h3><div id="ovRetention"></div></div>
    </div>
  </section>

  <section id="tab-users" class="panel">
    <div class="toolbar">
      <label>窗口 <input id="usDays" type="number" value="7" min="1" max="90" style="width:64px"></label>
      <button id="usRefresh">刷新</button>
      <input id="usSearch" placeholder="搜索学号 / 姓名" style="width:200px">
      <span class="muted" id="usMsg"></span>
    </div>
    <div id="usTable"></div>
    <h3>未登录设备（anonymousDevices）</h3>
    <div id="usAnon"></div>
  </section>

  <section id="tab-feedback" class="panel">
    <div class="toolbar">
      <select id="fbStatus">
        <option value="">全部状态</option>
        <option value="new">new 待处理</option>
        <option value="processing">processing 处理中</option>
        <option value="fixed">fixed 已修复</option>
        <option value="closed">closed 已关闭</option>
      </select>
      <button id="fbRefresh">刷新</button>
      <span class="muted" id="fbMsg"></span>
    </div>
    <div class="split">
      <div class="list" id="fbList"></div>
      <div class="detail" id="fbDetail"><span class="muted">选择左侧一条反馈查看详情</span></div>
    </div>
  </section>

  <section id="tab-crashes" class="panel">
    <div class="toolbar"><button id="crRefresh">刷新</button><span class="muted" id="crMsg"></span></div>
    <div id="crList"></div>
  </section>

  <section id="tab-config" class="panel">
    <h3>配置</h3>
    <div class="form">
      <label>公告 ID</label><input id="cfNoticeId" placeholder="n-20261215-1">
      <label>公告文案</label><textarea id="cfNoticeText" rows="3" placeholder="留空则不显示公告"></textarea>
      <label>禁用功能</label><input id="cfDisabled" placeholder="逗号分隔，如 sam,library">
      <label>最低兼容 versionCode</label><input id="cfMin" type="number" min="0">
      <label>灰度比例 rollout %</label><input id="cfRollout" type="number" min="0" max="100">
      <label></label><div><button id="cfSave" class="primary">保存配置</button> <span class="muted" id="cfMsg"></span></div>
    </div>
    <h3>已发布版本（只读）</h3>
    <div id="cfVersion"></div>
  </section>
</main>
<script>
(function(){
  'use strict';
  var KEY = 'nongda_admin_token';
  var BASE = location.pathname.replace(/\/+$/, '');
  if (BASE.slice(-6) === '/admin') { BASE = BASE.slice(0, -6); }
  var state = { users: null, feedback: null, currentFb: null, currentTab: 'overview' };

  function $(id) { return document.getElementById(id); }
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function(c) {
      return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];
    });
  }
  function tok() { return localStorage.getItem(KEY) || ''; }
  // 查看原始学号/姓名：必须重新输入管理口令（单独授权），服务端校验 X-Nongda-Reveal
  window.revealPii = function(deviceId, btnId) {
    if (!deviceId) return;
    var t = window.prompt('单独授权：重新输入管理口令以查看原始学号 / 姓名');
    if (!t) return;
    fetch(BASE + '/api/admin/pii?deviceId=' + encodeURIComponent(deviceId), {
      headers: { 'X-Nongda-Admin': tok(), 'X-Nongda-Reveal': t },
      cache: 'no-store'
    }).then(function(res) {
      return res.text().then(function(txt) {
        var d = null;
        try { d = JSON.parse(txt); } catch (e) {}
        if (!res.ok || !d || d.ok !== true) {
          throw new Error((d && (d.error || d.message)) || ('HTTP ' + res.status));
        }
        return d;
      });
    }).then(function(d) {
      var el = $(btnId);
      if (el) { el.textContent = (d.name || '') + ' · ' + (d.studentId || '') || '（无原始信息）'; }
    }).catch(function(e) { window.alert('查看失败：' + e.message); });
  };
  function setMsg(id, text, isErr) {
    var el = $(id); if (!el) return;
    el.textContent = text || '';
    el.className = isErr ? 'err' : 'muted';
  }
  function api(path, opts) {
    opts = opts || {};
    var headers = { 'X-Nongda-Admin': tok() };
    if (opts.body) { headers['Content-Type'] = 'application/json'; }
    return fetch(BASE + path, {
      method: opts.method || 'GET',
      headers: headers,
      body: opts.body ? JSON.stringify(opts.body) : undefined,
      cache: 'no-store'
    }).then(function(res) {
      return res.text().then(function(t) {
        var data = null;
        try { data = JSON.parse(t); } catch (e) {}
        if (res.status === 403) { throw new Error('token 无效或未填写'); }
        if (!res.ok || !data || data.ok === false) {
          throw new Error((data && (data.error || data.message)) || ('HTTP ' + res.status));
        }
        return data;
      });
    });
  }
  function table(headers, rows, numCols) {
    numCols = numCols || {};
    var h = '<table><thead><tr>';
    headers.forEach(function(x, i) { h += '<th' + (numCols[i] ? ' class="num"' : '') + '>' + esc(x) + '</th>'; });
    h += '</tr></thead><tbody>';
    if (!rows.length) { h += '<tr><td class="empty" colspan="' + headers.length + '">暂无数据</td></tr>'; }
    rows.forEach(function(r) {
      h += '<tr>';
      r.forEach(function(c, i) { h += '<td' + (numCols[i] ? ' class="num"' : '') + '>' + c + '</td>'; });
      h += '</tr>';
    });
    return h + '</tbody></table>';
  }
  function card(k, v) { return '<div class="card"><div class="k">' + esc(k) + '</div><div class="v">' + esc(v) + '</div></div>'; }

  function saveToken() {
    var v = $('tokenInput').value.trim();
    if (v) { localStorage.setItem(KEY, v); } else { localStorage.removeItem(KEY); }
    $('tokState').textContent = v ? '已保存到 localStorage' : '未填写';
    loadTab(state.currentTab);
  }

  function loadTab(name) {
    state.currentTab = name;
    Array.prototype.forEach.call(document.querySelectorAll('#tabs button'), function(b) {
      b.className = (b.getAttribute('data-tab') === name) ? 'on' : '';
    });
    Array.prototype.forEach.call(document.querySelectorAll('.panel'), function(p) {
      p.className = 'panel' + (p.id === 'tab-' + name ? ' on' : '');
    });
    var fn = { overview: loadOverview, users: loadUsers, feedback: loadFeedback, crashes: loadCrashes, config: loadConfig }[name];
    if (fn) { fn(); }
  }

  // ---------- 总览 ----------
  function loadOverview() {
    setMsg('ovMsg', '加载中…');
    api('/api/admin/stats?days=' + encodeURIComponent($('ovDays').value)).then(function(d) {
      setMsg('ovMsg', '更新于 ' + d.generatedAt);
      var uc = d.updateClicks || { update_click: 0, update_later: 0 };
      var totalClicks = uc.update_click + uc.update_later;
      var rate = totalClicks ? (100 * uc.update_click / totalClicks).toFixed(1) + '%' : '—';
      $('ovCards').innerHTML = [
        card('今日 DAU', d.dauToday), card('今日用户数', d.usersToday), card('MAU (30天)', d.mau),
        card('今日新设备', d.newDevicesToday), card('崩溃（窗口）', d.crashes),
        card('反馈 待处理/总', d.feedback.new + ' / ' + d.feedback.total),
        card('更新点击率', rate)
      ].join('');
      $('ovNotice').textContent = d.recentNotice ? '当前公告：' + d.recentNotice : '当前无公告';
      $('ovDau').innerHTML = table(['日期', '设备数 DAU', '登录用户数', '事件数'],
        d.dau.map(function(r) { return [esc(r.day), esc(r.devices), esc(r.users), esc(r.events)]; }), {1:1,2:1,3:1});
      $('ovFeatures').innerHTML = table(['页面', '打开次数'],
        d.features.map(function(r) { return [esc(r.page), esc(r.opens)]; }), {1:1});
      $('ovVersions').innerHTML = table(['versionCode', '版本', '设备数'],
        d.versions.map(function(r) { return [esc(r.versionCode), esc(r.versionName), esc(r.devices)]; }), {0:1,2:1});
      var s = d.startupMs;
      $('ovStartup').innerHTML = '<div class="cards">' + card('P50 (ms)', s.p50) + card('P90 (ms)', s.p90) + card('样本数', s.samples) + '</div>';
      $('ovErrors').innerHTML = table(['api', 'code', '次数'],
        d.errors.map(function(r) { return [esc(r.api), esc(r.code), esc(r.count)]; }), {2:1});
      $('ovUpdate').innerHTML = table(['动作', '次数'], [
        ['update_click', esc(uc.update_click)], ['update_later', esc(uc.update_later)], ['点击率（click / (click+later)）', esc(rate)]
      ], {1:1});
      var rt = d.retention || {};
      $('ovRetention').innerHTML = table(['指标', '数值'], [
        ['day1 留存', esc((rt.day1 != null ? rt.day1 : 0))],
        ['day7 留存', esc((rt.day7 != null ? rt.day7 : 0))],
        ['cohort 设备数', esc(rt.cohort != null ? rt.cohort : '—')]
      ], {1:1}) + '<div class="muted">口径：窗口内首次出现的设备为 cohort，day1/day7 = first_seen 后第 1/7 天有任意事件的设备占比（未到期按未留存计）。</div>';
    }).catch(function(e) { setMsg('ovMsg', '错误：' + e.message, true); });
  }

  // ---------- 用户 ----------
  function renderUsers() {
    if (!state.users) return;
    var q = $('usSearch').value.trim().toLowerCase();
    var items = state.users.items.filter(function(u) {
      if (!q) return true;
      return (u.studentId || '').toLowerCase().indexOf(q) >= 0 || (u.name || '').toLowerCase().indexOf(q) >= 0;
    });
    $('usTable').innerHTML = table(['学号', '姓名', '原始信息（单独授权）', '事件数', '设备数', '最近活跃', '版本', '页面明细'],
      items.map(function(u, i) {
        var pages = (u.pages || []).map(function(p) { return esc(p.page) + ' ×' + esc(p.opens); }).join('、');
        var devs = u.deviceIds || [];
        var btn = devs.length
          ? '<button onclick="window.revealPii(\'' + esc(devs[0]) + '\',\'piiBtn' + i + '\')">查看原始</button> <span class="muted" id="piiBtn' + i + '"></span>'
          : '<span class="muted">—</span>';
        return [esc(u.studentId), esc(u.name), btn, esc(u.events), esc(u.devices), esc(u.lastSeen), esc(u.versionCode), pages || '<span class="muted">—</span>'];
      }), {3:1,4:1,6:1});
    var anon = state.users.anonymousDevices || [];
    $('usAnon').innerHTML = table(['deviceId', '事件数', '最近活跃', '版本'],
      anon.map(function(a) { return [esc(a.deviceId), esc(a.events), esc(a.lastSeen), esc(a.versionCode)]; }), {1:1,3:1});
  }
  function loadUsers() {
    setMsg('usMsg', '加载中…');
    api('/api/admin/users?days=' + encodeURIComponent($('usDays').value) + '&limit=1000').then(function(d) {
      state.users = d;
      setMsg('usMsg', '用户 ' + d.items.length + ' 人，未登录设备 ' + d.anonymousDevices.length + ' 台');
      renderUsers();
    }).catch(function(e) { setMsg('usMsg', '错误：' + e.message, true); });
  }

  // ---------- 反馈 ----------
  function statusTag(s) { return '<span class="tag ' + esc(s) + '">' + esc(s) + '</span>'; }
  function loadFeedback() {
    setMsg('fbMsg', '加载中…');
    var st = $('fbStatus').value;
    api('/api/admin/feedback?limit=500' + (st ? '&status=' + encodeURIComponent(st) : '')).then(function(d) {
      state.feedback = d.items;
      setMsg('fbMsg', '共 ' + d.items.length + ' 条');
      renderFbList();
    }).catch(function(e) { setMsg('fbMsg', '错误：' + e.message, true); });
  }
  function renderFbList() {
    var el = $('fbList');
    if (!state.feedback || !state.feedback.length) { el.innerHTML = '<div class="row muted">暂无反馈</div>'; return; }
    el.innerHTML = state.feedback.map(function(f) {
      var sel = (state.currentFb && state.currentFb.id === f.id) ? ' sel' : '';
      return '<div class="row' + sel + '" data-fbid="' + esc(f.id) + '">' +
        '<div>' + statusTag(f.status) + ' <b>' + esc(f.title) + '</b></div>' +
        '<div class="muted">' + esc(f.id) + ' · ' + esc(f.createdAt) + ' · ' + esc(f.name || '未登录') + ' ' + esc(f.studentId || '') + '</div></div>';
    }).join('');
    Array.prototype.forEach.call(el.querySelectorAll('.row[data-fbid]'), function(row) {
      row.addEventListener('click', function() { openFeedback(row.getAttribute('data-fbid')); });
    });
  }
  function openFeedback(id) {
    var item = null;
    (state.feedback || []).forEach(function(f) { if (f.id === id) item = f; });
    if (!item) return;
    state.currentFb = item;
    state.currentFbObj = item;
    renderFbList();
    renderFeedbackDetail(item);
    api('/api/admin/feedback/' + encodeURIComponent(id) + '/attachments').then(function(a) {
      $('fbLog').textContent = a.log || '（无日志）';
      var box = $('fbImages');
      box.innerHTML = '';
      (a.images || []).forEach(function(u) {
        fetch(u, { headers: { 'X-Nongda-Admin': tok() }, cache: 'no-store' }).then(function(r) {
          if (!r.ok) throw new Error('HTTP ' + r.status);
          return r.blob();
        }).then(function(b) {
          var img = document.createElement('img');
          img.src = URL.createObjectURL(b);
          box.appendChild(img);
        }).catch(function() { box.appendChild(document.createTextNode('［图片加载失败］')); });
      });
      if (!a.images || !a.images.length) { box.innerHTML = '<span class="muted">无图片附件</span>'; }
    }).catch(function(e) { $('fbLog').textContent = '附件加载失败：' + e.message; });
  }
  function renderFeedbackDetail(f) {
    var opts = ['new', 'processing', 'fixed', 'closed'].map(function(s) {
      return '<option value="' + s + '"' + (s === f.status ? ' selected' : '') + '>' + s + '</option>';
    }).join('');
    $('fbDetail').innerHTML =
      '<div class="kv">' +
      '<div class="k">ID</div><div>' + esc(f.id) + '</div>' +
      '<div class="k">时间</div><div>' + esc(f.createdAt) + '（更新 ' + esc(f.updatedAt) + '）</div>' +
      '<div class="k">用户</div><div>' + esc(f.name || '未登录') + ' · ' + esc(f.studentId || '—') +
        (f.deviceId ? ' <button onclick="window.revealPii(\'' + esc(f.deviceId) + '\',\'fbPiiReveal\')">查看原始</button>' : '') +
        ' <span class="muted" id="fbPiiReveal"></span></div>' +
      '<div class="k">设备</div><div>' + esc(f.deviceId || '—') + ' · ' + esc(f.model) + ' · ' + esc(f.os) + ' · v' + esc(f.versionName) + '+' + esc(f.versionCode) + '</div>' +
      '<div class="k">页面</div><div>' + esc(f.page || '—') + '</div>' +
      '<div class="k">联系方式</div><div>' + esc(f.contact || '—') + '</div>' +
      '<div class="k">标题</div><div><b>' + esc(f.title) + '</b></div>' +
      '<div class="k">内容</div><div style="white-space:pre-wrap">' + esc(f.content) + '</div>' +
      '</div>' +
      '<div class="imgs" id="fbImages"></div>' +
      '<h3>最近日志</h3><pre id="fbLog">加载中…</pre>' +
      '<h3>处理</h3>' +
      '<div class="toolbar"><select id="fbEditStatus">' + opts + '</select>' +
      '<button id="fbSave" class="primary">保存</button><span class="muted" id="fbSaveMsg"></span></div>' +
      '<textarea id="fbEditReply" rows="4" placeholder="回复内容（用户可在「我的反馈」看到）">' + esc(f.reply || '') + '</textarea>';
    $('fbSave').addEventListener('click', function() {
      var body = { status: $('fbEditStatus').value, reply: $('fbEditReply').value };
      api('/api/admin/feedback/' + encodeURIComponent(f.id), { method: 'POST', body: body }).then(function() {
        setMsg('fbSaveMsg', '已保存');
        loadFeedback();
      }).catch(function(e) { setMsg('fbSaveMsg', '错误：' + e.message, true); });
    });
  }

  // ---------- 崩溃 ----------
  function loadCrashes() {
    setMsg('crMsg', '加载中…');
    api('/api/admin/crashes?limit=100').then(function(d) {
      setMsg('crMsg', '共 ' + d.items.length + ' 条');
      $('crList').innerHTML = d.items.map(function(c, i) {
        return '<div class="crash"><div class="head">' +
          '<b>' + esc(c.message || '(无异常信息)') + '</b>' +
          '<span class="muted">' + esc(c.id) + ' · ' + esc(c.createdAt) + ' · ' + esc(c.name || '未登录') + ' ' + esc(c.studentId || '') +
          (c.deviceId ? ' <button onclick="window.revealPii(\'' + esc(c.deviceId) + '\',\'crPii' + i + '\')">查看原始</button> <span class="muted" id="crPii' + i + '"></span>' : '') +
          ' · ' + esc(c.model) + ' · v' + esc(c.versionName) + '+' + esc(c.versionCode) + ' · ' + esc(c.page || '') + '</span></div>' +
          '<div class="body"><pre>堆栈：\n' + esc(c.stack || '(空)') + '</pre>' +
          '<pre>context：\n' + esc(c.context || '(空)') + '</pre>' +
          '<div class="muted">clientId: ' + esc(c.clientId) + ' · deviceId: ' + esc(c.deviceId) + '</div></div></div>';
      }).join('') || '<span class="muted">暂无崩溃</span>';
      Array.prototype.forEach.call(document.querySelectorAll('.crash .head'), function(h) {
        h.addEventListener('click', function() { h.parentNode.classList.toggle('open'); });
      });
    }).catch(function(e) { setMsg('crMsg', '错误：' + e.message, true); });
  }

  // ---------- 配置 ----------
  function loadConfig() {
    setMsg('cfMsg', '加载中…');
    api('/api/admin/config').then(function(d) {
      setMsg('cfMsg', '');
      $('cfNoticeId').value = d.notice ? (d.notice.id || '') : '';
      $('cfNoticeText').value = d.notice ? (d.notice.text || '') : '';
      $('cfDisabled').value = (d.disabledFeatures || []).join(', ');
      $('cfMin').value = d.minVersionCode;
      $('cfRollout').value = d.rollout;
      renderPublishedVersion(d.version || {});
    }).catch(function(e) { setMsg('cfMsg', '错误：' + e.message, true); });
  }
  function renderPublishedVersion(v) {
    $('cfVersion').innerHTML = table(['字段', '值'], [
      ['versionCode', esc(v.versionCode || 0)],
      ['versionName', esc(v.versionName || '（未发布）')],
      ['apkUrl', esc(v.apkUrl || '—')],
      ['sha256', esc(v.sha256 || '—')],
      ['size', esc(v.size || 0)],
      ['mandatory', esc(v.mandatory ? 'true' : 'false')],
      ['rollout', esc(v.rollout != null ? v.rollout : 100)],
      ['publishedAt', esc(v.publishedAt || '—')],
      ['changelog', (v.changelog || []).map(esc).join('<br>') || '—']
    ]);
  }
  function saveConfig() {
    var noticeText = $('cfNoticeText').value;
    var noticeId = $('cfNoticeId').value.trim();
    var body = {
      notice: noticeText.trim() ? { id: noticeId, text: noticeText } : null,
      disabledFeatures: $('cfDisabled').value.split(/[,，]/).map(function(s) { return s.trim(); }).filter(function(s) { return !!s; }),
      minVersionCode: parseInt($('cfMin').value, 10),
      rollout: parseInt($('cfRollout').value, 10)
    };
    if (isNaN(body.minVersionCode) || body.minVersionCode < 0) { setMsg('cfMsg', '最低兼容 versionCode 不合法', true); return; }
    if (isNaN(body.rollout) || body.rollout < 0 || body.rollout > 100) { setMsg('cfMsg', 'rollout 需为 0-100', true); return; }
    setMsg('cfMsg', '保存中…');
    api('/api/admin/config', { method: 'POST', body: body }).then(function() {
      setMsg('cfMsg', '已保存');
      loadConfig();
    }).catch(function(e) { setMsg('cfMsg', '错误：' + e.message, true); });
  }

  // ---------- 初始化 ----------
  $('tokenInput').value = tok();
  $('tokState').textContent = tok() ? '已保存到 localStorage' : '未填写';
  $('saveTokenBtn').addEventListener('click', saveToken);
  $('tokenInput').addEventListener('keydown', function(e) { if (e.key === 'Enter') saveToken(); });
  Array.prototype.forEach.call(document.querySelectorAll('#tabs button'), function(b) {
    b.addEventListener('click', function() { loadTab(b.getAttribute('data-tab')); });
  });
  $('ovRefresh').addEventListener('click', loadOverview);
  $('ovDays').addEventListener('change', loadOverview);
  $('usRefresh').addEventListener('click', loadUsers);
  $('usSearch').addEventListener('input', renderUsers);
  $('fbRefresh').addEventListener('click', loadFeedback);
  $('fbStatus').addEventListener('change', loadFeedback);
  $('crRefresh').addEventListener('click', loadCrashes);
  $('cfSave').addEventListener('click', saveConfig);
  if (tok()) { loadOverview(); }
})();
</script>
</body>
</html>
'''


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 64


def main():
    for d in (BASE_DIR, DATA_DIR, FEEDBACK_DIR, LOG_DIR):
        if not os.path.isdir(d):
            os.makedirs(d, exist_ok=True)
    init_db()
    server = Server((HOST, PORT), Handler)
    log_line("nongda service started on %s:%d version=%s" % (HOST, PORT, SERVICE_VERSION))
    print("nongda service listening on %s:%d" % (HOST, PORT))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
