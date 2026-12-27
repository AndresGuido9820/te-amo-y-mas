import os
import subprocess as sp, tempfile,pathlib,re,sys
with tempfile.TemporaryDirectory() as d:
 p=pathlib.Path(d)/'publico'
 cmd=['xcrun','devicectl','device','copy','from','--device',os.environ['MARCO_DEVICE'],'--domain-type','appDataContainer','--domain-identifier',os.environ['MARCO_BUNDLE'],'--source','Library/Application Support/registro-marco.txt','--destination',str(p),'--quiet']
 r=sp.run(cmd,capture_output=True)
 if r.returncode!=0:sys.exit('El iPhone todavía no registró su identidad')
 v=p.read_text()
 assert re.fullmatch('[a-f0-9]{64}',v)
 transporte=['ssh','-o','BatchMode=yes','-o','ConnectTimeout=8','-o','ForwardAgent=no','-o','StrictHostKeyChecking=yes','marco-lab']
 alta="""set -eu
cd ~/marco-app
umask 077
python3 -c 'import sys,pathlib,re,os,json
v=sys.stdin.read()
p=pathlib.Path("datos/pareja-usuarios.json")
assert re.fullmatch("[a-f0-9]{64}",v)
d=json.load(open("datos/album.json"))
assert not d["State"]["playing"] and not d["Pending"] and not d["Fault"]
if p.exists():
 if json.loads(p.read_text())[0]!=v: raise SystemExit("Ya hay otro usuario principal")
else:
 with open(p,"x") as f:
  json.dump([v],f)
  f.flush()
  os.fsync(f.fileno())'
sudo -n systemctl restart marco-app
sleep 2
systemctl is-active marco-app
"""
 sp.run(transporte+[alta],input=v.encode(),check=True)
 print('Primer iPhone inscrito')
