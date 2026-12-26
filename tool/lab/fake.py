import json,os,re,subprocess,hashlib,threading
from http.server import *
from urllib.parse import *
G={28:'Ação',18:'Drama',878:'Ficção científica',35:'Comédia',16:'Animação',10751:'Família',80:'Crime',10759:'Action & Adventure',10765:'Sci-Fi & Fantasy',9648:'Mistério',12:'Aventura'}
# id: (titulo, original, data, generos, nota, min, imdb, sinopse)
M={1:('Cidade de Vidro','Glass City','2021-05-01',[18,80],8.4,130,'tt0000001'),2:('Além da Órbita','Beyond Orbit','2019-10-01',[878,18],8.1,169,'tt0000002'),
3:('O Último Trem','The Last Train','2010-07-16',[28,878],8.3,148,'tt0000003'),4:('Pequenos Gigantes','Little Giants','2018-06-10',[16,10751],7.9,98,'tt0000004'),
5:('Noite em Recife','Night in Recife','2022-02-02',[35],7.0,101,'tt0000005'),6:('Mar Aberto','Open Sea','2015-01-01',[12,28],7.3,120,'tt0000006'),
7:('Raposa e a Lua','Fox and the Moon','2020-01-01',[16,10751],8.0,88,'tt0000007'),8:('Código Sombra','Shadow Code','2023-01-01',[28,80],6.9,111,'tt0000008'),
9:('Premonição 6: Laços de Sangue','Final Destination: Bloodlines','2025-05-14',[28],7.1,110,'tt0000009'),10:('Velozes e Furiosos','The Fast and the Furious','2001-06-22',[28,80],6.9,106,'tt0000010')}
T={50:('Farol','Lighthouse','2017-12-01',[18,9648,10765],8.7,'tt0000050',{1:8,2:6}),51:('Rota 9','Route 9','2020-03-01',[10759,18],7.8,'tt0000051',{1:10}),52:('Oficina','The Workshop','2005-03-24',[35],8.5,'tt0000052',{1:6,2:22})}
OV='Quando tudo parece perdido, uma escolha improvável muda o rumo de quem ficou. Uma história sobre coragem, memória e as pessoas que nos trazem de volta para casa.'
LOG=[]
FILES={}   # id -> (nome,parent,mime,arquivo)
def add(id,n,p,f=None): FILES[id]=(n,p,'video/x' if f else 'application/vnd.google-apps.folder',f)
add('ROOTFOLDER01','Acervo','x')
add('dFILMES','Filmes','ROOTFOLDER01');add('dSERIES','Séries','ROOTFOLDER01');add('dKIDS','Infantil','ROOTFOLDER01')
for i,(n) in enumerate(['Cidade.de.Vidro.2021.1080p.mp4','Beyond Orbit (2019) 2160p.mkv','O Último Trem (2010).mp4','Noite em Recife 2022.mp4','Mar.Aberto.2015.720p.mkv','Código Sombra (2023).mp4','Vídeo da praia.mp4']): add('mv%d'%i,n,'dFILMES','a.'+n[-3:])
add('sub0','Cidade.de.Vidro.2021.1080p.pt-BR.srt','dFILMES','a.srt')
add('k1','Pequenos Gigantes (2018).mp4','dKIDS','a.mp4');add('k2','Raposa e a Lua (2020).mp4','dKIDS','a.mp4')
add('dFAROL','Farol','dSERIES')
for s in (1,2):
  add('dF%d'%s,'Temporada %d'%s,'dFAROL')
  for e in range(1,5): add('f%d%d'%(s,e),'%02d.mp4'%e,'dF%d'%s,'a.mp4')
