from pathlib import Path
import os
os.chdir(Path(__file__).resolve().parents[1])
p=Path('prototype')
css=(p/'ui.css').read_text()
js=(p/'app.js').read_text()
s=(p/'shell.html').read_text().replace('<script src="app.js"></script>','<script>'+js+'</script>').replace('<link rel="stylesheet" href="ui.css">','<style>'+css+'</style>')
(p/'index.html').write_text(s)
Path('assets/motion/stage.html').write_text('''<!doctype html><html lang=vi><meta charset=utf-8><link rel=stylesheet href="../../prototype/ui.css"><style>body #tools,body #b,.bar{display:none!important}body #a{height:100dvh!important;width:100vw!important;min-height:0!important;border-radius:0}body main{display:block}body{overflow:hidden;pointer-events:none}</style>'''+s.split('</style>')[1].split('<script>')[0]+'''<script src="../../prototype/app.js"></script><script>
simTime=0;started=0;let lastKind=-1;
addEventListener('message',e=>{if(e.source!==parent)return;let {kind,pos}=e.data;if(![0,1,2].includes(kind)||!Number.isFinite(pos))return;
if(kind!==lastKind){stage=kind===1?'link':'home';render(false);lastKind=kind}
let t=kind===2?1600*(1-pos/900):pos;
let a=$('#a .page');delete a.dataset.ready;paint(t);
a.style.opacity=kind===2?Math.min(1,(900-pos)/180):1
})
</script></html>''')
