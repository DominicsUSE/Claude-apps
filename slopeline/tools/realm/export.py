# Finishes the land (rivers, falls, pads for places) and packs it for the game.
import numpy as np,cv2,json,base64,zstandard as zs,sys
from scipy.ndimage import gaussian_filter,distance_transform_edt,maximum_filter
sys.path.insert(0,'/home/claude/map'); import nz
z=np.load('sim.npz'); h=z['h'].copy(); fl=z['fl']; A=z['A']; recv=z['recv']; lake=z['lake'].copy(); sea=z['sea']; D=z['D']; I=z['I']; fixed=z['fixed']; e=z['e']; near=z['near']; seen=np.load('seen.npy')
X0,Z0,G=-9760,-9200,16; NZ,NX=h.shape; LAKE=296.
xs=X0+(np.arange(NX)+.5)*G; zs_=Z0+(np.arange(NZ)+.5)*G; X,Z=np.meshgrid(xs,zs_)
f=lambda fr,s,o,k=0: nz.grid(NX,NZ,fr*G,s,o,k)
cell=lambda x,zz:(int((zz-Z0)/G),int((x-X0)/G))
ss=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
road=np.loadtxt('road.csv',delimiter=',')
land=~(lake|sea|fixed)
_p=road[-1,[0,2]]; _t=road[-1,[0,2]]-road[-20,[0,2]]; _t/=np.linalg.norm(_t); _past=(X-_p[0])*_t[0]+(Z-_p[1])*_t[1]; _s=np.clip((_past-12)/200,0,1); _s=_s*_s*(3-2*_s); _m=(_past>12)&(D<330); h=np.where(_m,np.minimum(h,road[-1,1]-3-118*_s),h)
# ---- places: name, kind, x, z, radius, how much of the pad is level
SITES=[('Merrowgate','town',-5330,-5200,250,.8),('Thornby','village',-4640,-4420,120,.45),('Castle Dunmarrow','castle',-6110,-2720,62,1),('Underfell','village',-6070,-2130,95,.4),
('The Last Gate','fort',-6560,-1190,70,1),('The Perch','abbey',-4520,960,52,1),('Quiet Sun','temple',-7010,2060,56,1),('Kestrel Green','village',-6900,1500,95,.4),('Hollow Watch','tower',-5200,330,20,1),('Lantern Rock','tower',-4180,-3180,20,1),('Old Watch','tower',-7120,-520,20,1),('Selkie Light','light',-5560,-5700,18,1)]
sites=[]
for n,kind,x,zz,r,lev in SITES:
    j,i=cell(x,zz); w=int(r/G)+4
    if kind in('castle','fort','tower','abbey'): # stand on the best knoll nearby
        k=5; q=(h+0*X)[j-k:j+k+1,i-k:i+k+1]+seen[j-k:j+k+1,i-k:i+k+1]*4; q=np.where(land[j-k:j+k+1,i-k:i+k+1],q,-1e9); a,b=np.unravel_index(q.argmax(),q.shape); j,i=j-k+a,i-k+b; x,zz=float(xs[i]),float(zs_[j])
    d=np.hypot(X-x,Z-zz); m=d<r*.7; y=float(np.percentile(h[m&~sea],62)) if (m&~sea).any() else float(h[j,i]); y=max(y,LAKE+7)
    if kind in('town','village'):
        g=gaussian_filter(h,3); t=np.maximum(y*lev+g*(1-lev),LAKE+4) # beyond the circle too, or the blend digs a trench round the place
    else: t=np.full_like(h,y)
    k=1-ss(r*.85,r*1.5+30,d); k=np.where(fixed|sea|lake,0,k); h=h*(1-k)+t*k
    sites.append(dict(name=n,kind=kind,x=round(x),z=round(zz),y=round(y,1),r=r)); print(sites[-1],'seen',seen[j-3:j+4,i-3:i+4].mean().round(1),'D',D[j,i].round())
