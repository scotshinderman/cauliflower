"""Read bounded HDF5 byte ranges from LMU's 25 m, 10 s shallow-convection archive."""
from pathlib import Path
import io
from concurrent.futures import ThreadPoolExecutor
import sys
import time
import urllib.request
import h5py
import numpy as np

URL = "https://dmz-sv-irods1.server.physik.uni-muenchen.de/dE1Eu0csvrgMT7s/shallow_convection_25m_10s_3d.nc"

class Remote(io.RawIOBase):
    def __init__(self, directory):
        self.directory = directory
        self.pos = 0
        self.length = 620310103978

    def tell(self):
        return self.pos

    def seek(self, offset, whence=0):
        self.pos = (0, self.pos, self.length)[whence] + offset
        return self.pos

    def readinto(self, buf):
        # Read ahead on small metadata operations; avoid pulling neighboring time records.
        start = self.pos // 65536 * 65536
        end = min(self.length, ((self.pos + len(buf) + 65535)//65536)*65536)
        path = self.directory / f"{start}-{end}"
        if not path.exists():
            req = urllib.request.Request(URL, headers={"Range":f"bytes={start}-{end-1}"})
            for attempt in range(3):
                try:
                    with urllib.request.urlopen(req, timeout=90) as r:
                        if r.status != 206 or r.headers["Content-Range"] != f"bytes {start}-{end-1}/{self.length}":
                            raise ValueError("incorrect byte range")
                        data = r.read(end-start)
                        if len(data)!=end-start:
                            raise IOError("short range")
                    path.write_bytes(data)
                    break
                except OSError:
                    if attempt==2: raise
                    time.sleep(2)
        with path.open("rb") as f:
            f.seek(self.pos-start)
            size=f.readinto(buf)
        self.pos+=size
        return size

if __name__ == "__main__":
    root=Path(sys.argv[1])
    cache=root/"ranges"
    cache.mkdir(parents=True,exist_ok=True)
    with h5py.File(Remote(cache),"r") as f:
        jobs=[]
        for k in sys.argv[2:]:
            d=f[k]
            print(k,d.shape,d.dtype,[(a,str(b)[:200]) for a,b in d.attrs.items() if a not in ("DIMENSION_LIST","REFERENCE_LIST")], flush=True)
            if d.ndim==1:
                np.save(root/(k+".npy"),d[:])
            else:
                print("axes",[list(ax.keys()) for ax in d.dims],flush=True)
                assert d.chunks is None and d.id.get_offset() is not None
                for i in ([900,901,903,906] if k=="l" else [900]):
                    jobs.append((k,i,d.id.get_offset(),d.shape[1:],d.dtype))
    def fetch(job):
        k,i,offset,shape,dtype=job
        path=root/f"{k}-{i}.npy"
        if path.exists(): return
        frame=np.empty(shape,dtype=dtype)
        reader=Remote(cache)
        reader.seek(offset+i*frame.nbytes)
        buf=memoryview(frame).cast("B")
        for start in range(0,len(buf),4<<20):
            reader.readinto(buf[start:start+(4<<20)])
        np.save(path,frame)
        print("Saved",path.name,flush=True)
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(fetch,jobs))
