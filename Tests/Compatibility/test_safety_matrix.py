"""Run both frozen Build 6 and candidate recovery against synthetic state only."""
import importlib.util
import os
import pathlib
import socket
import subprocess
import sys
import unittest
from unittest.mock import patch
ROOT=pathlib.Path(os.environ.get('MPH_TEST_SOURCE_ROOT') or pathlib.Path(__file__).resolve().parents[2])
spec=importlib.util.spec_from_file_location('mph_matrix_fixture',ROOT/'Tests/Legacy/test_recovery.py')
f=importlib.util.module_from_spec(spec);spec.loader.exec_module(f)
r=f.r

class SafetyMatrix(unittest.TestCase):
    def launch(self,host):
        with patch.object(r.time,'sleep'):return r.launch(host,f.ENV,list(f.ENV))
    def blocked(self,host):
        with self.assertRaises((RuntimeError,OSError,TypeError,ValueError)):self.launch(host)
        self.assertFalse(any(call in host.calls for call in ['shutdown','start','quit','open']),host.calls)
    def test_updated_versions_with_any_busy_counter_never_stop(self):
        identities=[('0.18.0','6fa2e2ea96c54985dc159f4447c918b486f2cd1d'),('0.19.0','f1decae6d078061f91ef6b96245836139eb16ff7'),('0.19.1','54933bffa71faefa01d14655274a40a8cbb6ca2d'),('99.0.0','f'*40)]
        for version,commit in identities:
            for key in r.COUNTS:
                with self.subTest(version=version,key=key):
                    h=f.Host(app=True,bad_app=True);h.h.update(cli_version=version,cli_commit=commit);h.h[key]=1;self.blocked(h)
    def test_missing_or_invalid_task_fields_never_stop(self):
        for key in r.COUNTS:
            for value in [None,False,True,-1,0.0,'0',[],{}]:
                with self.subTest(key=key,value=value):
                    h=f.Host(app=True,bad_app=True);h.h[key]=value;self.blocked(h)
    def test_runtime_names_are_irrelevant_any_descendant_blocks(self):
        for name in ['old-codex','new-codex','unknown-runtime','future-helper']:
            h=f.Host(app=True,bad_app=True);h.children=[{'pid':101,'path':name}];self.blocked(h)
    def test_unknown_identity_never_stops_or_quits(self):
        for key in ['pid','profile','os','status','launched_by','cli_version','cli_commit']:
            h=f.Host(app=True,bad_app=True);h.h[key]=None;self.blocked(h)
    def test_new_version_with_matching_environment_and_busy_task_reused(self):
        h=f.Host(app=True,good=True);h.h.update(cli_version='99.0.0',cli_commit='f'*40,active_task_count=1)
        result=self.launch(h);self.assertFalse(result['recovered']);self.assertEqual(h.calls,['open'])
    def test_task_claim_at_final_check_blocks(self):
        h=f.Host(app=True,bad_app=True)
        def claim(host):
            if host.checked>=4:host.h['active_task_count']=1
        h.at_check=claim;self.blocked(h)
    def test_unknown_children_and_unknown_environment_both_block(self):
        for field in ['has_active_environments','active_tasks']:
            h=f.Host(app=True,bad_app=True);h.h[field]='unrecognized';self.blocked(h)
    def test_api_error_never_falls_back_to_forced_stop(self):
        h=f.Host(app=True,bad_app=True)
        with patch.object(h,'health',side_effect=TimeoutError('fixture API timeout')):self.blocked(h)
    def test_retry_and_three_launches_have_one_recovery(self):
        h=f.Host();results=[self.launch(h) for _ in range(3)]
        self.assertEqual(h.calls.count('shutdown'),1);self.assertEqual(h.calls.count('start'),1)
        self.assertEqual(len({x['daemonPID'] for x in results}),1)
    def test_known_non_atomic_race_is_recorded_as_limitation(self):
        # A counterexample, NOT a claim that the production race is safe.
        h=f.Host();state={'task_claimed_after_snapshot':False,'shutdown_saw_busy':False}
        original_health=h.health;original_shutdown=h.shutdown
        def health(record):
            snapshot=original_health(record)
            if h.checked==4:state['task_claimed_after_snapshot']=True
            return snapshot
        def shutdown(record):
            state['shutdown_saw_busy']=state['task_claimed_after_snapshot'];original_shutdown(record)
        with patch.object(h,'health',side_effect=health),patch.object(h,'shutdown',side_effect=shutdown):self.launch(h)
        self.assertTrue(state['shutdown_saw_busy'],'Counterexample changed; re-audit atomic stop semantics')

class IsolationGuards(unittest.TestCase):
    def test_runner_uses_disposable_home_and_strips_credentials(self):
        if os.environ.get('MPH_ISOLATION_ACTIVE')!='1':self.skipTest('Use run_regression.py to test the runner guards')
        self.assertTrue(pathlib.Path.home().name.startswith('mph-regression-'))
        for key in ['GH_TOKEN','GITHUB_TOKEN','HTTP_PROXY','HTTPS_PROXY','ALL_PROXY']:
            self.assertNotIn(key,os.environ)
    def test_runner_blocks_process_creation(self):
        if os.environ.get('MPH_ISOLATION_ACTIVE')!='1':self.skipTest('Use run_regression.py')
        with self.assertRaisesRegex(RuntimeError,'isolation_forbids'):subprocess.run([sys.executable,'-c','pass'])
    def test_runner_blocks_network_and_signals(self):
        if os.environ.get('MPH_ISOLATION_ACTIVE')!='1':self.skipTest('Use run_regression.py')
        with self.assertRaisesRegex(RuntimeError,'isolation_forbids'):os.kill(os.getpid(),0)
        with socket.socket() as sock:
            with self.assertRaisesRegex(RuntimeError,'isolation_forbids'):sock.connect(('127.0.0.1',9))

if __name__=='__main__':unittest.main()
