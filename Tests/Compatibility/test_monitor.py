"""Synthetic source fixtures only. No upstream code or live network is executed."""
import copy
import hashlib
import importlib.util
import io
import json
import pathlib
import sys
import tempfile
import unittest
import urllib.error
from unittest.mock import patch
ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'Scripts/Compatibility'))
import monitor as m


def blob(body):
    return hashlib.sha1(b'blob '+str(len(body)).encode()+b'\0'+body).hexdigest()


class FakeClient:
    def __init__(self):
        self.tag = 'v0.19.1';self.commit = 'a'*40;self.failure = None
        self.bodies = {path: ('fixture '+path).encode() for path in m.FILES}
        self.bodies['server/internal/daemon/health.go'] = (' '.join('json:"'+key+'"' for key in m.HEALTH_KEYS)+' "/shutdown"').encode()
    def release(self, tag=None):
        if self.failure:raise m.CheckError(self.failure)
        return {'tag_name':m.valid_tag(tag or self.tag),'selection':'explicit-tag' if tag else 'latest-stable'}
    def resolve(self, tag):return self.commit
    def tree(self, commit):
        return m.select_tree([dict(path=p,sha=blob(b),mode='100644',type='blob') for p,b in self.bodies.items()])
    def source(self, commit, path):return self.bodies[path]


