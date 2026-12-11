"""Static regression checks for alerts.py (plan Task 2.4)."""
import ast
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "server" / "routers" / "alerts.py"


def test_send_notification_to_user_is_always_awaited():
    tree = ast.parse(SRC.read_text(encoding="utf-8"))
    awaited = {id(node.value) for node in ast.walk(tree) if isinstance(node, ast.Await)}
    unawaited = [
        node.lineno for node in ast.walk(tree)
        if isinstance(node, ast.Call)
        and getattr(node.func, "id", getattr(node.func, "attr", None)) == "send_notification_to_user"
        and id(node) not in awaited
    ]
    assert unawaited == [], f"un-awaited send_notification_to_user at lines {unawaited}"


def test_db_refresh_is_awaited():
    tree = ast.parse(SRC.read_text(encoding="utf-8"))
    awaited = {id(node.value) for node in ast.walk(tree) if isinstance(node, ast.Await)}
    bad = [node.lineno for node in ast.walk(tree)
           if isinstance(node, ast.Call) and getattr(node.func, "attr", None) == "refresh"
           and id(node) not in awaited]
    assert bad == [], f"un-awaited db.refresh at lines {bad}"
