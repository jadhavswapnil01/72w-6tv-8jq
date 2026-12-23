import json,urllib.parse,urllib.request,sys,time
LANG=['en','hi','mr','ta','te','kn','ml','bn','gu','pa']
def q(sparql):
    r=urllib.request.Request('https://query.wikidata.org/sparql',data=urllib.parse.urlencode({'query':sparql}).encode(),headers={'User-Agent':'towns-table/1.0','Accept':'application/sparql-results+json'})
    return json.load(urllib.request.urlopen(r,timeout=58))['results']['bindings']
kinds=sys.argv[2]; low=int(sys.argv[3])
S=f'''SELECT ?i ?n ?c {' '.join('?l_'+l for l in LANG)} WHERE {{ VALUES ?k {{ {kinds} }} ?i wdt:P31 ?k; wdt:P17 wd:Q668; wikibase:sitelinks ?n; wdt:P625 ?c. FILTER(?n>={low}) {' '.join(f'OPTIONAL{{?i rdfs:label ?l_{l}. FILTER(LANG(?l_{l})="{l}")}}' for l in LANG)} }}'''
t=time.time(); b=q(S); json.dump(b,open(sys.argv[1],'w')); print(sys.argv[1],len(b),'rows',round(time.time()-t),'s')
