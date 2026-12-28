from pathlib import Path
import shutil,subprocess,hashlib,json,zipfile
r=Path(__file__).resolve().parent.parent;release=r/'build/releases';stage=r/'build/dmg-root'
if stage.exists():shutil.rmtree(stage)
stage.mkdir();shutil.copytree(r/'build/Multica Proxy Helper 安装器.app',stage/'Multica Proxy Helper 安装器.app')
for p in (r/'Docs').glob('*.md'):shutil.copy2(p,stage/p.name)
(stage/'先读我.txt').write_text('Multica Proxy Helper 0.1.0 内部测试构建\n未 Developer ID 签名／未公证，仅本地临时签名。其他 Mac 的 Gatekeeper 可能阻止运行。不要关闭 Gatekeeper、移除隔离标记或降低 TLS 验证。取得有效签名及公证前，不作普通员工分发。\n启动安装器需人工批准，不会自动注册服务、启动 Multica 或 Daemon。\n',encoding='utf-8')
dmg=release/'MulticaProxyHelper-0.1.0-universal.dmg'
if dmg.exists():dmg.unlink()
subprocess.run(['/usr/bin/hdiutil','create','-volname','Multica Proxy Helper Test','-srcfolder',str(stage),'-format','UDZO',str(dmg)],check=True)
z=release/'MulticaProxyHelper-0.1.0-universal-app.zip'
if z.exists():z.unlink()
subprocess.run(['/usr/bin/ditto','-c','-k','--sequesterRsrc','--keepParent',str(r/'build/Multica Proxy Helper.app'),str(z)],check=True)
manifest={p.name:{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in release.iterdir() if p.is_file() and p.name!='SHA256.json'}
(release/'SHA256.json').write_text(json.dumps(manifest,indent=2))
