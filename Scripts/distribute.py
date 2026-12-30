"""Build the same drag-to-Applications distribution layout used by build 5."""
from pathlib import Path
import json, shutil, subprocess, sys, plistlib
r=Path(__file__).resolve().parents[1]
out=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else r/'build/releases'
out.mkdir(parents=True,exist_ok=True)
stage=r/'build/distribution-stage'
if stage.exists():shutil.rmtree(stage)
stage.mkdir()
app=r/'build/Multica Proxy Helper.app'
info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
assert info['CFBundleVersion']=='7'
shutil.copytree(app,stage/app.name,symlinks=True)
(stage/'Applications').symlink_to('/Applications')
docs=stage/'安装与验收说明';docs.mkdir()
shutil.copy2(r/'Docs/Build7-install.txt',docs/'安装与回滚说明.txt')
shutil.copy2(r/'Docs/0.1.0-build7-兼容验收.md',docs/'故障定位与验收报告.md')
(stage/'.background').mkdir()
subprocess.run(['/usr/bin/xcrun','swift',str(r/'Scripts/draw-background.swift'),str(stage/'.background/background.png')],check=True)
working=r/'build/build7-layout.dmg'
if working.exists():working.unlink()
volume='MPH 0.1.0 Build 7'
subprocess.run(['/usr/bin/hdiutil','create','-volname',volume,'-srcfolder',str(stage),'-format','UDRW',str(working)],check=True,stdout=subprocess.DEVNULL)
obj=plistlib.loads(subprocess.check_output(['/usr/bin/hdiutil','attach','-nobrowse','-plist',str(working)]))
entity=next(x for x in obj['system-entities'] if 'mount-point' in x)
mount=Path(entity['mount-point']);device=entity['dev-entry']
try:
 sys.path.insert(0,str(r/'Scripts/packaging-libs'))
 from ds_store import DSStore
 from mac_alias import Alias
 alias=Alias.for_file(str(mount/'.background/background.png')).to_bytes()
 assert b'/Users/' not in alias
 with DSStore.open(str(mount/'.DS_Store'),'w+') as d:
  d['.']['icvl']=('type','icnv');d['.']['vSrn']=('long',1)
  d['.']['bwsp']={'ShowStatusBar':False,'ShowPathbar':False,'ShowToolbar':False,'ShowTabView':False,'ShowSidebar':False,'ContainerShowSidebar':False,'WindowBounds':'{{180, 120}, {620, 472}}','SidebarWidth':0}
  d['.']['icvp']={'viewOptionsVersion':1,'backgroundColorRed':1.0,'backgroundColorGreen':1.0,'backgroundColorBlue':1.0,'scrollPositionX':0.0,'scrollPositionY':0.0,'backgroundType':2,'backgroundImageAlias':alias,'iconSize':80.0,'textSize':12.0,'gridOffsetX':0.0,'gridOffsetY':0.0,'gridSpacing':100.0,'arrangeBy':'none','showIconPreview':True,'showItemInfo':False,'labelOnBottom':True}
  for name,position in [(app.name,(165,175)),('Applications',(455,175)),('安装与验收说明',(310,375))]:d[name]['Iloc']=position
 subprocess.run(['/usr/bin/codesign','--verify','--strict','--deep',str(mount/app.name)],check=True)
finally:
 subprocess.run(['/usr/bin/hdiutil','detach',device],check=True,stdout=subprocess.DEVNULL)
dmg=out/'Multica-Proxy-Helper-0.1.0-build7.dmg'
if dmg.exists():dmg.unlink()
subprocess.run(['/usr/bin/hdiutil','convert',str(working),'-format','UDZO','-imagekey','zlib-level=9','-o',str(dmg)],check=True,stdout=subprocess.DEVNULL)
subprocess.run(['/usr/bin/hdiutil','verify',str(dmg)],check=True,stdout=subprocess.DEVNULL)
print(str(dmg))
