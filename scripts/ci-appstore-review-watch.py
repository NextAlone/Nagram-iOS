#!/usr/bin/env python3
"""Polls App Store Connect API for iOS App Store and TestFlight Beta App Review
state changes and emits alerts for approvals, rejections, and reviews stuck
beyond a threshold (default 72 hours for App Store, 48 hours for TestFlight).

When an App Store version is approved and live (READY_FOR_DISTRIBUTION /
READY_FOR_SALE), it posts a short approval notice to @nagram_assets and
@nagram_channel that replies to and links to the earlier appstore.yml changelog
post instead of reposting the full release notes. When a TestFlight build passes
Beta App Review after spending at least --tf-min-review-minutes in review
(default 30 minutes), it posts a short approval notice to @nagram_assets only,
replying to and linking to the earlier testflight.yml post. Private alerts
(rejected, pending developer release, and stuck reviews) are sent to
NAGRAM_REVIEW_ALERT_CHAT_ID via NAGRAM_CHANNEL_BOT_TOKEN.
"""

import argparse
import base64
import html
import io
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone

API = "https://api.appstoreconnect.apple.com"
GITHUB_API = "https://api.github.com"
DEFAULT_APP_ID = "6781000861"

IN_PROGRESS_STATES = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
APPROVED_LIVE_STATES = {"READY_FOR_DISTRIBUTION", "READY_FOR_SALE"}
APPROVED_PENDING_RELEASE_STATES = {"PENDING_DEVELOPER_RELEASE"}
REJECTED_STATES = {"REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
SUBMISSION_REJECTED_STATES = {"UNRESOLVED_ISSUES"}

TF_IN_REVIEW_STATES = {"WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"}
TF_APPROVED_PENDING_DIST_STATES = {"BETA_APPROVED"}
TF_APPROVED_LIVE_STATES = {"READY_FOR_BETA_TESTING", "IN_BETA_TESTING"}
TF_REJECTED_STATES = {"BETA_REJECTED"}
TF_SUBMISSION_IN_REVIEW_STATES = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
TF_SUBMISSION_REJECTED_STATES = {"REJECTED"}

STATE_LABELS = {
    "WAITING_FOR_REVIEW": "等待审核 (WAITING_FOR_REVIEW)",
    "IN_REVIEW": "正在审核 (IN_REVIEW)",
    "PENDING_DEVELOPER_RELEASE": "已过审，待手动发布 (PENDING_DEVELOPER_RELEASE)",
    "READY_FOR_DISTRIBUTION": "已过审上架 (READY_FOR_DISTRIBUTION)",
    "READY_FOR_SALE": "已过审上架 (READY_FOR_SALE)",
    "REJECTED": "已拒审 (REJECTED)",
    "METADATA_REJECTED": "元数据被拒 (METADATA_REJECTED)",
    "INVALID_BINARY": "二进制无效 (INVALID_BINARY)",
    "DEVELOPER_REJECTED": "开发者已撤回 (DEVELOPER_REJECTED)",
    "PREPARE_FOR_SUBMISSION": "准备提交 (PREPARE_FOR_SUBMISSION)",
    "PROCESSING_FOR_DISTRIBUTION": "正在处理分发 (PROCESSING_FOR_DISTRIBUTION)",
    "PENDING_APPLE_RELEASE": "已过审，等待苹果发布 (PENDING_APPLE_RELEASE)",
    "UNRESOLVED_ISSUES": "存在未解决问题 (UNRESOLVED_ISSUES)",
    "WAITING_FOR_BETA_REVIEW": "等待 Beta 审核 (WAITING_FOR_BETA_REVIEW)",
    "IN_BETA_REVIEW": "正在 Beta 审核 (IN_BETA_REVIEW)",
    "BETA_APPROVED": "Beta 已过审，等待分发 (BETA_APPROVED)",
    "READY_FOR_BETA_TESTING": "已可外部测试 (READY_FOR_BETA_TESTING)",
    "IN_BETA_TESTING": "外部测试中 (IN_BETA_TESTING)",
    "BETA_REJECTED": "Beta 审核被拒 (BETA_REJECTED)",
    "READY_FOR_BETA_SUBMISSION": "待提交 Beta 审核 (READY_FOR_BETA_SUBMISSION)",
    "APPROVED": "已通过 (APPROVED)",
}

VERSION_ENV_RE = re.compile(r"\bVERSION:\s*([0-9]+(?:\.[0-9]+)*)")
BUILD_ENV_RE = re.compile(r"\bBUILD:\s*(\d+)")
RICH_MESSAGE_RE = re.compile(r"rich message (\d+) in (@\S+|-?\d+)")


def warn(message):
    print(f"::warning::{message}", flush=True)


def fail(message):
    print(f"::error::{message}", file=sys.stderr, flush=True)
    sys.exit(1)


def parse_iso(value):
    if not value:
        return None
    normalized = value.strip()
    if normalized.endswith("Z"):
        normalized = normalized[:-1] + "+00:00"
    dt = datetime.fromisoformat(normalized)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def format_duration(hours):
    total_minutes = max(0, int(round(hours * 60)))
    days, rem = divmod(total_minutes, 24 * 60)
    hrs, mins = divmod(rem, 60)
    parts = []
    if days:
        parts.append(f"{days}天")
    if hrs or days:
        parts.append(f"{hrs}小时")
    if not days and mins:
        parts.append(f"{mins}分钟")
    return "".join(parts) or "0分钟"


class Client:
    def __init__(self):
        from cryptography.hazmat.primitives.serialization import load_pem_private_key

        self.key_id = os.environ["ASC_KEY_ID"]
        self.issuer = os.environ["ASC_ISSUER_ID"]
        key_path = os.environ.get("ASC_KEY_P8_PATH") or os.path.expanduser(
            f"~/.appstoreconnect/private_keys/AuthKey_{self.key_id}.p8"
        )
        with open(key_path, "rb") as file:
            self.key = load_pem_private_key(file.read(), password=None)

    def token(self):
        from cryptography.hazmat.primitives.asymmetric.ec import ECDSA
        from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
        from cryptography.hazmat.primitives.hashes import SHA256

        def encode(data):
            return base64.urlsafe_b64encode(data).rstrip(b"=")

        now = int(time.time())
        header = encode(
            json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}).encode()
        )
        payload = encode(
            json.dumps({
                "iss": self.issuer,
                "iat": now,
                "exp": now + 600,
                "aud": "appstoreconnect-v1",
            }).encode()
        )
        message = header + b"." + payload
        r, s = decode_dss_signature(self.key.sign(message, ECDSA(SHA256())))
        signature = r.to_bytes(32, "big") + s.to_bytes(32, "big")
        return (message + b"." + encode(signature)).decode()

    def request(self, method, path, query=None):
        url = API + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        request = urllib.request.Request(
            url,
            method=method,
            headers={
                "Authorization": f"Bearer {self.token()}",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                content = response.read()
                return response.status, json.loads(content) if content else {}
        except urllib.error.HTTPError as error:
            return error.code, {"_body": error.read().decode(errors="replace")}


def fetch_versions(client, app_id):
    status, versions_resp = client.request(
        "GET",
        f"/v1/apps/{app_id}/appStoreVersions",
        {
            "filter[platform]": "IOS",
            "limit": 5,
            "include": "build",
            "fields[appStoreVersions]": "versionString,appStoreState,createdDate,build",
            "fields[builds]": "version",
        },
    )
    if status != 200:
        fail(f"Reading appStoreVersions returned {status}: {versions_resp.get('_body', '')}")

    builds_by_id = {}
    for item in versions_resp.get("included") or []:
        if item.get("type") == "builds":
            builds_by_id[item["id"]] = (item.get("attributes") or {}).get("version") or ""

    sub_status, subs_resp = client.request(
        "GET",
        f"/v1/apps/{app_id}/reviewSubmissions",
        {
            "filter[platform]": "IOS",
            "limit": 10,
            "include": "appStoreVersionForReview",
            "fields[reviewSubmissions]": "state,submittedDate,appStoreVersionForReview",
        },
    )
    if sub_status != 200:
        warn(f"Reading reviewSubmissions returned {sub_status}: {subs_resp.get('_body', '')}")
        subs_resp = {}

    submissions_by_version = {}
    for sub in subs_resp.get("data") or []:
        attrs = sub.get("attributes") or {}
        rel = ((sub.get("relationships") or {}).get("appStoreVersionForReview") or {}).get("data")
        if not rel or not rel.get("id"):
            continue
        version_id = rel["id"]
        submitted_at = attrs.get("submittedDate") or ""
        candidate = {
            "submission_id": sub["id"],
            "submission_state": attrs.get("state") or "",
            "submitted_at": submitted_at,
        }
        existing = submissions_by_version.get(version_id)
        if existing is None or (parse_iso(submitted_at) or datetime.min.replace(tzinfo=timezone.utc)) >= (
            parse_iso(existing["submitted_at"]) or datetime.min.replace(tzinfo=timezone.utc)
        ):
            submissions_by_version[version_id] = candidate

    results = []
    for item in versions_resp.get("data") or []:
        version_id = item["id"]
        attrs = item.get("attributes") or {}
        build_rel = ((item.get("relationships") or {}).get("build") or {}).get("data")
        build_number = builds_by_id.get(build_rel["id"], "") if build_rel and build_rel.get("id") else ""
        sub = submissions_by_version.get(version_id) or {}
        results.append({
            "id": version_id,
            "version": attrs.get("versionString") or "",
            "build": build_number,
            "app_store_state": attrs.get("appStoreState") or "",
            "created_at": attrs.get("createdDate") or "",
            "submission_id": sub.get("submission_id") or "",
            "submission_state": sub.get("submission_state") or "",
            "submitted_at": sub.get("submitted_at") or "",
        })
    return results


def fetch_testflight_builds(client, app_id):
    status, resp = client.request(
        "GET",
        "/v1/builds",
        {
            "filter[app]": app_id,
            "filter[expired]": "false",
            "sort": "-uploadedDate",
            "limit": 10,
            "include": "preReleaseVersion,buildBetaDetail,betaAppReviewSubmission",
            "fields[builds]": "version,uploadedDate,processingState,expired,preReleaseVersion,buildBetaDetail,betaAppReviewSubmission",
            "fields[preReleaseVersions]": "version,platform",
            "fields[buildBetaDetails]": "externalBuildState,internalBuildState,autoNotifyEnabled",
            "fields[betaAppReviewSubmissions]": "betaReviewState,submittedDate",
        },
    )
    if status != 200:
        warn(f"Reading TestFlight builds returned {status}: {resp.get('_body', '')}")
        return []

    included_by_key = {}
    for item in resp.get("included") or []:
        item_type = item.get("type")
        item_id = item.get("id")
        if item_type and item_id:
            included_by_key[(item_type, item_id)] = item.get("attributes") or {}

    results = []
    for item in resp.get("data") or []:
        attrs = item.get("attributes") or {}
        if attrs.get("expired"):
            continue
        rels = item.get("relationships") or {}
        pre_rel = (rels.get("preReleaseVersion") or {}).get("data") or {}
        detail_rel = (rels.get("buildBetaDetail") or {}).get("data") or {}
        sub_rel = (rels.get("betaAppReviewSubmission") or {}).get("data") or {}

        pre_attrs = included_by_key.get(("preReleaseVersions", pre_rel.get("id")), {}) if pre_rel.get("id") else {}
        platform = pre_attrs.get("platform") or ""
        if platform and platform != "IOS":
            continue
        detail_attrs = included_by_key.get(("buildBetaDetails", detail_rel.get("id")), {}) if detail_rel.get("id") else {}
        sub_attrs = included_by_key.get(("betaAppReviewSubmissions", sub_rel.get("id")), {}) if sub_rel.get("id") else {}

        results.append({
            "id": item["id"],
            "version": pre_attrs.get("version") or "",
            "build": str(attrs.get("version") or ""),
            "processing_state": attrs.get("processingState") or "",
            "uploaded_at": attrs.get("uploadedDate") or "",
            "external_state": detail_attrs.get("externalBuildState") or "",
            "beta_review_state": sub_attrs.get("betaReviewState") or "",
            "submitted_at": sub_attrs.get("submittedDate") or "",
        })
    return results


def parse_appstore_run_log(log_text):
    version = ""
    version_match = VERSION_ENV_RE.search(log_text)
    if version_match:
        version = version_match.group(1)
    posts = {}
    for msg_id, chat_id in RICH_MESSAGE_RE.findall(log_text):
        posts[chat_id] = int(msg_id)
    return version, posts


def parse_testflight_channel_log(log_text):
    version = ""
    version_match = VERSION_ENV_RE.search(log_text)
    if version_match:
        version = version_match.group(1)
    build = ""
    build_match = BUILD_ENV_RE.search(log_text)
    if build_match:
        build = build_match.group(1)
    posts = {}
    for msg_id, chat_id in RICH_MESSAGE_RE.findall(log_text):
        posts[chat_id] = int(msg_id)
    return version, build, posts


def channel_post_url(chat_id, message_id):
    if not chat_id or not message_id:
        return None
    chat_str = str(chat_id).strip()
    if chat_str.startswith("@") and len(chat_str) > 1:
        return f"https://t.me/{chat_str[1:]}/{message_id}"
    if chat_str.startswith("-100") and chat_str[4:].isdigit():
        return f"https://t.me/c/{chat_str[4:]}/{message_id}"
    return None


def _github_get(url, github_token):
    request = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Bearer {github_token}",
            "Accept": "application/vnd.github+json",
            "User-Agent": "nagram-appstore-review-watch",
        },
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read()


def lookup_appstore_post_ids(repo, github_token, target_version):
    if not repo or not github_token or not target_version:
        return {}
    runs_url = f"{GITHUB_API}/repos/{repo}/actions/workflows/appstore.yml/runs?status=success&per_page=10"
    try:
        runs_data = json.loads(_github_get(runs_url, github_token).decode("utf-8"))
    except (urllib.error.HTTPError, urllib.error.URLError, json.JSONDecodeError) as error:
        warn(f"Failed to list appstore.yml runs for {target_version}: {error}")
        return {}

    for run in runs_data.get("workflow_runs") or []:
        logs_url = run.get("logs_url") or f"{GITHUB_API}/repos/{repo}/actions/runs/{run['id']}/logs"
        try:
            archive_bytes = _github_get(logs_url, github_token)
            with zipfile.ZipFile(io.BytesIO(archive_bytes)) as archive:
                chunks = []
                for name in archive.namelist():
                    if name.endswith(".txt"):
                        chunks.append(archive.read(name).decode("utf-8", errors="replace"))
            log_text = "\n".join(chunks)
        except (urllib.error.HTTPError, urllib.error.URLError, zipfile.BadZipFile) as error:
            warn(f"Failed to read logs of appstore.yml run {run.get('id')}: {error}")
            continue
        version, posts = parse_appstore_run_log(log_text)
        if version == target_version and posts:
            return posts
    return {}


def lookup_testflight_post_ids(repo, github_token, target_version, target_build):
    if not repo or not github_token or not target_build:
        return {}
    target_build_str = str(target_build)
    runs_url = f"{GITHUB_API}/repos/{repo}/actions/workflows/testflight.yml/runs?status=success&per_page=20"
    try:
        runs_data = json.loads(_github_get(runs_url, github_token).decode("utf-8"))
    except (urllib.error.HTTPError, urllib.error.URLError, json.JSONDecodeError) as error:
        warn(f"Failed to list testflight.yml runs for build {target_build_str}: {error}")
        return {}

    for run in runs_data.get("workflow_runs") or []:
        event = run.get("event") or ""
        head_branch = run.get("head_branch") or ""
        if not ((event == "push" and head_branch == "release") or event == "workflow_dispatch"):
            continue
        jobs_url = f"{GITHUB_API}/repos/{repo}/actions/runs/{run['id']}/jobs?per_page=20"
        try:
            jobs_data = json.loads(_github_get(jobs_url, github_token).decode("utf-8"))
        except (urllib.error.HTTPError, urllib.error.URLError, json.JSONDecodeError) as error:
            warn(f"Failed to list jobs of testflight.yml run {run.get('id')}: {error}")
            continue
        channel_job = None
        for job in jobs_data.get("jobs") or []:
            if job.get("name") == "Channel" and job.get("conclusion") == "success":
                channel_job = job
                break
        if channel_job is None:
            continue
        logs_url = f"{GITHUB_API}/repos/{repo}/actions/jobs/{channel_job['id']}/logs"
        try:
            log_text = _github_get(logs_url, github_token).decode("utf-8", errors="replace")
        except (urllib.error.HTTPError, urllib.error.URLError) as error:
            warn(f"Failed to read logs of testflight.yml Channel job {channel_job.get('id')}: {error}")
            continue
        version, build, posts = parse_testflight_channel_log(log_text)
        if build == target_build_str and (not target_version or not version or version == target_version) and posts:
            return posts
    return {}


def _elapsed_hours(record, now):
    anchor = parse_iso(record.get("submitted_at")) or parse_iso(record.get("created_at"))
    if anchor is None:
        return None
    return max(0.0, (now - anchor).total_seconds() / 3600.0)


def _is_rejected(record):
    return (
        record.get("app_store_state") in REJECTED_STATES
        or record.get("submission_state") in SUBMISSION_REJECTED_STATES
    )


def _tf_is_in_review(record):
    external_state = record.get("external_state") or ""
    beta_review_state = record.get("beta_review_state") or ""
    return (
        external_state in TF_IN_REVIEW_STATES
        or (not external_state and beta_review_state in TF_SUBMISSION_IN_REVIEW_STATES)
    )


def _tf_is_rejected(record):
    external_state = record.get("external_state") or ""
    beta_review_state = record.get("beta_review_state") or ""
    return external_state not in TF_APPROVED_LIVE_STATES and (
        external_state in TF_REJECTED_STATES
        or beta_review_state in TF_SUBMISSION_REJECTED_STATES
    )


def _tf_observed_review_minutes(entry):
    started = parse_iso(entry.get("review_started_at"))
    last_seen = parse_iso(entry.get("last_seen_in_review_at"))
    if started is None or last_seen is None:
        return 0.0
    return max(0.0, (last_seen - started).total_seconds() / 60.0)


def _tf_elapsed_hours(record, now):
    anchor = (
        parse_iso(record.get("submitted_at"))
        or parse_iso(record.get("review_started_at"))
        or parse_iso(record.get("uploaded_at"))
    )
    if anchor is None:
        return None
    return max(0.0, (now - anchor).total_seconds() / 3600.0)


def evaluate_testflight_builds(builds, prev_state, now, stuck_hours=48.0, min_review_minutes=30.0):
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)
    else:
        now = now.astimezone(timezone.utc)

    prev_builds = (prev_state or {}).get("testflight_builds") or {}
    last_checked_at = parse_iso((prev_state or {}).get("last_checked_at"))
    is_cold_start = not bool(prev_builds)

    next_builds = dict(prev_builds)
    events = []

    for record in builds:
        bid = record["id"]
        external_state = record.get("external_state") or ""
        beta_review_state = record.get("beta_review_state") or ""
        uploaded_at = record.get("uploaded_at") or ""
        submitted_at = record.get("submitted_at") or ""

        prev = dict(prev_builds.get(bid) or {})
        entry = {
            "version": record.get("version") or "",
            "build": str(record.get("build") or ""),
            "external_state": external_state,
            "beta_review_state": beta_review_state,
            "uploaded_at": uploaded_at,
            "submitted_at": submitted_at,
            "review_started_at": prev.get("review_started_at") or "",
            "last_seen_in_review_at": prev.get("last_seen_in_review_at") or "",
            "notified_live": bool(prev.get("notified_live")),
            "notified_rejection_key": prev.get("notified_rejection_key") or "",
            "notified_stuck_key": prev.get("notified_stuck_key") or "",
        }

        stuck_key = submitted_at or entry["review_started_at"] or uploaded_at
        rejection_key = f"{external_state}|{beta_review_state}|{submitted_at or uploaded_at}"

        if is_cold_start:
            if external_state in TF_APPROVED_LIVE_STATES:
                entry["notified_live"] = True
            elif _tf_is_rejected(record):
                entry["notified_rejection_key"] = rejection_key
            elif _tf_is_in_review(record):
                entry["review_started_at"] = submitted_at or uploaded_at or now.isoformat()
                entry["last_seen_in_review_at"] = now.isoformat()
                stuck_key = submitted_at or entry["review_started_at"] or uploaded_at
                elapsed = _tf_elapsed_hours(entry, now)
                if elapsed is not None and elapsed >= stuck_hours:
                    entry["notified_stuck_key"] = stuck_key
                    events.append({
                        "kind": "tf_stuck",
                        "version": entry["version"],
                        "build": entry["build"],
                        "external_state": external_state,
                        "beta_review_state": beta_review_state,
                        "submitted_at": submitted_at or entry["review_started_at"] or uploaded_at,
                        "elapsed_hours": round(elapsed, 1),
                    })
        else:
            is_new = bid not in prev_builds
            uploaded_dt = parse_iso(uploaded_at)
            is_new_after_last_check = bool(
                is_new and last_checked_at is not None and uploaded_dt is not None and uploaded_dt > last_checked_at
            )

            if _tf_is_rejected(record):
                if entry["notified_rejection_key"] != rejection_key and (not is_new or is_new_after_last_check):
                    entry["notified_rejection_key"] = rejection_key
                    elapsed = _tf_elapsed_hours(entry, now)
                    events.append({
                        "kind": "tf_rejected",
                        "version": entry["version"],
                        "build": entry["build"],
                        "external_state": external_state,
                        "beta_review_state": beta_review_state,
                        "submitted_at": submitted_at or entry["review_started_at"] or uploaded_at,
                        "elapsed_hours": round(elapsed, 1) if elapsed is not None else None,
                    })
                elif is_new:
                    entry["notified_rejection_key"] = rejection_key
            elif _tf_is_in_review(record):
                if prev.get("submitted_at") != submitted_at and submitted_at:
                    entry["notified_rejection_key"] = ""
                    entry["notified_stuck_key"] = ""
                    entry["review_started_at"] = submitted_at
                if not entry["review_started_at"]:
                    entry["review_started_at"] = submitted_at or now.isoformat()
                entry["last_seen_in_review_at"] = now.isoformat()
                stuck_key = submitted_at or entry["review_started_at"] or uploaded_at
                elapsed = _tf_elapsed_hours(entry, now)
                if elapsed is not None and elapsed >= stuck_hours and entry["notified_stuck_key"] != stuck_key:
                    entry["notified_stuck_key"] = stuck_key
                    events.append({
                        "kind": "tf_stuck",
                        "version": entry["version"],
                        "build": entry["build"],
                        "external_state": external_state,
                        "beta_review_state": beta_review_state,
                        "submitted_at": submitted_at or entry["review_started_at"] or uploaded_at,
                        "elapsed_hours": round(elapsed, 1),
                    })
            elif external_state in TF_APPROVED_PENDING_DIST_STATES:
                pass
            elif external_state in TF_APPROVED_LIVE_STATES:
                observed_minutes = _tf_observed_review_minutes(entry)
                if (
                    not entry["notified_live"]
                    and entry["last_seen_in_review_at"]
                    and observed_minutes >= min_review_minutes
                ):
                    elapsed = _tf_elapsed_hours(entry, now)
                    events.append({
                        "kind": "tf_approved_live",
                        "version": entry["version"],
                        "build": entry["build"],
                        "external_state": external_state,
                        "beta_review_state": beta_review_state,
                        "submitted_at": submitted_at or entry["review_started_at"] or uploaded_at,
                        "observed_review_minutes": round(observed_minutes, 1),
                        "elapsed_hours": round(elapsed, 1) if elapsed is not None else None,
                    })
                entry["notified_live"] = True

        next_builds[bid] = entry

    return events, next_builds


