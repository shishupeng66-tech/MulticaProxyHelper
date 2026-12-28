"""State-machine acceptance: never touches real apps, profiles or tasks."""
import contextlib, copy, importlib.util, pathlib, unittest, tempfile, json, types
from unittest.mock import patch
P=pathlib.Path(__file__).resolve().parents[2]/'Resources/Legacy/recovery.py'
s=importlib.util.spec_from_file_location('recovery',P); r=importlib.util.module_from_spec(s);s.loader.exec_module(r)
ENV={'HTTP_PROXY':'http://localhost:7890','NO_PROXY':'localhost'}
def record(pid=21, good=False):
 return dict(pid=pid,started='time',path='/Applications/Multica.app/Contents/bin/multica',profile='desktop-test',proxy=ENV.copy() if good else {})
def health(p):
 return dict(pid=p['pid'],profile=p['profile'],status='running',os='darwin',launched_by='desktop',cli_version='0.18.0',cli_commit=r.COMMIT,has_active_environments=False,**{k:0 for k in r.COUNTS})
class Host:
 def __init__(self,app=False,bad_app=False,good=False):
  self.d=record(good=good);self.a=record(20,not bad_app) if app else None
  self.h=health(self.d);self.events=[];self.calls=[];self.children=[];self.checked=0;self.at_check=None
  self.marked=False;self.shutdown_fails=False;self.stop_sticks=False;self.bad_start=False;self.replaced=False
 def lock(self):return contextlib.nullcontext()
 def snapshot(self):return dict(apps=[self.a] if self.a else [],daemons=[self.d] if self.d else [],children=self.children)
 def health(self,p):
  self.checked+=1
  if self.at_check:self.at_check(self)
  return copy.deepcopy(self.h)
 def mark_attempt(self,p):
  if self.marked:r.refuse('重复修复')
  self.marked=True
 def shutdown(self,p):
  self.calls.append('shutdown')
  if self.shutdown_fails:raise OSError('failed')
  if self.replaced:self.d=record(32);return
  if not self.stop_sticks:self.d=None
 def start_daemon(self,p,env):self.calls.append('start');self.d=record(22,not self.bad_start);self.h=health(self.d)
 def open_app(self,env):self.calls.append('open');self.a=record(20,True)
 def quit_app(self):self.calls.append('quit');self.a=None
class Tests(unittest.TestCase):
 def launch(self,h):
  with patch.object(r.time,'sleep'):return r.launch(h,ENV,list(ENV))
 def blocked(self,h):
  with self.assertRaises((RuntimeError,OSError)):self.launch(h)
  self.assertNotIn('shutdown',h.calls);self.assertNotIn('start',h.calls)
 def test_daemon_cli_argument_forms(self):
  for args in [['multica','daemon','start','--foreground','--profile','x'],['multica','--profile=x','daemon','start','--foreground'],['multica','--profile','x','daemon','start']]:self.assertTrue(r.daemon_command(args))
  for args in [['multica','daemon','stop'],['multica','agent','start'],['multica','--profile','daemon','agent','start']]:self.assertFalse(r.daemon_command(args))
 def test_official_update_orphan_recovers(self):
  h=Host();result=self.launch(h);self.assertTrue(result['recovered']);self.assertEqual(h.calls,['shutdown','start','open'])
 def test_legacy_0174_idle_daemon_recovers(self):
  h=Host();h.h['cli_version']='0.17.4';h.h.pop('cli_commit',None)
  self.assertTrue(self.launch(h)['recovered'])
 def test_update_relaunch_bad_app_quits_normally(self):
  h=Host(app=True,bad_app=True);self.launch(h);self.assertEqual(h.calls,['quit','shutdown','start','open'])
 def test_three_launches_reuse_process(self):
  h=Host();results=[self.launch(h) for _ in range(3)];self.assertEqual(h.calls.count('shutdown'),1);self.assertEqual(h.calls.count('start'),1);self.assertEqual({v['daemonPID'] for v in results},{22})
 def test_each_active_counter_blocks(self):
  for k in r.COUNTS:
   h=Host();h.h[k]=1;self.blocked(h)
 def test_each_missing_counter_blocks(self):
  for k in r.COUNTS:
   h=Host();del h.h[k];self.blocked(h)
 def test_invalid_counter_types(self):
  for value in [False,None,'0',-1,0.0]:
   h=Host();h.h['active_task_count']=value;self.blocked(h)
 def test_environment_unknown_and_busy(self):
  for value in [None,True,0,'false']:
   h=Host();h.h['has_active_environments']=value;self.blocked(h)
 def test_unknown_version_and_commit(self):
  for key in ['cli_version','cli_commit']:
   h=Host();h.h[key]='unknown';self.blocked(h)
 def test_identity_pid_profile_os_launch_owner(self):
  for key in ['pid','profile','os','launched_by','status']:
   h=Host();h.h[key]='wrong';self.blocked(h)
 def test_runtime_child_blocks(self):
  h=Host();h.children=[{'pid':100}];self.blocked(h)
 def test_race_task_starts_at_final_check(self):
  h=Host()
  def race(host):
   if host.checked==4:host.h['active_task_count']=1
  h.at_check=race;self.blocked(h)
 def test_maintenance_blocks(self):
  for k in ['repo_maintenance_active','repo_checkout_waiters','failed_terminal_report_count']:
   h=Host();h.h[k]=1;self.blocked(h)
 def test_shutdown_failure_never_forces_or_restarts(self):
  h=Host();h.shutdown_fails=True
  with self.assertRaises(OSError):self.launch(h)
  self.assertEqual(h.calls,['shutdown'])
 def test_slow_stop_no_second_stop_or_start(self):
  h=Host();h.stop_sticks=True
  with self.assertRaises(RuntimeError):self.launch(h)
  self.assertEqual(h.calls,['shutdown'])
 def test_daemon_replaced_during_stop(self):
  h=Host();h.replaced=True
  with self.assertRaises(RuntimeError):self.launch(h)
  self.assertEqual(h.calls,['shutdown'])
 def test_failed_inheritance_no_retry_loop(self):
  h=Host();h.bad_start=True
  with self.assertRaises(RuntimeError):self.launch(h)
  self.assertEqual(h.calls.count('start'),1)
  with self.assertRaises(RuntimeError):self.launch(h)
  self.assertEqual(h.calls.count('shutdown'),1)
 def test_healthy_busy_daemon_is_reused(self):
  h=Host(app=True,good=True);h.h['active_task_count']=1
  result=self.launch(h);self.assertFalse(result['recovered']);self.assertEqual(h.calls,['open'])
 def test_unknown_state_never_opens_or_quits_app(self):
  h=Host(app=True,bad_app=True);h.h['has_active_environments']=None;self.blocked(h);self.assertEqual(h.calls,[])

