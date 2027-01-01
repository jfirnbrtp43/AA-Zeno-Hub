"""Run python tools/wiki/merge.py snapshot1.json snapshot2.json from the repository."""
import csv, json, math, re, sys
from pathlib import Path

def valid(k, v):
    if k in ('name','rarity','_base_damage_type'):
        return isinstance(v,str) and len(v)<512
    if k in ('hill_unit','hybrid_placement','summon'):
        return type(v) is bool
    if k=='elements':
        return isinstance(v,list) and all(isinstance(e,str) and e.endswith('_damage') for e in v)
    return (k=='spawn_cap' or re.fullmatch(r'(upgrade\.[1-9]\d*\.)?(cost|damage|attack_cooldown|range|farm_amount)',k)) and type(v) in (int,float) and math.isfinite(v)

def merge(paths):
    values={}
    for path in paths:
        if path.stat().st_size>8_000_000:
            raise ValueError('Oversized snapshot')
        for uid,row in json.loads(path.read_text(encoding='utf8')).items():
            if not uid or len(uid)>256 or not isinstance(row,dict):
                raise ValueError('Invalid unit')
            for k,v in row.items():
                if not valid(k,v):
                    raise ValueError('Unexpected field or type: '+k)
                group=values.setdefault(uid,{}).setdefault(k,[])
                if v not in group:
                    group.append(v)
    data,conflicts={},{}
    for uid,row in sorted(values.items()):
        data[uid]={k:v[0] for k,v in row.items() if len(v)==1}
        for k,v in row.items():
            if len(v)>1:
                conflicts.setdefault(uid,{})[k]=v
    return data,conflicts

if __name__=='__main__':
    if not sys.argv[1:]:
        sys.exit(__doc__)
    data,conflicts=merge(map(Path,sys.argv[1:]))
    out=Path('.scratch/wiki')
    out.mkdir(parents=True,exist_ok=True)
    for name,records in [('catalog',data),('conflicts',conflicts)]:
        (out/(name+'.json')).write_text(json.dumps(records,indent=2,sort_keys=True,allow_nan=False),encoding='utf8')
    keys='name rarity cost spawn_cap damage attack_cooldown range _base_damage_type elements summon hill_unit hybrid_placement farm_amount'.split()
    def safe(v):
        return "'"+v if isinstance(v,str) and v.lstrip().startswith(('=','+','-','@')) else v
    with (out/'units.csv').open('w',encoding='utf-8-sig',newline='') as f:
        w=csv.writer(f)
        w.writerow(['id',*keys,'upgrade_levels_observed','conflicted_fields'])
        for uid,r in data.items():
            levels={k.split('.')[1] for k in r if k.startswith('upgrade.')}
            w.writerow([safe(uid),*(safe(r.get(k)) for k in keys),len(levels) or None,len(conflicts.get(uid,{}))])
    print(len(data),'IDs,',sum(any(k.startswith('upgrade.') for k in r) for r in data.values()),'with upgrades,',len(conflicts),'IDs with conflicts')