def evaluate_versions(versions, prev_state, now, stuck_hours=72.0):
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)
    else:
        now = now.astimezone(timezone.utc)

    prev_versions = (prev_state or {}).get("versions") or {}
    last_checked_at = parse_iso((prev_state or {}).get("last_checked_at"))
    is_cold_start = not bool(prev_versions)

    next_versions = dict(prev_versions)
    events = []

    for record in versions:
        vid = record["id"]
        app_state = record.get("app_store_state") or ""
        sub_state = record.get("submission_state") or ""
        submitted_at = record.get("submitted_at") or ""
        created_at = record.get("created_at") or ""
        stuck_key = submitted_at or created_at
        rejection_key = f"{app_state}|{sub_state}|{submitted_at}"

        prev = dict(prev_versions.get(vid) or {})
        entry = {
            "version": record.get("version") or "",
            "build": record.get("build") or "",
            "app_store_state": app_state,
            "submission_state": sub_state,
            "submitted_at": submitted_at,
            "created_at": created_at,
            "notified_live": bool(prev.get("notified_live")),
            "notified_pending_release": bool(prev.get("notified_pending_release")),
            "notified_rejection_key": prev.get("notified_rejection_key") or "",
            "notified_stuck_key": prev.get("notified_stuck_key") or "",
        }

        elapsed = _elapsed_hours(record, now)

        if is_cold_start:
            if app_state in APPROVED_LIVE_STATES:
                entry["notified_live"] = True
            if app_state in APPROVED_PENDING_RELEASE_STATES:
                entry["notified_pending_release"] = True
            if _is_rejected(record):
                entry["notified_rejection_key"] = rejection_key
            if app_state in IN_PROGRESS_STATES and elapsed is not None and elapsed >= stuck_hours:
                entry["notified_stuck_key"] = stuck_key
                events.append({
                    "kind": "stuck_72h",
                    "version": entry["version"],
                    "build": entry["build"],
                    "app_store_state": app_state,
                    "submission_state": sub_state,
                    "submitted_at": submitted_at or created_at,
                    "elapsed_hours": round(elapsed, 1),
                })
        else:
            is_new = vid not in prev_versions
            created_dt = parse_iso(created_at)
            is_new_after_last_check = bool(
                is_new and last_checked_at is not None and created_dt is not None and created_dt > last_checked_at
            )
            prev_app_state = prev.get("app_store_state") or ""

            if app_state in APPROVED_LIVE_STATES:
                if not entry["notified_live"] and (not is_new or is_new_after_last_check):
                    entry["notified_live"] = True
                    events.append({
                        "kind": "approved_live",
                        "version": entry["version"],
                        "build": entry["build"],
                        "app_store_state": app_state,
                        "submission_state": sub_state,
                        "submitted_at": submitted_at or created_at,
                        "elapsed_hours": round(elapsed, 1) if elapsed is not None else None,
                    })
                elif is_new:
                    entry["notified_live"] = True

            elif app_state in APPROVED_PENDING_RELEASE_STATES:
                if not entry["notified_pending_release"] and (not is_new or is_new_after_last_check):
                    entry["notified_pending_release"] = True
                    events.append({
                        "kind": "approved_pending_release",
                        "version": entry["version"],
                        "build": entry["build"],
                        "app_store_state": app_state,
                        "submission_state": sub_state,
                        "submitted_at": submitted_at or created_at,
                        "elapsed_hours": round(elapsed, 1) if elapsed is not None else None,
                    })
                elif is_new:
                    entry["notified_pending_release"] = True

            elif _is_rejected(record):
                if entry["notified_rejection_key"] != rejection_key and (not is_new or is_new_after_last_check):
                    entry["notified_rejection_key"] = rejection_key
                    events.append({
                        "kind": "rejected",
                        "version": entry["version"],
                        "build": entry["build"],
                        "app_store_state": app_state,
                        "submission_state": sub_state,
                        "submitted_at": submitted_at or created_at,
                        "elapsed_hours": round(elapsed, 1) if elapsed is not None else None,
                    })
                elif is_new:
                    entry["notified_rejection_key"] = rejection_key

            elif app_state in IN_PROGRESS_STATES:
                if prev_app_state != app_state or prev.get("submitted_at") != submitted_at:
                    if prev.get("submitted_at") != submitted_at:
                        entry["notified_rejection_key"] = ""
                        entry["notified_stuck_key"] = ""
                if elapsed is not None and elapsed >= stuck_hours and entry["notified_stuck_key"] != stuck_key:
                    entry["notified_stuck_key"] = stuck_key
                    events.append({
                        "kind": "stuck_72h",
                        "version": entry["version"],
                        "build": entry["build"],
                        "app_store_state": app_state,
                        "submission_state": sub_state,
                        "submitted_at": submitted_at or created_at,
                        "elapsed_hours": round(elapsed, 1),
                    })

        next_versions[vid] = entry

    next_state = {
        "last_checked_at": now.isoformat(),
        "versions": next_versions,
        "post_links": dict((prev_state or {}).get("post_links") or {}),
    }
    return events, next_state