for e in range(1,4): add('r%d'%e,'Rota.9.S01E%02d.1080p.mkv'%e,'dSERIES','a.mkv')
TOK={'n':0}
def row(id,x,tv): return {'id':id,('name' if tv else 'title'):x[0],('original_name' if tv else 'original_title'):x[1],('first_air_date' if tv else 'release_date'):x[2]}
def img(path,w):
  h=hashlib.md5(path.encode()).hexdigest(); port=path.startswith('/p'); f=f'img/{path[1:]}-{w}'
  if not os.path.exists(f):
    a,b='#'+h[:6],'#'+h[6:12]
    k=path[2:].split('.')[0]; name=(M.get(int(k)) or T.get(int(k)))[0] if port else ''
    size='342x513' if port else ('1280x720' if w=='w1280' else '500x281')
    c=['convert','-size',size,f'gradient:{a}-#101018','(','-size',size,'plasma:'+b+'-'+a,'-blur','0x12','-modulate','70',')','-compose','blend','-define','compose:args=55','-composite']
    if port: c+=['-gravity','south','-fill','white','-font','DejaVu-Sans-Bold','-pointsize','34','-annotate','+0+40',name.replace(' ','\n',1)]
    subprocess.run(c+['jpg:'+f],check=True)
  return open(f,'rb').read()
