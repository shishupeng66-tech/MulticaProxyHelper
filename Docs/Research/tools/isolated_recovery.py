"""Read installed Build 6 module, execute exclusively against an in-memory fake host."""
import importlib.util,pathlib,contextlib,copy,json
from unittest.mock import patch
ROOT=pathlib.Path(__file__).resolve().parent
path=pathlib.Path.home()/'Applications/Multica Proxy Helper.app/Contents/Resources/Legacy/recovery.py'
import sys,hashlib
sys.dont_write_bytecode=True
assert hashlib.sha256(path.read_bytes()).hexdigest()=='96b8dd5f7590d83ad5fb2c446214fbe1fbbd8df53f6641ed1ad8b2bca6465c7a', 'Only the inspected Build 6 module may be loaded by this research harness'
spec=importlib.util.spec_from_file_location('mph_readonly_research',path);r=importlib.util.module_from_spec(spec);spec.loader.exec_module(r)
ENV={'HTTPS_PROXY':'http://127.0.0.1:45678','NO_PROXY':'localhost'}
class FakeHost:
 def __init__(self,matched=False):
  self.d={'pid':1_000_001,'profile':'isolated','started':'fake-start','path':'fake-daemon','proxy':ENV.copy() if matched else {}}
  self.a=None;self.children=[];self.events=[];self.calls=[];self.healthCalls=0;self.busy=False;self.race=False;self.httpFailure=False;self.stopFailure=False;self.startFailure=False
  self.h={'pid':self.d['pid'],'profile':'isolated','status':'running','os':'darwin','launched_by':'desktop','cli_version':'0.18.0','cli_commit':r.COMMIT,'has_active_environments':False,**{k:0 for k in r.COUNTS}}
 def lock(self):return contextlib.nullcontext()
 def snapshot(self):return {'apps':[self.a] if self.a else [],'daemons':[self.d] if self.d else [],'children':self.children}
 def health(self,record):
  self.healthCalls+=1
  if self.httpFailure:raise TimeoutError('simulated health unavailable')
  response=copy.deepcopy(self.h)
  if self.race and self.healthCalls==4:
   # Last /health response is already a snapshot; a new claim wins before POST.
   self.busy=True;self.h['active_task_count']=1
  return response
 def mark_attempt(self,record):self.calls.append('mark_in_memory')
 def quit_app(self):self.calls.append('quit_fake');self.a=None
 def shutdown(self,record):
  self.calls.append('shutdown_fake')
  self.stoppedWhileBusy=self.busy
  if self.stopFailure:raise TimeoutError('simulated shutdown unavailable')
  self.d=None
 def start_daemon(self,record,env):
  self.calls.append('start_fake')
  if self.startFailure:raise FileNotFoundError('simulated replacement CLI moved')
  self.d=dict(record,pid=1_000_002,proxy=ENV.copy());self.h.update(pid=self.d['pid'],active_task_count=0);self.busy=False
 def open_app(self,env):self.calls.append('open_fake');self.a={'pid':1_000_003,'proxy':ENV.copy()}

def launch(h):
 with patch.object(r.time,'sleep'):return r.launch(h,ENV,list(ENV))
checks=[]
def check(name,ok,**meta):
 checks.append({'name':name,'passed':bool(ok),**meta});assert ok,name

def refused(name,h):
 try:launch(h);reason='NO REFUSAL'
 except (RuntimeError,TimeoutError) as e:reason=str(e)
 check(name,'shutdown_fake' not in h.calls and 'start_fake' not in h.calls and reason!='NO REFUSAL',calls=h.calls)

h=FakeHost();check('audited_idle_protocol_recovers_in_fake_host',launch(h)['recovered'] and h.calls.count('shutdown_fake')==1)
h=FakeHost();h.h['cli_version']='0.18.1';refused('future_patch_version_downgrades_without_stopping',h)
h=FakeHost();h.h['cli_commit']='4d65b881050b99e6e29a8132f0005d5e237bec51';refused('same_version_new_commit_rejected_despite_same_schema',h)
for key in r.COUNTS:
 h=FakeHost();h.h.pop(key);refused('missing_'+key,h)
for value in [None,True,'false']:
 h=FakeHost();h.h['has_active_environments']=value;refused('environment_state_'+str(value),h)
h=FakeHost();h.httpFailure=True;refused('unavailable_health_does_not_stop',h)
h=FakeHost();h.h['active_task_count']=1;refused('known_busy_state_does_not_stop',h)
h=FakeHost();h.children=[{'pid':1_000_099}];refused('unknown_child_process_does_not_stop',h)
h=FakeHost();h.h['pid']=2_000_001;refused('identity_changed_does_not_stop',h)
h=FakeHost();h.stopFailure=True
try:launch(h)
except TimeoutError:pass
check('shutdown_failure_has_no_force_or_start_fallback',h.calls==['mark_in_memory','shutdown_fake'],calls=h.calls)
h=FakeHost(matched=True);h.h['cli_version']='0.18.1';h.h['cli_commit']='future'
check('future_version_matched_env_can_still_be_reused',not launch(h)['recovered'] and h.calls==['open_fake'])
h=FakeHost();h.h['cli_version']='0.17.4';h.startFailure=True
try:launch(h)
except FileNotFoundError:pass
check('counterexample_replacement_cli_failure_occurs_after_old_idle_stop',h.calls==['mark_in_memory','shutdown_fake','start_fake'],real_task_involved=False)
h=FakeHost();h.race=True;res=launch(h)
check('counterexample_reproduces_check_then_stop_race',h.stoppedWhileBusy and res['recovered'],health_samples_before_stop=4,simulated_task_started_after_last_snapshot=True,real_task_involved=False)
result={'installed_module_read_only':True,'only_in_memory_fake_operations':True,'checks':checks,'race_is_a_confirmed_limitation_not_a_safety_pass':True}
(ROOT/'recovery-validation.json').write_text(json.dumps(result,ensure_ascii=False,indent=2));print(json.dumps(result,ensure_ascii=False))
