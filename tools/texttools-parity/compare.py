import sys
cs=open(sys.argv[1]).read().split('\n'); sw=open(sys.argv[2]).read().split('\n'); co=open(sys.argv[3]).read().split('\n')
def dec(h):
    if h.startswith(('EXC','-')): return h
    return bytes.fromhex(''.join(h[i+2:i+4]+h[i:i+2] for i in range(0,len(h),4))).decode('utf-16-le','replace')
n=0; exc=0; tot=0
for i,(a,b) in enumerate(zip(cs,sw)):
    if not a: continue
    tot+=1
    fa=a.split(' '); fb=b.split(' ')
    if a==b: continue
    if fa[:3]==fb[:3] and fa[3].startswith('EXC:FormatException') and fb[3]=='-': exc+=1; continue
    n+=1
    if n<=6: print('DIFF',repr(dec(co[i])),[x if k==2 else dec(x) for k,x in enumerate(fa)],[x if k==2 else dec(x) for k,x in enumerate(fb)])
print('cases',tot,'unexpected diffs',n,'known FormatException diffs',exc)
sys.exit(1 if n else 0)
