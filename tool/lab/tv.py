# TVs de mentira: um Chromecast (com o protobuf oficial do pychromecast + zeroconf) e uma TV DLNA.
import socket,ssl,struct,json,threading,time,re,urllib.request
from http.server import *
from html import unescape
from pychromecast.generated import cast_channel_pb2 as pb
from zeroconf import Zeroconf,ServiceInfo
IP=socket.gethostbyname(socket.gethostname())
if IP.startswith('127'):
  s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.connect(('10.255.255.255',1)); IP=s.getsockname()[0]
urllib.request.install_opener(urllib.request.build_opener(urllib.request.ProxyHandler({})))
S={'cc':{},'dl':{}}
def probe(url,rng='bytes=1000-1999'):
  r=urllib.request.urlopen(urllib.request.Request(url,headers={'Range':rng}),timeout=10); return [r.status,len(r.read()),r.headers.get('content-range'),r.headers.get('content-type')]
class M:  # tocador
  def __init__(s): s.st='IDLE';s.t0=0;s.p=0
  def pos(s): return s.p+(time.time()-s.t0 if s.st=='PLAYING' else 0)
  def play(s): s.t0=time.time() if s.st!='PLAYING' else s.t0; s.st='PLAYING'
  def pause(s): s.p=s.pos(); s.st='PAUSED'
  def seek(s,x): s.p=x; s.t0=time.time()
def cc(conn):
  m=M(); media=None; app=[]; end=False
  def send(d,ns,o,src='receiver-0'):
    x=pb.CastMessage(); x.protocol_version=0; x.source_id=src; x.destination_id=d; x.namespace=ns; x.payload_type=0; x.payload_utf8=json.dumps(o); b=x.SerializeToString(); conn.sendall(struct.pack('>I',len(b))+b)
  def rd(n):
    b=b''
    while len(b)<n:
      c=conn.recv(n-len(b))
      if not c: raise EOFError
      b+=c
    return b
  try:
    while True:
      x=pb.CastMessage(); x.ParseFromString(rd(struct.unpack('>I',rd(4))[0])); o=json.loads(x.payload_utf8); t=o['type']; r=o.get('requestId',0)
      def mst(rr=r):
        dur=90; pos=m.pos(); st=m.st; e={}
        if pos>=dur: st='IDLE'; e={'idleReason':'FINISHED'}
        send('*' if not rr else x.source_id,x.namespace,{'type':'MEDIA_STATUS','requestId':rr,'status':[{'mediaSessionId':7,'playerState':st,'currentTime':pos,'media':{'duration':dur},**e}] if media else []},'web-1')
      if t=='PING': send(x.source_id,x.namespace,{'type':'PONG'})
      elif t=='LAUNCH': app[:]=[{'appId':o['appId'],'transportId':'web-1','sessionId':'s1'}]; send(x.source_id,x.namespace,{'type':'RECEIVER_STATUS','requestId':r,'status':{'applications':app}})
      elif t=='GET_STATUS' and x.destination_id=='receiver-0': send(x.source_id,x.namespace,{'type':'RECEIVER_STATUS','requestId':r,'status':{'applications':app}})
      elif t=='LOAD':
        media=o['media']; S['cc']={'media':media,'start':o['currentTime'],'probe':probe(media['contentUrl'])}
        if media.get('tracks'): S['cc']['sub']=urllib.request.urlopen(media['tracks'][0]['trackContentId']).read().decode()
        m.st='IDLE'; m.seek(o['currentTime']); m.play(); mst()
      elif t in('PLAY','PAUSE','SEEK'):
        {'PLAY':m.play,'PAUSE':m.pause,'SEEK':lambda:m.seek(o['currentTime'])}[t](); S['cc']['last']=t; mst()
      elif t=='SET_VOLUME': S['cc']['vol']=o['volume']['level']
      elif t=='STOP': S['cc']['last']='STOP'; app[:]=[]; media=None
      elif t=='GET_STATUS': mst()
  except (EOFError,OSError): pass