class H(BaseHTTPRequestHandler):
  protocol_version='HTTP/1.1'
  def log_message(s,*a): pass
  def out(s,c,b,ct='application/json',h={}):
    if not isinstance(b,bytes): b=json.dumps(b).encode()
    s.send_response(c); s.send_header('content-type',ct); s.send_header('content-length',str(len(b)))
    for k,v in h.items(): s.send_header(k,v)
    s.end_headers(); s.wfile.write(b)
  def do_POST(s):
    b=s.rfile.read(int(s.headers.get('content-length',0))).decode(); u=urlparse(s.path)
    if u.path=='/token': TOK['n']+=1; return s.out(200,{'access_token':'tok%d'%TOK['n'],'expires_in':3600,'token_type':'Bearer'})
    if u.path=='/ctl':
      d=json.loads(b)
      for a in d.get('add',[]): add(*a)
      for r in d.get('rm',[]): FILES.pop(r)
      if d.get('expire'): TOK['n']+=1
      if 'cut' in d: TOK['cut']=d['cut']
      n=len(LOG); 
      if d.get('clear'): LOG.clear()
      return s.out(200,{'log':n})
    s.out(404,{})
  def do_GET(s):
    u=urlparse(s.path); q={k:v[0] for k,v in parse_qs(u.query).items()}; p=u.path
    if p.startswith('/t/p/'):
      _,_,_,w,n=p.split('/'); return s.out(200,img('/'+n,w),'image/jpeg')
    LOG.append(s.path)
    if p.startswith('/drive/v3/files'):
      if s.headers.get('authorization')!='Bearer tok%d'%TOK['n']: return s.out(401,{'error':'x'})
      id=unquote(p[16:])
      if not id:
        ps=re.findall(r"'([^']+)' in parents",q['q'])
        return s.out(200,{'files':[{'id':i,'name':f[0],'parents':[f[1]],'mimeType':f[2],**({'size':str(os.path.getsize('media/'+f[3]))} if f[3] else {}),**({'videoMediaMetadata':{'width':3840,'height':1600}} if i.startswith('uhd') else {})} for i,f in FILES.items() if f[1] in ps]})
      if id not in FILES: return s.out(404,{'error':{'message':'File not found'}})
      if q.get('alt')!='media': return s.out(200,{'id':id,'name':FILES[id][0]})
      data=open('media/'+FILES[id][3],'rb').read(); r=re.match(r'bytes=(\d+)-(\d*)',s.headers.get('range') or '')
      a=int(r[1]) if r else 0; z=int(r[2]) if r and r[2] else len(data)-1; z=min(z,len(data)-1)
      s.send_response(206 if r else 200); s.send_header('content-length',str(z-a+1)); s.send_header('content-type','application/octet-stream')
      if r: s.send_header('content-range',f'bytes {a}-{z}/{len(data)}')
      s.end_headers(); body=data[a:z+1]
      if TOK.get('cut') and len(body)>TOK['cut']:
        s.wfile.write(body[:TOK.pop('cut')]); s.wfile.flush(); s.connection.shutdown(2); s.close_connection=True; return
      try: s.wfile.write(body)
      except OSError: s.close_connection=True
      return
    if p.startswith('/api/v1/json/123/search.php'):
      b=f"http://127.0.0.1:9500/t/p/w500"
      return s.out(200,{'artists':[{'strArtist':'Coldplay','strArtistThumb':b+'/b1.jpg','strArtistFanart':b+'/b2.jpg','strBiographyPT':'Coldplay é uma banda britânica de rock alternativo formada em 1996. '*12}] if q['s'].lower()=='coldplay' else None})
    if p in ('/search/artist','/search/album'):
      b=f"http://127.0.0.1:9500/t/p/w500"; al=p.endswith('album')
      l=[(n,i) for i,n in enumerate(['Iron Maiden','Iron Maiden Tributo','Coldplay'],3) if set(q['q'].lower().split())&set(n.lower().split())]
      return s.out(200,{'data':[{'title':n+' ao vivo','cover_xl':b+f'/b{i+3}.jpg','artist':{'name':n}} if al else {'name':n,'nb_fan':100-i,'picture_xl':b+f'/b{i}.jpg'} for n,i in l]})
    if q.get('api_key')!='chavetmdb': return s.out(401,{'status_message':'Invalid API key'})
    p=p[2:]
    if p=='/configuration': return s.out(200,{})
    if p.startswith('/find/'):
      t=p.split('/')[-1]; return s.out(200,{'movie_results':[row(i,x,0) for i,x in M.items() if x[6]==t],'tv_results':[row(i,x,1) for i,x in T.items() if x[5]==t]})
    if p.startswith('/search/'):
      tv=p.endswith('tv'); w=set(q['query'].lower().split())
      return s.out(200,{'results':[row(i,x,tv) for i,x in (T if tv else M).items() if w&set((x[0]+' '+x[1]).lower().split())]})
    m=re.match(r'/tv/(\d+)/season/(\d+)',p)
    if m:
      x=T[int(m[1])]; n=x[6].get(int(m[2]))
      if not n: return s.out(404,{})
      return s.out(200,{'episodes':[{'episode_number':e,'name':['A chegada','Maré baixa','O que ficou','Vento norte','Sinais','Retorno'][e%6],'overview':OV,'still_path':f'/s{m[1]}{m[2]}{e}.jpg','air_date':x[2],'runtime':44} for e in range(1,n+1)]})
    m=re.match(r'/(tv|movie)/(\d+)$',p); tv=m[1]=='tv'; i=int(m[2]); x=(T if tv else M)[i]
    s.out(200,{**row(i,x,tv),'overview':OV,'poster_path':f'/p{i}.jpg','backdrop_path':f'/b{i}.jpg','genres':[{'name':G[g]} for g in x[3]],'vote_average':x[4],
      **({'external_ids':{'imdb_id':x[5]}} if tv else {'imdb_id':x[6],'runtime':x[5]}),**({'content_ratings':{'results':[{'iso_3166_1':'US','rating':'TV-MA'},{'iso_3166_1':'BR','rating':'A16'}]}} if tv else {'release_dates':{'results':[{'iso_3166_1':'BR','release_dates':[{'certification':'','type':1},{'certification':{1:'16',4:'L',7:'L',8:'18'}.get(i,''),'type':3}]}]}}),'belongs_to_collection':{'id':900,'name':'Linha de Fogo - Coleção','poster_path':'/p3.jpg'} if not tv and i in (3,8) else None,'credits':{'cast':[{'name':n} for n in ['Ana Prado','Caio Lins','Rita Moraes']]}})
  do_HEAD=do_GET
ThreadingHTTPServer(('127.0.0.1',9500),H).serve_forever()
