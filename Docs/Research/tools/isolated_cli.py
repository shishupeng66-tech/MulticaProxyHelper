"""Runs only config/autostart RENDERING in a temporary HOME with a stub launchctl.
No real launchd registration, no daemon start/stop, no credentials, no network requests.
"""
import pathlib,tempfile,subprocess,json,plistlib,os,hashlib
ROOT=pathlib.Path(__file__).resolve().parent
LAB=pathlib.Path(tempfile.mkdtemp(prefix='cli-lab-',dir=ROOT))
HOME=LAB/'home';HOME.mkdir();(LAB/'bin').mkdir();(LAB/'tmp').mkdir()
CLI='/Applications/Multica.app/Contents/Resources/app.asar.unpacked/resources/bin/multica'
# Do not run future binary candidates on the stable host: inspect them in a VM.
assert hashlib.sha256(pathlib.Path(CLI).read_bytes()).hexdigest()=='0072193d0ac8b1cd6260f60d43f54e492b2b8f0e0e50f49dc7304ee514b860da', 'Unreviewed CLI binary; use a disposable macOS VM for a new version'
log=LAB/'launchctl-stub.log'
stub=LAB/'bin/launchctl';stub.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> '+"'"+str(log)+"'"+'\nexit 0\n');stub.chmod(0o755)
env={'HOME':str(HOME),'PATH':str(LAB/'bin')+':/usr/bin:/bin:/usr/sbin:/sbin','TMPDIR':str(LAB/'tmp'),'LANG':'en_US.UTF-8','HTTP_PROXY':'http://127.0.0.1:45678','HTTPS_PROXY':'http://127.0.0.1:45678','NO_PROXY':'localhost,127.0.0.1'}
checks=[]
def record(name,ok,**meta):
 checks.append({'name':name,'passed':bool(ok),**meta});assert ok,name

def run(args):
 # Explicit allowlist excludes lifecycle, login, update, server and task commands.
 assert args[:2] in [['config','set'],['config','show'],['daemon','autostart']]
 if args[:2]==['daemon','autostart']:assert args[2]=='enable'
 return subprocess.run([CLI,'--profile','mph-research-isolated']+args,env=env,cwd=LAB,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=10)

p=run(['config','set','poll_interval','11s']);record('known_profile_setting_accepted',p.returncode==0)
f=HOME/'.multica/profiles/mph-research-isolated/config.json'
record('config_written_only_under_temporary_home',f.exists() and json.loads(f.read_text()).get('poll_interval')=='11s')
for key in ['http_proxy','https_proxy','all_proxy','no_proxy','proxy_url','env_file']:
 p=run(['config','set',key,'http://127.0.0.1:45678'])
 record('unsupported_persistent_'+key,p.returncode!=0 and any(w in p.stderr.lower() for w in ['unsupported','unknown key','unknown config']),exit_code=p.returncode)
raw=json.loads(f.read_text());raw['https_proxy']='http://127.0.0.1:45678';f.write_text(json.dumps(raw))
p=run(['config','show']);record('arbitrary_json_proxy_not_exposed_as_supported_setting',p.returncode==0 and 'https_proxy:' not in p.stdout.lower())
# The absence of a .env loader is also checked in source; this is the CLI boundary only.
(HOME/'.multica/.env').write_text('MULTICA_AGENT_RUNTIME_NAME=MPH_DOTENV_SENTINEL\n')
p=run(['config','show']);record('dotenv_not_loaded_by_cli_config_reader','MPH_DOTENV_SENTINEL' not in p.stdout)
p=run(['daemon','autostart','enable']);record('official_autostart_rendered_with_stub_launchctl',p.returncode==0)
files=list((HOME/'Library/LaunchAgents').glob('*.plist'));record('one_sandbox_plist',len(files)==1)
plist=plistlib.loads(files[0].read_bytes());keys=sorted(plist.get('EnvironmentVariables',{}))
record('official_login_entry_does_not_persist_proxy_env',not any('proxy' in k.lower() for k in keys),environment_keys=keys)
record('official_login_entry_persists_path','PATH' in keys)
plist['EnvironmentVariables']['HTTPS_PROXY']='http://127.0.0.1:45678';files[0].write_bytes(plistlib.dumps(plist))
p=run(['daemon','autostart','enable']);regenerated=plistlib.loads(files[0].read_bytes())
record('official_refresh_removes_manual_proxy_addition',p.returncode==0 and 'HTTPS_PROXY' not in regenerated['EnvironmentVariables'])
calls=log.read_text().splitlines();record('only_stub_enable_calls_no_real_registration',len(calls)==2 and all(x.startswith('enable gui/') for x in calls),stub_calls=len(calls))
result={'lab':'temporary HOME and intercepted launchctl','real_daemon_started':False,'real_launchd_modified':False,'checks':checks}
(ROOT/'cli-validation.json').write_text(json.dumps(result,ensure_ascii=False,indent=2));print(json.dumps(result,ensure_ascii=False))
