"""The chatbot's async code must not call the blocking Gemini client (Task 4.6)."""
import ast
import pathlib

CORE = pathlib.Path(__file__).resolve().parents[1] / "tourist_safety_chatbot" / "core"


def test_async_chatbot_code_awaits_the_llm():
    offenders = []
    for path in CORE.glob("*.py"):
        tree = ast.parse(path.read_text(encoding="utf-8"))
        for fn in ast.walk(tree):
            if not isinstance(fn, ast.AsyncFunctionDef):
                continue
            for node in ast.walk(fn):
                if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                        and node.func.attr == "generate_response"):
                    offenders.append(f"{path.name}:{node.lineno} in {fn.name}")
    assert offenders == []
