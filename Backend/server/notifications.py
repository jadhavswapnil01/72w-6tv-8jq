# server/notifications.py
import os
import logging
import re
import firebase_admin
from firebase_admin import credentials, messaging
from typing import List, Dict, Any

from sqlalchemy import select

from . import pulse
from .db import Tourist
from .async_db import get_db_session
from fastapi.concurrency import run_in_threadpool
logger = logging.getLogger(__name__)

# --- Firebase Initialization ---
try:
    # Path to your Firebase service account key JSON file
    # Store this securely, do not commit to Git!
    SERVICE_ACCOUNT_KEY_PATH = os.getenv("FIREBASE_SERVICE_ACCOUNT_KEY_PATH")

    if SERVICE_ACCOUNT_KEY_PATH and os.path.exists(SERVICE_ACCOUNT_KEY_PATH):
        cred = credentials.Certificate(SERVICE_ACCOUNT_KEY_PATH)
        firebase_admin.initialize_app(cred)
        logger.info("Firebase Admin SDK initialized successfully.")
        FCM_ENABLED = True
    else:
        logger.warning("FIREBASE_SERVICE_ACCOUNT_KEY_PATH not set or file not found. Push notifications are disabled.")
        FCM_ENABLED = False
except Exception as e:
    logger.error(f"Failed to initialize Firebase Admin SDK: {e}")
    FCM_ENABLED = False


# Android notification channels created by the Saarthi app (lib/core/notifications).
CHANNEL_FOR_TYPE = {
    "group_sos": "saarthi_sos",
    "mesh_sos": "saarthi_sos",
    "sos_resolved": "saarthi_alerts",
    "rendezvous": "saarthi_alerts",
    "geofence_alert": "saarthi_alerts",
    "authority_alert": "saarthi_alerts",
    "zone_alert": "saarthi_alerts",
    "chat": "saarthi_chat",
    "live_share": "saarthi_alerts",
    "decision": "saarthi_trip",
    "decision_done": "saarthi_trip",
    "checkin_alert": "saarthi_sos",
    "checkin_safe": "saarthi_alerts",
    "checkin_missed": "saarthi_alerts",
    "ride_shared": "saarthi_alerts",
}


def route_for(data: Dict[str, Any]) -> str:
    """In-app deep-link route (go_router path) for a push payload."""
    t = data.get("type")
    gid = data.get("group_id")
    if t in ("group_sos", "mesh_sos") and gid:
        session = data.get("live_session_id") or data.get("alert_id") or ""
        return f"/groups/{gid}/live/{session}" if session else f"/groups/{gid}"
    if t in ("sos_resolved", "rendezvous") and gid:
        return f"/groups/{gid}"
    if t in ("live_share", "checkin_alert", "checkin_safe", "ride_shared") and gid:
        return f"/groups/{gid}/map"
    if t in ("checkin_due", "checkin_missed"):
        return "/checkin"
    if t == "chat" and data.get("conversation_id"):
        return f"/chat/{data['conversation_id']}"
    if t in ("geofence_alert", "authority_alert") and data.get("alert_id"):
        return f"/alerts/{data['alert_id']}"
    return "/home"


# A Firebase Installation ID: 22 base64url characters, the first one c, d, e or f.
_FID = re.compile(r"[cdef][A-Za-z0-9_-]{21}")


def is_fid(address: str) -> bool:
    """True for a Firebase Installation ID, False for a legacy FCM registration token."""
    return bool(address) and _FID.fullmatch(address) is not None


def build_message(fcm_token: str, title: str, body: str, data: Dict[str, Any] = None,
                  channel_id: str = None, tag: str = None, data_only: bool = False) -> "messaging.Message":
    """Notification + data message with an Android channel and a deep-link `route`.

    `fcm_token` is the device's push address: an installation ID from current app builds
    (sent with `fid=`), or a registration token from older ones (sent with `token=`).

    `data_only`: no notification block; title, body, channel and tag travel in the data and the app
    draws the notification itself. Used for chat, whose notification needs the app's own shape (the
    conversation's lines, the sender's name, a Reply box) that a system-drawn push cannot have.
    """
    payload = {k: str(v) for k, v in (data or {}).items() if v is not None}
    payload.setdefault("route", route_for(payload))
    channel = channel_id or CHANNEL_FOR_TYPE.get(payload.get("type"), "saarthi_general")
    target = {"fid": fcm_token} if is_fid(fcm_token) else {"token": fcm_token}
    if data_only:
        payload.update({"title": title or "", "body": body or "", "channel_id": channel})
        if tag:
            payload["tag"] = tag
        return messaging.Message(
            **target,
            data=payload,
            android=messaging.AndroidConfig(priority="high", collapse_key=tag),
        )
    return messaging.Message(
        **target,
        notification=messaging.Notification(title=title, body=body),
        data=payload,
        android=messaging.AndroidConfig(
            priority="high",
            collapse_key=tag,
            notification=messaging.AndroidNotification(channel_id=channel, tag=tag),
        ),
    )


def send_push_notification(
    fcm_token: str,
    title: str,
    body: str,
    data: Dict[str, Any] = None,
    channel_id: str = None,
    tag: str = None,
    data_only: bool = False,
) -> bool:
    """Sends a single push notification to a device. Returns False for invalid tokens."""
    if not FCM_ENABLED or not fcm_token:
        return False
    try:
        response = messaging.send(build_message(fcm_token, title, body, data, channel_id, tag, data_only))
        logger.info(f"Successfully sent FCM message: {response}")
        pulse.pushed("sent")
        return True
    except (messaging.UnregisteredError, messaging.SenderIdMismatchError) as e:
        logger.warning(f"FCM token is no longer valid ({type(e).__name__}); it will be cleared")
        _invalid_tokens.add(fcm_token)
        pulse.pushed("gone")
        return False
    except Exception as e:
        logger.error(f"Failed to send FCM message: {e}")
        pulse.pushed("failed")
        return False


_invalid_tokens: set = set()

async def send_notification_to_user(
    user_id: str,
    title: str,
    body: str,
    data: Dict[str, Any] = None,
    channel_id: str = None,
    tag: str = None,
    data_only: bool = False,
):
    async with get_db_session() as db:
        result = await db.execute(
            select(Tourist).where(Tourist.id == user_id)
        )
        user = result.scalars().first()

    if not user or not user.fcm_token:
        logger.warning(f"User {user_id} not found or no FCM token")
        return False

    token = user.fcm_token
    # offload the blocking Firebase call
    sent = await run_in_threadpool(send_push_notification, token, title, body, data, channel_id, tag, data_only)
    if not sent and token in _invalid_tokens:
        _invalid_tokens.discard(token)
        async with get_db_session() as db:
            row = (await db.execute(select(Tourist).where(Tourist.id == user_id))).scalars().first()
            if row and row.fcm_token == token:
                row.fcm_token = None
                await db.commit()
    return sent
