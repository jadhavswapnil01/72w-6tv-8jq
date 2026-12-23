"""Makes Backend/server/intel/geo/towns.tsv from Wikidata (CC0). Run in training/out/towns:
  python ../../towns/fetch_towns.py a.json "wd:Q515 wd:Q1549591 wd:Q1637706 wd:Q200250 wd:Q174844" 8      cities
  python ../../towns/fetch_towns.py b.json "wd:Q3957 wd:Q1329752 wd:Q15273785" 10                          towns
  python ../../towns/fetch_towns.py c.json "wd:Q12813115 wd:Q56436498 wd:Q532 wd:Q3199141" 14              villages
  python ../../towns/fetch_towns.py d.json "wd:Q46169 wd:Q23442 wd:Q40080 wd:Q30744459 wd:Q9259" 12        parks, islands, beaches
  python ../../towns/fetch_spots.py                                                                        spots by name
  python ../../towns/build_towns.py
A second pass added more names by hand, so compare with the present table before replacing it."""
import os
import json,re,collections,unicodedata
LANG=['en','hi','mr','ta','te','kn','ml','bn','gu','pa']
rows={}
for f in (x for x in ('a','b','c','d','spots','spots2') if os.path.exists(x+'.json')):
    for b in json.load(open(f+'.json',encoding='utf8')):
        q=b['i']['value'].split('/')[-1]; r=rows.setdefault(q,{'n':int(b['n']['value']),'c':b['c']['value'],**{l:b.get('l_'+l,{}).get('value','') for l in LANG}})
        if f.startswith('spots'): r['spot']=b['nm']['value']
