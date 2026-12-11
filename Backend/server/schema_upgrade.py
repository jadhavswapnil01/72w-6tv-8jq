"""Columns added to tables that already exist (create_all only creates missing tables)."""
from __future__ import annotations

import logging

from sqlalchemy import text

logger = logging.getLogger(__name__)

# table -> {column: DDL}. Only ever add nullable columns here, so old rows stay valid.
ADDED_COLUMNS: dict[str, dict[str, str]] = {
    "chat_messages": {
        "duration_ms": "INT NULL COMMENT 'voice note length'",
        "waveform": "VARCHAR(64) NULL COMMENT 'voice note levels, base64'",
    },
    "tourist_groups": {
        "photo_version": "BIGINT NULL COMMENT 'when the group photo last changed (ms)'",
        "photo_by": "VARCHAR(64) NULL COMMENT 'who set the group photo'",
    },
    "mesh_identities": {
        "ed25519_pub": "VARCHAR(64) NULL COMMENT 'base64 Ed25519 key that signs mesh chat'",
        "keys_at": "BIGINT NULL COMMENT 'when the public keys last changed (ms)'",
    },
    "group_keys": {
        "history": "JSON NULL COMMENT 'older key versions kept for offline members'",
    },
    "tourists": {
        "email_hash": "VARCHAR(64) NULL UNIQUE COMMENT 'peppered sha256 of the normalized email'",
    },
}


async def add_missing_columns(conn) -> list[str]:
    """Adds any column in ADDED_COLUMNS that its table lacks; returns what it added."""
    added = []
    for table, columns in ADDED_COLUMNS.items():
        rows = await conn.execute(text(
            "SELECT column_name FROM information_schema.columns "
            "WHERE table_schema = DATABASE() AND table_name = :t"), {"t": table})
        have = {r[0].lower() for r in rows}
        if not have:
            continue  # the table itself is new: create_all made it with every column
        for name, ddl in columns.items():
            if name not in have:
                await conn.execute(text(f"ALTER TABLE `{table}` ADD COLUMN `{name}` {ddl}"))
                added.append(f"{table}.{name}")
    if added:
        logger.info(f"Schema: added {', '.join(added)}")
    return added