class HostBoundaryTests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
  self.root=pathlib.Path(self.tmp.name)
  self.h=r.MacHost('/Applications/Multica.app',types.SimpleNamespace(KEYS=list(ENV)))
  self.h.root=self.root/'helper';self.h.profiles=self.root/'profiles';self.h.root.mkdir()
  self.p=record();self.profile=self.h.profiles/self.p['profile'];self.profile.mkdir(parents=True)
  self.file=self.profile/'daemon.port';self.file.write_text(json.dumps({'pid':21,'port':20329}))
 def test_port_pid_mismatch_and_invalid_port(self):
  for value in [{'pid':22,'port':20329},{'pid':21,'port':80},{'pid':21,'port':'20329'}]:
   self.file.write_text(json.dumps(value))
   with self.assertRaises(RuntimeError):self.h.port(self.p)
 def test_port_symlink_rejected(self):
  target=self.root/'other';self.file.rename(target);self.file.symlink_to(target)
  with self.assertRaises(RuntimeError):self.h.port(self.p)
 def test_cross_process_lock_excludes_second_launch(self):
  with self.h.lock():
   with self.assertRaises(RuntimeError):self.h.lock()
  with self.h.lock():pass
 def test_cooldown_persists_after_adapter_restart(self):
  self.h.mark_attempt(self.p)
  other=r.MacHost('/Applications/Multica.app',types.SimpleNamespace(KEYS=[]));other.root=self.h.root
  with self.assertRaises(RuntimeError):other.mark_attempt(self.p)
  with self.assertRaises(RuntimeError):other.mark_attempt(record(22))
 def test_explicit_retry_allowed_after_cooldown(self):
  self.h.mark_attempt(self.p)
  state=self.h.root/'recovery-state.json';obj=json.loads(state.read_text());obj['time']-=600;state.write_text(json.dumps(obj))
  self.h.mark_attempt(self.p)
  with self.assertRaises(RuntimeError):self.h.mark_attempt(record(22))
 def test_listener_owner_failure_never_calls_http(self):
  with patch.object(r.subprocess,'check_output',return_value='p22\n'),patch.object(self.h.opener,'open') as http:
   with self.assertRaises(RuntimeError):self.h.request(self.p,'POST','/shutdown')
   http.assert_not_called()
 def test_http_redirects_disabled(self):self.assertIsNone(r.NoRedirect().redirect_request(None,None,None,None,None,None))
if __name__=='__main__':unittest.main()
