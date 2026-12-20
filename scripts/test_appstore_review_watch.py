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


def make_tf_build(
    bid="b1",
    version="13.6",
    build="283680",
    external_state="WAITING_FOR_BETA_REVIEW",
    beta_review_state="WAITING_FOR_REVIEW",
    uploaded_at="2026-12-20T09:00:00Z",
    submitted_at="",
):
    return {
        "id": bid,
        "version": version,
        "build": build,
        "processing_state": "VALID",
        "uploaded_at": uploaded_at,
        "external_state": external_state,
        "beta_review_state": beta_review_state,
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

    def test_tf_cold_start_seeds_silently_and_alerts_stuck(self):
        stuck_submitted = (self.now - timedelta(hours=50)).isoformat().replace("+00:00", "Z")
        builds = [
            make_tf_build(bid="old_live", version="13.5", build="283674", external_state="IN_BETA_TESTING", beta_review_state="APPROVED"),
            make_tf_build(bid="old_rej", version="13.4", build="283670", external_state="BETA_REJECTED", beta_review_state="REJECTED"),
            make_tf_build(
                bid="stuck1",
                version="13.6",
                build="283680",
                external_state="WAITING_FOR_BETA_REVIEW",
                beta_review_state="WAITING_FOR_REVIEW",
                submitted_at=stuck_submitted,
            ),
        ]
        prev_state = {"versions": {"v1": {"version": "13.5"}}, "last_checked_at": self.now.isoformat()}
        events, next_builds = review_watch.evaluate_testflight_builds(builds, prev_state, self.now, stuck_hours=48)
        self.assertEqual([e["kind"] for e in events], ["tf_stuck"])
        self.assertEqual(events[0]["build"], "283680")
        self.assertTrue(next_builds["old_live"]["notified_live"])
        self.assertTrue(next_builds["old_rej"]["notified_rejection_key"])
        self.assertTrue(next_builds["stuck1"]["notified_stuck_key"])

        state = dict(prev_state, testflight_builds=next_builds)
        events2, _ = review_watch.evaluate_testflight_builds(builds, state, self.now + timedelta(hours=1), stuck_hours=48)
        self.assertEqual(events2, [])

    def test_tf_quick_auto_approved_build_does_not_notify(self):
        seed_state = {
            "last_checked_at": self.now.isoformat(),
            "testflight_builds": {
                "old": {"version": "13.5", "build": "283674", "external_state": "IN_BETA_TESTING", "notified_live": True}
            },
        }
        uploaded = (self.now + timedelta(minutes=5)).isoformat().replace("+00:00", "Z")
        builds = [
            make_tf_build(bid="quick", version="13.5", build="283675", external_state="IN_BETA_TESTING", beta_review_state="APPROVED", uploaded_at=uploaded)
        ]
        events, next_builds = review_watch.evaluate_testflight_builds(
            builds, seed_state, self.now + timedelta(minutes=30), min_review_minutes=30
        )
        self.assertEqual(events, [])
        self.assertTrue(next_builds["quick"]["notified_live"])

    def test_tf_brief_transient_review_under_threshold_does_not_notify(self):
        seed_state = {
            "last_checked_at": self.now.isoformat(),
            "testflight_builds": {
                "old": {"version": "13.5", "build": "283674", "external_state": "IN_BETA_TESTING", "notified_live": True}
            },
        }
        t1 = self.now + timedelta(minutes=30)
        submitted = (t1 - timedelta(minutes=2)).isoformat().replace("+00:00", "Z")
        in_review = [
            make_tf_build(bid="b2", version="13.5", build="283675", external_state="WAITING_FOR_BETA_REVIEW", submitted_at=submitted)
        ]
        events1, next_builds1 = review_watch.evaluate_testflight_builds(in_review, seed_state, t1, min_review_minutes=30)
        self.assertEqual(events1, [])

        state1 = {"last_checked_at": t1.isoformat(), "testflight_builds": next_builds1}
        live = [
            make_tf_build(bid="b2", version="13.5", build="283675", external_state="READY_FOR_BETA_TESTING", beta_review_state="APPROVED", submitted_at=submitted)
        ]
        events2, next_builds2 = review_watch.evaluate_testflight_builds(
            live, state1, t1 + timedelta(minutes=30), min_review_minutes=30
        )
        self.assertEqual(events2, [])
        self.assertTrue(next_builds2["b2"]["notified_live"])

    def test_tf_reviewed_build_over_threshold_emits_live_once(self):
        seed_state = {
            "last_checked_at": self.now.isoformat(),
            "testflight_builds": {
                "old": {"version": "13.5", "build": "283674", "external_state": "IN_BETA_TESTING", "notified_live": True}
            },
        }
        t1 = self.now + timedelta(minutes=30)
        submitted = (t1 - timedelta(minutes=45)).isoformat().replace("+00:00", "Z")
        in_review = [
            make_tf_build(bid="b_new", version="13.6", build="283680", external_state="IN_BETA_REVIEW", submitted_at=submitted)
        ]
        events1, nb1 = review_watch.evaluate_testflight_builds(in_review, seed_state, t1, min_review_minutes=30)
        self.assertEqual(events1, [])

        t2 = t1 + timedelta(minutes=30)
        pending_dist = [
            make_tf_build(bid="b_new", version="13.6", build="283680", external_state="BETA_APPROVED", beta_review_state="APPROVED", submitted_at=submitted)
        ]
        events2, nb2 = review_watch.evaluate_testflight_builds(
            pending_dist, {"last_checked_at": t1.isoformat(), "testflight_builds": nb1}, t2, min_review_minutes=30
        )
        self.assertEqual(events2, [])
        self.assertFalse(nb2["b_new"]["notified_live"])

        t3 = t2 + timedelta(minutes=30)
        live = [
            make_tf_build(bid="b_new", version="13.6", build="283680", external_state="IN_BETA_TESTING", beta_review_state="APPROVED", submitted_at=submitted)
        ]
        events3, nb3 = review_watch.evaluate_testflight_builds(
            live, {"last_checked_at": t2.isoformat(), "testflight_builds": nb2}, t3, min_review_minutes=30
        )
        self.assertEqual([e["kind"] for e in events3], ["tf_approved_live"])
        self.assertGreaterEqual(events3[0]["observed_review_minutes"], 30)
        self.assertTrue(nb3["b_new"]["notified_live"])

        events4, _ = review_watch.evaluate_testflight_builds(
            live, {"last_checked_at": t3.isoformat(), "testflight_builds": nb3}, t3 + timedelta(minutes=30), min_review_minutes=30
        )
        self.assertEqual(events4, [])

    def test_tf_reviewed_build_without_submitted_at_uses_two_polls(self):
        seed_state = {
            "last_checked_at": self.now.isoformat(),
            "testflight_builds": {
                "old": {"version": "13.5", "build": "283674", "external_state": "IN_BETA_TESTING", "notified_live": True}
            },
        }
        in_review = [
            make_tf_build(bid="b_ns", version="13.6", build="283681", external_state="WAITING_FOR_BETA_REVIEW", submitted_at="")
        ]
        t1 = self.now + timedelta(minutes=30)
        events1, nb1 = review_watch.evaluate_testflight_builds(in_review, seed_state, t1, min_review_minutes=30)
        self.assertEqual(events1, [])

        t2 = t1 + timedelta(minutes=30)
        events2, nb2 = review_watch.evaluate_testflight_builds(
            in_review, {"last_checked_at": t1.isoformat(), "testflight_builds": nb1}, t2, min_review_minutes=30
        )
        self.assertEqual(events2, [])

        t3 = t2 + timedelta(minutes=30)
        live = [
            make_tf_build(bid="b_ns", version="13.6", build="283681", external_state="READY_FOR_BETA_TESTING", beta_review_state="APPROVED", submitted_at="")
        ]
        events3, _ = review_watch.evaluate_testflight_builds(
            live, {"last_checked_at": t2.isoformat(), "testflight_builds": nb2}, t3, min_review_minutes=30
        )
        self.assertEqual([e["kind"] for e in events3], ["tf_approved_live"])

    def test_tf_rejected_and_stuck_emit_once_and_route_to_private_alerts(self):
        t0 = self.now
        submitted = (t0 - timedelta(hours=1)).isoformat().replace("+00:00", "Z")
        _, nb0 = review_watch.evaluate_testflight_builds(
            [make_tf_build(bid="b_r1", version="13.6", build="283682", external_state="IN_BETA_REVIEW", submitted_at=submitted)],
            {"last_checked_at": (t0 - timedelta(hours=2)).isoformat(), "testflight_builds": {"seed": {"notified_live": True}}},
            t0,
            stuck_hours=48,
        )
        state0 = {"last_checked_at": t0.isoformat(), "testflight_builds": nb0}

        for ext_state, beta_state in [
            ("BETA_REJECTED", "REJECTED"),
            ("IN_BETA_REVIEW", "REJECTED"),
        ]:
            rej_build = [make_tf_build(bid="b_r1", version="13.6", build="283682", external_state=ext_state, beta_review_state=beta_state, submitted_at=submitted)]
            ev, nb_next = review_watch.evaluate_testflight_builds(rej_build, state0, t0 + timedelta(hours=1), stuck_hours=48)
            self.assertEqual([e["kind"] for e in ev], ["tf_rejected"])
            dup, _ = review_watch.evaluate_testflight_builds(
                rej_build, {"last_checked_at": (t0 + timedelta(hours=1)).isoformat(), "testflight_builds": nb_next}, t0 + timedelta(hours=2), stuck_hours=48
            )
            self.assertEqual(dup, [])

        stuck_build = [make_tf_build(bid="b_r1", version="13.6", build="283682", external_state="WAITING_FOR_BETA_REVIEW", submitted_at=submitted)]
        ev_stuck, nb_stuck = review_watch.evaluate_testflight_builds(stuck_build, state0, t0 + timedelta(hours=48), stuck_hours=48)
        self.assertEqual([e["kind"] for e in ev_stuck], ["tf_stuck"])
        ev_stuck_dup, _ = review_watch.evaluate_testflight_builds(
            stuck_build, {"last_checked_at": (t0 + timedelta(hours=48)).isoformat(), "testflight_builds": nb_stuck}, t0 + timedelta(hours=50), stuck_hours=48
        )
        self.assertEqual(ev_stuck_dup, [])

        routed = review_watch.private_alert_events([
            {"kind": "approved_live"},
            {"kind": "tf_approved_live"},
            {"kind": "tf_rejected"},
            {"kind": "tf_stuck"},
            {"kind": "rejected"},
        ])
        self.assertEqual([e["kind"] for e in routed], ["tf_rejected", "tf_stuck", "rejected"])

    def test_parse_testflight_channel_log(self):
        log = "\n".join([
            "2026-12-19T18:15:12.0956232Z   VERSION: 13.5",
            "2026-12-19T18:15:12.0956457Z   BUILD: 283674",
            "2026-12-19T18:15:27.2411165Z rich message 247 in @nagram_assets",
        ])
        version, build, posts = review_watch.parse_testflight_channel_log(log)
        self.assertEqual(version, "13.5")
        self.assertEqual(build, "283674")
        self.assertEqual(posts, {"@nagram_assets": 247})

    def test_build_tf_live_announcement_payload(self):
        event = {"kind": "tf_approved_live", "version": "13.6", "build": "283680"}
        full = review_watch.build_tf_live_announcement_payload(
            "@nagram_assets", event, testflight_url="https://testflight.apple.com/join/abc", reply_message_id=247
        )
        self.assertEqual(full["reply_parameters"], {"message_id": 247, "allow_sending_without_reply": True})
        self.assertIn("13.6 (283680)", full["text"])
        self.assertIn("#ios #testflight", full["text"])
        self.assertEqual(
            full["reply_markup"]["inline_keyboard"],
            [
                [
                    {"text": "TestFlight", "url": "https://testflight.apple.com/join/abc"},
                    {"text": "更新日志", "url": "https://t.me/nagram_assets/247"},
                ],
                [{"text": "问题反馈", "url": "https://t.me/OrIssuesBot"}],
            ],
        )

        minimal = review_watch.build_tf_live_announcement_payload(
            "@nagram_assets", event, testflight_url="", reply_message_id=None
        )
        self.assertNotIn("reply_parameters", minimal)
        self.assertEqual(
            minimal["reply_markup"]["inline_keyboard"],
            [[{"text": "问题反馈", "url": "https://t.me/OrIssuesBot"}]],
        )

        single_btn = review_watch.build_tf_live_announcement_payload(
            "@nagram_assets", event, testflight_url="https://testflight.apple.com/join/abc", reply_message_id=None
        )
        self.assertEqual(
            single_btn["reply_markup"]["inline_keyboard"],
            [[
                {"text": "TestFlight", "url": "https://testflight.apple.com/join/abc"},
                {"text": "问题反馈", "url": "https://t.me/OrIssuesBot"},
            ]],
        )

    def test_format_alert_html_for_testflight_events(self):
        rej_html = review_watch.format_alert_html(
            {
                "kind": "tf_rejected",
                "version": "13.6",
                "build": "283680",
                "external_state": "BETA_REJECTED",
                "beta_review_state": "REJECTED",
                "submitted_at": "2026-12-20T00:00:00Z",
                "elapsed_hours": 12.5,
            },
            "6781000861",
            72,
            tf_stuck_hours=48,
        )
        self.assertIn("TestFlight Beta 审核被拒", rej_html)
        self.assertIn("13.6 (283680)", rej_html)
        self.assertIn("BETA_REJECTED", rej_html)
        self.assertIn("REJECTED", rej_html)

        stuck_html = review_watch.format_alert_html(
            {
                "kind": "tf_stuck",
                "version": "13.6",
                "build": "283680",
                "external_state": "WAITING_FOR_BETA_REVIEW",
                "beta_review_state": "WAITING_FOR_REVIEW",
                "submitted_at": "2026-12-18T00:00:00Z",
                "elapsed_hours": 50.0,
            },
            "6781000861",
            72,
            tf_stuck_hours=48,
        )
        self.assertIn("TestFlight Beta 审核已超过 48 小时", stuck_html)
        self.assertIn("WAITING_FOR_BETA_REVIEW", stuck_html)
        self.assertIn("2天2小时", stuck_html)


if __name__ == "__main__":
    unittest.main()