# ---- rivers: follow the flow, keep those that matter
TH=560; riv=(A>TH)&land&(D>262)&(e>262) if False else (A>TH)&land&(D>268)
flat=recv; up=np.zeros(NX*NZ,np.int32); idx=np.flatnonzero(riv.ravel())
for i in idx: 
    if riv.ravel()[recv[i]]: up[recv[i]]+=1
heads=[i for i in idx if up[i]==0]; Af=A.ravel(); hf=h.ravel(); heads.sort(key=lambda i:-Af[i]); used=np.zeros(NX*NZ,bool); L=[]
order=sorted(heads,key=lambda i:-hf[i])
def walk(i):
    p=[i]
    while True:
        r=recv[i]
        if r==i: break
        p.append(r)
        if not riv.ravel()[r] or used[r]: break
        used[r]=True; i=r
    return p
# longest first: trace from every head, longest path keeps the trunk
def length(i):
    n=0
    while riv.ravel()[recv[i]] and recv[i]!=i: i=recv[i]; n+=1
    return n
for i in sorted(heads,key=lambda i:-length(i)):
    used[i]=True; p=walk(i)
    if len(p)>=9: L.append(p)
def smooth(p,n=2):
    p=np.asarray(p,float)
    for _ in range(n):
        q=[p[0]]
        for a,b in zip(p[:-1],p[1:]): q+= [a*.75+b*.25,a*.25+b*.75]
        q.append(p[-1]); p=np.array(q)
    return p
RIV=[]; bed=np.full_like(h,1e9); 
for p in L:
    pts=np.array([[X.ravel()[i],Z.ravel()[i],hf[i],Af[i]] for i in p]); 
    # meander where the land is flat
    d=np.gradient(pts[:,:2],axis=0); s=np.abs(np.gradient(gaussian_filter(pts[:,2],2)))/16; t=np.arange(len(pts)); nrm=np.stack([-d[:,1],d[:,0]],1)/np.maximum(np.linalg.norm(d,axis=1,keepdims=True),1e-6)
    amp=26*np.clip(1-s/.09,0,1)*np.sin(np.pi*np.clip(np.minimum(t,t[::-1])/8,0,.5)); pts[:,:2]+=nrm*(amp*np.sin(t*.62+p[0]))[:,None]
    pts[1:-1,:2]=(pts[:-2,:2]+2*pts[1:-1,:2]+pts[2:,:2])/4
    y=np.minimum.accumulate(pts[:,2]); y=np.minimum.accumulate(gaussian_filter(y,1.2)); w=np.clip(3.2*(pts[:,3]/600)**.36,3.2,24)
    RIV.append(np.column_stack([pts[:,0],pts[:,1],y-1.5,w]))
print('rivers',len(RIV),'points',sum(map(len,RIV)))
# ---- falls: the steepest seen steps on rivers become sheer
C=[]
for k,r in enumerate(RIV):
    for i in range(3,len(r)-8):
        for n in (3,4,5):
            drop=r[i,2]-r[i+n,2]; run=np.hypot(*(r[i+n,:2]-r[i,:2])); j_,i_=cell(r[i+2,0],r[i+2,1]); v=seen[max(j_-3,0):j_+4,max(i_-3,0):i_+4].max()
            if drop>38 and D[j_,i_]<2300: C.append((min(drop,150)/150+v*.55+(drop/run)*.35-D[j_,i_]/2600,k,i,n))
