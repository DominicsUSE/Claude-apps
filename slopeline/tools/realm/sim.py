# The land around the Alpine course: two long valleys, spurs, outer ranges and a great lake, eroded by running water.
import sys; sys.path.insert(0,'/home/claude/map')
import numpy as np,cv2,time
from scipy.ndimage import gaussian_filter1d,gaussian_filter,distance_transform_edt
from scipy.interpolate import griddata
from world import flood,area,spl
import nz
G=16; X0,Z0,NX,NZ=-9760,-9200,496,1040
road=np.loadtxt('road.csv',delimiter=','); P=road[:,:3]; R=road[:,3:5]
L=open('near.csv').read().split('\n'); nx0,nz0,ng=map(int,L[0].split(','))
rows=[[c for c in r.split(',')] for r in L[1:]]; nh=np.full((len(rows),len(rows[0])),np.nan,np.float32); ne=np.full_like(nh,1e4)
for j,r in enumerate(rows):
    for i,c in enumerate(r):
        if c: a,b=c.split(':'); nh[j,i]=float(a); ne[j,i]=float(b)
xs=X0+(np.arange(NX)+.5)*G; zs=Z0+(np.arange(NZ)+.5)*G; X,Z=np.meshgrid(xs,zs)
X=X.astype(np.float32); Z=Z.astype(np.float32)
# nearest road point
from scipy.spatial import cKDTree
t=cKDTree(P[:,[0,2]]); D,I=t.query(np.stack([X.ravel(),Z.ravel()],1)); D=D.reshape(X.shape); I=I.reshape(X.shape)
side=np.sign((X-P[I,0])*R[I,0]+(Z-P[I,2])*R[I,1]); side[side==0]=1
# near ground sampled on our grid
fx=(X-nx0)/ng; fz=(Z-nz0)/ng; m=(~np.isnan(nh)).astype(np.float32); nn=np.where(np.isnan(nh),0,nh).astype(np.float32)
a=cv2.remap(nn,fx,fz,cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT,borderValue=0); b=cv2.remap(m,fx,fz,cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT,borderValue=0); e=cv2.remap(np.where(ne>9e3,400,ne).astype(np.float32),fx,fz,cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT,borderValue=400)
near=np.where(b>.99,a,np.nan); fixed=(b>.99)&(e<205)
# side heights at the drawn edge, smoothed along the road
def sidep(sg):
    v=np.full(len(P),np.nan)
    for i in range(0,len(P),6):
        x=P[i,0]+sg*R[i,0]*(road[i,5]+205); z=P[i,2]+sg*R[i,1]*(road[i,5]+205); j,k=int(round((z-nz0)/ng)),int(round((x-nx0)/ng))
        if 0<=j<nh.shape[0] and 0<=k<nh.shape[1] and not np.isnan(nh[j,k]): v[i]=nh[j,k]-P[i,1]
    g=~np.isnan(v); return gaussian_filter1d(np.interp(np.arange(len(P)),np.flatnonzero(g),v[g]),26)
hs={1:sidep(1),-1:sidep(-1)}; print('side heights R',hs[1][::240].round(),'L',hs[-1][::240].round())
ys=gaussian_filter1d(P[:,1],120,mode='nearest')
yr=gaussian_filter(ys[I],14).astype(np.float32); H2=np.where(side>0,hs[1][I],hs[-1][I]); H2=gaussian_filter(H2,3)
soft=lambda a:(lambda b1,b2,t:a*(1-np.clip(t*2,0,1))+b1*np.clip(t*2,0,1)*(1-np.clip(t*2-1,0,1))+b2*np.clip(t*2-1,0,1))(gaussian_filter(a,11),gaussian_filter(a,26),np.clip((D-210)/900,0,1))
yr=soft(yr); H2=soft(H2)
f=lambda fr,s,o,k=0: nz.grid(NX,NZ,fr*G,s,o,k)
ss=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
mt=ss(-70,150,H2); w=f(1/1500,3,3)
d=D+190*w+70*f(1/420,4,3)
V=640+560*mt+90*f(1/1100,5,3)                      # how far off the valley runs
floor=-265-30*f(1/1300,6,2); crest=np.maximum(H2,0)*1.15+190*mt
t1=np.clip((d-205)/(V-205),0,1)
prof=np.where(t1<1, H2*(1-ss(0,.35,t1))+ (crest*np.sin(np.pi*np.clip(t1*1.25,0,1))**1*mt)*ss(0,.3,t1)*(1-ss(.55,1,t1)) + floor*ss(.12,.92,t1), floor)
out=np.clip(d-V-60,0,None); prof=prof+np.clip(out/1700,0,1.25)**.95*760+18*f(1/240,10,4)*ss(200,420,D)
h=yr+prof
WX=X+420*f(1/1300,15,5); WZ=Z+420*f(1/1300,16,5)
north=ss(4500,6600,WZ); h=h+north*520
LAKE=296.; inl=1-ss(.80,1.12,np.hypot((WX+5750)/2050,(WZ+7250)/2050)); plain=1-ss(1.0,1.75,np.hypot((WX+5750)/2050,(WZ+7000)/2050))
h=h*(1-plain)+plain*(LAKE+16+70*(1-np.clip(inl*1.4,0,1))*np.clip(f(1/420,14,5)+.3,0,1)); h=np.where(inl>.45,LAKE-40*inl,h)
VL=[]                                                      # lakes strung along the valleys: distance down the road, side, half length, half width
for s_,sd,l,wd in((2650,1,330,120),(6050,-1,420,150),(7900,1,300,105),(700,-1,230,90)):
    k=int(s_/4); off=float(np.interp(0,[0],[0])); c=P[k,[0,2]]+sd*R[k]*float(V[I==k].mean() if (I==k).any() else 650); VL.append((c[0],c[1],l,wd,np.arctan2(*(P[min(k+40,len(P)-1),[2,0]]-P[k-40,[2,0]]))))
