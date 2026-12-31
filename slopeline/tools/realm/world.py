import numpy as np, cv2, heapq, time
from numba import njit, prange
import nz
def blobs():
    L=[(1.12,.36,.17,1.86,.33,.17),(.98,.52,.19,1.2,.38,.16),(.9,.86,.24,1.25,.75,.31),(1.3,1.0,.31,1.75,.8,.33),
       (1.9,.85,.29,2.3,.95,.24),(2.3,.97,.21,2.6,1.09,.09),(1.32,1.25,.23,1.6,1.43,.18),(1.6,1.43,.18,1.5,1.72,.10),
       (1.88,1.2,.19,2.06,1.4,.10),(.78,1.0,.12,.66,1.06,.05),(1.12,1.34,.10,1.04,1.44,.05),
       (2.34,.42,.14,2.62,.52,.12),(2.46,.32,.10,2.52,.3,.08),
       (2.40,1.47,.11,2.47,1.45,.10),(2.6,1.58,.07,2.62,1.62,.06),(2.70,1.72,.045,2.72,1.74,.035),(2.24,1.62,.04,2.28,1.66,.03),(2.76,1.42,.035,2.77,1.45,.03),(2.44,1.68,.022,2.46,1.69,.02),
       (.40,1.32,.09,.5,1.38,.095),(.62,1.52,.07,.68,1.56,.065),(.33,1.57,.05,.37,1.6,.045),(.80,1.67,.045,.83,1.70,.035),(.52,1.74,.04,.56,1.76,.03),(.2,1.44,.03,.21,1.47,.025),(.70,1.3,.035,.72,1.33,.03),(.27,1.72,.022,.28,1.73,.02),
       (.52,.44,.07,.58,.49,.06),(.38,.6,.05,.43,.62,.045),(.63,.64,.035,.66,.66,.03),(.46,.28,.04,.48,.30,.03),(.74,.38,.025,.75,.4,.02),(.3,.42,.025,.31,.44,.02),
       (.24,.92,.045,.28,.97,.035),(.36,1.05,.02,.37,1.06,.018),(2.7,.8,.03,2.72,.83,.025),(2.78,.68,.02,2.79,.69,.018),(1.18,1.74,.02,1.19,1.75,.02),(1.02,1.68,.022,1.03,1.69,.02),(1.86,1.76,.02,1.87,1.77,.02),(1.98,1.68,.02,1.99,1.69,.02)]
    N=[(1.86,1.58,.10,1.78,1.42,.05),(.86,1.17,.06,1.04,1.13,.03),(2.14,.60,.05,2.0,.55,.03),(1.60,.14,.06,1.59,.25,.03),(1.86,.12,.05,1.95,.14,.05),(2.2,1.24,.06,2.12,1.16,.03)]
    return L,N
RIDGES=[([(1.03,.45),(1.2,.51),(1.38,.58),(1.52,.74),(1.72,.83),(1.84,.98),(1.93,1.12)],1.0,.075),
        ([(1.36,.6),(1.3,.72),(1.18,.8)],.42,.045),([(1.7,.84),(1.62,.98),(1.5,1.05)],.45,.045),
        ([(1.16,.36),(1.4,.33),(1.62,.36),(1.84,.27)],.55,.055),
        ([(1.8,.76),(1.98,.68),(2.2,.72),(2.42,.88)],.62,.045),
        ([(1.36,1.2),(1.5,1.32),(1.6,1.48),(1.53,1.68)],.42,.05),
        ([(.82,.72),(.93,.86),(.9,.98)],.2,.05),([(2.02,1.02),(2.2,1.0),(2.36,1.06)],.2,.04),
        ([(2.32,.40),(2.44,.46),(2.62,.5)],.42,.05),([(.40,1.31),(.51,1.38)],.34,.04),([(.61,1.51),(.69,1.56)],.26,.03),([(.52,.44),(.59,.49)],.3,.03),
        ([(.36,.6),(.43,.62)],.16,.02),([(2.6,1.58),(2.62,1.62)],.2,.03),([(.33,1.57),(.37,1.6)],.12,.02)]
VOLC=[(2.435,1.465,.085,1.0),(2.61,1.60,.05,.5),(2.71,1.73,.032,.35)]
def segd(X,Y,x1,y1,x2,y2):
    dx,dy=x2-x1,y2-y1; t=np.clip(((X-x1)*dx+(Y-y1)*dy)/(dx*dx+dy*dy+1e-12),0,1)
    return np.hypot(X-x1-t*dx,Y-y1-t*dy),t
