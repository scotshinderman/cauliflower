import sys
lines=open('assembly.txt').read().splitlines()[1:]
print('-192 384 -120 240 -173 345')
for i,line in enumerate(lines):
    a=line.split()
    for k in range(10,13):a[k]=str(float(a[k])*.29)
    a[7]=str(-144+96*(i%4))
    a[8]=str(80-80*(i//4))
    a[9]='0'
    print(*a)
