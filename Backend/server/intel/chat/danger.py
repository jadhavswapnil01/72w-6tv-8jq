"""Someone in danger or hurt, in the words people use for it. No model is asked: the number to call must never wait for one, nor hang on what
one thinks of it. The app knows the same words for when there is no internet (lib/features/ai/assistant/danger.dart), and both are tried
with the same sentences (test/danger.json)."""
from __future__ import annotations

import re

# Someone in danger or hurt now. "Help me plan a day", "emergency contacts" and "the attack on Hampi" are not that.
_SURE = re.compile(
    r"\b(?:help me|please help|madad(?: karo| kijiye| chahiye)?)\b(?=\s*(?:$|[!.,]|now\b|quick|fast\b|someone|somebody|i'?m\b|i am\b|he\b|she\b|they\b))|"
    r"^\W*(?:help|sos)\W*$|"
    r"\b(?:save me|bachao|kidnapp?(?:ed|ing)|mugged|molest\w*|can(?:'?t|not) breathe?|heart attack|unconscious|bleeding|being followed|stalking me|(?:is|"
    r"are|'s) following (?:me|us)|got robbed|(?:was|were|been|just) robbed|robbed (?:me|us)|harass(?:ed|ing)|assault(?:ed)?|(?:being|been|was|were|got|"
    r"under) attack(?:ed)?(?! in (?:the )?\d)|attack(?:ed|ing) (?:me|us|him|her|my))\b|"
    r"\bemergency\b(?!\s+(?:contacts?|numbers?|profile|exits?|fund|kit|card|list|info))|"
    r"\baccident\b(?![- ]prone)|"
    r"\b(?:driver|cab|auto|taxi|man|men|guys?|he|she|they)\b.{0,70}\b(?:won'?t|will not|not|doesn'?t|refus\w+ to) (?:stop(?! \w+ing)|let (?:me|us) (?:out|"
    r"go|leave))\b|"
    r"बचाओ|मदद करो",
    re.I)

# What has happened to them or somebody with them: bitten, no breath, fire, a child that is gone.
_HAPPENED = re.compile(
    r"\b(?:snake|scorpion|saa?n?p|naag|bichh?o?o|bichhu|vinchu)\b.{0,14}\b(?:bit|bites?|bitten|biting|stung|ka+t\w*|da+sa?|cha+v\w*)\b|"
    r"\b(?:bit|bitten|stung) (?:by |from )?(?:an? |the |some )?(?:\w+ )?(?:snake|scorpion)\b|"
    r"\b(?:faint(?:ed|ing)|passed out|(?:not|stopped) breathing|not waking|won'?t wake|convulsions?|(?:a|having) seizures?|overdosed?|electrocuted|"
    r"electric shock|sun ?stroke|(?:having|had|has|got) (?:an? )?(?:heat ?)?stroke|chest pains?|pain in (?:my|his|her|the) chest|choking|suicidal|(?:commit|"
    r"attempt)\w* suicide|kill (?:myself|himself|herself)|want to die|vomiting blood|coughing blood|bleeds a lot)\b|"
    r"\b(?:he|she|friend|mother|father|wife|husband|son|daughter|kid|child|baby|brother|sister|mom|mum|dad|man|woman|boy|girl|person|someone|somebody|guide|"
    r"driver|uncle|aunty?|grand\w+|beta|beti|ba(?:c+h+)+[aei])\b (?:has |had |just |suddenly )*collapsed\b|"
    r"\b(?:is|are|'s|am|i'?m) (?:drowning|badly hurt|seriously (?:hurt|injured|ill))\b|"
    r"\b(?:drank|drunk|swallowed|ate|eaten|eating) (?:some )?(?:poison|pesticide|acid)\b|"
    r"\bbroken? (?:my|his|her|a) (?:leg|arm|hand|wrist|ankle|neck|back|bone)\b|\bfell (?:off|from|down|into) (?:a |an |the |his |her |my )?(?:cliff|bike|"
    r"scooter|rocks?|stairs?|waterfall|horse|building|train|river|well|gorge|valley)\b|"
    r"\b(?:on fire|caught fire|catching fire)\b|(?<!camp )\bfire (?:in|at|inside) (?:my|our|the) (?:hotel|room|house|building|tent|bus|train|coach|car|"
    r"kitchen|hostel)\b|\ba+g lag\w*\b|"
    r"\b(?:raped|raping|groped|groping|touch(?:ed|ing) me|threaten\w* (?:me|us)|(?:has|have) a (?:gun|knife)|(?:man|men|guys?|he|they|"
    r"someone) with a (?:gun|knife)|peecha kar\w*|loot liya|lut ga\w+)\b|"
    r"\b(?:he|she|friend|mother|father|wife|husband|son|daughter|kid|child|baby|brother|sister|mom|mum|dad|man|woman|boy|girl|person|someone|somebody|guide|"
    r"driver|uncle|aunty?|grand\w+|beta|beti|ba(?:c+h+)+[aei])\b(?!'s|\s+k[aei]\b).{0,12}\b(?:missing(?! (?:the|an?|his|her|my|our|out))|(?:got|is|are|gone|"
    r"went) lost(?! (?:the|his|her))|nahi mil\w*|kho ga\w+)\b|"
    r"\b(?:lost|stuck|trapped|stranded) (?:in|on|inside) (?:an? |the )?(?:deep |dense |thick )?(?:forest|jungle|hills?|mountains?|river|flood\w*|lift|"
    r"elevator|snow|cave|fire)\b|"
    r"\b(?:behosh|saa?ns nahi|doob (?:raha|rahi|rahe|gaya|gayi)|(?:seene|chh?ati) mein (?:bahut |tez )?dard|khoon (?:beh|nikal|nahi ruk|aa rah)\w*|besudh|"
    r"shwas gheta yet)\b|"
    r"सा[ँं]?प (?:ने )?(?:काट|डस|चाव)|बिच्छू (?:ने )?(?:काट|डंक)|विंचू चाव|बेहोश|बेशुद्ध|सा[ँं]स नहीं|श्वास घेता येत नाही|डूब (?:रह|गय)|बुडत (?:आहे|आहेत)|"
    r"आग लग|आग लाग|(?:सीने|छाती) में (?:बहुत |तेज़ |तेज )?दर्द|छातीत दुख|खून (?:बह|निकल)|रक्त येत|पीछा कर|पाठलाग कर|लूट लिया|लुटले|मदद करा|वाचवा",
    re.I)

# Asked about it, not in it: "how to avoid snake bites", "what if somebody faints". What always means danger ("he is bleeding") counts all the same.
_CALM = re.compile(
    r"\b(?:avoid\w*|prevent\w*|common|risks? of|chances? of|are there|is there (?:an?|any)|in case|if (?:an?|i|we|you|someone|somebody|my|there)\b)",
    re.I)


def in_danger(said: str) -> bool:
    said = (said or "").replace("\u2019", "'")
    return bool(_SURE.search(said) or _HAPPENED.search(said) and not _CALM.search(said))