near0=near.copy(); bl=1-ss(150,262,np.where(b>.99,e,400)); h=np.where(np.isnan(near0),h,near0*bl+h*(1-bl)) if True else h
h=h.astype(np.float32); base=h.copy()
sea=(h<LAKE-6)&(inl>.3); rim=np.zeros_like(sea); rim[[0,-1],:]=1; rim[:,[0,-1]]=1; rim&=~sea; rimh=np.maximum((gaussian_filter(yr,20)-420+160*np.abs(f(1/900,41,3))-LAKE)/900.,.02).astype(np.float32)
rain=np.full(h.shape,1.,np.float32)
q=(h-LAKE)/900.; fx_=fixed.copy(); recv=np.empty(NX*NZ,np.int32); order=np.empty(NX*NZ,np.int32); U=.0074*ss(150,1100,out)*np.clip(.25+1.5*f(1/1250,21,5,1)+.7*f(1/2600,22,3),.1,1.9)*(1-plain); n0=q.copy()
rr=np.random.default_rng(2); q=q.astype(np.float32); q[sea]=0; q[rim]=rimh[rim]; q0=np.maximum(q,.0005); q=q0+.003*rr.random(q.shape).astype(np.float32)
out_=sea|rim
for it in range(70):
    fl,c=flood(q,out_,recv,order); A=area(recv,order,c,rain); u=(U+0*n0).astype(np.float32); spl(q,u,recv,order,c,A,NX,.0042 if it<55 else .003,.46,1.); g=cv2.GaussianBlur(q,(0,0),.8); q+=(g-q)*.10; q=np.where(fixed,q0,q); q[sea]=0; q[rim]=rimh[rim]
q=q.astype(np.float32); F_=flood(q,out_,recv,order)[0]; pit=((F_-q)*900>1.5)&~fixed; n_,lb,st,_=cv2.connectedComponentsWithStats(pit.astype(np.uint8)); keep=np.zeros(n_,bool)
for i_ in range(1,n_): keep[i_]=st[i_,4]>=70 and D[lb==i_].min()>330
kk=keep[lb]; q=np.where(kk,np.maximum(q,F_-.05),np.maximum(q,F_)); q=np.where(fixed,q0,q)
for cx,cz,l,wd,an in VL:
    u=(X-cx)*np.cos(an)+(Z-cz)*np.sin(an); v=-(X-cx)*np.sin(an)+(Z-cz)*np.cos(an); r=np.hypot(u/l,v/wd)*(1+.35*f(1/260,31,4)); m=r<1; lv=np.percentile(q[(r<.9)&~fixed],35); dam=lv+np.clip((r-1)*.35,0,.012); k=ss(1.75,1.3,r); q=np.where(fixed,q,np.where(r<1,lv-.004-np.clip(1-r,0,1)**.6*.032,np.where(r<1.75,np.minimum(np.maximum(q,dam*k+q*(1-k)),np.maximum(q,dam)) if False else q+(np.clip(q,dam-.002,dam+(r-1)*.35)-q)*k,q)))
q=q.astype(np.float32); fl,c=flood(q,out_,recv,order); A=area(recv,order,c,rain).reshape(NZ,NX); lake=(fl-q)*900>1.5; lake&=~fixed
n_,lb,st,_=cv2.connectedComponentsWithStats(lake.astype(np.uint8)); 
for i_ in range(1,n_):
    if st[i_,4]<45: lake[lb==i_]=0
q=np.where(lake|fixed,q,fl); h=q*900+LAKE; w_=fl*900+LAKE
print('h',h.min(),h.max(),'A',A.max(),'lake cells',lake.sum(),'of',lake.size,'fixed',fixed.mean())
np.savez('sim.npz',h=h.astype(np.float32),fl=w_.astype(np.float32),A=A.astype(np.float32),recv=recv,lake=lake,sea=sea,fixed=fixed,D=D.astype(np.float32),I=I,near=near,e=e,bl=bl)
def shade(h,A,lake,sea):
    gx=cv2.Sobel(h,cv2.CV_32F,1,0)/8/G; gz=cv2.Sobel(h,cv2.CV_32F,0,1)/8/G; n=1/np.sqrt(1+gx*gx+gz*gz); s=np.clip((gx*.55+gz*.55+.62)*n,0,1); im=np.dstack([s*210,s*230,s*235]); im[(A>260)]=(230,120,40); im[lake|sea]=(180,110,30); return im
im=shade(h,A,lake,sea); 
for i in range(0,len(P),3): cv2.circle(im,(int((P[i,0]-X0)/G),int((P[i,2]-Z0)/G)),1,(40,40,255),-1)
cv2.imwrite('sim.png',np.rot90(cv2.resize(im,None,fx=1.9,fy=1.9,interpolation=cv2.INTER_CUBIC)))