def private_alert_events(events):
    return [event for event in events if event["kind"] not in ("approved_live", "tf_approved_live")]


def format_alert_html(event, app_id, stuck_hours, tf_stuck_hours=48.0):
    version = html.escape(event.get("version") or "unknown")
    build = html.escape(event.get("build") or "-")
    elapsed = event.get("elapsed_hours")
    elapsed_line = f"\n已耗时：{html.escape(format_duration(elapsed))}" if elapsed is not None else ""
    submitted = html.escape(event.get("submitted_at") or "-")
    kind = event["kind"]

    if kind in ("tf_rejected", "tf_stuck"):
        ext_state = event.get("external_state") or ""
        beta_state = event.get("beta_review_state") or ""
        state_label = html.escape(STATE_LABELS.get(ext_state, ext_state or "未知"))
        sub_line = (
            f"\n审核状态：{html.escape(STATE_LABELS.get(beta_state, beta_state))}"
            if beta_state
            else ""
        )
        if kind == "tf_rejected":
            header = "❌ <b>TestFlight Beta 审核被拒</b>"
            tail = "\n\n请前往 App Store Connect TestFlight 查看拒审原因。"
        else:
            label_hours = int(tf_stuck_hours) if float(tf_stuck_hours).is_integer() else tf_stuck_hours
            header = f"⏰ <b>TestFlight Beta 审核已超过 {label_hours} 小时</b>"
            tail = ""
        return (
            f"{header}\n\n"
            f"版本：<code>{version} ({build})</code>\n"
            f"状态：{state_label}{sub_line}\n"
            f"提交时间：<code>{submitted}</code>{elapsed_line}"
            f"{tail}"
        )

    state = event.get("app_store_state") or ""
    sub_state = event.get("submission_state") or ""
    state_label = html.escape(STATE_LABELS.get(state, state or "未知"))
    sub_line = f"\n提交状态：{html.escape(STATE_LABELS.get(sub_state, sub_state))}" if sub_state else ""

    if kind == "approved_pending_release":
        header = "✅ <b>App Store 已过审（待手动发布）</b>"
        tail = "\n\n请前往 App Store Connect 手动点击发布；发布后会自动在频道发过审通知并链接到原更新日志。"
    elif kind == "rejected":
        header = "❌ <b>App Store 审核被拒 / 有未解决问题</b>"
        tail = "\n\n请前往 App Store Connect Resolution Center 查看拒审原因。"
    elif kind == "stuck_72h":
        label_hours = int(stuck_hours) if float(stuck_hours).is_integer() else stuck_hours
        header = f"⏰ <b>App Store 审核已超过 {label_hours} 小时</b>"
        tail = ""
    else:
        header = f"ℹ️ <b>App Store 审核状态：{html.escape(kind)}</b>"
        tail = ""

    return (
        f"{header}\n\n"
        f"版本：<code>{version} ({build})</code>\n"
        f"状态：{state_label}{sub_line}\n"
        f"提交时间：<code>{submitted}</code>{elapsed_line}"
        f"{tail}"
    )


