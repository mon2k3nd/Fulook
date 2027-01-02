"""Local TLS integration test only. Does not implement phone pairing or app storage."""
from pathlib import Path
from ctypes import *
import hashlib,tempfile,subprocess,ssl,socket,os,concurrent.futures,json,io
base=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as directory:
 p=Path(directory)
 subprocess.run(['cc','-std=c99','-Wall','-Wextra','-Werror','-fPIC','-shared',str(base/'native/core/ml_copy.c'),'-o',str(p/'core.so')],check=True)
 copy=CDLL(str(p/'core.so')).ml_copy
 R=CFUNCTYPE(c_int64,c_void_p,c_void_p,c_size_t)
 P=CFUNCTYPE(c_int,c_void_p,c_int64)
 copy.argtypes=[c_int64,R,c_void_p,R,c_void_p,P,c_void_p,POINTER(c_int64)]
 def pump(size,read,write,stop=-1):
  @R
  def source(_,b,n):
   try:
    v=read(n)
    if len(v)>n:return -1
    memmove(b,v,len(v));return len(v)
   except OSError:return -1
  @R
  def dest(_,b,n):
   try:return write(string_at(b,n))
   except OSError:return -1
  @P
  def progress(_,n):return stop>=0 and n>=stop
  count=c_int64()
  return copy(size,source,None,dest,None,progress,None,byref(count)),count.value
 assert pump(0,None,None)==(0,0)
 assert pump(-1,None,None)==(1,0)
 assert pump(2,io.BytesIO(b'x').read,len)==(2,1)
 assert pump(2,io.BytesIO(b'xy').read,lambda x:0)==(4,0)
 assert pump(5,io.BytesIO(b'hello').read,lambda b:1,2)==(5,2)
 subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1','-keyout',str(p/'key.pem'),'-out',str(p/'cert.pem'),'-subj','/CN=localhost','-addext','subjectAltName=DNS:localhost'],check=True,stderr=subprocess.DEVNULL)
 server=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
 server.load_cert_chain(p/'cert.pem',p/'key.pem')
 client=ssl.create_default_context(cafile=str(p/'cert.pem'))
 server.minimum_version=client.minimum_version=ssl.TLSVersion.TLSv1_3
 def sha(path):
  with path.open('rb') as fp:return hashlib.file_digest(fp,'sha256').digest()
 def transfer(src,dest,corrupt=False):
  size=src.stat().st_size;reference=sha(src)
  with socket.create_server(('127.0.0.1',0)) as listener:
   listener.settimeout(10)
   def send():
    raw,_=listener.accept();raw.settimeout(10)
    with server.wrap_socket(raw,server_side=True) as sock,src.open('rb') as f:
     assert pump(size,f.read,sock.send)==(0,size)
     return sock.recv(1)==b'Y'
   with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
    sent=pool.submit(send)
    with client.wrap_socket(socket.create_connection(listener.getsockname(),timeout=10),server_hostname='localhost') as sock:
     with dest.open('xb') as out:
      assert pump(size,sock.recv,lambda data:out.write(data[:8191]))==(0,size)
      out.flush();os.fsync(out.fileno())
     if corrupt:
      with dest.open('ab') as out:out.write(b'!')
     ok=sha(dest)==reference and dest.stat().st_size==size
     sock.sendall(b'Y' if ok else b'N')
    assert sent.result()==ok
    return ok
 photo=base/'assets/brand/png/1024.png'
 doc=base/'docs/01-USER-FLOW.md'
 big=p/'big';big.write_bytes(os.urandom(8*1024*1024+137))
 for src in [photo,doc,big]:
  assert transfer(src,p/('received-'+src.name))
 assert not transfer(photo,p/'damaged',True)
 print('PASS 3 files over TLS loopback,',sum(x.stat().st_size for x in [photo,doc,big]),'bytes, read-back verified. Corruption rejected. Empty, invalid, truncated, short writes, blocked writes, cancel tested.')
