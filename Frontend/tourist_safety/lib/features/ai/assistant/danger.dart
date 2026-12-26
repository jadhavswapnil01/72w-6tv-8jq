// Someone in danger or hurt, in the words people use for it. The same words as the server's (intel/chat/danger.py), tried with the same
// sentences (Backend/test/danger.json): without internet the number to call has to come just as surely.

/// Someone in danger or hurt now. "Help me plan a day", "emergency contacts" and "the attack on Hampi" are not that.
final _sure = RegExp(
  r"\b(?:help me|please help|madad(?: karo| kijiye| chahiye)?)\b(?=\s*(?:$|[!.,]|now\b|quick|fast\b|someone|somebody|i'?m\b|i am\b|"
  r'he\b|she\b|they\b))|'
  r'^\W*(?:help|sos)\W*$|'
  r"\b(?:save me|bachao|kidnapp?(?:ed|ing)|mugged|molest\w*|can(?:'?t|not) breathe?|heart attack|unconscious|bleeding|being followed|"
  r"stalking me|(?:is|are|'s) following (?:me|us)|got robbed|(?:was|were|been|just) robbed|robbed (?:me|us)|harass(?:ed|ing)|"
  r'assault(?:ed)?|(?:being|been|was|were|got|under) attack(?:ed)?(?! in (?:the )?\d)|attack(?:ed|ing) (?:me|us|him|her|my))\b|'
  r'\bemergency\b(?!\s+(?:contacts?|numbers?|profile|exits?|fund|kit|card|list|info))|'
  r'\baccident\b(?![- ]prone)|'
  r"\b(?:driver|cab|auto|taxi|man|men|guys?|he|she|they)\b.{0,70}\b(?:won'?t|will not|not|doesn'?t|refus\w+ to) (?:stop(?! \w+ing)|"
  r'let (?:me|us) (?:out|go|leave))\b|'
  r'बचाओ|मदद करो',
  caseSensitive: false,
  unicode: true,
);