def ccs():
  c=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain('tv.crt','tv.key'); s=socket.create_server((IP,8009))
  while True:
    a,_=s.accept()
    def go(a):
      try: cc(c.wrap_socket(a,server_side=True))
      except OSError: pass
    threading.Thread(target=go,args=(a,),daemon=True).start()
D=M(); D.st='STOPPED'
class H(BaseHTTPRequestHandler):
  def log_message(s,*a): pass
  def out(s,b,c=200):
    b=b.encode(); s.send_response(c); s.send_header('content-length',str(len(b))); s.end_headers(); s.wfile.write(b)
  def do_GET(s):
    if s.path=='/state': return s.out(json.dumps(S))
    s.out('''<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device><friendlyName>TV da Sala (Samsung)</friendlyName><UDN>uuid:tv-1</UDN><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/av</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service></serviceList></device></root>''')
  def do_POST(s):
    import xml.dom.minidom as X
    b=s.rfile.read(int(s.headers['content-length'])).decode(); X.parseString(b); a=re.search(r'#(\w+)"',s.headers['soapaction'])[1]; g=lambda k:unescape(re.search(f'<{k}>(.*?)</{k}>',b,re.S)[1]); r=''
    hms=lambda t:'%d:%02d:%02d'%(t//3600,t//60%60,t%60)
    if a=='SetAVTransportURI':
      X.parseString(g('CurrentURIMetaData')); u=g('CurrentURI'); h=urllib.request.urlopen(urllib.request.Request(u,method='HEAD')); S['dl']={'url':u,'meta':g('CurrentURIMetaData'),'head':[h.status,h.headers['content-length'],h.headers['contentFeatures.dlna.org']],'probe':probe(u)}; D.st='STOPPED'; D.p=0
    elif a=='Play': D.play()
    elif a=='Pause': D.pause()
    elif a=='Stop': D.st='STOPPED'
    elif a=='Seek':
      if D.st!='PLAYING' and D.st!='PAUSED': return s.out('<errorCode>701</errorCode>',500)
      h,m,x=map(int,g('Target').split(':')); D.seek(h*3600+m*60+x); S['dl']['seek']=g('Target')
    elif a=='SetVolume': S['dl']['vol']=g('DesiredVolume')
    elif a=='GetTransportInfo':
      if D.st=='PLAYING' and D.pos()>=90: D.st='STOPPED'
      r='<CurrentTransportState>%s</CurrentTransportState>'%({'PAUSED':'PAUSED_PLAYBACK'}.get(D.st,D.st))
    elif a=='GetPositionInfo': r='<TrackDuration>0:01:30</TrackDuration><RelTime>%s</RelTime>'%hms(int(D.pos()))
    if a not in('GetTransportInfo','GetPositionInfo'): S['dl']['last']=a
    s.out(f'<s:Envelope xmlns:s="x"><s:Body><u:{a}Response xmlns:u="y">{r}</u:{a}Response></s:Body></s:Envelope>')
def ssdp():
  s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(('',1900))
  s.setsockopt(socket.IPPROTO_IP,socket.IP_ADD_MEMBERSHIP,socket.inet_aton('239.255.255.250')+socket.inet_aton(IP))
  t=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); t.bind((IP,0))
  while True:
    d,a=s.recvfrom(2000)
    if b'MediaRenderer' in d: t.sendto(f'HTTP/1.1 200 OK\r\nLOCATION: http://{IP}:9600/desc.xml\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n'.encode(),a)
threading.Thread(target=ccs,daemon=True).start(); threading.Thread(target=ssdp,daemon=True).start()
z=Zeroconf(interfaces=[IP]); z.register_service(ServiceInfo('_googlecast._tcp.local.','Chromecast-abc._googlecast._tcp.local.',addresses=[socket.inet_aton(IP)],port=8009,properties={'id':'abc','fn':'Chromecast do Quarto','md':'Chromecast'},server='abc.local.'))
print('ok',IP,flush=True); ThreadingHTTPServer((IP,9600),H).serve_forever()
