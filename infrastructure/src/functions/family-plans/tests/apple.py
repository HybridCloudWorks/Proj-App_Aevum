"""A stand-in for Apple: a certificate chain shaped like theirs, and signing."""

import base64
import datetime
import json

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import Encoding
from cryptography.x509.oid import NameOID

INTERMEDIATE_MARK = "1.2.840.113635.100.6.2.1"
LEAF_MARK = "1.2.840.113635.100.6.11.1"


class Apple:
    def __init__(self):
        root_key, root = self._certificate("Root")
        middle_key, middle = self._certificate(
            "Intermediate", root, root_key, INTERMEDIATE_MARK
        )
        self._key, leaf = self._certificate("Leaf", middle, middle_key, LEAF_MARK)
        self.root = root.public_bytes(Encoding.DER)
        self._chain = [
            base64.b64encode(each.public_bytes(Encoding.DER)).decode()
            for each in (leaf, middle, root)
        ]

    @staticmethod
    def _certificate(name, issuer=None, issuer_key=None, mark=None):
        key = ec.generate_private_key(ec.SECP256R1())
        subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)])
        is_authority = mark != LEAF_MARK
        now = datetime.datetime.now(datetime.timezone.utc)
        signer = issuer_key or key
        builder = (
            x509.CertificateBuilder()
            .subject_name(subject)
            .issuer_name(issuer.subject if issuer else subject)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - datetime.timedelta(days=1000))
            .not_valid_after(now + datetime.timedelta(days=1000))
            .add_extension(x509.BasicConstraints(is_authority, None), critical=True)
            .add_extension(
                x509.KeyUsage(
                    digital_signature=not is_authority,
                    key_cert_sign=is_authority,
                    crl_sign=is_authority,
                    content_commitment=False,
                    key_encipherment=False,
                    data_encipherment=False,
                    key_agreement=False,
                    encipher_only=False,
                    decipher_only=False,
                ),
                critical=True,
            )
            .add_extension(
                x509.SubjectKeyIdentifier.from_public_key(key.public_key()),
                critical=False,
            )
            .add_extension(
                x509.AuthorityKeyIdentifier.from_issuer_public_key(signer.public_key()),
                critical=False,
            )
        )
        if mark:
            builder = builder.add_extension(
                x509.UnrecognizedExtension(x509.ObjectIdentifier(mark), b"\x05\x00"),
                critical=False,
            )
        return key, builder.sign(signer, hashes.SHA256())

    def sign(self, payload):
        return jwt.encode(
            json.loads(json.dumps(payload)),
            self._key,
            algorithm="ES256",
            headers={"x5c": self._chain},
        )
