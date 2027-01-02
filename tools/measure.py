from playwright.sync_api import sync_playwright
from pathlib import Path
import json,os
root=Path(__file__).resolve().parents[1]
cases=[
 ('home',0,'show("home");paint(2000)'),
 ('qr',0,'show("pair")'),('camera',1,'show("pair")'),('link',1,'grants25=rights25.map(l=>Object.fromEntries(l.map(r=>[r[0],"ok"])));show("link")'),
 ('scanWait',0,'show("scan")'),('scan',1,'show("scan");progress=.4;paint(2000)'),
 ('pick',1,'show("pick")'),('custom',1,'choose(2)'),('apps',1,'openItems25(4)'),
 ('review',1,'show("review")'),('approval',0,'grants25=rights25.map(l=>Object.fromEntries(l.map(r=>[r[0],"ok"])));askAccounts25()'),('approvalWait',1,'render(false)'),
 ('transfer',1,'ack25=2;show("run");progress=.5;draw26(2000,true)'),('sending',0,'render(false);draw26(2000,true)'),
 ('paused',1,'pause22()'),('verify',1,'show("verify")'),('organize',1,'show("sort")'),
 ('sent',0,'sample28()'),('report',1,'sample28()')]
with sync_playwright() as p:
 b=p.chromium.launch(**({'executable_path':os.environ['CHROME']} if os.getenv('CHROME') else {}))
 t=b.new_page(reduced_motion='reduce')
 for w,h in [(320,568),(390,818),(430,932),(600,700)]:
  t.set_viewport_size(dict(width=w,height=h+53))
  t.goto((root/'reference/MoveLook-Report-V31.html').as_uri());t.evaluate('document.fonts.ready');t.evaluate('simTime=0')
  records={}
  for name,role,action in cases:
   t.evaluate(action+';role='+str(role)+';document.body.dataset.role=role;if(stage==="report")resize30()')
   data=t.evaluate('''()=>{const page=document.querySelector(role?'#b .page':'#a .page'),base=page.getBoundingClientRect(),r=n=>Math.round(n*100)/100;
    const elements={};let counts={};
    for(const e of page.querySelectorAll('.top,.brand,.top button,h1,.field,.hit,.hit svg,.mark,.number,.measure,.track,.foot,.cta,.alt,.plain,.choice,.scroll,.line29,.stats29,.stats29 strong,.mark29,.group30,.more29,.bar30,.legend30,.done,.code,.tabs25,.selectRow25,.kind23,.tick,.blocked25,.row,.badge25,.mid p,.main29>p,.task27,.total,.linking')){
     let q=e.getBoundingClientRect(),st=getComputedStyle(e)
     if(!q.width||!q.height||q.top>=base.bottom||q.bottom<=base.top)continue
     let k=e.classList[0]||e.localName;counts[k]=(counts[k]||0)+1
     elements[k+'-'+counts[k]]={rect:[r(q.x-base.x),r(q.y-base.y),r(q.width),r(q.height)],font:[st.fontSize,st.fontWeight,st.lineHeight,st.letterSpacing],color:st.color,background:st.backgroundColor,radius:st.borderTopLeftRadius}
    }return {phase:stage,role,viewport:[base.width,base.height],elements}}''')
   assert data['viewport']==[w,h] and data['elements'],(name,data)
   records[name]=data
  (root/'reference'/f'{w}x{h}.json').write_text(json.dumps(records,indent=1))
  print(w,h,len(records))
 print([(k,v['phase']) for k,v in records.items()])
