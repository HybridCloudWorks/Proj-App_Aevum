"""Runs against the Firestore emulator:

firebase emulators:exec --only firestore --project demo-aevum \
    "python -m unittest discover -s tests -v"
"""

import hashlib
import os
import sys
import time
import unittest
import uuid
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]

if not os.environ.get("FIRESTORE_EMULATOR_HOST"):
    raise SystemExit("These tests need the Firestore emulator.")

import main as plans  # noqa: E402
from apple import Apple  # noqa: E402
from appstoreserverlibrary.models.Environment import Environment  # noqa: E402
from appstoreserverlibrary.signed_data_verifier import (  # noqa: E402
    SignedDataVerifier,
    VerificationException,
    VerificationStatus,
)
from flask import Flask  # noqa: E402
from google.cloud import firestore  # noqa: E402

DAY = 24 * 60 * 60 * 1000
NOW = int(time.time() * 1000)
BUNDLE = "app.aevum.aevumNative"
YEARLY = "app.aevum.family.yearly"
APP_ID = 6700000001

apple = Apple()
stranger = Apple()


def date(milliseconds):
    return datetime.fromtimestamp(milliseconds / 1000, tz=timezone.utc)


def verifier(environment, app_id=None):
    # Certificates made for a test have no server to ask whether they are revoked.
    return SignedDataVerifier([apple.root], False, environment, BUNDLE, app_id)


