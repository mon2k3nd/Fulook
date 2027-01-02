"""Conservative evidence preflight, not certification of physical testing."""
from pathlib import Path
import hashlib,json,sys
root=Path(__file__).resolve().parent/'device'
needed={'android-android','ios-ios','android-ios','ios-android'}
errors=[]
def require(ok,what):
 if not ok: raise ValueError(what)
def verify(o):
 p=(root/o['path']).resolve()
 require(p.is_relative_to(root.resolve()) and p.is_file() and p.stat().st_size>0,'missing evidence')
 with p.open('rb') as f:require(hashlib.file_digest(f,'sha256').hexdigest()==o['sha256'],'artifact changed')
for name in sorted(needed):
 try:
  r=json.loads((root/(name+'.json')).read_text())
  require(r['pair']==name and r['physical'] is True and r['humanReviewed'] is True,'physical review missing')
  for k in ['senderModel','receiverModel','senderOS','receiverOS','build','commit','transport','reviewer','testedUTC']:
   require(isinstance(r[k],str) and r[k].strip() and r[k].strip().lower() not in ('todo','unknown','sample','mock'),'missing '+k)
  require(r['transport'] in ['LAN','WiFiDirect','USB'],'real link missing')
  for k in ['senderBuild','receiverBuild','deviceLog','reportCapture','readBackLog']:verify(r[k])
  for k in ['permissionDenied','disconnectResume','noDuplicate','noOverwrite','lowStorage','backgroundResume','cancel','sourceIntact','reportMatches','partialReport','noDemoInRelease','privacyReview']:
   require(r['cases'][k] is True,'unverified '+k)
  for kind in ['jpeg','pdf']:
   f=r['files'][kind]
   require(f['sourceBytes']==f['destinationBytes']>0 and f['openedOnReceiver'] is True,'file not opened')
   digest=f['sourceSHA256']
   require(len(digest)==64 and len(bytes.fromhex(digest))==32 and digest==f['readBackSHA256'],'different content')
 except (OSError,ValueError,TypeError,KeyError,AttributeError) as e:errors.append(name+' — '+str(e).replace(str(root),'qa/device'))
if errors:
 print('BLOCKED · Thiếu bằng chứng từ thiết bị thật')
 print(*errors,sep='\n')
 sys.exit(1)
print('Evidence files present. Manual release review still required.')
