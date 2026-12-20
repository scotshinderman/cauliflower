import pathlib,re
for hip in pathlib.Path.home().joinpath('Downloads').glob('*billow*.hip'):
    base='obj/'+('simple' if hip.stem.startswith('basic') else 'billowy_cloud_generator')+'/'
    # Read the ASCII cpio records as inert data, including all saved SOP parameters.
    b=hip.read_bytes()
    entries={}
    while b[:6]==b'070707':
        n=int(b[59:65],8); size=int(b[65:76],8)
        name=b[76:75+n].decode()
        start=76+n
        if name.startswith(base) and '/' not in name[len(base):]:
            entries[name[len(base):]]=b[start:start+size].decode(errors='replace')
        b=b[start+size:]
    dest = hip.parent/'Cahokia-study'
    dest.mkdir(exist_ok=True)
    with (dest/(hip.stem+'.txt')).open('w') as out:
        for key in entries:
            if not key.endswith('.init'):continue
            node=key[:-5]
            flags=entries.get(node+'.def','')
            inputs=re.search(r'\ninputs\n\{([^}]*)',flags)
            links=[s.split()[1] for s in inputs[1].splitlines() if s.strip()] if inputs else []
            print(('BYPASS ' if 'bypass on' in flags else '')+node,'<-',*links,file=out)
            for s in entries.get(node+'.parm','').splitlines():
                if 'locks=' in s:
                    print('  ',s.split()[0],' '.join(s.split(']',1)[1].split()),file=out)
