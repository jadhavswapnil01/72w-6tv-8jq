"""Small models that run on our own server (design section 23): free, private, no daily limit, answers in milliseconds.

shelf.py     which models there are, where their files come from, loading and freeing them
meaning.py   a text as 768 numbers that say what it means, in 100 languages (EmbeddingGemma 2)
heads.py     small decisions learned from example sentences on top of those numbers: what a message asks for, what is
             looked for close by
grounded.py  the words of an answer that its facts do not support

Everything here may be missing (files not fetched yet, too little memory, switched off with SMALL_MODELS=off): every
function then returns None and the caller goes the way it went before.
"""
