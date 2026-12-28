"""Record which family a subscription pays for, from what Apple has signed.

Two ways in, one way of deciding:

- record_purchase runs when the app adds a purchase claim to Firestore.
- app_store_notification is called by Apple when a subscription renews, ends,
  is refunded or changes.

Neither believes anything that Apple did not sign. What a family has paid for is
worked out from the subscriptions recorded for it, never edited in place, so it
does not matter in which order or how often the two are called.
"""

import hashlib
import os
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

import functions_framework
from appstoreserverlibrary.models.AutoRenewStatus import AutoRenewStatus
from appstoreserverlibrary.models.Environment import Environment
from appstoreserverlibrary.models.InAppOwnershipType import InAppOwnershipType
from appstoreserverlibrary.models.Type import Type
from appstoreserverlibrary.signed_data_verifier import (
    SignedDataVerifier,
    VerificationException,
    VerificationStatus,
)
from google.cloud import firestore

BUNDLE_ID = os.environ.get("BUNDLE_ID", "app.aevum.aevumNative")
PRODUCT_IDS = frozenset(
    os.environ.get(
        "PRODUCT_IDS", "app.aevum.family.yearly,app.aevum.family.monthly"
    ).split(",")
)
# The app's number in App Store Connect. Real purchases are refused without it,
# so until the app has a store page only test purchases count.
APP_APPLE_ID = os.environ.get("APP_APPLE_ID", "")
ROOT_CERTIFICATE = Path(__file__).resolve().parent / "AppleRootCA-G3.cer"

CLAIMS = "purchase_claims"
SUBSCRIPTIONS = "app_store_subscriptions"
ENTITLEMENTS = "family_entitlements"
FAMILIES = "families"

MAXIMUM_BODY = 256 * 1024

firestore_client = None
verifiers = None


class Refused(Exception):
    """The purchase can't be used for this family. The reason goes to the app."""

    def __init__(self, reason):
        super().__init__(reason)
        self.reason = reason


def get_firestore_client():
    global firestore_client
    if firestore_client is None:
        firestore_client = firestore.Client()
    return firestore_client


def get_verifiers():
    """Apple signs real and test purchases alike, so each kind has its verifier.

    Test purchases stay allowed next to real ones: App Review and TestFlight
    make them against the released backend. Only people invited to either can.
    """
    global verifiers
    if verifiers is None:
        roots = [ROOT_CERTIFICATE.read_bytes()]
        built = []
        if APP_APPLE_ID:
            built.append(
                SignedDataVerifier(
                    roots, True, Environment.PRODUCTION, BUNDLE_ID, int(APP_APPLE_ID)
                )
            )
        built.append(SignedDataVerifier(roots, True, Environment.SANDBOX, BUNDLE_ID))
        verifiers = built
    return verifiers


def verify(method, signed):
    """Return what Apple signed, or raise VerificationException."""
    failure = VerificationException(VerificationStatus.VERIFICATION_FAILURE)
    for verifier in get_verifiers():
        try:
            return getattr(verifier, method)(signed)
        except VerificationException as error:
            if error.status == VerificationStatus.RETRYABLE_VERIFICATION_FAILURE:
                raise
            failure = error
            if error.status != VerificationStatus.INVALID_ENVIRONMENT:
                break
    raise failure


def family_token(family_id):
    """The UUID the app attaches to a purchase for this family.

    Apple only accepts a UUID there. FamilyPlan.swift derives the same one.
    """
    digest = hashlib.sha256(f"aevum-family:{family_id}".encode()).digest()
    return uuid.UUID(bytes=digest[:16], version=5)


def moment(milliseconds):
    return datetime.fromtimestamp(milliseconds / 1000, tz=timezone.utc)


@dataclass(frozen=True)
class Purchase:
    """One paid period of one subscription."""

    subscription_id: str
    transaction_id: str
    product_id: str
    token: uuid.UUID | None
    environment: str
    purchased_at: datetime
    expires_at: datetime
    signed_at: datetime
    revoked_at: datetime | None
    grace_until: datetime | None = None
    # None when only the period itself is known, as in a claim from the app.
    renews: bool | None = None

    @classmethod
    def read(cls, transaction, renewal=None):
        if (
            transaction.type != Type.AUTO_RENEWABLE_SUBSCRIPTION
            or transaction.productId not in PRODUCT_IDS
            # Apple's own Family Sharing would let one payment open the archives
            # of several people's families.
            or transaction.inAppOwnershipType != InAppOwnershipType.PURCHASED
            or not transaction.originalTransactionId
            or not transaction.transactionId
            or not transaction.purchaseDate
            or not transaction.expiresDate
            or not transaction.signedDate
        ):
            raise Refused("not_a_plan")
        grace = renewal.gracePeriodExpiresDate if renewal else None
        return cls(
            subscription_id=transaction.originalTransactionId,
            transaction_id=transaction.transactionId,
            product_id=transaction.productId,
            token=transaction.appAccountToken,
            environment=transaction.environment.value,
            purchased_at=moment(transaction.purchaseDate),
            expires_at=moment(transaction.expiresDate),
            signed_at=moment(transaction.signedDate),
            revoked_at=(
                moment(transaction.revocationDate)
                if transaction.revocationDate
                else None
            ),
            grace_until=moment(grace) if grace else None,
            renews=(
                renewal.autoRenewStatus == AutoRenewStatus.ON if renewal else None
            ),
        )

    def is_older_than(self, record):
        return (self.purchased_at, self.signed_at) < (
            record["purchasedAt"],
            record["signedAt"],
        )


