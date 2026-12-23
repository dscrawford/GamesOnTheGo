import sys
d=open(sys.argv[1],'rb').read()
p=4
def num():
    global p
    data,shift=0,1
    while True:
        x=d[p];p+=1
        data+=(x&0x7f)*shift
        if x&0x80: return data
        shift<<=7; data+=shift
src=num();tgt=num();ml=num();p+=ml
out=0;end=len(d)-12;sr=0;tr=0
names=['SourceRead','TargetRead','SourceCopy','TargetCopy']
while p<end:
    v=num();a=v&3;l=(v>>2)+1
    start=out
    if a==1: payload=d[p:p+l]; p+=l
    if a in(2,3):
        o=num(); 
    if start<=0x40 and start+l>0:
        info=names[a]
        if a==1: info+=' '+payload[:max(0,0x40-start)].hex()
        print(hex(start),l,info)
    out+=l
    if out>0x1000: break
