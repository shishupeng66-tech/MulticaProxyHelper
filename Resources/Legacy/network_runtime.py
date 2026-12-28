#!/usr/bin/python3
"""Per-application network launcher; never changes global network settings."""
import os,sys,json,pathlib,subprocess,re,socket,urllib.parse,urllib.request,time,datetime
ROOT=pathlib.Path.home()/'Library/Application Support/MulticaNetwork'
CONFIG=ROOT/'network-settings.json'
BYPASS='localhost,127.0.0.1,::1,.local,.ts.net,100.64.0.0/10,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,169.254.0.0/16'
KEYS=['http_proxy','https_proxy','all_proxy','no_proxy','HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','NO_PROXY']
def command(args):return subprocess.check_output(args,text=True,stderr=subprocess.DEVNULL).strip()
def discover():
 cfg=json.loads(CONFIG.read_text()) if CONFIG.exists() else {'mode':'auto'};mode=cfg.get('mode','auto');values={};source='direct'
 if mode not in ['auto','direct','manual']:raise RuntimeError('网络配置 mode 必须为 auto/direct/manual')
 if mode=='manual':values={k:cfg[k] for k in ['http_proxy','https_proxy','all_proxy'] if cfg.get(k)};source='manual'
 if mode=='auto':
  # GUI launches usually have no proxy environment; consult the user's system proxy dictionary.
  raw=command(['/usr/sbin/scutil','--proxy']);d=dict(re.findall(r'^\s*([A-Za-z]+)\s*:\s*([^\n]+)',raw,re.M))
  for name,enable,host,port,scheme in [('http_proxy','HTTPEnable','HTTPProxy','HTTPPort','http'),('https_proxy','HTTPSEnable','HTTPSProxy','HTTPSPort','http'),('all_proxy','SOCKSEnable','SOCKSProxy','SOCKSPort','socks5')]:
   value=os.environ.get(name) or os.environ.get(name.upper())
   if value:values[name]=value;source='process environment'
   elif d.get(enable)=='1' and d.get(host) and d.get(port):values[name]=scheme+'://'+d[host].strip()+':'+d[port].strip();source='system proxy discovery'
  if not values and (d.get('ProxyAutoConfigEnable')=='1' or d.get('ProxyAutoDiscoveryEnable')=='1'):raise RuntimeError('检测到 PAC/自动代理，但 CLI 无法直接使用此发现结果。请由信息科明确代理地址或验证 direct 模式。')
 if cfg.get('require_proxy',False) and mode!='direct' and not values:raise RuntimeError('本机已设为需要代理，但尚未发现代理；请先启动代理应用。')
 if values and not values.get('https_proxy') and values.get('http_proxy'):values['https_proxy']=values['http_proxy']
 for k,v in values.items():
  u=urllib.parse.urlsplit(v)
  if u.username or u.password:raise RuntimeError('代理需要认证，不能通过本启动器明文分发凭据；请信息科配置受支持的认证方式。')
  if u.scheme not in ['http','https','socks5','socks5h'] or not u.hostname or not u.port:raise RuntimeError('代理地址格式不正确：'+k)
  try:
   with socket.create_connection((u.hostname,u.port),timeout=3):pass
  except OSError:raise RuntimeError('已发现代理但端口不可达，请先启动代理应用；不会静默改成直连。')
 bypass=','.join(dict.fromkeys((BYPASS+','+str(cfg.get('extra_no_proxy',''))).strip(',').split(',')))
 env={k:v for k,v in os.environ.items() if 'proxy' not in k.lower()}
 for k,v in values.items():env[k]=v;env[k.upper()]=v
 env['no_proxy']=bypass;env['NO_PROXY']=bypass
 return env,{'mode':mode,'source':source,'proxy_configured':bool(values),'bypass':bypass},values
def processes():
 s=command(['/bin/ps','-axo','pid=,command=']);r={}
 for line in s.splitlines():
  p,c=line.strip().split(' ',1)
  if c=='/Applications/Multica.app/Contents/MacOS/Multica':r['app']=int(p)
  elif c.startswith('/Applications/Multica.app/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground'):r['daemon']=int(p)
 return r
def process_values(pid):
 s=command(['/bin/ps','eww','-p',str(pid),'-o','command=']);r={}
 for k in KEYS:
  m=re.search(r'(?:^| )'+k+r'=(.*?)(?= [A-Za-z_][A-Za-z_0-9]*=|$)',s);r[k]=(m[1] or None) if m else None
 return r
def health(env,meta,values):
 ps=processes();r={'network':meta,'processes':{}}
 for name,pid in ps.items():
  actual=process_values(pid);expect={k:env.get(k) for k in KEYS};r['processes'][name]={'pid':pid,'network_environment_matches':all(actual[k]==expect[k] for k in KEYS)}
 return r
def main():
 for attempt in range(13):
  try:
   env,meta,values=discover();break
  except RuntimeError as e:
   if '--login' in sys.argv and attempt<12 and ('不可达' in str(e) or '尚未发现代理' in str(e)):
    time.sleep(5);continue
   raise
 r=health(env,meta,values)
 if '--health' in sys.argv:
  r['health_scope']='process_environment';r['model_connectivity']='not_tested';r['healthy']=all(k in r['processes'] and r['processes'][k]['network_environment_matches'] for k in ['app','daemon']);print(json.dumps(r,ensure_ascii=False,indent=2));sys.exit(0 if r['healthy'] else 2)
 if '--dry-run' in sys.argv:print(json.dumps(meta,ensure_ascii=False,indent=2));return
 if r['processes']:
  bad=[k for k,v in r['processes'].items() if not v['network_environment_matches']]
  if bad:raise RuntimeError('检测到已运行的 Multica/Daemon 网络环境不匹配。请先确认无任务，从 Multica 菜单完全退出；若残留 Daemon 请由信息科正常停止。然后再打开“Multica 网络启动器”。本工具不会强杀任务。')
 # Version-neutral and application-scoped; no persistent global environment injection.
 args=['/usr/bin/open','-a','/Applications/Multica.app']
 for k in KEYS:args+=['--env', k+'='+env[k] if env.get(k) else k]
 subprocess.run(args,check=True,env=env)
 for _ in range(20):
  time.sleep(.5);r=health(env,meta,values)
  if 'app' in r['processes'] and 'daemon' in r['processes']:break
 missing=[name for name in ['app','daemon'] if name not in r['processes']]
 if missing:raise RuntimeError('启动未确认，缺少进程：'+','.join(missing)+'；本工具不会自动停止或重启现有任务。')
 if any(not x['network_environment_matches'] for x in r['processes'].values()):raise RuntimeError('新进程代理环境未按预期继承，请信息科查看健康检查结果。')
 print(datetime.datetime.now().isoformat(timespec='seconds')+' Multica 进程及代理环境检查通过（尚未验证模型连接）；'+meta['source'])
if __name__=='__main__':
 try:main()
 except Exception as e:print(datetime.datetime.now().isoformat(timespec='seconds')+' Multica 网络检查失败：'+str(e),file=sys.stderr);sys.exit(1)
