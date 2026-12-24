"""Every address needs a sign-in, unless it is on the short list below on purpose.

A new route that forgets its sign-in fails here before it can reach the server.
"""
from datetime import datetime, timedelta

import jwt
import pytest
from fastapi import HTTPException
from fastapi.routing import APIRoute, APIWebSocketRoute

from server import desk_access
from server.dependencies import JWT_SECRET_KEY, verify_access_token
from server.main import app, description_urls

# Open on purpose, each with its reason.
PUBLIC = {
    ("GET", "/"): "name of the service",
    ("GET", "/status"): "name of the service",
    ("GET", "/health"): "the deploy waits for it",
    ("GET", "/stream/health"): "the deploy waits for it",
    ("GET", "/api/chatbot/health"): "is the assistant up",
    ("POST", "/auth/send-otp"): "signing in",
    ("POST", "/auth/check-available"): "signing up",
    ("POST", "/auth/register"): "signing up",
    ("POST", "/auth/login"): "signing in",
    ("POST", "/auth/authority/login"): "signing in; asks for the desk password itself",
    ("GET", "/app/version"): "a signed-out phone must be able to update",
    ("GET", "/app/download/{token}"): "the update file; the link carries a random token",
    ("POST", "/app/logs"): "write only, small and rate limited; problems happen before sign-in too",
    ("GET", "/models/catalog"): "list of downloadable models",
    ("GET", "/v2/guide/pictures/{name}"): "free pictures of sights, for everybody",
    ("GET", "/mesh/authority"): "public key",
    ("GET", "/knowledge-base/list"): "city guides are public reading",
    ("GET", "/knowledge-base/get-kb/{city_name}"): "city guides are public reading",
    ("GET", "/knowledge-base/get-kb-json/{city_name}"): "city guides are public reading",
    ("GET", "/knowledge-base/check-vdb/{city_name}"): "city guides are public reading",
    ("GET", "/knowledge-base/list-vdbs"): "city guides are public reading",
    ("GET", "/knowledge-base/download-vdb/{city_name}"): "city guides are public reading",
    # A doctor scans the traveller's one-time code; the code is the key.
    ("POST", "/medical/access-record"): "one-time code",
    ("GET", "/medical/record-analysis/{file_hash}/{token}"): "one-time code",
    ("GET", "/medical/download/{file_hash}/{token}"): "one-time code",
    ("WS", "/tracking/ws/{session_id}"): "checks the token itself, before accepting",
}

# These read the token in the address's own code and refuse anyone but the desk there.
CHECKED_INSIDE = {
    ("POST", "/access/emergency-access"), ("POST", "/access/emergency-access/"),
    ("POST", "/medical/authority-emergency-access"), ("GET", "/medical/authority-download/{file_hash}/{token}"),
}

SIGN_INS = {"get_current_user", "get_current_authority", "get_current_admin", "signed_in",
            "verify_authority", "verify_authority_access", "verify_authority_or_admin"}


def _asks(dependant) -> set[str]:
    names = {getattr(dependant.call, "__name__", "")}
    for d in dependant.dependencies:
        names |= _asks(d)
    return names


def _routes():
    for r in app.routes:
        if isinstance(r, APIWebSocketRoute):
            yield "WS", r.path, _asks(r.dependant)
        elif isinstance(r, APIRoute):
            for m in r.methods - {"OPTIONS"}:  # a browser asking which methods exist
                yield m, r.path, _asks(r.dependant)


def test_no_address_is_open_by_accident():
    open_ones = sorted(f"{m} {p}" for m, p, asks in _routes()
                       if (m, p) not in PUBLIC and (m, p) not in CHECKED_INSIDE and not asks & SIGN_INS)
    assert open_ones == []


def test_the_public_list_has_no_leftovers():
    known = {(m, p) for m, p, _ in _routes()}
    assert sorted(k for k in (*PUBLIC, *CHECKED_INSIDE) if k not in known) == []


@pytest.mark.parametrize("method, path, who", [
    ("GET", "/issuance/list", "get_current_authority"),
    ("GET", "/issuance/stats", "get_current_authority"),
    ("GET", "/issuance/status/{token_id}", "get_current_authority"),
    ("POST", "/issuance/issue", "get_current_admin"),
    ("POST", "/issuance/revoke", "get_current_admin"),
    ("POST", "/access/authorities/register", "get_current_admin"),
    ("GET", "/access/authorities", "get_current_authority"),
    ("GET", "/access/logs/{token_id}", "get_current_authority"),
    ("POST", "/access/request", "get_current_authority"),
    ("GET", "/stats", "get_current_authority"),
])
def test_other_peoples_data_needs_the_desk(method, path, who):
    asks = next(a for m, p, a in _routes() if (m, p) == (method, path))
    assert who in asks


def test_the_api_description_is_off_in_production():
    assert description_urls("production") == {"docs_url": None, "redoc_url": None, "openapi_url": None}
    assert description_urls("development")["openapi_url"]


def _desk_token(**extra) -> str:
    now = datetime.utcnow()
    return jwt.encode({"sub": "0xdesk", "type": "authority", "role": "ADMIN", "iat": now,
                       "exp": now + timedelta(minutes=5), **extra}, JWT_SECRET_KEY, algorithm="HS256")


def test_desk_sign_ins_from_before_the_password_no_longer_count():
    with pytest.raises(HTTPException) as e:
        verify_access_token(_desk_token())
    assert e.value.status_code == 401
    assert verify_access_token(_desk_token(**desk_access.CLAIM))["type"] == "authority"


@pytest.mark.parametrize("env, setting, given, allowed", [
    ("development", "", None, True),                              # the dashboard on the owner's own computer
    ("production", "", None, False),                              # no password set: the desk is closed
    ("production", "", "anything at all", False),
    ("production", "short", "short", False),                      # too short to protect anything
    ("production", "a long desk password", None, False),
    ("production", "a long desk password", "a long desk passworD", False),
    ("production", "a long desk password", "a long desk password", True),
])
def test_who_may_sit_at_the_desk(env, setting, given, allowed):
    assert desk_access.allowed(given, env=env, setting=setting) is allowed
