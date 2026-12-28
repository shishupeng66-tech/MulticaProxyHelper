from pathlib import Path
import subprocess
root=Path(__file__).resolve().parent.parent
python=root/'build/Multica Proxy Helper.app/Contents/Resources/Python'
# Sign nested relocatable runtime inside our own bundle only; no system modifications.
magic={b'\xcf\xfa\xed\xfe',b'\xce\xfa\xed\xfe',b'\xca\xfe\xba\xbe',b'\xbe\xba\xfe\xca'}
files=[]
for p in python.rglob('*'):
 if p.is_file() and not p.is_symlink():
  with p.open('rb') as f: header=f.read(4)
  if header in magic: files.append(p)
for p in sorted(files,key=lambda p: len(p.parts),reverse=True):
 subprocess.run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',str(p)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
print('Signed private interpreter Mach-O files:',len(files))
