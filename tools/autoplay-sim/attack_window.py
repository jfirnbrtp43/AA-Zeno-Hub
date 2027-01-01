"""Offline geometric sensitivity and observed timing. No live placement changes."""
import json, math, os, statistics
from pathlib import Path

DATA = Path(os.environ["LOCALAPPDATA"]) / "Potassium/workspace/Zeno Hub/Data"

def covered(lane, pos, radius):
    # Intersect each line segment with the attack circle in the ground plane.
    length = 0
    for (x,z),(a,b) in zip(lane,lane[1:]):
        dx,dz = a-x,b-z
        size = math.hypot(dx,dz)
        if not size:
            continue
        x,z = x-pos[0],z-pos[1]
        along = -(x*dx+z*dz)/size
        depth = radius**2 - ((x*dz-z*dx)/size)**2
        if depth > 0:
            half = math.sqrt(depth)
            length += max(0,min(size,along+half)-max(0,along-half))
    return length

def geometry():
    assert covered([(-10,0),(10,0)],(0,0),3)==6
    assert covered([(0,0),(0,0),(10,0)],(0,3),3)==0
    assert covered([(0,0),(1,0),(1,2)],(0,0),4)==3
    unique=set()
    for f in sorted((DATA/'autoplay_maps').glob('*.json')):
        d=json.loads(f.read_text(encoding='utf8'))
        if len(d['lanes'])!=1: continue
        lane=d['lanes'][0]
        key=json.dumps([lane,d['cells']])
        if key in unique or len(lane)<2: continue
        unique.add(key)
        distance=sum(math.dist(a,b) for a,b in zip(lane,lane[1:]))*.6
        for a,b in zip(lane,lane[1:]):
            size=math.dist(a,b)
            if size and distance<=size:
                center=[p+(q-p)*distance/size for p,q in zip(a,b)]
                break
            distance-=size
        else: continue
        cells=sorted((math.dist(center,[x,z]),x,z) for x,z,k in d['cells'] if k=='G' and math.dist(center,[x,z])<=12.6)
        if not cells: continue
        base=covered(lane,cells[0][1:],21)
        near=max(covered(lane,c[1:],21) for c in cells if c[0]<=cells[0][0]+4)
        best=max(covered(lane,c[1:],21) for c in cells)
        yield f.stem,base,near,best

def runs():
    for f in DATA.glob('mansion_*.json'):
        account=f.stem[len('mansion_'):]
        logs=[f for f in (DATA/'smartlog').glob(account+'*.jsonl') if f.stem==account or (f.stem.startswith(account+'_') and len(f.stem)==len(account)+8)]
        rooms=json.loads(f.read_text(encoding='utf8'))
        seq=[]
        for line in (line for log in sorted(logs) for line in log.open(encoding='utf8')):
            try: r=json.loads(line)
            except ValueError:
                seq=[]
                continue
            if r.get('wave')==1: seq=[]
            if r.get('wave')!=len(seq)+1 or (seq and seq[-1].get('name')!=r.get('name')):
                seq=[]
                continue
            seq.append(r)
            if not r.get('final'): continue
            matching=[m for m in rooms if r.get('name')==f"Infinity Mansion: Room {m['floor']}" and abs(m['at']-r['at'])<=3 and m['wave']==r['wave']]
            if len(matching)==1: yield matching[0],seq
            seq=[]

if __name__=='__main__':
    maps=list(geometry())
    print('Single lane snapshots:',len(maps))
    for i in [2,3]:
        gains=[row[i]-row[1] for row in maps]
        print('Median extra studs, maps gaining >=5:',round(statistics.median(gains),1),sum(g>=5 for g in gains))
    for row in sorted(maps,key=lambda r:r[2]-r[1],reverse=True)[:5]:
        print(row[0],*[round(x,1) for x in row[1:]])
    print('Room, waves, won, (unit, first seen, end level, first seen at end level)')
    for m,seq in runs():
        summary=[]
        for u in m['units']:
            if not isinstance(u,dict) or u.get('dmg',0)<=0 or 'lvl' not in u: continue
            series=[(r['wave'],r['units'][u['id']]) for r in seq if isinstance(r['units'],dict) and u['id'] in r['units']]
            if not series or any(v[0]!=1 for _,v in series):continue
            if series[-1][1][1]!=u['lvl']:continue
            summary.append((u['id'],series[0][0],u['lvl'],next(w for w,v in series if v[1]==u['lvl'])))
        if summary:
            four=next((r['wave'] for r in seq if isinstance(r['units'],dict) and r['units'].get('giselle_evolved',[0])[0]>=4),None)
            print(m['floor'],len(seq),m['won'],summary,'four Zombies by:',four)