def build_live_announcement_payload(chat_id, event, app_id, reply_message_id=None):
    version = html.escape(event.get("version") or "unknown")
    build = html.escape(event.get("build") or "")
    version_text = f"{version} ({build})" if build else version
    text = (
        f"✅ <b>Nagram iOS {version_text} 已通过 App Store 审核</b>\n\n"
        f"现可在 App Store 更新。\n\n"
        f"#ios #release"
    )
    app_store_button = {
        "text": "App Store",
        "url": f"https://apps.apple.com/app/id{app_id}",
    }
    feedback_button = {
        "text": "问题反馈",
        "url": "https://t.me/OrIssuesBot",
    }
    post_url = channel_post_url(chat_id, reply_message_id)
    if post_url:
        keyboard = [
            [app_store_button, {"text": "更新日志", "url": post_url}],
            [feedback_button],
        ]
    else:
        keyboard = [[app_store_button, feedback_button]]

    payload = {
        "chat_id": chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
        "reply_markup": {"inline_keyboard": keyboard},
    }
    if reply_message_id:
        payload["reply_parameters"] = {
            "message_id": int(reply_message_id),
            "allow_sending_without_reply": True,
        }
    return payload


def build_tf_live_announcement_payload(chat_id, event, testflight_url="", reply_message_id=None):
    version = html.escape(event.get("version") or "unknown")
    build = html.escape(event.get("build") or "")
    version_text = f"{version} ({build})" if build else version
    text = (
        f"✅ <b>Nagram iOS {version_text} 已通过 TestFlight 审核</b>\n\n"
        f"现可在 TestFlight 更新。\n\n"
        f"#ios #testflight"
    )
    feedback_button = {
        "text": "问题反馈",
        "url": "https://t.me/OrIssuesBot",
    }
    primary_row = []
    if testflight_url:
        primary_row.append({"text": "TestFlight", "url": testflight_url})
    post_url = channel_post_url(chat_id, reply_message_id)
    if post_url:
        primary_row.append({"text": "更新日志", "url": post_url})

    if len(primary_row) >= 2:
        keyboard = [primary_row, [feedback_button]]
    elif len(primary_row) == 1:
        keyboard = [primary_row + [feedback_button]]
    else:
        keyboard = [[feedback_button]]

    payload = {
        "chat_id": chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
        "reply_markup": {"inline_keyboard": keyboard},
    }
    if reply_message_id:
        payload["reply_parameters"] = {
            "message_id": int(reply_message_id),
            "allow_sending_without_reply": True,
        }
    return payload