/// What has happened to them or somebody with them: bitten, no breath, fire, a child that is gone.
final _happened = RegExp(
  r'\b(?:snake|scorpion|saa?n?p|naag|bichh?o?o|bichhu|vinchu)\b.{0,14}\b(?:bit|bites?|bitten|biting|stung|ka+t\w*|da+sa?|cha+v\w*)\b|'
  r'\b(?:bit|bitten|stung) (?:by |from )?(?:an? |the |some )?(?:\w+ )?(?:snake|scorpion)\b|'
  r"\b(?:faint(?:ed|ing)|passed out|(?:not|stopped) breathing|not waking|won'?t wake|convulsions?|(?:a|having) seizures?|overdosed?|"
  r'electrocuted|electric shock|sun ?stroke|(?:having|had|has|got) (?:an? )?(?:heat ?)?stroke|chest pains?|pain in (?:my|his|her|'
  r'the) chest|choking|suicidal|(?:commit|attempt)\w* suicide|kill (?:myself|himself|herself)|want to die|vomiting blood|'
  r'coughing blood|bleeds a lot)\b|'
  r'\b(?:he|she|friend|mother|father|wife|husband|son|daughter|kid|child|baby|brother|sister|mom|mum|dad|man|woman|boy|girl|person|'
  r'someone|somebody|guide|driver|uncle|aunty?|grand\w+|beta|beti|ba(?:c+h+)+[aei])\b (?:has |had |just |suddenly )*collapsed\b|'
  r"\b(?:is|are|'s|am|i'?m) (?:drowning|badly hurt|seriously (?:hurt|injured|ill))\b|"
  r'\b(?:drank|drunk|swallowed|ate|eaten|eating) (?:some )?(?:poison|pesticide|acid)\b|'
  r'\bbroken? (?:my|his|her|a) (?:leg|arm|hand|wrist|ankle|neck|back|bone)\b|\bfell (?:off|from|down|into) (?:a |an |the |his |her |'
  r'my )?(?:cliff|bike|scooter|rocks?|stairs?|waterfall|horse|building|train|river|well|gorge|valley)\b|'
  r'\b(?:on fire|caught fire|catching fire)\b|(?<!camp )\bfire (?:in|at|inside) (?:my|our|the) (?:hotel|room|house|building|tent|bus|'
  r'train|coach|car|kitchen|hostel)\b|\ba+g lag\w*\b|'
  r'\b(?:raped|raping|groped|groping|touch(?:ed|ing) me|threaten\w* (?:me|us)|(?:has|have) a (?:gun|knife)|(?:man|men|guys?|he|they|'
  r'someone) with a (?:gun|knife)|peecha kar\w*|loot liya|lut ga\w+)\b|'
  r'\b(?:he|she|friend|mother|father|wife|husband|son|daughter|kid|child|baby|brother|sister|mom|mum|dad|man|woman|boy|girl|person|'
  r"someone|somebody|guide|driver|uncle|aunty?|grand\w+|beta|beti|ba(?:c+h+)+[aei])\b(?!'s|\s+k[aei]\b).{0,12}\b(?:missing(?! (?:the|"
  r'an?|his|her|my|our|out))|(?:got|is|are|gone|went) lost(?! (?:the|his|her))|nahi mil\w*|kho ga\w+)\b|'
  r'\b(?:lost|stuck|trapped|stranded) (?:in|on|inside) (?:an? |the )?(?:deep |dense |thick )?(?:forest|jungle|hills?|mountains?|river|'
  r'flood\w*|lift|elevator|snow|cave|fire)\b|'
  r'\b(?:behosh|saa?ns nahi|doob (?:raha|rahi|rahe|gaya|gayi)|(?:seene|chh?ati) mein (?:bahut |tez )?dard|khoon (?:beh|nikal|nahi ruk|'
  r'aa rah)\w*|besudh|shwas gheta yet)\b|'
  r'सा[ँं]?प (?:ने )?(?:काट|डस|चाव)|बिच्छू (?:ने )?(?:काट|डंक)|विंचू चाव|बेहोश|बेशुद्ध|सा[ँं]स नहीं|श्वास घेता येत नाही|डूब (?:रह|गय)|'
  r'बुडत (?:आहे|आहेत)|आग लग|आग लाग|(?:सीने|छाती) में (?:बहुत |तेज़ |तेज )?दर्द|छातीत दुख|खून (?:बह|निकल)|रक्त येत|पीछा कर|पाठलाग कर|'
  r'लूट लिया|लुटले|मदद करा|वाचवा',
  caseSensitive: false,
  unicode: true,
);

/// Asked about it, not in it: "how to avoid snake bites", "what if somebody faints". What always means danger ("he is bleeding") counts all the same.
final _calm = RegExp(
  r'\b(?:avoid\w*|prevent\w*|common|risks? of|chances? of|are there|is there (?:an?|any)|in case|if (?:an?|i|we|you|someone|somebody|'
  r'my|there)\b)',
  caseSensitive: false,
  unicode: true,
);

/// A hospital before the police.
final _hurt = RegExp(
  r'\b(?:hospital|doctor|hurt|injur\w*|bleed\w*|accident|unconscious|breath\w*|heart|ill|sick|faint\w*|chest|snake|scorpion|bit|'
  r'bitten|stung|burn\w*|drown\w*|collapsed|pois\w+|chok\w+|\w*stroke|seizures?|convuls\w+|overdos\w+|shock|electrocuted|suicid\w*|'
  r'fell|broken?|waking|blood|behosh|saa?ns|khoon|dard|doob|saa?n?p|bichh?o?o)\b|अस्पताल|डॉक्टर|खून|रक्त|चोट|बीमार|सा[ँं]?प|बिच्छू|'
  r'विंचू|बेहोश|बेशुद्ध|सा[ँं]स|श्वास|डूब|बुडत|दर्द|दुख',
  caseSensitive: false,
  unicode: true,
);

bool inDanger(String said) {
  final s = said.replaceAll('\u2019', "'");
  return _sure.hasMatch(s) || _happened.hasMatch(s) && !_calm.hasMatch(s);
}

bool isHurt(String said) => _hurt.hasMatch(said);