class MonitorTests(unittest.TestCase):
    def setUp(self):
        self.client = FakeClient()
        data,_ = m.snapshot(self.client,self.client.commit)
        self.reference = m.reference_proposal(self.client.tag,self.client.commit,data)
        self.reference['review_status']='reviewed-source-reference'
    def run_check(self):return m.check(self.client,self.reference)
    def test_exact_reference_is_advisory(self):
        report,proposal=self.run_check()
        self.assertEqual(report['status'],'reference-match');self.assertFalse(report['production_auto_stop_approved'])
        self.assertTrue(proposal['review_status'].startswith('UNREVIEWED'))
    def test_new_version_same_sources_requires_review(self):
        self.client.tag='v0.19.2';self.client.commit='b'*40
        report,_=self.run_check();self.assertEqual(report['status'],'review-required');self.assertEqual(report['monitored_changes'],[])
    def test_same_version_new_commit_requires_review(self):
        self.client.commit='b'*40
        self.assertEqual(self.run_check()[0]['status'],'review-required')
    def test_key_source_change_reported(self):
        self.client.tag='v0.19.2';self.client.commit='b'*40
        self.client.bodies['server/internal/daemon/health.go']+=b' changed'
        report,_=self.run_check();self.assertEqual(report['contract_changes'],[{'path':'server/internal/daemon/health.go','change':'modified'}])
    def test_added_lifecycle_file_detected(self):
        self.client.commit='b'*40;self.client.bodies['server/internal/daemon/new-start.go']=b'new'
        self.assertIn({'path':'server/internal/daemon/new-start.go','change':'added'},self.run_check()[0]['monitored_changes'])
    def test_deleted_health_file_requires_review(self):
        self.client.commit='b'*40;del self.client.bodies['server/internal/daemon/health.go']
        report,_=self.run_check();self.assertEqual(report['status'],'review-required')
        self.assertIn('server/internal/daemon/health.go',report['missing_contract_files'])
    def test_dependency_and_mode_changes_detected(self):
        self.client.commit='b'*40;self.client.bodies['pnpm-lock.yaml']=b'new lock'
        self.assertIn({'path':'pnpm-lock.yaml','change':'added'},self.run_check()[0]['monitored_changes'])
        self.assertTrue(m.changes({'file':{'mode':'100644'}},{'file':{'mode':'100755'}}))
    def test_unmonitored_file_is_not_claimed_as_reviewed(self):
        self.client.bodies['unrelated/readme.txt']=b'new'
        self.assertEqual(self.run_check()[0]['monitored_changes'],[])
    def test_same_pinned_identity_different_content_inconclusive(self):
        self.client.bodies['server/internal/daemon/health.go']+=b'changed'
        self.assertEqual(self.run_check()[0]['error_code'],'pinned_reference_content_mismatch')
    def test_field_names_are_hints_never_approval(self):
        self.client.commit='b'*40;self.client.bodies['server/internal/daemon/health.go']=b'unknown'
        report,_=self.run_check();self.assertFalse(report['signals']['health_field_declarations_present'])
        self.assertFalse(report['production_auto_stop_approved'])
    def test_network_failure_does_not_reuse_success(self):
        self.client.failure='network_or_tls_unavailable';report,proposal=self.run_check()
        self.assertEqual(report['status'],'inconclusive');self.assertIsNone(proposal)
    def test_new_proxy_key_only_prompts_review(self):
        self.client.commit='b'*40;self.client.bodies['server/cmd/multica/cmd_config.go']=b'"daemon_proxy"'
        report,_=self.run_check();self.assertTrue(report['signals']['proxy_named_cli_key_seen']);self.assertFalse(report['production_auto_stop_approved'])
    def test_reference_not_modified(self):
        before=copy.deepcopy(self.reference);self.run_check();self.assertEqual(self.reference,before)
    def test_bad_tags_are_rejected(self):
        for tag in ['../main','https://evil.example','v1\nmore','main','v1.2.3/branch','v'+'1'*100]:
            with self.subTest(tag=tag),self.assertRaises(m.CheckError):m.valid_tag(tag)
    def test_path_traversal_and_control_characters_rejected(self):
        for path in ['../outside','/absolute','a/../b','a\\b','a//b','a\nfile']:
            with self.subTest(path=path),self.assertRaises(m.CheckError):m.valid_path(path)
    def test_duplicate_or_empty_tree_rejected(self):
        entry=dict(path=m.FILES[0],sha='a'*40,type='blob',mode='100644')
        for entries in [[entry,entry],[],None]:
            with self.assertRaises(m.CheckError):m.select_tree(entries)
    def test_symlinked_contract_never_read(self):
        tree=self.client.tree(self.client.commit);tree[m.FILES[0]]['mode']='120000'
        with patch.object(self.client,'tree',return_value=tree),self.assertRaises(m.CheckError):m.snapshot(self.client,self.client.commit)
    def test_download_blob_mismatch_rejected(self):
        with patch.object(self.client,'source',return_value=b'wrong'),self.assertRaises(m.CheckError):m.snapshot(self.client,self.client.commit)
    def test_reference_proposal_cannot_be_used_without_review(self):
        _,proposal=self.run_check()
        with tempfile.TemporaryDirectory() as lab:
            p=pathlib.Path(lab)/'reference.json';p.write_text(json.dumps(proposal))
            with self.assertRaises(m.CheckError):m.load_reference(p)
            p.write_text(json.dumps(self.reference));self.assertEqual(m.load_reference(p),self.reference)
    def test_missing_malformed_or_changed_reference_scope_rejected(self):
        with tempfile.TemporaryDirectory() as lab:
            p=pathlib.Path(lab)/'ref.json'
            with self.assertRaises(m.CheckError):m.load_reference(p)
            for value in ['{}','null','[]','broken',json.dumps(dict(self.reference,watch_files=[]))]:
                p.write_text(value)
                with self.assertRaises(m.CheckError):m.load_reference(p)
    def test_failure_removes_stale_reference_proposal(self):
        good,proposal=self.run_check()
        with tempfile.TemporaryDirectory() as lab:
            output=pathlib.Path(lab);m.write_report(output,good,proposal)
            self.client.failure='github_access_or_rate_limit';report,_=self.run_check();m.write_report(output,report)
            self.assertFalse((output/'candidate-reference.json').exists())
            self.assertIn('inconclusive',(output/'SUMMARY.md').read_text())
    def test_report_escapes_upstream_markup(self):
        report,_=self.run_check();report['monitored_changes']=[dict(path='a|<script>`',change='added')]
        rendered=m.markdown(report);self.assertNotIn('<script>',rendered);self.assertIn('&#124;',rendered)


