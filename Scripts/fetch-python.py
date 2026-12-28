"""Build-time only: pinned relocatable Python, never installs host/global packages."""
from pathlib import Path
import hashlib,json,tarfile,urllib.request
root=Path(__file__).resolve().parent.parent
release='20251217'
base='https://github.com/astral-sh/python-build-standalone/releases/download/'+release+'/'
checks={
'cpython-3.12.12+20251217-aarch64-apple-darwin-install_only_stripped.tar.gz':'341f9fa5d92a019475ac88a90b5a06746245848d3852ed8609751cd2bb8d2b3b',
'cpython-3.12.12+20251217-x86_64-apple-darwin-install_only_stripped.tar.gz':'ad40de018063d74bdd77d969d780c98613694efed8f3d9e92f0ec78e1a190042',
}
manifest={}
for arch in ['aarch64','x86_64']:
 name=f'cpython-3.12.12+{release}-{arch}-apple-darwin-install_only_stripped.tar.gz'
 dest=root/'vendor'/name;dest.parent.mkdir(exist_ok=True)
 expected=checks[name]
 if not dest.exists() or hashlib.sha256(dest.read_bytes()).hexdigest()!=expected:
  with urllib.request.urlopen(base+name,timeout=120) as source, dest.open('wb') as target:
   while chunk:=source.read(1024*1024):target.write(chunk)
 assert hashlib.sha256(dest.read_bytes()).hexdigest()==expected, 'checksum mismatch'
 folder=root/'vendor'/arch;folder.mkdir(exist_ok=True)
 with tarfile.open(dest) as archive:
  # Reject archive traversal before extracting relocatable official release.
  for member in archive.getmembers():
   assert not member.name.startswith('/') and '..' not in Path(member.name).parts
  archive.extractall(folder)
 manifest[arch]={'url':base+name,'sha256':expected,'bytes':dest.stat().st_size}
 print(arch, expected, dest.stat().st_size,flush=True)
(root/'Resources/Legacy/python-manifest.json').write_text(json.dumps(manifest,indent=2))