C.sort(reverse=True); FALLS=[]
for sc,k,i,n in C:
    r=RIV[k]; c=r[i+1,:2]
    if any(np.hypot(*(c-np.array(q['at'])))<330 for q in FALLS): continue
    top,bot=r[i,2],r[i+n,2]; way=r[i+n,:2]-r[i,:2]; way/=np.linalg.norm(way); at=r[i,:2]+way*6
    w=max(r[i,3]*1.7,7)*(1.7 if D[cell(*at)]>1200 else 1.2); 
    # the lip runs level to the edge, the pool lies at the foot
    r[i,:2]=at; r[i,2]=top
    for m in range(1,n+1): r[i+m,2]=min(bot+.4,r[i+m,2]) if m>1 else bot+.4; r[i+m,:2]=at+way*(14+m*15) if m<n else r[i+m,:2]
    u=(X-at[0])*way[0]+(Z-at[1])*way[1]; vv=-(X-at[0])*way[1]+(Z-at[1])*way[0]; W=w+26
    k1=(1-ss(W,W+60,np.abs(vv)))
    low=(u>4)&(u<n*16+34)&~fixed; h=np.where(low,h*(1-k1)+np.minimum(h,bot+2+np.clip(np.abs(vv)-w*2,0,60)*.4)*k1,h); hi=(u<=4)&(u>-50)&~fixed; h=np.where(hi,h*(1-k1)+np.maximum(h,top+1+np.clip(np.abs(vv)-w,0,50)*.35)*k1,h)
    FALLS.append(dict(at=[float(at[0]),float(at[1])],way=[float(way[0]),float(way[1])],top=float(top),bot=float(bot),w=float(w),seen=float(seen[cell(*at)]),D=float(D[cell(*at)])))
    if len(FALLS)>=14: break
for q in FALLS: print('fall',[round(v) for v in q['at']],'drop',round(q['top']-q['bot']),'w',round(q['w'],1),'seen',round(q['seen'],1),'D',round(q['D']))
# ---- valley floors beside rivers
for r in RIV:
    for x,zz,y,w in r:
        j,i=cell(x,zz); k=int((w*2.2+30)/G)+1; a,b=slice(max(j-k,0),j+k+1),slice(max(i-k,0),i+k+1); d=np.hypot(X[a,b]-x,Z[a,b]-zz); t=y+2+np.clip(d-w*1.6,0,99)*.42; h[a,b]=np.where(fixed[a,b]|lake[a,b],h[a,b],np.minimum(h[a,b],np.maximum(t,y+2)))
# ---- water: which lake covers which cell, one cell past the shore
n,lb,st,cc=cv2.connectedComponentsWithStats((lake|sea).astype(np.uint8)); lv=[0]; wid=np.zeros((NZ,NX),np.uint8); c=0
for i in range(1,n):
    m=lb==i; 
    if D[m].min()>2600 and seen[m].max()<.3: continue
    c+=1; lv.append(round(float(LAKE if sea[m].any() else fl[m].max())-.5,1)); wid[cv2.dilate(m.astype(np.uint8),np.ones((3,3)))>0]=c
print('waters',c)
# shores: gentle beaches, and a proper depth
sd=distance_transform_edt(~(lake|sea))*G; near_=(sd<90)&~fixed&~(lake|sea)
sd2=distance_transform_edt(sea)*G; h=np.where(sea,LAKE-3-np.clip(sd2*.09,0,42),h)
# ---- woods: density by height, wet, slope, noise; and what kind
h=h.astype(np.float32); gx=cv2.Sobel(h,cv2.CV_32F,1,0)/8/G; gz=cv2.Sobel(h,cv2.CV_32F,0,1)/8/G; sl=np.hypot(gx,gz)
line=1500+170*f(1/900,51,3); wood=(1-ss(line-260,line+40,h))*(1-ss(.75,1.25,sl))*np.clip(.62+1.25*f(1/420,52,4)+.18*np.log10(np.maximum(A,1)),0,1)
wood*=1-.85*(1-ss(330,480,h))*ss(-.1,.25,f(1/380,53,3)); wood[lake|sea]=0; wood[D<246]=0
for s in sites:
    d=np.hypot(X-s['x'],Z-s['z']); wood*=ss(s['r']*1.0,s['r']*1.35+20,d)
for r in RIV:
    for x,zz,y,w in r[::1]:
        j,i=cell(x,zz); wood[j,i]*=.0
