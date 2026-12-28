import pathlib,tempfile,subprocess,plistlib,json,os,time
ROOT=pathlib.Path(__file__).resolve().parent
lab=pathlib.Path(tempfile.mkdtemp(prefix='launch-lab-',dir=ROOT));output=lab/'observations.jsonl'
exe=lab/'toy'
subprocess.run(['/usr/bin/xcrun','swiftc',str(ROOT/'toy_process.swift'),'-o',str(exe)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
apps=[]
for n,persistent in [(1,False),(2,True)]:
 app=lab/('MPH Research Toy '+str(n)+'.app');b=app/'Contents/MacOS';b.mkdir(parents=True)
 import shutil
 shutil.copy2(exe,b/'Toy')
 info={'CFBundleIdentifier':'org.mph.research.isolated.'+lab.name.replace('-','.')+'.'+str(n),'CFBundleName':'MPH Research Toy '+str(n),'CFBundleExecutable':'Toy','CFBundlePackageType':'APPL','CFBundleVersion':'1','LSUIElement':True,'MPHResearchOutput':str(output)}
 if persistent:info['LSEnvironment']={'MPH_RESEARCH_PLIST':'only-this-toy-app'}
 (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
 subprocess.run(['/usr/bin/codesign','--force','--sign','-',str(app)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 apps.append(app)
clean={'HOME':str(pathlib.Path.home()),'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','LANG':'en_US.UTF-8'}
marker=dict(clean,MPH_RESEARCH_SCOPE='isolated-proxy-policy',HTTPS_PROXY='http://127.0.0.1:45678')
checks=[]
def case(name,args,env,expect_scope,expect_plist=False):
 if output.exists():output.unlink()
 subprocess.run(args,env=env,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=15)
 for _ in range(40):
  rows=[json.loads(x) for x in output.read_text().splitlines()] if output.exists() else []
  if len(rows)==3:break
  time.sleep(.05)
 ok=len(rows)==3 and {x['role'] for x in rows}=={'desktop','daemon','runtime'} and all(x['scopeMarkerMatches']==expect_scope and x['plistMarkerMatches']==expect_plist for x in rows)
 if expect_scope:ok=ok and all(x['proxyMarkerMatches'] for x in rows)
 checks.append({'name':name,'passed':ok,'rows':rows});assert ok,name
case('explicit_parent_env_inherits_through_three_processes',[str(apps[0]/'Contents/MacOS/Toy')],marker,True)
case('shell_open_on_this_host_inherits_caller_environment',['/usr/bin/open','-W','-n','-a',str(apps[0])],marker,True)
case('clean_launcher_without_explicit_env_loses_proxy_markers',['/usr/bin/open','-W','-n','-a',str(apps[0])],clean,False)
case('mph_style_open_env_reaches_all_descendants',['/usr/bin/open','-W','-n','-a',str(apps[0]),'--env','MPH_RESEARCH_SCOPE=isolated-proxy-policy','--env','HTTPS_PROXY=http://127.0.0.1:45678'],clean,True)
case('toy_bundle_lsenvironment_is_persistent_and_local',['/usr/bin/open','-W','-n','-a',str(apps[1])],clean,False,True)
case('direct_binary_ignores_bundle_lsenvironment',[str(apps[1]/'Contents/MacOS/Toy')],clean,False,False)
case('other_toy_bundle_does_not_receive_plist_marker',['/usr/bin/open','-W','-n','-a',str(apps[0])],clean,False,False)
result={'real_multica_launched':False,'real_proxy_modified':False,'checks':checks}
(ROOT/'launch-validation.json').write_text(json.dumps(result,indent=2));print(json.dumps(result))