class FamilyPlansTest(unittest.TestCase):
    def setUp(self):
        self.store = firestore.Client(project="demo-aevum")
        plans.firestore_client = self.store
        plans.verifiers = [
            verifier(Environment.PRODUCTION, APP_ID),
            verifier(Environment.SANDBOX),
        ]
        for name in (
            plans.CLAIMS, plans.SUBSCRIPTIONS, plans.ENTITLEMENTS, plans.FAMILIES
        ):
            for document in self.store.collection(name).list_documents():
                document.delete()
        self.family("marsh", "elena", "theo")
        self.family("okoye", "sam")

    # ---- Building blocks --------------------------------------------------

    def family(self, family_id, *members):
        self.store.collection(plans.FAMILIES).document(family_id).set(
            {"name": family_id, "ownerId": members[0], "collaboratorIds": list(members)}
        )

    def period(self, family_id="marsh", subscription="1000", number=1, **changes):
        """The nth paid year of a subscription. The first one started a month ago."""
        start = NOW - 30 * DAY + (number - 1) * 365 * DAY
        fields = {
            "bundleId": BUNDLE,
            "environment": "Production",
            "type": "Auto-Renewable Subscription",
            "inAppOwnershipType": "PURCHASED",
            "productId": YEARLY,
            "originalTransactionId": subscription,
            "transactionId": f"{subscription}-{number}",
            "purchaseDate": start,
            "expiresDate": start + 365 * DAY,
            "signedDate": max(start, NOW - 30 * DAY),
            "appAccountToken": str(plans.family_token(family_id)),
        }
        fields.update(changes)
        return {key: value for key, value in fields.items() if value is not None}

    def claim(self, family_id, payer_id, signed):
        reference = self.store.collection(plans.CLAIMS).document()
        reference.set(
            {
                "familyId": family_id,
                "payerId": payer_id,
                "signedTransaction": signed,
                "status": "pending",
            }
        )
        plans.record_purchase({"document": f"{plans.CLAIMS}/{reference.id}"})
        return reference.get().to_dict()

    def assertClaimed(self, *arguments):
        self.assertEqual(self.claim(*arguments)["status"], "recorded")

    def assertRefused(self, reason, *arguments):
        answer = self.claim(*arguments)
        self.assertEqual((answer["status"], answer.get("reason")), ("refused", reason))

    def notify(self, kind, period, renewal=None, signer=apple, **changes):
        data = {
            "bundleId": BUNDLE,
            "appAppleId": APP_ID,
            "environment": period["environment"],
            "signedTransactionInfo": signer.sign(period),
        }
        if renewal is not None:
            data["signedRenewalInfo"] = signer.sign(
                {"environment": period["environment"], "autoRenewStatus": 1, **renewal}
            )
        payload = {
            "notificationType": kind,
            "notificationUUID": str(uuid.uuid4()),
            "version": "2.0",
            "signedDate": NOW,
            "data": {**data, **changes},
        }
        return self.post({"signedPayload": signer.sign(payload)})

    def post(self, body, method="POST"):
        with Flask("test").test_request_context(method=method, json=body) as context:
            return plans.app_store_notification(context.request)[1]

    def plan(self, family_id="marsh"):
        document = self.store.collection(plans.ENTITLEMENTS).document(family_id)
        return document.get().to_dict()

    def assertPlan(self, family_id="marsh", **expected):
        plan = self.plan(family_id)
        self.assertIsNotNone(plan, "There is no plan")
        self.assertEqual({key: plan[key] for key in expected}, expected)

    def subscription(self, subscription="1000"):
        document = self.store.collection(plans.SUBSCRIPTIONS).document(subscription)
        return document.get().to_dict()

    # ---- Claims from the app ----------------------------------------------

    def test_a_purchase_pays_for_the_whole_family(self):
        bought = self.period()
        answer = self.claim("marsh", "theo", apple.sign(bought))
        self.assertEqual(answer["status"], "recorded")
        self.assertNotIn("signedTransaction", answer)
        self.assertPlan(
            plan="family",
            payerId="theo",
            productId=YEARLY,
            renews=True,
            expiresAt=date(bought["expiresDate"]),
        )

    def test_the_same_claim_twice_changes_nothing(self):
        signed = apple.sign(self.period())
        self.assertClaimed("marsh", "elena", signed)
        before = self.plan()
        self.assertClaimed("marsh", "elena", signed)
        after = self.plan()
        before.pop("updatedAt"), after.pop("updatedAt")
        self.assertEqual(before, after)

    def test_an_answered_claim_is_left_alone(self):
        reference = self.store.collection(plans.CLAIMS).document("old")
        reference.set({"status": "recorded", "familyId": "marsh", "payerId": "elena"})
        plans.record_purchase({"document": "purchase_claims/old"})
        plans.record_purchase({"document": "purchase_claims/missing"})
        plans.record_purchase({"document": "families/marsh"})
        self.assertIsNone(self.plan())

    def test_only_apple_can_say_that_somebody_paid(self):
        period = self.period()
        self.assertRefused("not_verified", "marsh", "elena", stranger.sign(period))
        self.assertRefused("not_verified", "marsh", "elena", "not.a.token")
        head, body, signature = apple.sign(period).split(".")
        other = apple.sign({**period, "expiresDate": NOW + 9999 * DAY}).split(".")[1]
        self.assertRefused("not_verified", "marsh", "elena", ".".join([head, other, signature]))
        # Xcode's local test store signs nothing, and says so itself.
        for environment in ("Xcode", "LocalTesting"):
            signed = apple.sign({**period, "environment": environment})
            self.assertRefused("not_verified", "marsh", "elena", signed)
        self.assertIsNone(self.plan())

    def test_another_app_or_product_is_not_a_plan(self):
        self.assertRefused(
            "not_verified", "marsh", "elena", apple.sign(self.period(bundleId="com.other"))
        )
        for change in (
            {"productId": "app.aevum.something"},
            {"type": "Consumable"},
            {"inAppOwnershipType": "FAMILY_SHARED"},
            {"expiresDate": None},
        ):
            signed = apple.sign(self.period(**change))
            self.assertRefused("not_a_plan", "marsh", "elena", signed)
        self.assertIsNone(self.plan())

    def test_only_a_member_can_pay_for_a_family(self):
        signed = apple.sign(self.period())
        self.assertRefused("not_in_family", "marsh", "sam", signed)
        self.assertRefused("not_in_family", "nowhere", "sam", signed)

    def test_a_purchase_meant_for_one_family_does_not_pay_for_another(self):
        signed = apple.sign(self.period("marsh"))
        self.assertRefused("other_family", "okoye", "sam", signed)
        self.assertClaimed("marsh", "elena", signed)
        self.assertRefused("other_family", "okoye", "sam", signed)
        self.assertIsNone(self.plan("okoye"))
        self.assertPlan(payerId="elena")

    def test_a_purchase_made_on_the_store_page_goes_to_the_first_claim(self):
        signed = apple.sign(self.period(appAccountToken=None))
        self.assertClaimed("marsh", "elena", signed)
        self.assertRefused("other_family", "okoye", "sam", signed)

    def test_the_payer_can_move_a_plan(self):
        signed = apple.sign(self.period())
        self.assertClaimed("marsh", "theo", signed)
        self.family("theos-own", "theo")
        self.assertClaimed("theos-own", "theo", signed)
        self.assertPlan("theos-own", payerId="theo")
        self.assertIsNone(self.plan("marsh"))

    def test_moving_a_plan_leaves_the_family_what_somebody_else_pays(self):
        self.assertClaimed("marsh", "theo", apple.sign(self.period()))
        self.assertClaimed("marsh", "elena", apple.sign(self.period(subscription="2000")))
        self.family("theos-own", "theo")
        self.assertClaimed("theos-own", "theo", apple.sign(self.period()))
        self.assertPlan("marsh", payerId="elena")

    def test_a_plan_is_free_again_once_its_archive_is_deleted(self):
        signed = apple.sign(self.period())
        self.assertClaimed("marsh", "elena", signed)
        self.store.collection(plans.FAMILIES).document("marsh").delete()
        self.family("new", "elena-again")
        self.assertClaimed("new", "elena-again", signed)
        self.assertPlan("new", payerId="elena-again")

    def test_subscribing_again_for_another_family_moves_the_plan(self):
        self.assertClaimed("marsh", "elena", apple.sign(self.period()))
        # Apple keeps the subscription's number when somebody subscribes again.
        again = self.period("okoye", number=2)
        self.assertClaimed("okoye", "sam", apple.sign(again))
        self.assertPlan("okoye", payerId="sam")

    def test_a_payer_who_left_gives_way_to_whoever_claims_next(self):
        signed = apple.sign(self.period())
        self.assertClaimed("marsh", "theo", signed)
        self.assertClaimed("marsh", "elena", signed)
        self.assertPlan(payerId="theo")
        self.family("marsh", "elena")
        self.assertClaimed("marsh", "elena", signed)
        self.assertPlan(payerId="elena")

    def test_the_longest_of_two_plans_counts(self):
        self.assertClaimed("marsh", "elena", apple.sign(self.period(number=2)))
        self.assertClaimed("marsh", "theo", apple.sign(self.period(subscription="2000")))
        self.assertPlan(payerId="elena")

    def test_a_refund_reported_by_the_app_ends_the_plan(self):
        signed = apple.sign(self.period(revocationDate=NOW - DAY, revocationReason=0))
        self.assertClaimed("marsh", "elena", signed)
        self.assertPlan(expiresAt=date(NOW - DAY), renews=False)

    def test_an_unanswered_check_with_apple_is_tried_again(self):
        busy = Mock()
        busy.verify_and_decode_transaction.side_effect = VerificationException(
            VerificationStatus.RETRYABLE_VERIFICATION_FAILURE
        )
        busy.verify_and_decode_notification.side_effect = VerificationException(
            VerificationStatus.RETRYABLE_VERIFICATION_FAILURE
        )
        signed = apple.sign(self.period())
        with patch.object(plans, "verifiers", [busy]):
            with self.assertRaises(VerificationException):
                self.claim("marsh", "elena", signed)
            self.assertEqual(self.post({"signedPayload": signed}), 503)
        claims = list(self.store.collection(plans.CLAIMS).stream())
        self.assertEqual([claim.to_dict()["status"] for claim in claims], ["pending"])

    # ---- Notifications from Apple -----------------------------------------

    def test_a_renewal_extends_the_plan(self):
        self.assertClaimed("marsh", "elena", apple.sign(self.period()))
        renewed = self.period(number=2)
        self.assertEqual(self.notify("DID_RENEW", renewed, {}), 200)
        self.assertPlan(expiresAt=date(renewed["expiresDate"]), renews=True)

    def test_cancelling_keeps_what_is_paid(self):
        bought = self.period()
        self.assertClaimed("marsh", "elena", apple.sign(bought))
        later = {**bought, "signedDate": NOW}
        self.notify("DID_CHANGE_RENEWAL_STATUS", later, {"autoRenewStatus": 0})
        self.assertPlan(expiresAt=date(bought["expiresDate"]), renews=False)
        # The app then claims the same period again, which knows less.
        self.assertClaimed("marsh", "elena", apple.sign({**bought, "signedDate": NOW + 1}))
        self.assertPlan(expiresAt=date(bought["expiresDate"]), renews=False)

    def test_a_failed_payment_gets_the_grace_period_and_then_ends(self):
        ended = self.period(expiresDate=NOW - DAY)
        self.assertClaimed("marsh", "elena", apple.sign(ended))
        grace = {"gracePeriodExpiresDate": NOW + 15 * DAY}
        self.notify("DID_FAIL_TO_RENEW", {**ended, "signedDate": NOW}, grace)
        self.assertPlan(expiresAt=date(NOW + 15 * DAY))
        self.assertClaimed("marsh", "elena", apple.sign({**ended, "signedDate": NOW + 1}))
        self.assertPlan(expiresAt=date(NOW + 15 * DAY))
        self.notify("GRACE_PERIOD_EXPIRED", {**ended, "signedDate": NOW + 2}, {})
        self.assertPlan(expiresAt=date(NOW - DAY))

    def test_a_refund_ends_the_plan_and_can_be_taken_back(self):
        bought = self.period()
        self.assertClaimed("marsh", "elena", apple.sign(bought))
        refunded = {**bought, "signedDate": NOW, "revocationDate": NOW}
        self.notify("REFUND", refunded, {})
        self.assertPlan(expiresAt=date(NOW), renews=False)
        self.notify("REFUND_REVERSED", {**bought, "signedDate": NOW + 1}, {})
        self.assertPlan(expiresAt=date(bought["expiresDate"]), renews=True)

    def test_a_refund_of_an_earlier_year_leaves_this_one(self):
        current = self.period(number=2)
        self.assertClaimed("marsh", "elena", apple.sign(current))
        first = self.period(number=1, signedDate=NOW, revocationDate=NOW)
        self.notify("REFUND", first, {})
        self.assertPlan(expiresAt=date(current["expiresDate"]), renews=True)

    def test_late_and_repeated_notifications_do_no_harm(self):
        self.assertClaimed("marsh", "elena", apple.sign(self.period()))
        renewed = self.period(number=2)
        for _ in range(2):
            self.assertEqual(self.notify("DID_RENEW", renewed, {}), 200)
        self.assertEqual(self.notify("SUBSCRIBED", self.period(), {}), 200)
        self.assertPlan(expiresAt=date(renewed["expiresDate"]))

    def test_a_purchase_nobody_claimed_is_acknowledged_only(self):
        self.assertEqual(self.notify("SUBSCRIBED", self.period(), {}), 200)
        self.assertIsNone(self.plan())
        self.assertIsNone(self.subscription())

    def test_nothing_is_kept_about_a_deleted_archive_once_its_plan_ends(self):
        bought = self.period()
        self.assertClaimed("marsh", "elena", apple.sign(bought))
        self.store.collection(plans.ENTITLEMENTS).document("marsh").delete()
        self.store.collection(plans.FAMILIES).document("marsh").delete()
        self.notify("DID_RENEW", self.period(number=2), {})
        self.assertIsNone(self.plan())
        self.assertIsNotNone(self.subscription())
        ended = self.period(number=3, expiresDate=NOW - 1)
        self.notify("EXPIRED", ended, {"autoRenewStatus": 0})
        self.assertIsNone(self.plan())
        self.assertIsNone(self.subscription())

    def test_notifications_from_anybody_else_are_turned_away(self):
        self.assertClaimed("marsh", "elena", apple.sign(self.period()))
        before = self.plan()
        longer = self.period(number=5)
        self.assertEqual(self.notify("DID_RENEW", longer, {}, signer=stranger), 401)
        self.assertEqual(self.notify("DID_RENEW", longer, {}, bundleId="com.other"), 401)
        self.assertEqual(self.notify("DID_RENEW", longer, {}, appAppleId=1), 401)
        # Apple's own envelope around something Apple did not sign.
        forged = stranger.sign(longer)
        self.assertEqual(
            self.notify("DID_RENEW", longer, {}, signedTransactionInfo=forged), 401
        )
        self.assertEqual(self.plan(), before)

    def test_requests_that_are_not_notifications(self):
        self.assertEqual(self.post({"signedPayload": 1}), 400)
        self.assertEqual(self.post(["signedPayload"]), 400)
        self.assertEqual(self.post({}, method="GET"), 405)
        self.assertEqual(self.post({"signedPayload": "a" * 300_000}), 413)

    def test_apples_test_message_and_other_products_are_acknowledged(self):
        test = {
            "notificationType": "TEST",
            "notificationUUID": str(uuid.uuid4()),
            "version": "2.0",
            "signedDate": NOW,
            "data": {"bundleId": BUNDLE, "appAppleId": APP_ID, "environment": "Production"},
        }
        self.assertEqual(self.post({"signedPayload": apple.sign(test)}), 200)
        self.assertEqual(self.notify("DID_RENEW", self.period(productId="app.other")), 200)

    # ---- Real and test purchases ------------------------------------------

    def test_test_purchases_count_next_to_real_ones(self):
        signed = apple.sign(self.period(environment="Sandbox"))
        self.assertClaimed("marsh", "elena", signed)
        self.assertEqual(self.subscription()["environment"], "Sandbox")

    def test_real_purchases_wait_for_the_store_page(self):
        with patch.object(plans, "verifiers", [verifier(Environment.SANDBOX)]):
            self.assertRefused("not_verified", "marsh", "elena", apple.sign(self.period()))
            signed = apple.sign(self.period(environment="Sandbox"))
            self.assertClaimed("marsh", "elena", signed)

    def test_the_deployed_configuration_trusts_apple_and_asks_about_revocation(self):
        for app_id, expected in (
            ("", [Environment.SANDBOX]),
            (str(APP_ID), [Environment.PRODUCTION, Environment.SANDBOX]),
        ):
            with (
                patch.object(plans, "verifiers", None),
                patch.object(plans, "APP_APPLE_ID", app_id),
            ):
                built = plans.get_verifiers()
                self.assertEqual([each._environment for each in built], expected)
                for each in built:
                    self.assertTrue(each._enable_online_checks)
                    with self.assertRaises(VerificationException):
                        each.verify_and_decode_transaction(apple.sign(self.period()))

    def test_the_root_certificate_is_apples(self):
        self.assertEqual(
            hashlib.sha256(plans.ROOT_CERTIFICATE.read_bytes()).hexdigest(),
            "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179",
        )

    def test_the_app_and_the_server_derive_the_same_token(self):
        # The same pair is in FamilyPlanTests.swift.
        self.assertEqual(
            str(plans.family_token("aB3dEfGh1JkLmNoPqRsT")),
            "13376535-f4e8-54af-8948-df7406c266d8",
        )


if __name__ == "__main__":
    unittest.main()