def build_edit_live_payload(chat_id, message_id, event, app_id, link_message_id=None):
    payload = build_live_announcement_payload(chat_id, event, app_id, reply_message_id=link_message_id)
    payload.pop("reply_parameters", None)
    payload["message_id"] = int(message_id)
    return payload


def _telegram_api(bot_token, method, payload):
    url = f"https://api.telegram.org/bot{bot_token}/{method}"
    request = urllib.request.Request(
        url,
        method="POST",
        headers={"Content-Type": "application/json"},
        data=json.dumps(payload).encode("utf-8"),
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8", errors="replace")
        try:
            return error.code, json.loads(raw)
        except json.JSONDecodeError:
            return error.code, {"ok": False, "description": raw}


def _send_telegram_payload(bot_token, payload):
    status, body = _telegram_api(bot_token, "sendMessage", payload)
    if status != 200 or not body.get("ok"):
        fail(f"Telegram sendMessage failed ({status}): {body}")
    return body


def edit_or_replace_live_posts(bot_token, app_id, spec, api_call=_telegram_api):
    event = {
        "kind": "approved_live",
        "version": spec.get("version") or "",
        "build": spec.get("build") or "",
    }
    targets = spec.get("targets") or {}
    if not targets:
        fail("edit_live spec contains no targets.")
    for chat_id, target in targets.items():
        old_id = int(target["message_id"])
        reply_to = target.get("reply_to")
        reply_to = int(reply_to) if reply_to is not None else None
        edit_payload = build_edit_live_payload(chat_id, old_id, event, app_id, link_message_id=reply_to)
        status, body = api_call(bot_token, "editMessageText", edit_payload)
        if status == 200 and body.get("ok"):
            print(f"Edited message {old_id} in {chat_id} in place", flush=True)
            continue
        if status == 400:
            desc = body.get("description") or body
            print(f"editMessageText rejected for {chat_id}/{old_id} ({desc}); replacing silently.", flush=True)
            send_payload = build_live_announcement_payload(chat_id, event, app_id, reply_message_id=reply_to)
            send_payload["disable_notification"] = True
            send_status, send_body = api_call(bot_token, "sendMessage", send_payload)
            if send_status != 200 or not send_body.get("ok"):
                fail(f"Replacement sendMessage failed for {chat_id} ({send_status}): {send_body}")
            new_id = (send_body.get("result") or {}).get("message_id")
            del_status, del_body = api_call(bot_token, "deleteMessage", {"chat_id": chat_id, "message_id": old_id})
            if del_status != 200 or not del_body.get("ok"):
                fail(f"Replaced {chat_id}/{old_id} with {new_id}, but deleteMessage failed ({del_status}): {del_body}")
            print(f"Replaced message {old_id} in {chat_id} with silent reply {new_id} -> {reply_to}", flush=True)
            continue
        fail(f"editMessageText failed for {chat_id}/{old_id} ({status}): {body}")


def send_telegram_alert(bot_token, chat_id, text, app_id, button_url=None, button_text="打开 App Store Connect"):
    url = button_url or f"https://appstoreconnect.apple.com/apps/{app_id}/distribution/ios/version/inflight"
    payload = {
        "chat_id": chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
        "reply_markup": {
            "inline_keyboard": [[
                {
                    "text": button_text,
                    "url": url,
                }
            ]]
        },
    }
    _send_telegram_payload(bot_token, payload)


def send_live_announcements(bot_token, channel_ids, event, app_id, post_ids):
    seen = set()
    for chat_id in channel_ids:
        if not chat_id or chat_id in seen:
            continue
        seen.add(chat_id)
        reply_id = (post_ids or {}).get(chat_id)
        payload = build_live_announcement_payload(chat_id, event, app_id, reply_message_id=reply_id)
        _send_telegram_payload(bot_token, payload)
        print(f"Sent live approval notice to {chat_id} (reply_to={reply_id})", flush=True)


def send_tf_live_announcement(bot_token, assets_chat_id, event, testflight_url, post_ids):
    if not assets_chat_id:
        return
    reply_id = (post_ids or {}).get(assets_chat_id)
    payload = build_tf_live_announcement_payload(
        assets_chat_id, event, testflight_url=testflight_url, reply_message_id=reply_id
    )
    _send_telegram_payload(bot_token, payload)
    print(f"Sent TestFlight approval notice to {assets_chat_id} (reply_to={reply_id})", flush=True)


def build_summary_markdown(
    versions,
    events,
    now,
    stuck_hours,
    dry_run,
    post_links=None,
    tf_builds=None,
    tf_stuck_hours=48.0,
    tf_min_review_minutes=30.0,
    tf_post_links=None,
):
    lines = [
        f"### App Store 审核监控{'（dry-run）' if dry_run else ''}",
        "",
        f"检查时间：`{now.strftime('%Y-%m-%d %H:%M:%S UTC')}` · App Store 超时阈值：`{stuck_hours:g}` 小时 · TestFlight 超时阈值：`{tf_stuck_hours:g}` 小时 · TestFlight 通知阈值：`{tf_min_review_minutes:g}` 分钟",
        "",
        "| 版本 | Build | App Store 状态 | 提交状态 | 提交/创建时间 | 已耗时 |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for record in versions:
        elapsed = _elapsed_hours(record, now)
        elapsed_text = format_duration(elapsed) if elapsed is not None else "-"
        ts = record.get("submitted_at") or record.get("created_at") or "-"
        lines.append(
            f"| {record.get('version') or '-'} "
            f"| {record.get('build') or '-'} "
            f"| `{record.get('app_store_state') or '-'}` "
            f"| `{record.get('submission_state') or '-'}` "
            f"| `{ts}` "
            f"| {elapsed_text} |"
        )
    if post_links:
        lines.append("")
        lines.append("#### 已关联的原更新日志消息")
        for version, posts in sorted(post_links.items()):
            links = []
            for chat_id, msg_id in sorted(posts.items()):
                url = channel_post_url(chat_id, msg_id)
                if url:
                    links.append(f"[{chat_id}/{msg_id}]({url})")
                else:
                    links.append(f"`{chat_id}/{msg_id}`")
            if links:
                lines.append(f"- `{version}`: " + " · ".join(links))
    if tf_builds is not None:
        lines.append("")
        lines.append("#### TestFlight 外部测试审核")
        if tf_builds:
            lines.extend([
                "",
                "| 版本 | Build | 外部状态 | Beta 审核状态 | 提交/上传时间 | 已耗时 |",
                "| --- | --- | --- | --- | --- | --- |",
            ])
            for record in tf_builds:
                elapsed = _tf_elapsed_hours(record, now)
                elapsed_text = format_duration(elapsed) if elapsed is not None else "-"
                ts = record.get("submitted_at") or record.get("uploaded_at") or "-"
                lines.append(
                    f"| {record.get('version') or '-'} "
                    f"| {record.get('build') or '-'} "
                    f"| `{record.get('external_state') or '-'}` "
                    f"| `{record.get('beta_review_state') or '-'}` "
                    f"| `{ts}` "
                    f"| {elapsed_text} |"
                )
        else:
            lines.append("未读取到未过期的 TestFlight 构建。")
    if tf_post_links:
        lines.append("")
        lines.append("#### 已关联的 TestFlight 频道消息")
        for build_num, posts in sorted(tf_post_links.items()):
            links = []
            for chat_id, msg_id in sorted(posts.items()):
                url = channel_post_url(chat_id, msg_id)
                if url:
                    links.append(f"[{chat_id}/{msg_id}]({url})")
                else:
                    links.append(f"`{chat_id}/{msg_id}`")
            if links:
                lines.append(f"- build `{build_num}`: " + " · ".join(links))
    lines.append("")
    if events:
        lines.append("#### 触发事件")
        for event in events:
            lines.append(f"- `{event['kind']}` — `{event.get('version')} ({event.get('build') or '-'})`")
    else:
        lines.append("本次检查无新提醒事件。")
    return "\n".join(lines) + "\n"


def _strip_timestamp(state):
    return {k: v for k, v in (state or {}).items() if k != "last_checked_at"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-id", default=DEFAULT_APP_ID)
    parser.add_argument("--state-file", required=True)
    parser.add_argument("--stuck-hours", type=float, default=72.0)
    parser.add_argument("--tf-stuck-hours", type=float, default=48.0)
    parser.add_argument("--tf-min-review-minutes", type=float, default=30.0)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--summary-file", default="")
    parser.add_argument("--edit-live", default="")
    args = parser.parse_args()

    if args.edit_live:
        bot_token = os.environ.get("NAGRAM_CHANNEL_BOT_TOKEN") or ""
        if not bot_token:
            fail("NAGRAM_CHANNEL_BOT_TOKEN is required for --edit-live.")
        try:
            spec = json.loads(args.edit_live)
        except json.JSONDecodeError as error:
            fail(f"Invalid --edit-live JSON: {error}")
        edit_or_replace_live_posts(bot_token, args.app_id, spec)
        return

    now = datetime.now(timezone.utc)
    prev_state = {}
    if os.path.exists(args.state_file):
        with open(args.state_file, encoding="utf-8") as file:
            prev_state = json.load(file)

    client = Client()
    versions = fetch_versions(client, args.app_id)
    events, next_state = evaluate_versions(versions, prev_state, now, stuck_hours=args.stuck_hours)

    tf_builds = fetch_testflight_builds(client, args.app_id)
    tf_events, next_tf_builds = evaluate_testflight_builds(
        tf_builds,
        prev_state,
        now,
        stuck_hours=args.tf_stuck_hours,
        min_review_minutes=args.tf_min_review_minutes,
    )
    next_state["testflight_builds"] = next_tf_builds

    repo = os.environ.get("GITHUB_REPOSITORY") or ""
    github_token = os.environ.get("GITHUB_TOKEN") or ""
    post_links = dict(next_state.get("post_links") or {})
    versions_to_link = {
        v["version"]
        for v in versions
        if v.get("version") and v.get("app_store_state") in (IN_PROGRESS_STATES | APPROVED_PENDING_RELEASE_STATES)
    } | {e["version"] for e in events if e.get("version") and e["kind"] == "approved_live"}

    for version in sorted(versions_to_link):
        if not post_links.get(version):
            found = lookup_appstore_post_ids(repo, github_token, version)
            if found:
                post_links[version] = found
    next_state["post_links"] = post_links

    tf_post_links = dict((prev_state or {}).get("tf_post_links") or {})
    tf_builds_to_link = {}
    for b in tf_builds:
        build_num = str(b.get("build") or "")
        if build_num and b.get("external_state") in (TF_IN_REVIEW_STATES | TF_APPROVED_PENDING_DIST_STATES):
            tf_builds_to_link[build_num] = b.get("version") or ""
    for e in tf_events:
        if e["kind"] == "tf_approved_live" and e.get("build"):
            tf_builds_to_link[str(e["build"])] = e.get("version") or ""

    for build_num, version in sorted(tf_builds_to_link.items()):
        if not tf_post_links.get(build_num):
            found = lookup_testflight_post_ids(repo, github_token, version, build_num)
            if found:
                tf_post_links[build_num] = found
    next_state["tf_post_links"] = tf_post_links

    all_events = events + tf_events
    displayed_links = {v: post_links[v] for v in versions_to_link if post_links.get(v)}
    displayed_tf_links = {b: tf_post_links[b] for b in tf_builds_to_link if tf_post_links.get(b)}
    summary_md = build_summary_markdown(
        versions,
        all_events,
        now,
        args.stuck_hours,
        args.dry_run,
        post_links=displayed_links,
        tf_builds=tf_builds,
        tf_stuck_hours=args.tf_stuck_hours,
        tf_min_review_minutes=args.tf_min_review_minutes,
        tf_post_links=displayed_tf_links,
    )
    print(summary_md, flush=True)
    if args.summary_file:
        with open(args.summary_file, "a", encoding="utf-8") as file:
            file.write(summary_md)

    state_changed = _strip_timestamp(prev_state) != _strip_timestamp(next_state)
    gh_output = os.environ.get("GITHUB_OUTPUT")
    if gh_output:
        with open(gh_output, "a", encoding="utf-8") as file:
            file.write(f"state_changed={'true' if state_changed else 'false'}\n")

    if args.dry_run:
        return

    bot_token = os.environ.get("NAGRAM_CHANNEL_BOT_TOKEN") or ""
    alert_chat_id = os.environ.get("NAGRAM_REVIEW_ALERT_CHAT_ID") or ""
    assets_chat_id = os.environ.get("ASSETS_CHAT_ID") or ""
    channel_ids = [
        assets_chat_id,
        os.environ.get("OFFICIAL_CHAT_ID") or "",
    ]
    testflight_url = os.environ.get("TESTFLIGHT_URL") or ""

    live_events = [event for event in events if event["kind"] == "approved_live"]
    if live_events:
        if not bot_token or not any(channel_ids):
            warn("NAGRAM_CHANNEL_BOT_TOKEN or channel chat IDs missing; skipping live approval post.")
        else:
            for event in live_events:
                send_live_announcements(
                    bot_token,
                    channel_ids,
                    event,
                    args.app_id,
                    post_links.get(event.get("version") or ""),
                )

    tf_live_events = [event for event in tf_events if event["kind"] == "tf_approved_live"]
    if tf_live_events:
        if not bot_token or not assets_chat_id:
            warn("NAGRAM_CHANNEL_BOT_TOKEN or ASSETS_CHAT_ID missing; skipping TestFlight approval post.")
        else:
            for event in tf_live_events:
                send_tf_live_announcement(
                    bot_token,
                    assets_chat_id,
                    event,
                    testflight_url,
                    tf_post_links.get(str(event.get("build") or "")),
                )

    alerts = private_alert_events(all_events)
    if alerts:
        if not bot_token or not alert_chat_id:
            warn(
                "NAGRAM_CHANNEL_BOT_TOKEN or NAGRAM_REVIEW_ALERT_CHAT_ID is not set; "
                "skipping private Telegram review alerts."
            )
        else:
            for event in alerts:
                message = format_alert_html(
                    event, args.app_id, args.stuck_hours, tf_stuck_hours=args.tf_stuck_hours
                )
                if event["kind"] in ("tf_rejected", "tf_stuck"):
                    button_url = f"https://appstoreconnect.apple.com/apps/{args.app_id}/testflight/ios"
                    button_text = "打开 TestFlight"
                else:
                    button_url = None
                    button_text = "打开 App Store Connect"
                send_telegram_alert(
                    bot_token,
                    alert_chat_id,
                    message,
                    args.app_id,
                    button_url=button_url,
                    button_text=button_text,
                )
                print(f"Sent alert ({event['kind']}) for {event['version']} ({event['build']})", flush=True)

    if state_changed:
        parent = os.path.dirname(os.path.abspath(args.state_file))
        os.makedirs(parent, exist_ok=True)
        with open(args.state_file, "w", encoding="utf-8") as file:
            json.dump(next_state, file, ensure_ascii=False, indent=2, sort_keys=True)


if __name__ == "__main__":
    main()
