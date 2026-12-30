from pathlib import Path
import plistlib,shutil
root=Path(__file__).resolve().parent.parent
for name,identifier,installer in [('Multica Proxy Helper','org.multicaproxyhelper.mac',False),('Multica Proxy Helper 安装器','org.multicaproxyhelper.installer',True)]:
 app=root/'build'/(name+'.app')
 if app.exists():shutil.rmtree(app)
 (app/'Contents/MacOS').mkdir(parents=True);(app/'Contents/Resources').mkdir()
 shutil.copy2(root/'build/bin/MulticaProxyHelper',app/'Contents/MacOS/MulticaProxyHelper')
 info={'CFBundleIdentifier':identifier,'CFBundleName':name,'CFBundleDisplayName':name,'CFBundleExecutable':'MulticaProxyHelper','CFBundleVersion':'7','CFBundleShortVersionString':'0.1.0','CFBundlePackageType':'APPL','LSMinimumSystemVersion':'13.0','LSUIElement':not installer,'NSHighResolutionCapable':True,'MPHInstaller':installer,'NSHumanReadableCopyright':'Internal evaluation build. License selection pending.','NSPrincipalClass':'NSApplication'}
 (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info));(app/'Contents/PkgInfo').write_bytes(b'APPL????')

app=root/'build/Multica Proxy Helper.app'
shutil.copytree(root/'Resources/Legacy',app/'Contents/Resources/Legacy')
for architecture in ['aarch64','x86_64']:
 shutil.copytree(root/'vendor'/architecture/'python',app/'Contents/Resources/Python'/architecture,symlinks=True)
