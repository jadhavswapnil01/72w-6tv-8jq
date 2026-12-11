"""Backend package.

langchain_core imports transformers when it is installed, only to have a GPT-2 tokenizer ready for
a token-count fallback this backend never calls. That import also pulls in torch, scipy and
sklearn: about 400 MB and 30 s at every start. Hiding transformers while langchain_core loads
makes it skip the fallback; transformers stays importable for the geofence models, which load it
on first use (server/geofencing/models.py).
"""
import sys as _sys

if "transformers" not in _sys.modules:
    _sys.modules["transformers"] = None  # an import of it now raises ImportError
    try:
        import langchain_core.language_models.base  # noqa: F401
    except ImportError:
        pass
    finally:
        del _sys.modules["transformers"]
