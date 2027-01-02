from pathlib import Path
import os,json
from playwright.sync_api import sync_playwright
base=Path(__file__).resolve().parents[1]
with sync_playwright() as p:
 b=p.chromium.launch(**({'executable_path':os.environ['CHROME']} if os.getenv('CHROME') else {}))
 t=b.new_page();t.goto((base/'prototype/index.html').as_uri())
 icons=t.evaluate('Object.fromEntries(Object.keys(paths).map(k=>[k,ic(k,24)]))')
 res=t.evaluate('({groups,rights25,limits25,devices26,acc25,reasons28,map28,help28})')
 (base/'contracts/resources.json').write_text(json.dumps(res,ensure_ascii=False,indent=2))
 b.close()
for name,glyph in icons.items():
 (base/'assets/icons'/(name+'.svg')).write_text(glyph.replace('<svg ','<svg xmlns="http://www.w3.org/2000/svg" '))
