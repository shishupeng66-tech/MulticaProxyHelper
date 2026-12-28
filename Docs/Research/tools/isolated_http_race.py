"""Real Build 6 HTTP client against our own loopback fake daemon only."""
import pathlib,importlib.util,types,tempfile,json,os,threading,time,statistics
from http.server import HTTPServer,BaseHTTPRequestHandler
ROOT=pathlib.Path(__file__).resolve().parent
p=pathlib.Path.home()/'Applications/Multica Proxy Helper.app/Contents/Resources/Legacy/recovery.py'
import sys,hashlib
sys.dont_write_bytecode=True
assert hashlib.sha256(p.read_bytes()).hexdigest()=='96b8dd5f7590d83ad5fb2c446214fbe1fbbd8df53f6641ed1ad8b2bca6465c7a', 'Only the inspected Build 6 module may be loaded by this research harness'
spec=importlib.util.spec_from_file_location('mph_transport_research',p);r=importlib.util.module_from_spec(spec);spec.loader.exec_module(r)
state={'active':0,'busyPosts':0};pid=os.getpid()
class Handler(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_GET(self):
  assert self.path=='/health'
  state['active']=0
  raw=json.dumps({'pid':pid,'active_task_count':0}).encode()
  self.send_response(200);self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw);self.wfile.flush()
  # A claim is accepted after the returned snapshot, before the next request.
  state['active']=1
 def do_POST(self):
  assert self.path=='/shutdown'
  if state['active']:state['busyPosts']+=1
  raw=b'{"status":"shutting down"}'
  self.send_response(200);self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
server=HTTPServer(('127.0.0.1',0),Handler);thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
lab=pathlib.Path(tempfile.mkdtemp(prefix='http-race-lab-',dir=ROOT))
h=r.MacHost(str(lab/'Toy.app'),types.SimpleNamespace(KEYS=[]));h.profiles=lab/'profiles';profile=h.profiles/'research';profile.mkdir(parents=True)
(profile/'daemon.port').write_text(json.dumps({'pid':pid,'port':server.server_port}));record={'pid':pid,'profile':'research'}
timings=[]
try:
 for _ in range(20):
  snapshot=h.request(record,'GET','/health');assert snapshot['active_task_count']==0
  before=time.perf_counter();response=h.request(record,'POST','/shutdown');timings.append((time.perf_counter()-before)*1000)
  assert response['status']=='shutting down'
finally:server.shutdown();server.server_close();thread.join()
result={'real_daemon_contacted':False,'listener_owned_by_test_process':True,'samples':len(timings),'simulated_busy_shutdowns':state['busyPosts'],'post_response_latency_ms':{'median':round(statistics.median(timings),2),'p95':round(sorted(timings)[18],2),'min':round(min(timings),2),'max':round(max(timings),2)},'interpretation':'An idle GET cannot reserve that state. These are isolated transport timings, not production race probabilities.'}
assert state['busyPosts']==20
(ROOT/'http-race-validation.json').write_text(json.dumps(result,indent=2));print(json.dumps(result))
