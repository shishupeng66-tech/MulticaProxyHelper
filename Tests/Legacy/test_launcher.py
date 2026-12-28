"""No real Multica, launchctl, open, VPN, model or external network is used."""
import contextlib, importlib.util, io, json, os, pathlib, socket, subprocess, unittest
from unittest.mock import patch
ROOT=pathlib.Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location('bridge',ROOT/'Resources/Legacy/bridge.py')
bridge=importlib.util.module_from_spec(spec);spec.loader.exec_module(bridge)
class Tests(unittest.TestCase):
 def engine(self,cfg=None,app='/Applications/Multica.app'):
  return bridge.load_engine(app, cfg or {'mode':'auto'})
 def discover(self,e,system='',env=None):
  with patch.dict(os.environ,env or {},clear=True),patch.object(e,'command',return_value=system):return e.discover()
 def test_exact_legacy_integrity(self):
  import hashlib
  self.assertEqual(hashlib.sha256((ROOT/'Resources/Legacy/network_runtime.py').read_bytes()).hexdigest(),bridge.LEGACY_SHA256)
 def test_auto_direct_no_configuration(self):
  env,meta,p=self.discover(self.engine());self.assertFalse(p);self.assertIn('100.64.0.0/10',env['NO_PROXY'])
 def test_auto_different_ports_software_independent(self):
  for port in (int(socket.getservbyname('http')),8877,49199):
   with patch('socket.create_connection'):
    env,_,_=self.discover(self.engine(),f' HTTPEnable : 1\n HTTPProxy : 127.0.0.1\n HTTPPort : {port}\n')
   self.assertEqual(env['HTTPS_PROXY'],f'http://127.0.0.1:{port}')
 def test_inherited_priority_matches_original(self):
  with patch('socket.create_connection'):
   env,_,_=self.discover(self.engine(),' HTTPEnable : 1\n HTTPProxy : localhost\n HTTPPort : 7777\n',{'http_proxy':'http://localhost:8888'})
  self.assertEqual(env['http_proxy'],'http://localhost:8888')
 def test_unready_proxy_never_falls_back(self):
  with patch('socket.create_connection',side_effect=OSError):
   with self.assertRaisesRegex(RuntimeError,'端口不可达'):
    self.discover(self.engine({'mode':'manual','http_proxy':'http://localhost:33221'}))
 def test_pac_requires_manual(self):
  with self.assertRaisesRegex(RuntimeError,'PAC'):self.discover(self.engine(),' ProxyAutoConfigEnable : 1\n')
 def test_authenticated_proxy_rejected_without_echo(self):
  with self.assertRaises(RuntimeError) as error:
   self.discover(self.engine({'mode':'manual','http_proxy':'http://testuser:secret@localhost:1111'}))
  self.assertNotIn('secret',str(error.exception))
 def test_direct_removes_inherited_proxies(self):
  env,_,p=self.discover(self.engine({'mode':'direct'}),env={'HTTP_PROXY':'http://localhost:9999'})
  self.assertNotIn('HTTP_PROXY',env);self.assertFalse(p)
 def test_private_bypass_and_custom_preserved(self):
  env,_,_=self.discover(self.engine({'mode':'direct','extra_no_proxy':'internal.example'}))
  for v in ['localhost','127.0.0.1','::1','.ts.net','100.64.0.0/10','10.0.0.0/8','192.168.0.0/16','internal.example']:self.assertIn(v,env['NO_PROXY'].split(','))
 def launch(self,processes,app='/Applications/Multica.app'):
  e=self.engine(app=app);env={'no_proxy':'localhost','NO_PROXY':'localhost'}
  results={'processes':processes}
  run=patch.object(e.subprocess,'run');r=run.start();self.addCleanup(run.stop)
  with patch.object(e,'discover',return_value=(env,{'source':'test'},{})),patch.object(e,'health',return_value=results),patch.object(e.time,'sleep'),contextlib.redirect_stdout(io.StringIO()):
   e.main()
  return r
 def test_missing_daemon_never_reports_success(self):
  with self.assertRaisesRegex(RuntimeError,'缺少进程：daemon'):self.launch({'app':{'network_environment_matches':True}})
 def test_missing_app_never_reports_success(self):
  with self.assertRaisesRegex(RuntimeError,'缺少进程：app'):self.launch({'daemon':{'network_environment_matches':True}})
 def test_both_missing_never_reports_success(self):
  with self.assertRaisesRegex(RuntimeError,'缺少进程'):self.launch({})
 def test_complete_launch_uses_original_env_open(self):
  run=self.launch({x:{'network_environment_matches':True} for x in ['app','daemon']})
  self.assertEqual(run.call_count,1);self.assertIn('--env',run.call_args.args[0]);self.assertTrue(run.call_args.kwargs['check'])
 def test_mismatch_blocks_without_stopping_processes(self):
  with self.assertRaisesRegex(RuntimeError,'网络环境不匹配'):self.launch({'daemon':{'network_environment_matches':False}})
 def test_dynamic_app_prefix(self):
  app='/Users/test staff/Applications/Multica.app';e=self.engine(app=app)
  ps=f'1 {app}/Contents/MacOS/Multica\n2 {app}/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground\n3 /unrelated/Multica.app/Contents/MacOS/Multica'
  with patch.object(subprocess,'check_output',return_value=ps):self.assertEqual(e.processes(),{'app':1,'daemon':2})
 def test_duplicate_daemons_never_silently_select_last(self):
  e=self.engine()
  ps='1 /Applications/Multica.app/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground --profile first\n2 /Applications/Multica.app/Contents/Resources/app.asar.unpacked/resources/bin/multica daemon start --foreground --profile second'
  with patch.object(subprocess,'check_output',return_value=ps):
   with self.assertRaisesRegex(RuntimeError,'多个'):e.processes()
 def test_dynamic_open_target(self):
  e=self.engine(app='/tmp/alternate/Multica.app')
  with patch.object(subprocess,'run') as run:
   e.subprocess.run(['/usr/bin/open','-a',bridge.ORIGINAL_APP,'--env','http_proxy'],check=True,env={})
   self.assertEqual(run.call_args.args[0][2],'/tmp/alternate/Multica.app')
 def test_json_bridge_with_no_targets(self):
  e=self.engine()
  with patch.object(bridge,'load_engine',return_value=e),patch.object(e,'discover',return_value=({'NO_PROXY':'localhost','no_proxy':'localhost'},{'source':'direct'},{})):
   result=bridge.execute({'operation':'describe','config':{}})
  self.assertTrue(result['ok']);self.assertEqual(result['expected']['NO_PROXY'],'localhost')
if __name__=='__main__':unittest.main()