def clean(x): x=re.sub(r'\s*[(,].*$','',x).strip(); return re.sub(r'^(?:City of|Greater) ','',x)
SUFFIX=re.compile(r'\s+(?:district|Municipality|Municipal Corporation|National Park|Tiger Reserve|Wildlife Sanctuary|Reserved Forest|City|Group of Monuments|Union territory|division|Metropolitan Region)$',re.I)
ALIAS={'Bengaluru':['Bangalore','Bengalooru'],'Mumbai':['Bombay'],'Chennai':['Madras'],'Kolkata':['Calcutta'],'Gurugram':['Gurgaon'],'Ooty':['Udhagamandalam','Ootacamund','Udagamandalam'],'Thiruvananthapuram':['Trivandrum'],'Kochi':['Cochin','Ernakulam'],'Puducherry':['Pondicherry','Pondy'],'Mysore':['Mysuru'],'Mysuru':['Mysore'],'Mangaluru':['Mangalore'],'Pune':['Poona'],'Varanasi':['Benares','Banaras','Kashi'],'Vadodara':['Baroda'],'Prayagraj':['Allahabad'],'Shimla':['Simla'],'Kozhikode':['Calicut'],'Visakhapatnam':['Vizag','Vishakhapatnam'],'Panaji':['Panjim'],'Belagavi':['Belgaum'],'Belgaum':['Belagavi'],'Hubballi':['Hubli'],'Kalaburagi':['Gulbarga'],'Thoothukudi':['Tuticorin'],'Tiruchirappalli':['Trichy','Tiruchi'],'Thanjavur':['Tanjore'],'Kanyakumari':['Kanniyakumari'],'Kodaikanal':['Kodai'],'Gwalior':[],'Alappuzha':['Alleppey','Allepey'],'Kodagu':['Coorg'],'Mamallapuram':['Mahabalipuram'],'Lonavala':['Lonavla'],'Swaraj Dweep':['Havelock Island','Havelock'],'Shaheed Dweep':['Neil Island'],'Srivijayapuram':['Port Blair'],'Santiniketan':['Shantiniketan'],'Bodh Gaya':['Bodhgaya'],'Alibag':['Alibaug'],'Hosapete':['Hospet'],'Chikkamagaluru':['Chikmagalur'],'Lahaul and Spiti':['Spiti','Spiti Valley'],'McLeod Ganj':['Mcleodganj','McLeodganj'],'Nathu La':['Nathula'],'Kollam':['Quilon'],'Kannur':['Cannanore'],'Thalassery':['Tellicherry'],'Palakkad':['Palghat'],'Thrissur':['Trichur'],'Vijayapura':['Bijapur'],'Bijapur':['Vijayapura'],'Shivamogga':['Shimoga'],'Ballari':['Bellary'],'Tumakuru':['Tumkur'],'New Delhi':['Delhi','Dilli'],'Delhi':['Dilli'],'Aurangabad':['Chhatrapati Sambhajinagar','Sambhajinagar'],'Kanchipuram':['Kancheepuram'],'Rishikesh':['Hrishikesh'],'Cherrapunji':['Sohra','Cherrapunjee'],'Odisha':['Orissa'],'Kashmir Valley':['Kashmir'],'Andaman and Nicobar Islands':['Andaman','Andamans'],'Great Rann of Kutch':['Rann of Kutch','Rann of Kachchh'],'Kutch':['Kachchh'],'Pangong Tso':['Pangong','Pangong Lake'],'Tso Moriri':['Tsomoriri'],'Calangute':[],'Ganeshpuri':[],'Sivakasi':[],'Ayodhya':['Ayodhya Dham'],'Haridwar':['Hardwar'],'Darjeeling':['Darjiling'],'Udupi':['Udipi'],'Rameswaram':['Rameshwaram']}
EXTRA=[('Wagah',31.6047,74.5731,'वाघा|வாகா|ওয়াঘা'),('Omkareshwar',22.2456,76.1510,'ओंकारेश्वर|ओम्कारेश्वर'),('Mount Abu',24.5926,72.7156,'माउंट आबू|માઉન્ટ આબુ'),('Sanchi',23.4873,77.7418,'साँची|सांची'),('Kumbakonam',10.9617,79.3881,'கும்பகோணம்'),('Nathu La',27.3868,88.8306,'नाथूला|নাথুলা'),('Tsomgo Lake',27.3742,88.7619,''),('Zanskar',33.4833,76.8833,'ज़ांस्कर'),('Jibhi',31.5903,77.3553,''),('Tirthan Valley',31.6370,77.3900,''),('Sringeri',13.4198,75.2567,'ಶೃಂಗೇರಿ'),('Kheerganga',31.9925,77.5085,''),('Kumarakom',9.6175,76.4301,'കുമരകം'),('Gokarna',14.5479,74.3188,'ಗೋಕರ್ಣ|गोकर्ण'),('Belur',13.1623,75.8571,'ಬೇಲೂರು'),('Chitrakoot',25.1788,80.8653,'चित्रकूट'),('Kasol',32.0100,77.3152,'कसोल'),('Vagator',15.6030,73.7336,''),('Kaza',32.2276,78.0710,'काज़ा'),('Hampi',15.3345,76.4622,'ಹಂಪಿ'),('Mamallapuram',12.6269,80.1927,'மகாபலிபுரம்|மாமல்லபுரம்'),('Leh',34.1642,77.5848,'लेह-लद्दाख')]
# Names that are also everyday words (English, Hinglish, Hindi): only with a capital letter inside a sentence, never in Indian scripts.
WORDS=set("""sachin sanjay mohan farah madhav chhaya kali danta dhari hilsa lathi khair khanna mansa sikka vada guna hata halol pava wani selu erode bally chas soro atul apra mowa kharod dhali palani lakhna magam gonda karad baran dhola krishna rajaji hemis cumbum gaya puri mandi bir pen along mon male port bari basti sir phul nagar samba wai jalna sagar agar mau ara una dhar pali rath bar kota beed kadi nal mal sikar moga bandra satna rewa katra deoli shahpur daman diu salem ambala raver ner uri palwal tosh cola attari hassan anand mahal pusa chail kaza belur patan mandu chopta kalpa bikram sambhar pandu chaul mahe dang tal than anna talaja hansi sohna idar una bagha lar barh don tura along ziro pipli rohini dum dum kurla nadia dewas
fort bhar kanha gir panna manas digha baga munda chirala nandi hills sohra ranchi bhadra kapil bamboo""".split())-{'kota','ranchi','ziro','digha','salem','diu','daman','kaza','kanha','baga','mandu','patan','bandra','kurla','dewas','satna','rewa','ambala','hassan'}
SCRIPT_WORDS={'കോട്ട','కోట','ಕೋಟ','ಕೋಟೆ','गया','पुरी','मंडी','मण्डी','बीर','माल','सागर','आगर','बारी','बस्ती','नगर','मऊ','धार','पाली','आनंद','सांभर','पुरी','ஆனந்த்','পুরী','পুরি','গয়া','ਪੁਰੀ','ਮੰਡੀ','પુરી','ગયા','ಪುರಿ','పూరి','പുരി','பூரி','சாகர்'}
SHORT_OK=set('लेह લેહ ਲੇਹ লেহ ఊటీ ಊಟಿ ਊਟੀ ਗੋਆ ഗോവ दीव দিউ દીવ भुज भूज ભુજ ਭੁਜ कटक কটক કટક ਕਟਕ वसई ಕಡಪ కడప ਕੱਛ കಚ್ ಕಚ್ కచ్'.split())
DROP={'amber','desert','orang','farah','bally','hemis national park'}
out={}
for q,r in rows.items():
    en=SUFFIX.sub('',clean(r['en'])); 
    if not en or not re.fullmatch(r"[A-Za-zÀ-ž.' -]{2,32}",en): continue
    if en.lower() in DROP: continue
    en=unicodedata.normalize('NFKD',en).encode('ascii','ignore').decode()
    names=[en]
    if r.get('spot'): names.append(SUFFIX.sub('',clean(r['spot'])))
    names+=ALIAS.get(en,[])
    loc=[]
    for l in LANG[1:]:
        x=clean(r[l]); x=re.sub(r'\s*(?:ज़िला|जिला|जिल्हा|மாவட்டம்|జిల్లా|ಜಿಲ್ಲೆ|ജില്ല|জেলা|જિલ્લો|ਜ਼ਿਲ੍ਹਾ|राष्ट्रीय उद्यान)$','',x)
        if x and not re.search(r'[A-Za-z]',x) and (len(x)>=4 or x in SHORT_OK) and x not in SCRIPT_WORDS: loc.append(x)
    m=re.match(r'Point\(([-\d.]+) ([-\d.]+)\)',r['c'])
    if not m: continue
    lng,lat=float(m[1]),float(m[2]); key=en.lower()
    e=dict(en=en,lat=lat,lng=lng,n=r['n'],names=list(dict.fromkeys(names)),loc=list(dict.fromkeys(loc)))
    if key in out:
        o=out[key]
        if abs(o['lat']-lat)+abs(o['lng']-lng)<0.6: o['names']=list(dict.fromkeys(o['names']+e['names'])); o['loc']=list(dict.fromkeys(o['loc']+e['loc'])); o['n']=max(o['n'],e['n']); continue
        if o['n']>=e['n']: continue
    out[key]=e
