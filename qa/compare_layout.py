"""Compare measured native component bounds against V31, never certify release."""
import json,sys,math
from pathlib import Path
if len(sys.argv)!=3 or sys.argv[1] not in ('320x568','390x818','430x932','600x700'):
 sys.exit('python qa/compare_layout.py 390x818 actual.json')
root=Path(__file__).resolve().parents[1]
ref=json.loads((root/'reference'/(sys.argv[1]+'.json')).read_text())
source=Path(sys.argv[2]).resolve()
if (root/'reference') in source.parents:sys.exit('Supply measurements exported from the native test build.')
actual=json.loads(source.read_text())
diffs=[];count=0
for name,expected in ref.items():
 page=actual.get(name,{})
 if page.get('viewport')!=expected['viewport'] or page.get('role')!=expected['role'] or page.get('phase')!=expected['phase']:
  diffs.append([name,'missing screen or wrong viewport/role/phase']);continue
 for key,item in expected['elements'].items():
  box=page.get('elements',{}).get(key,{}).get('rect')
  if not isinstance(box,list) or len(box)!=4 or not all(type(x) in (float,int) and math.isfinite(x) for x in box):
   diffs.append([name,key,'invalid/missing rect']);continue
  count+=1
  delta=[round(a-b,3) for a,b in zip(box,item['rect'])]
  if max(map(abs,delta))>2:diffs.append([name,key,delta])
print(json.dumps({'checked':count,'differences':diffs,'scope':'geometry only, manual visual and device checks required'},ensure_ascii=False,indent=1))
sys.exit(1 if diffs else 0)
