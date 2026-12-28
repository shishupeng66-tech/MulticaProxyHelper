"""Advisory source-contract audit. Never authorizes production stopping or executes upstream code."""
import pathlib,json,hashlib,re,argparse
P=argparse.ArgumentParser();P.add_argument('--source',type=pathlib.Path,required=True);P.add_argument('--reference',type=pathlib.Path,required=True);P.add_argument('--output',type=pathlib.Path,required=True);args=P.parse_args()
paths=['apps/desktop/src/main/updater.ts','apps/desktop/src/main/daemon-manager.ts','apps/desktop/src/main/daemon-spawn-env.ts','apps/desktop/src/main/update-install-gate.ts','apps/desktop/src/main/daemon-profile.ts','apps/desktop/src/main/main-app.ts','server/internal/cli/config.go','server/internal/daemon/config.go','server/internal/daemon/health.go','server/internal/daemon/auto_update.go','server/internal/daemon/daemon.go','server/cmd/multica/cmd_config.go','server/cmd/multica/cmd_daemon.go','server/cmd/multica/cmd_daemon_autostart.go','server/cmd/multica/cmd_daemon_autostart_darwin.go']
files=[]
for p in paths:
 current=args.source/p;ref=args.reference/p
 files.append({'path':p,'present':current.exists(),'sha256':hashlib.sha256(current.read_bytes()).hexdigest() if current.exists() else None,'same_as_reference':current.exists() and ref.exists() and current.read_bytes()==ref.read_bytes()})
def body(path,name):
 s=(args.source/path).read_text();start=s.find('func '+name+'(')
 if start<0:return ''
 end=s.find('\nfunc ',start+5)
 return s[start:] if end<0 else s[start:end]
health=(args.source/'server/internal/daemon/health.go').read_text()
keys=['active_task_count','running_task_count','resource_wait_task_count','pending_terminal_report_count','has_active_environments','pid','profile','cli_version','cli_commit']
stop=body('server/internal/daemon/health.go','(d *Daemon) shutdownHandler')
# This is a review signal, never a proof that changed code is safe.
signals={'expected_health_fields_declared':all('json:"'+k+'"' in health or 'json:"'+k+',omitempty"' in health for k in keys),'shutdown_handler_calls_cancelFunc':'cancelFunc' in stop,'shutdown_handler_contains_claim_barrier':'trySetClaimBarrier' in stop or 'claimMu' in stop,'persistent_proxy_key_in_cli_whitelist':False}
cli=(args.source/'server/cmd/multica/cmd_config.go').read_text();m=re.search(r'configSetSupportedKeys\s*=\s*\[\]string\{(.*?)\n\}',cli,re.S)
if m:signals['persistent_proxy_key_in_cli_whitelist']=any('proxy' in x.lower() for x in re.findall(r'"([^"]+)"',m[1]))
result={'advisory_only':True,'production_auto_stop_approved':False,'all_monitored_sources_same_as_reference':all(x['same_as_reference'] for x in files),'signals':signals,'files':files,'release_gate':'Source changes or protocol changes require human review and disposable macOS VM tests. Matching files alone do not approve a release.'}
args.output.write_text(json.dumps(result,indent=2));print(json.dumps({k:v for k,v in result.items() if k!='files'}))
