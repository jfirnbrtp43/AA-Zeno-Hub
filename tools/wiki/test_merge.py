from merge import merge, valid
from pathlib import Path
from tempfile import TemporaryDirectory
with TemporaryDirectory() as tmp:
    a,b = Path(tmp)/'a',Path(tmp)/'b'
    a.write_text('{"x":{"damage":3,"cost":100}}')
    b.write_text('{"x":{"damage":4,"upgrade.1.cost":200}}')
    data, conflicts = merge([a,b,a])
    assert data == {'x':{'cost':100,'upgrade.1.cost':200}}
    assert conflicts == {'x':{'damage':[3,4]}}
    assert not valid('user','x') and not valid('damage',True)
