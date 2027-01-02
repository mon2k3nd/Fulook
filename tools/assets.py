from pathlib import Path
import re,base64,json,os
from playwright.sync_api import sync_playwright
root=Path(__file__).resolve().parents[1]
os.chdir(root)
css=Path('prototype/ui.css').read_text()
Path('assets/fonts/OFL.txt').write_text(css.split('/*')[1].split('*/')[0])
for weight,b64 in re.findall(r'font-weight:(\d+);src:url\(data:font/ttf;base64,([^)]+)',css):
 Path('assets/fonts/Manrope-'+weight+'.ttf').write_bytes(base64.b64decode(b64))
def dump(path,v):Path(path).write_text(json.dumps(v,ensure_ascii=False,indent=2))
with sync_playwright() as p:
 b=p.chromium.launch(**({'executable_path':os.environ['CHROME']} if os.getenv('CHROME') else {}))
 t=b.new_page();t.goto(Path('prototype/index.html').resolve().as_uri());ev=t.evaluate
 svg=ev('logo()').replace('<svg ','<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" ')
 Path('assets/brand/MoveLook.svg').write_text(svg)
 dump('assets/brand/geometry.json',ev('({shape,cuts,viewBox:[-145,-145,290,290],skewX:-8.53,centers:[[-41,-32],[41,32]],colors:[["#a6e3ff","#51b5fc"],["#397dfb","#104fce"]]})'))
 for i,name in enumerate(['send','receive']):
  layer=ev("""([s,i])=>{let d=new DOMParser().parseFromString(s,'image/svg+xml');d.querySelector('[data-tile="'+(1-i)+'"]').remove();return new XMLSerializer().serializeToString(d)}""",[svg,i])
  Path('assets/brand/'+name+'.svg').write_text(layer)
 for key in ev('Object.keys(paths)'):
  Path('assets/icons/'+key+'.svg').write_text(ev('ic("'+key+'",24)').replace('<svg ','<svg xmlns="http://www.w3.org/2000/svg" '))
 def png(path,n,margin,white):
  img=ev("""async ([s,n,m,w])=>{let c=document.createElement('canvas');c.width=c.height=n;let ctx=c.getContext('2d'),im=new Image();im.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(s);await im.decode();if(w){ctx.fillStyle='white';ctx.fillRect(0,0,n,n)}ctx.drawImage(im,n*m,n*m,n*(1-2*m),n*(1-2*m));return c.toDataURL().split(',')[1]}""",[svg,n,margin,white])
  out=Path(path);out.parent.mkdir(parents=True,exist_ok=True);out.write_bytes(base64.b64decode(img))
 for n in [16,32,48,64,128,180,192,256,512,1024,2048]:png('assets/brand/png/'+str(n)+'.png',n,.02,False)
 png('assets/ios/AppIcon.appiconset/MoveLook.png',1024,.105,True)
 dump('assets/ios/AppIcon.appiconset/Contents.json',dict(images=[dict(filename='MoveLook.png',idiom='universal',platform='ios',size='1024x1024')],info=dict(author='xcode',version=1)))
 png('assets/android/play-store.png',512,.105,True)
 for den,k in zip(['mdpi','hdpi','xhdpi','xxhdpi','xxxhdpi'],[1,1.5,2,3,4]):
  png('assets/android/res/mipmap-'+den+'/ic_launcher.png',int(48*k),.105,True)
  png('assets/android/res/drawable-'+den+'/ml_foreground.png',int(108*k),.232,False)
 path=Path('assets/android/res/mipmap-anydpi-v26/ic_launcher.xml');path.parent.mkdir(exist_ok=True)
 path.write_text('<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android"><background android:drawable="@android:color/white"/><foreground android:drawable="@drawable/ml_foreground"/></adaptive-icon>')
 dump('assets/motion/frames.json',ev('''()=>{simTime=0;started=0;render(false);let frames=[];for(let i=0;i<=96;i++){let t=i*1000/60;paint(t);let e=$('#a');frames.push({t:Math.round(t*100)/100,tiles:[...e.querySelectorAll('.board [data-tile],.board [data-cut]')].map(x=>[x.hasAttribute('data-tile')?'tile':'mask',x.dataset.tile||x.dataset.cut,x.getAttribute('transform')]),buttons:[...e.querySelectorAll('.hit')].map(x=>[x.style.opacity,x.style.transform])})}return frames}'''))
 dump('contracts/resources.json',ev('({groups,rights25,limits25,devices26,acc25,reasons28,map28,help28})'))
 b.close()
import subprocess
ico="assets/ios/AppIcon.appiconset/MoveLook.png"
subprocess.run(["convert",ico,"-alpha","off","PNG24:"+ico],check=True)