for en,lat,lng,loc in EXTRA:
    if en.lower() not in out: out[en.lower()]=dict(en=en,lat=lat,lng=lng,n=12,names=[en],loc=[x for x in loc.split('|') if x])
    else: out[en.lower()]['loc']=list(dict.fromkeys(out[en.lower()]['loc']+[x for x in loc.split('|') if x]))
o=sorted(out.values(),key=lambda e:-e['n']); amb=[]
with open('towns.tsv','w',encoding='utf8') as f:
    f.write('# Towns, regions and well-known spots of India with their names in ten languages, from Wikidata (CC0), joined by geo/towns.py.\n# name\tlat\tlng\tother names (| between them); a name that is also an everyday word ends with *\n')
    for e in o:
        alts=[n for n in e['names'] if n!=e['en']]+e['loc']; star='*' if e['en'].lower() in WORDS else ''
        if star or e['en'].lower() in {'thane','dewas'}: alts=[a for a in alts if a[0].isascii()]
        if star: amb.append(e['en'])
        f.write(f"{e['en']}{star}\t{e['lat']:.4f}\t{e['lng']:.4f}\t{'|'.join(dict.fromkeys(alts))}\n")
import os; print(len(o),'towns',os.path.getsize('towns.tsv'),'bytes; ambiguous',amb); print([e['en'] for e in o if len(e['en'])<=4])
miss=[w for w in 'hampi gokarna manali ooty munnar shillong leh pushkar varkala kovalam alappuzha kasol lonavala mahabaleshwar khajuraho konark rishikesh kedarnath palolem agonda kodagu ladakh goa kerala rajasthan kumarakom coonoor auroville wayanad tawang puducherry udupi thekkady dharamshala jaipur delhi hyderabad mysore'.split() if w not in out]; print('missing',miss)
