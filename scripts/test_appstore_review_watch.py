import importlib.util
import os
import unittest
from datetime import datetime, timedelta, timezone

SCRIPT_PATH = os.path.join(os.path.dirname(__file__), "ci-appstore-review-watch.py")
spec = importlib.util.spec_from_file_location("review_watch", SCRIPT_PATH)
review_watch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review_watch)


def make_version(
    vid="v1",
    version="13.5",
    build="283672",
    app_store_state="WAITING_FOR_REVIEW",
    created_at="2026-12-19T10:00:00Z",
    submission_state="",
    submitted_at="",
):
    return {
        "id": vid,
        "version": version,
        "build": build,
        "app_store_state": app_store_state,
        "created_at": created_at,
        "submission_id": "sub1" if submission_state or submitted_at else "",
        "submission_state": submission_state,
        "submitted_at": submitted_at,
    }


class ReviewWatchTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 12, 20, 12, 0, 0, tzinfo=timezone.utc)

    def test_cold_start_seeds_terminal_versions_silently(self):
        versions = [
            make_version(vid="old1", version="13.2.1", app_store_state="READY_FOR_DISTRIBUTION"),
            make_version(vid="old2", version="13.2", app_store_state="READY_FOR_SALE"),
            make_version(vid="old3", version="13.1", app_store_state="REJECTED", submitted_at="2026-12-01T00:00:00Z"),
        ]
        events, state = review_watch.evaluate_versions(versions, {}, self.now)
        self.assertEqual(events, [])
        self.assertTrue(state["versions"]["old1"]["notified_live"])
        self.assertTrue(state["versions"]["old2"]["notified_live"])
        self.assertTrue(state["versions"]["old3"]["notified_rejection_key"])

    def test_cold_start_alerts_stuck_review_once(self):
        submitted = (self.now - timedelta(hours=73)).isoformat().replace("+00:00", "Z")
        versions = [
            make_version(
                vid="v1",
                app_store_state="WAITING_FOR_REVIEW",
                submission_state="WAITING_FOR_REVIEW",
                submitted_at=submitted,
            )
        ]
        events, state = review_watch.evaluate_versions(versions, {}, self.now, stuck_hours=72)
        self.assertEqual([e["kind"] for e in events], ["stuck_72h"])

        events2, _ = review_watch.evaluate_versions(versions, state, self.now + timedelta(hours=1), stuck_hours=72)
        self.assertEqual(events2, [])

    def test_waiting_to_in_review_under_threshold_emits_nothing(self):
        submitted = (self.now - timedelta(hours=10)).isoformat().replace("+00:00", "Z")
        v_waiting = [make_version(app_store_state="WAITING_FOR_REVIEW", submitted_at=submitted)]
        events, state = review_watch.evaluate_versions(v_waiting, {}, self.now)
        self.assertEqual(events, [])

        v_review = [make_version(app_store_state="IN_REVIEW", submitted_at=submitted)]
        events2, _ = review_watch.evaluate_versions(v_review, state, self.now + timedelta(hours=2))
        self.assertEqual(events2, [])

    def test_in_review_to_live_emits_once(self):
        submitted = (self.now - timedelta(hours=5)).isoformat().replace("+00:00", "Z")
        _, state = review_watch.evaluate_versions(
            [make_version(app_store_state="IN_REVIEW", submitted_at=submitted)], {}, self.now
        )
        live = [make_version(app_store_state="READY_FOR_DISTRIBUTION", submitted_at=submitted)]
        events, state = review_watch.evaluate_versions(live, state, self.now + timedelta(hours=1))
        self.assertEqual([e["kind"] for e in events], ["approved_live"])

        events2, _ = review_watch.evaluate_versions(live, state, self.now + timedelta(hours=2))
        self.assertEqual(events2, [])

    def test_pending_developer_release_then_live(self):
        submitted = (self.now - timedelta(hours=5)).isoformat().replace("+00:00", "Z")
        _, state = review_watch.evaluate_versions(
            [make_version(app_store_state="IN_REVIEW", submitted_at=submitted)], {}, self.now
        )
        pending = [make_version(app_store_state="PENDING_DEVELOPER_RELEASE", submitted_at=submitted)]
        events, state = review_watch.evaluate_versions(pending, state, self.now + timedelta(hours=1))
        self.assertEqual([e["kind"] for e in events], ["approved_pending_release"])

        events_dup, state = review_watch.evaluate_versions(pending, state, self.now + timedelta(hours=2))
        self.assertEqual(events_dup, [])

        live = [make_version(app_store_state="READY_FOR_SALE", submitted_at=submitted)]
        events_live, state = review_watch.evaluate_versions(live, state, self.now + timedelta(hours=3))
        self.assertEqual([e["kind"] for e in events_live], ["approved_live"])

    def test_rejections_and_resubmission_reset(self):
        submitted1 = (self.now - timedelta(hours=4)).isoformat().replace("+00:00", "Z")
        _, state = review_watch.evaluate_versions(
            [make_version(app_store_state="IN_REVIEW", submitted_at=submitted1)], {}, self.now
        )
        for app_state, sub_state in [
            ("REJECTED", "UNRESOLVED_ISSUES"),
            ("METADATA_REJECTED", ""),
            ("INVALID_BINARY", ""),
            ("IN_REVIEW", "UNRESOLVED_ISSUES"),
        ]:
            events, next_state = review_watch.evaluate_versions(
                [make_version(app_store_state=app_state, submission_state=sub_state, submitted_at=submitted1)],
                state,
                self.now + timedelta(hours=1),
            )
            self.assertEqual([e["kind"] for e in events], ["rejected"], f"failed for {(app_state, sub_state)}")
            dup, _ = review_watch.evaluate_versions(
                [make_version(app_store_state=app_state, submission_state=sub_state, submitted_at=submitted1)],
                next_state,
                self.now + timedelta(hours=2),
            )
            self.assertEqual(dup, [])

        rejected = [make_version(app_store_state="REJECTED", submitted_at=submitted1)]
        _, state = review_watch.evaluate_versions(rejected, state, self.now + timedelta(hours=1))

        submitted2 = (self.now + timedelta(hours=5)).isoformat().replace("+00:00", "Z")
        resubmitted = [make_version(app_store_state="WAITING_FOR_REVIEW", submitted_at=submitted2)]
        events_re, state = review_watch.evaluate_versions(resubmitted, state, self.now + timedelta(hours=6))
        self.assertEqual(events_re, [])

        events_stuck, _ = review_watch.evaluate_versions(resubmitted, state, self.now + timedelta(hours=78))
        self.assertEqual([e["kind"] for e in events_stuck], ["stuck_72h"])

    def test_brand_new_version_going_live_emits_approved_live(self):
        _, state = review_watch.evaluate_versions(
            [make_version(vid="old", version="13.2.1", app_store_state="READY_FOR_DISTRIBUTION")], {}, self.now
        )
        new_created = (self.now + timedelta(minutes=10)).isoformat().replace("+00:00", "Z")
        events, _ = review_watch.evaluate_versions(
            [
                make_version(vid="old", version="13.2.1", app_store_state="READY_FOR_DISTRIBUTION"),
                make_version(vid="new", version="13.5", build="283672", app_store_state="READY_FOR_DISTRIBUTION", created_at=new_created),
            ],
            state,
            self.now + timedelta(minutes=30),
        )
        self.assertEqual([e["kind"] for e in events], ["approved_live"])
        self.assertEqual(events[0]["version"], "13.5")

    def test_private_alert_events_excludes_approved_live(self):
        events = [
            {"kind": "approved_live"},
            {"kind": "approved_pending_release"},
            {"kind": "rejected"},
            {"kind": "stuck_72h"},
        ]
        self.assertEqual(
            [e["kind"] for e in review_watch.private_alert_events(events)],
            ["approved_pending_release", "rejected", "stuck_72h"],
        )

    def test_parse_appstore_run_log(self):
        log = "\n".join([
            "2026-12-19T16:57:35Z   VERSION: 13.5",
            "2026-12-19T16:57:35Z   BUILD: 283672",
            "2026-12-19T16:57:41Z rich message 246 in @nagram_assets",
            "2026-12-19T16:57:42Z rich message 3286 in @nagram_channel",
        ])
        version, posts = review_watch.parse_appstore_run_log(log)
        self.assertEqual(version, "13.5")
        self.assertEqual(posts, {"@nagram_assets": 246, "@nagram_channel": 3286})

    def test_channel_post_url(self):
        self.assertEqual(
            review_watch.channel_post_url("@nagram_channel", 3286),
            "https://t.me/nagram_channel/3286",
        )
        self.assertEqual(
            review_watch.channel_post_url("-1001500637449", 42),
            "https://t.me/c/1500637449/42",
        )
        self.assertIsNone(review_watch.channel_post_url("@nagram_channel", None))

    def test_build_live_announcement_payload_with_and_without_reply(self):
        event = {"kind": "approved_live", "version": "13.5", "build": "283673"}
        with_reply = review_watch.build_live_announcement_payload(
            "@nagram_channel", event, "6781000861", reply_message_id=3286
        )
        self.assertEqual(
            with_reply["reply_parameters"],
            {"message_id": 3286, "allow_sending_without_reply": True},
        )
        self.assertIn("13.5 (283673)", with_reply["text"])
        self.assertEqual(
            with_reply["reply_markup"]["inline_keyboard"][0][1],
            {"text": "更新日志", "url": "https://t.me/nagram_channel/3286"},
        )
        self.assertEqual(
            with_reply["reply_markup"]["inline_keyboard"][1][0]["text"],
            "问题反馈",
        )

        without_reply = review_watch.build_live_announcement_payload(
            "@nagram_channel", event, "6781000861", reply_message_id=None
        )
        self.assertNotIn("reply_parameters", without_reply)
        self.assertEqual(len(without_reply["reply_markup"]["inline_keyboard"]), 1)
        self.assertEqual(len(without_reply["reply_markup"]["inline_keyboard"][0]), 2)

    def test_build_edit_live_payload(self):
        event = {"kind": "approved_live", "version": "13.5", "build": "283673"}
        payload = review_watch.build_edit_live_payload(
            "@nagram_assets", 258, event, "6781000861", link_message_id=246
        )
        self.assertEqual(payload["chat_id"], "@nagram_assets")
        self.assertEqual(payload["message_id"], 258)
        self.assertNotIn("reply_parameters", payload)
        self.assertIn("13.5 (283673)", payload["text"])
        self.assertEqual(
            payload["reply_markup"]["inline_keyboard"][0][1],
            {"text": "更新日志", "url": "https://t.me/nagram_assets/246"},
        )

    def test_edit_or_replace_live_posts_in_place(self):
        calls = []

        def fake_api(_token, method, payload):
            calls.append((method, payload))
            return 200, {"ok": True, "result": {"message_id": payload["message_id"]}}

        spec = {
            "version": "13.5",
            "build": "283673",
            "targets": {"@nagram_assets": {"message_id": 258, "reply_to": 246}},
        }
        review_watch.edit_or_replace_live_posts("tok", "6781000861", spec, api_call=fake_api)
        self.assertEqual([c[0] for c in calls], ["editMessageText"])
        self.assertEqual(calls[0][1]["message_id"], 258)

    def test_edit_or_replace_live_posts_fallback_on_400(self):
        calls = []

        def fake_api(_token, method, payload):
            calls.append((method, payload))
            if method == "editMessageText":
                return 400, {"ok": False, "description": "Bad Request: there is no text in the message to edit"}
            if method == "sendMessage":
                return 200, {"ok": True, "result": {"message_id": 999}}
            return 200, {"ok": True, "result": True}

        spec = {
            "version": "13.5",
            "build": "283673",
            "targets": {"@nagram_channel": {"message_id": 3288, "reply_to": 3286}},
        }
        review_watch.edit_or_replace_live_posts("tok", "6781000861", spec, api_call=fake_api)
        self.assertEqual([c[0] for c in calls], ["editMessageText", "sendMessage", "deleteMessage"])
        self.assertTrue(calls[1][1]["disable_notification"])
        self.assertEqual(calls[1][1]["reply_parameters"]["message_id"], 3286)
        self.assertEqual(calls[2][1], {"chat_id": "@nagram_channel", "message_id": 3288})


if __name__ == "__main__":
    unittest.main()