def updated_record(record, purchase, family_id, payer_id):
    """The stored state of a subscription after learning about one period.

    Apple may report periods late or twice, and a refund can concern last year's.
    So a period older than the recorded one changes nothing about the dates.
    """
    owner = {"familyId": family_id, "payerId": payer_id}
    if record and purchase.is_older_than(record):
        return {**record, **owner}

    same_period = bool(record) and record["transactionId"] == purchase.transaction_id
    ends_at, renews = purchase.expires_at, purchase.renews
    if purchase.grace_until:
        ends_at = max(ends_at, purchase.grace_until)
    if renews is None:
        # The app knows the period but not Apple's extra days after a failed
        # payment, so it must not take them away.
        if same_period and not record["revoked"]:
            ends_at = max(ends_at, record["endsAt"])
            renews = record["renews"]
        else:
            renews = True
    if purchase.revoked_at:
        ends_at, renews = min(purchase.expires_at, purchase.revoked_at), False
    return {
        **owner,
        "productId": purchase.product_id,
        "environment": purchase.environment,
        "transactionId": purchase.transaction_id,
        "purchasedAt": purchase.purchased_at,
        "signedAt": purchase.signed_at,
        "endsAt": ends_at,
        "renews": renews,
        "revoked": purchase.revoked_at is not None,
    }


def entitlement(records):
    """What a family has: the subscription that lasts longest, or nothing."""
    if not records:
        return None
    best = max(records, key=lambda record: record["endsAt"])
    return {
        "plan": "family",
        "expiresAt": best["endsAt"],
        "renews": best["renews"],
        "payerId": best["payerId"],
        "productId": best["productId"],
    }


class Ledger:
    """Reads and writes for one Firestore transaction. Firestore wants every read
    before the first write, so families are loaded before anything is saved."""

    def __init__(self, transaction, client):
        self.transaction = transaction
        self.client = client

    def read(self, collection, document_id):
        reference = self.client.collection(collection).document(document_id)
        return reference.get(transaction=self.transaction).to_dict()

    def subscriptions_of(self, family_id):
        query = self.client.collection(SUBSCRIPTIONS).where(
            filter=firestore.FieldFilter("familyId", "==", family_id)
        )
        return {
            found.id: found.to_dict()
            for found in query.stream(transaction=self.transaction)
        }

    def save_subscription(self, subscription_id, record):
        reference = self.client.collection(SUBSCRIPTIONS).document(subscription_id)
        self.transaction.set(
            reference, {**record, "updatedAt": firestore.SERVER_TIMESTAMP}
        )

    def forget_subscription(self, subscription_id):
        self.transaction.delete(
            self.client.collection(SUBSCRIPTIONS).document(subscription_id)
        )

    def save_entitlement(self, family_id, records):
        reference = self.client.collection(ENTITLEMENTS).document(family_id)
        value = entitlement(list(records.values()))
        if value:
            self.transaction.set(
                reference, {**value, "updatedAt": firestore.SERVER_TIMESTAMP}
            )
        else:
            self.transaction.delete(reference)


@firestore.transactional
def apply_claim(transaction, client, purchase, family_id, user_id):
    """Let a purchase pay for a family, on the word of a member of that family."""
    ledger = Ledger(transaction, client)
    family = ledger.read(FAMILIES, family_id)
    if not family or user_id not in family.get("collaboratorIds", []):
        raise Refused("not_in_family")

    record = ledger.read(SUBSCRIPTIONS, purchase.subscription_id)
    meant_for_family = purchase.token == family_token(family_id)
    previous_id = record["familyId"] if record else None
    payer_id = user_id
    if previous_id == family_id:
        # The first payer stays named for as long as they are in the family.
        if record["payerId"] in family["collaboratorIds"]:
            payer_id = record["payerId"]
    elif previous_id:
        # One subscription pays for one family. The payer may move it, and it is
        # free again once the archive it paid for is deleted.
        if not (
            record["payerId"] == user_id
            or (meant_for_family and not purchase.is_older_than(record))
            or ledger.read(FAMILIES, previous_id) is None
        ):
            raise Refused("other_family")
    elif purchase.token and not meant_for_family:
        raise Refused("other_family")

    records = ledger.subscriptions_of(family_id)
    left_behind = (
        ledger.subscriptions_of(previous_id)
        if previous_id and previous_id != family_id
        else None
    )

    updated = updated_record(record, purchase, family_id, payer_id)
    records[purchase.subscription_id] = updated
    ledger.save_subscription(purchase.subscription_id, updated)
    ledger.save_entitlement(family_id, records)
    if left_behind is not None:
        left_behind.pop(purchase.subscription_id, None)
        ledger.save_entitlement(previous_id, left_behind)