def base(W,H):
    st=3.0/W; X,Y=np.meshgrid((np.arange(W,dtype=np.float32)+.5)*st,(np.arange(H,dtype=np.float32)+.5)*st)
    f=lambda fr,s,o,k=0: nz.grid(W,H,fr*st,s,o,k)
    wx,wy=X+.075*f(3.2,1,5),Y+.075*f(3.2,2,5)
    L,N=blobs(); F=np.full((H,W),-9.,np.float32)
    for x1,y1,r1,x2,y2,r2 in L:
        d,t=segd(wx,wy,x1,y1,x2,y2); v=(r1+(r2-r1)*t)-d
        k=.03; h=np.clip(.5+.5*(v-F)/k,0,1); F=F+(v-F)*h+k*h*(1-h)
    for x1,y1,r1,x2,y2,r2 in N:
        if r1==0: continue
        d,t=segd(wx,wy,x1,y1,x2,y2); v=d-(r1+(r2-r1)*t)
        k=.03; h=np.clip(.5-.5*(v-F)/k,0,1); F=F+(v-F)*h-k*h*(1-h)
    fj=np.clip(1-np.hypot((X-1.0)/.35,(Y-.42)/.3),0,1)          # the fjord coast is far more broken
    F=F+.075*f(6,5,7)+.03*f(22,6,5)+.05*fj*f(15,9,5)
    # keep the frame clear
    e=np.minimum(np.minimum(X,3-X),np.minimum(Y,2-Y)); F=np.minimum(F,(e-.10-.03*f(5,77,5))*1.0)
    U=np.zeros_like(F)
    rx,ry=X+.07*f(5,21,5),Y+.07*f(5,22,5)
    for pts,a,w in RIDGES:
        D=np.full_like(F,9.)
        for p,q in zip(pts,pts[1:]): D=np.minimum(D,segd(rx,ry,*p,*q)[0])
        U=np.maximum(U,a*np.exp(-(D/w)**2)+a*.25*np.exp(-(D/(w*2.3))**2))
    U*=np.clip(F/.05,0,1)*np.clip(.35+1.15*f(8,31,5,1)+.9*f(5,33,3),.12,1.8)
    U+=.05*np.clip(F/.12,0,1)*np.clip(.5+1.6*f(5,41,5),0,2)
    return X,Y,F,U
@njit
def flood(h,sea,recv,order):
    H,W=h.shape; n=H*W; fl=h.copy().ravel(); hf=h.ravel(); sf=sea.ravel(); done=np.zeros(n,np.uint8)
    hp=[(np.float32(0),np.int32(0))]; hp.pop(); c=0
    for i in range(n):
        if sf[i]:
            done[i]=1; recv[i]=i; order[c]=i; c+=1
    m=c
    for k in range(m):
        i=order[k]; y=i//W; x=i%W
        for dy in range(-1,2):
            for dx in range(-1,2):
                yy=y+dy; xx=x+dx
                if 0<=yy<H and 0<=xx<W:
                    j=yy*W+xx
                    if done[j]==0: done[j]=2; recv[j]=i; fl[j]=max(hf[j],np.float32(1e-5)); heapq.heappush(hp,(fl[j],np.int32(j)))
    while len(hp):
        e,i=heapq.heappop(hp); order[c]=i; c+=1; y=i//W; x=i%W
        for dy in range(-1,2):
            for dx in range(-1,2):
                if dx==0 and dy==0: continue
                yy=y+dy; xx=x+dx
                if 0<=yy<H and 0<=xx<W:
                    j=yy*W+xx
                    if done[j]==0:
                        done[j]=2; recv[j]=i; v=hf[j]; 
                        if v<=e: v=e+np.float32(1e-6)
                        fl[j]=v; heapq.heappush(hp,(v,np.int32(j)))
    # steepest descent on the filled surface
    for i in range(n):
        if sf[i]: continue
        y=i//W; x=i%W; best=0.0; b=recv[i]
        for dy in range(-1,2):
            for dx in range(-1,2):
                if dx==0 and dy==0: continue
                yy=y+dy; xx=x+dx
                if 0<=yy<H and 0<=xx<W:
                    j=yy*W+xx; s=(fl[i]-fl[j])/(1.41421 if dx and dy else 1.0)
                    if s>best: best=s; b=j
        recv[i]=b
    return fl.reshape(H,W),c
@njit
def area(recv,order,c,rain):
    A=rain.copy().ravel()
    for k in range(c-1,-1,-1):
        i=order[k]; r=recv[i]
        if r!=i: A[r]+=A[i]
    return A
@njit
def spl(h,U,recv,order,c,A,W,K,m,dt):
    hf=h.ravel(); u=U.ravel()
    for k in range(c):
        i=order[k]; r=recv[i]
        if r==i: continue
        d=1.41421 if (abs(i//W-r//W)+abs(i%W-r%W))==2 else 1.0
        F=K*A[i]**m*dt/d
        hf[i]=(hf[i]+dt*u[i]+F*hf[r])/(1+F)
def erode(h,U,sea,rain,it,K,m,dt,diff):
    H,W=h.shape; recv=np.empty(H*W,np.int32); order=np.empty(H*W,np.int32); h=h.astype(np.float32).copy()
    for q in range(it):
        fl,c=flood(h,sea,recv,order); A=area(recv,order,c,rain); spl(h,U,recv,order,c,A,W,K,m,dt)
        if diff: g=cv2.GaussianBlur(h,(0,0),.8); h+=(g-h)*diff
        h[sea]=0
    return h
