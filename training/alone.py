"""Imported before transformers: teaching and packing use only the files fetch.py brought, whose sums are known. Left to itself
the library asks the internet for ready-made code ("hub kernels") when a model starts to learn, and waits for ever when no
answer comes."""
import os

os.environ.update(HF_HUB_OFFLINE="1", USE_HUB_KERNELS="NO")