class ClientTests(unittest.TestCase):
    def setUp(self):
        self.client=m.Client('not-a-real-token')
        sleep=patch.object(m.time,'sleep');sleep.start();self.addCleanup(sleep.stop)
    def test_redirects_disabled(self):self.assertIsNone(m.NoRedirect().redirect_request(None,None,None,None,None,None))
    def test_untrusted_host_refused(self):
        for url in ['http://api.github.com/a','https://api.github.com.evil.example/a','https://evil.example/a']:
            with self.assertRaises(m.CheckError):self.client.read(url)
    def response(self,body):
        result=io.BytesIO(body);result.status=200;return result
    def test_auth_header_only_sent_to_github_api(self):
        with patch.object(self.client.opener,'open',side_effect=[self.response(b'{}'),self.response(b'raw')]) as call:
            self.client.read(m.API+'/releases/latest');self.client.read(m.RAW+'/a/file')
            self.assertIn('Authorization',dict(call.call_args_list[0].args[0].header_items()))
            self.assertNotIn('Authorization',dict(call.call_args_list[1].args[0].header_items()))
    def test_rate_limit_redacts_response_and_token(self):
        error=urllib.error.HTTPError(m.API,403,'SENSITIVE PAYLOAD',{},None)
        with patch.object(self.client.opener,'open',side_effect=error),self.assertRaises(m.CheckError) as caught:self.client.read(m.API)
        self.assertEqual(str(caught.exception),'github_access_or_rate_limit')
    def test_network_error_redacted(self):
        with patch.object(self.client.opener,'open',side_effect=OSError('private address')),self.assertRaises(m.CheckError) as caught:self.client.read(m.API)
        self.assertEqual(str(caught.exception),'network_or_tls_unavailable')
    def test_transient_network_failure_has_one_bounded_retry(self):
        with patch.object(self.client.opener,'open',side_effect=[OSError('transient'),self.response(b'ok')]) as call:
            self.assertEqual(self.client.read(m.API),b'ok');self.assertEqual(call.call_count,2)
        with patch.object(self.client.opener,'open',side_effect=OSError('persistent')) as call:
            with self.assertRaises(m.CheckError):self.client.read(m.API)
            self.assertEqual(call.call_count,2)
    def test_oversized_response_refused(self):
        with patch.object(self.client.opener,'open',return_value=self.response(b'12345')),self.assertRaises(m.CheckError):self.client.read(m.API,limit=4)
    def test_annotated_tag_is_peeled_to_commit(self):
        replies=[{'ref':'refs/tags/v0.19.1','object':{'sha':'a'*40,'type':'tag'}},{'sha':'a'*40,'object':{'sha':'b'*40,'type':'commit'}}]
        with patch.object(self.client,'json',side_effect=replies):self.assertEqual(self.client.resolve('v0.19.1'),'b'*40)
    def test_tag_cycle_or_wrong_reference_refused(self):
        replies=[{'ref':'refs/tags/v0.19.1','object':{'sha':'a'*40,'type':'tag'}},{'sha':'a'*40,'object':{'sha':'a'*40,'type':'tag'}}]
        with patch.object(self.client,'json',side_effect=replies),self.assertRaises(m.CheckError):self.client.resolve('v0.19.1')
        with patch.object(self.client,'json',return_value={'ref':'refs/tags/other'}),self.assertRaises(m.CheckError):self.client.resolve('v0.19.1')
    def test_truncated_tree_is_inconclusive(self):
        replies=[{'sha':'a'*40,'tree':{'sha':'b'*40}},{'sha':'b'*40,'truncated':True,'tree':[]}]
        with patch.object(self.client,'json',side_effect=replies),self.assertRaises(m.CheckError):self.client.tree('a'*40)
    def test_latest_prerelease_or_draft_refused(self):
        for flag in ['prerelease','draft']:
            item={'tag_name':'v0.19.1','draft':False,'prerelease':False};item[flag]=True
            with patch.object(self.client,'json',return_value=item),self.assertRaises(m.CheckError):self.client.release()
    def test_bad_json_and_object_shape_refused(self):
        for body in [b'not-json',b'[]',b'null']:
            with patch.object(self.client,'read',return_value=body),self.assertRaises(m.CheckError):self.client.json('/release')

if __name__=='__main__':unittest.main()
