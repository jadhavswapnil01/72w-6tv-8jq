"""gemini_client delegates to the quota-aware router (plan Task 2.2)."""
from tourist_safety_chatbot.utils.gemini_router import GeminiRouter, ModelQuota
from tourist_safety_chatbot.utils.llm_client import VertexAIGeminiClient


class Transport:
    def __init__(self, status, body):
        self.status, self.body, self.calls = status, body, []

    def __call__(self, model, payload, timeout):
        self.calls.append(payload)
        return self.status, self.body


def client_with(transport):
    router = GeminiRouter(api_key="k", chain=[ModelQuota("gemini-x", rpm=5, rpd=20, tpm=250_000)],
                          transport=transport)
    return VertexAIGeminiClient(router=router)


def test_generate_response_returns_router_text_and_names_saarthi():
    t = Transport(200, {"candidates": [{"content": {"parts": [{"text": "Stay safe"}]}}]})
    assert client_with(t).generate_response("Is Goa safe at night?") == "Stay safe"
    prompt = t.calls[0]["contents"][0]["parts"][0]["text"]
    assert "Saarthi" in prompt and "Is Goa safe at night?" in prompt


def test_generate_response_is_friendly_when_every_model_is_exhausted():
    reply = client_with(Transport(500, {})).generate_response("hi")
    assert "busy" in reply.lower()


def test_health_check_does_not_spend_quota():
    t = Transport(200, {"candidates": [{"content": {"parts": [{"text": "x"}]}}]})
    assert client_with(t).health_check() is True
    assert t.calls == []


def test_answers_get_the_configured_output_budget():
    """Thinking models spend output tokens on thoughts first; 1,024 cut answers off (Task 4.6)."""
    from tourist_safety_chatbot.config.settings import settings
    t = Transport(200, {"candidates": [{"content": {"parts": [{"text": "ok"}]}}]})
    client_with(t).generate_response("List the emergency numbers in Pune")
    assert t.calls[0]["generationConfig"]["maxOutputTokens"] == settings.max_tokens
    assert settings.max_tokens >= 4000


def test_async_answers_leave_the_event_loop_free():
    """A Gemini call takes seconds; with one uvicorn worker a blocking call stalls every
    other request (SOS included) until it returns (Task 4.6)."""
    import asyncio
    import time

    def slow(model, payload, timeout):
        time.sleep(0.4)
        return 200, {"candidates": [{"content": {"parts": [{"text": "ok"}]}}]}

    async def run():
        ticks = 0

        async def ticker():
            nonlocal ticks
            while True:
                await asyncio.sleep(0.05)
                ticks += 1

        task = asyncio.create_task(ticker())
        text = await client_with(slow).agenerate_response("hi")
        task.cancel()
        return text, ticks

    text, ticks = asyncio.run(run())
    assert text == "ok"
    assert ticks >= 4