@firestore.transactional
def apply_notification(transaction, client, purchase):
    """Update a subscription the app has claimed. Return False when it hasn't."""
    ledger = Ledger(transaction, client)
    record = ledger.read(SUBSCRIPTIONS, purchase.subscription_id)
    if not record:
        # Nobody knows yet which family it is for. The app claims every purchase
        # it finds, with everything needed, the next time it is opened.
        return False
    family_id = record["familyId"]
    family = ledger.read(FAMILIES, family_id)
    records = ledger.subscriptions_of(family_id)

    updated = updated_record(record, purchase, family_id, record["payerId"])
    if family:
        records[purchase.subscription_id] = updated
        ledger.save_subscription(purchase.subscription_id, updated)
        ledger.save_entitlement(family_id, records)
    elif updated["endsAt"] <= datetime.now(timezone.utc):
        # The archive is gone and so is the plan. Keep nothing about either.
        ledger.forget_subscription(purchase.subscription_id)
    else:
        # Still being paid for, so the payer can move it to another archive.
        ledger.save_subscription(purchase.subscription_id, updated)
    return True


@functions_framework.cloud_event
def record_purchase(cloud_event):
    """Handle google.cloud.firestore.document.v1.created for one claim."""
    path = cloud_event["document"].split("/")
    if len(path) != 2 or path[0] != CLAIMS:
        print("Ignoring a document that is not a purchase claim")
        return

    client = get_firestore_client()
    reference = client.collection(CLAIMS).document(path[1])
    claim = reference.get().to_dict()
    if not claim or claim.get("status") != "pending":
        print("Ignoring a claim that was already answered")
        return

    try:
        try:
            signed = verify(
                "verify_and_decode_transaction", claim["signedTransaction"]
            )
        except VerificationException as error:
            if error.status == VerificationStatus.RETRYABLE_VERIFICATION_FAILURE:
                raise
            print(f"Refused a purchase: {error.status.name}")
            raise Refused("not_verified") from error
        purchase = Purchase.read(signed)
        apply_claim(
            client.transaction(), client, purchase, claim["familyId"], claim["payerId"]
        )
        answer = {"status": "recorded"}
    except Refused as refusal:
        answer = {"status": "refused", "reason": refusal.reason}
    print(f"Answered a claim: {answer}")
    # The signed purchase has done its work, so don't keep it.
    answer["signedTransaction"] = firestore.DELETE_FIELD
    try:
        reference.update(answer)
    except Exception as error:  # The app may have removed the claim meanwhile.
        if reference.get().exists:
            raise error


@functions_framework.http
def app_store_notification(request):
    """Handle an App Store Server Notification, version 2.

    Anything but a 2xx answer makes Apple send it again later.
    """
    if request.method != "POST":
        return ("", 405)
    if (request.content_length or 0) > MAXIMUM_BODY:
        return ("", 413)
    body = request.get_json(silent=True)
    signed = body.get("signedPayload") if isinstance(body, dict) else None
    if not isinstance(signed, str):
        return ("", 400)

    try:
        notification = verify("verify_and_decode_notification", signed)
        kind = notification.rawNotificationType
        data = notification.data
        if not data or not data.signedTransactionInfo:
            print(f"Nothing to record in {kind}")
            return ("", 200)
        transaction = verify(
            "verify_and_decode_transaction", data.signedTransactionInfo
        )
        renewal = (
            verify("verify_and_decode_renewal_info", data.signedRenewalInfo)
            if data.signedRenewalInfo
            else None
        )
        purchase = Purchase.read(transaction, renewal)
    except VerificationException as error:
        print(f"Refused a notification: {error.status.name}")
        retry = error.status == VerificationStatus.RETRYABLE_VERIFICATION_FAILURE
        return ("", 503 if retry else 401)
    except Refused:
        print(f"Ignoring {kind} for something that is not a family plan")
        return ("", 200)

    client = get_firestore_client()
    known = apply_notification(client.transaction(), client, purchase)
    print(f"{'Recorded' if known else 'Not claimed yet:'} {kind}")
    return ("", 200)
