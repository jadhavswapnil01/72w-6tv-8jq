"""Router 2.0 (plan section 4): every model decision is a named task with a schema, a model chain, a budget and a
cache. Quotas are shared through Redis by the API and the workers, so together they never exceed the free tier."""
from .run import LLMError, LLMResult, generate, run_json, run_text  # noqa: F401