wood=np.clip(wood,0,1)
sm=maximum_filter(gaussian_filter(seen,2),5); wq=np.round(wood*15).astype(np.uint8)|(np.clip(np.round(np.sqrt(sm/12)*15),0,15).astype(np.uint8)<<4)   # low: woods, high: how much it is looked at
# ---- pack
STEP=.25; BASE=250.; q=np.round((h-BASE)/STEP).astype(np.int32); q=np.clip(q,0,65535)
p=q.copy(); p[1:,1:]=q[1:,1:]-q[1:,:-1]-q[:-1,1:]+q[:-1,:-1]; p[0,1:]=q[0,1:]-q[0,:-1]; p[1:,0]=q[1:,0]-q[:-1,0]; w=((p<<1)^(p>>31)).astype(np.uint32); assert w.max()<65536
raw=(w&255).astype(np.uint8).tobytes()+(w>>8).astype(np.uint8).tobytes()+wid.tobytes()+wq.tobytes()
z_=zs.ZstdCompressor(level=22).compress(raw); b=base64.b64encode(z_).decode(); print('packed',len(z_),'chars',len(b))
np.savez('land.npz',h=h,wid=wid,wood=wood,seen=sm,sl=sl)
import os; O='/home/claude/game/slopeline/src/shared/Realm'; os.makedirs(O,exist_ok=True)
N=180000; parts=[b[i:i+N] for i in range(0,len(b),N)]
for k in range(9):
    fn=f'{O}/Land{k+1}.luau'
    if os.path.exists(fn): os.remove(fn)
for k,s in enumerate(parts): open(f'{O}/Land{k+1}.luau','w').write('-- Packed heights of the Alpine country. Made by tools/realm; do not edit.\nreturn "'+s+'"\n')
def num(v): s=f'{v:.1f}'; return s[:-2] if s.endswith('.0') else s
o=['--!strict','-- The Alpine country by name: its waters, rivers, falls and places. Made by tools/realm.','return {',f'\tx0 = {X0}, z0 = {Z0}, grid = {G}, nx = {NX}, nz = {NZ}, base = {BASE:g}, step = {STEP:g}, packed = {len(raw)}, parts = {len(parts)},','\tlevels = { '+', '.join(num(v) for v in lv[1:])+' },','\t-- x, z, height of the water, half its width; one run after another','\trivers = {']
R2=[r for r in RIV if min(D[cell(x,zz)] for x,zz,_,_ in r)<2400]
for r in R2: o.append('\t\t{ '+', '.join(f'{x:.0f}, {zz:.0f}, {num(y)}, {num(w)}' for x,zz,y,w in r)+' },')
o+=['\t},','\t-- the lip, the way it falls, top, foot, half width','\tfalls = {']
FN=["Bride's Veil","Hammerfall","Old Man's Beard","Silver Stair","Whisper Falls","The Long Drop","Wolf's Leap","Glass Curtain","Thunder Step","Pilgrim's Rope","Moss Chute","Grey Mare","Twin Ribbon","Lost Falls"]
for n_,q in zip(FN,FALLS): o.append(f'\t\t{{ name = "{n_}", x = {num(q["at"][0])}, z = {num(q["at"][1])}, dx = {q["way"][0]:.3f}, dz = {q["way"][1]:.3f}, top = {num(q["top"])}, foot = {num(q["bot"])}, half = {num(q["w"])} }},')
o+=['\t},','\tsites = {']
for s in sites: o.append(f'\t\t{{ name = "{s["name"]}", kind = "{s["kind"]}", x = {s["x"]}, z = {s["z"]}, y = {num(s["y"])}, r = {s["r"]} }},')
o+=['\t},','}','']; open(f'{O}/Atlas.luau','w').write('\n'.join(o)); print('atlas',os.path.getsize(f'{O}/Atlas.luau'),'rivers kept',len(R2))
ch=set(); Dm=D
for j in range(0,NZ,4):
    for i in range(0,NX,4):
        d=Dm[j:j+4,i:i+4]; 
        if d.min()<1000 and d.max()>225 and sm[j:j+4,i:i+4].max()>.25: ch.add((j,i))
print('voxel chunks',len(ch))
