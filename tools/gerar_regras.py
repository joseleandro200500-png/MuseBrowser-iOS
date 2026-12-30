#!/usr/bin/env python3
"""Gera WKContentRuleList JSON a partir das listas compiladas do Muse Browser.
Uso: python3 tools/gerar_regras.py <pasta assets/adblock>
Divide hosts em 6 listas (~47k cada) p/ ficar abaixo do limite do WebKit."""
import gzip, json, re, sys, os
src = sys.argv[1] if len(sys.argv)>1 else os.path.expanduser('~/workspace/muse-browser/assets/adblock')
out = os.path.join(os.path.dirname(__file__),'..','MuseBrowser')
def lines(name):
    p=os.path.join(src,name)
    if name.endswith('.gz'):
        return gzip.open(p,'rt',encoding='utf-8',errors='ignore').read().splitlines()
    return open(p,encoding='utf-8',errors='ignore').read().splitlines()
hosts=[h.strip().lower() for h in lines('hosts.txt.gz') if h.strip()]
paths=[p.strip().lower() for p in lines('paths.txt.gz') if p.strip()]
exc={e.strip().lower() for e in lines('exceptions.txt') if e.strip()}
cos=[c.strip() for c in lines('cosmetic.txt') if c.strip()]
# infraestrutura de midia e allowlist: nunca bloquear (YouTube etc.)
never=('googlevideo.com','ytimg.com','ggpht.com','varejofacil.com','varejofacil.com.br','gov.br','bb.com.br','caixa.gov.br','itau.com.br','bradesco.com.br','santander.com.br','nubank.com.br','inter.co','google.com','gstatic.com','recaptcha.net','github.com','microsoft.com')
def is_never(h): return any(h==n or h.endswith('.'+n) for n in never)
hosts=sorted({h for h in hosts if h not in exc and not is_never(h) and re.fullmatch(r'[a-z0-9.-]+',h)})
def esc(s): return re.escape(s)
def host_rule(h):
    return {"trigger":{"url-filter":r"^https?://([a-z0-9-]+\.)*"+esc(h)+r"([/:?#]|$)","load-type":["third-party"]},"action":{"type":"block"}}
chunks=6; per=(len(hosts)+chunks-1)//chunks
for i in range(chunks):
    part=hosts[i*per:(i+1)*per]
    json.dump([host_rule(h) for h in part],open(os.path.join(out,f'adblock-hosts-{i+1}.json'),'w'),separators=(',',':'))
    print(f'adblock-hosts-{i+1}.json',len(part))
prules=[]
for p in paths:
    if '/' not in p: continue
    host,path=p.split('/',1)
    if host in ('googlevideo.com','ytimg.com','ggpht.com') or host.endswith(('.googlevideo.com','.ytimg.com','.ggpht.com')): continue
    # regra host+caminho dispara tambem em primeira parte (youtube.com/pagead/ etc.)
    prules.append({"trigger":{"url-filter":r"^https?://([a-z0-9-]+\.)*"+esc(host)+r"/"+esc(path)},"action":{"type":"block"}})
json.dump(prules,open(os.path.join(out,'adblock-paths.json'),'w'),separators=(',',':'));print('adblock-paths.json',len(prules))
allow=['*'+d for d in never]
crules=[]
for i in range(0,len(cos),100):
    sel=','.join(cos[i:i+100])
    crules.append({"trigger":{"url-filter":".*","unless-domain":allow},"action":{"type":"css-display-none","selector":sel}})
json.dump(crules,open(os.path.join(out,'adblock-cosmetic.json'),'w'),separators=(',',':'));print('adblock-cosmetic.json',len(crules),'regras /',len(cos),'seletores')
print('hosts total',len(hosts))
