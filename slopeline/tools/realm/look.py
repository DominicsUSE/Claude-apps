import numpy as np,cv2
from numba import njit
z=np.load('sim.npz'); h=z['h'];A=z['A'];lake=z['lake'];sea=z['sea'];D=z['D'];I=z['I'];fixed=z['fixed']; X0,Z0,G=-9760,-9200,16; NZ,NX=h.shape
road=np.loadtxt('road.csv',delimiter=',')
@njit
def shed(h,road,NZ,NX):
    v=np.zeros((NZ,NX),np.float32)
    for s in range(20,len(road),30):
        ex,ey,ez=road[s,0],road[s,1]+18,road[s,2]; seen=np.zeros((NZ,NX),np.uint8); hx,hz=road[min(s+10,len(road)-1),0]-ex,road[min(s+10,len(road)-1),2]-ez; hl=np.sqrt(hx*hx+hz*hz)
        for a in range(1440):
            t0=a/1440*2*np.pi; dx=np.cos(t0); dz=np.sin(t0); f=(dx*hx+dz*hz)/hl
            if f<-.1: continue
            m=-9.; t=30.
            while t<6000:
                xi=int((ex+dx*t-X0)/G); zi=int((ez+dz*t-Z0)/G)
                if xi<0 or zi<0 or xi>=NX or zi>=NZ: break
                e=(h[zi,xi]+4-ey)/t
                if e>=m: 
                    m=e
                    if not seen[zi,xi]: seen[zi,xi]=1; v[zi,xi]+=.35+.65*max(f,0.)
                t+=8
    return v
v=shed(h,road,NZ,NX); np.save('seen.npy',v)
gx=cv2.Sobel(h,cv2.CV_32F,1,0)/8/G; gz=cv2.Sobel(h,cv2.CV_32F,0,1)/8/G; sl=np.hypot(gx,gz)
n=1/np.sqrt(1+sl*sl); s=np.clip((gx*.55+gz*.55+.62)*n,0,1)
im=np.zeros((NZ,NX,3),np.float32); im[:]=(90,120,95); im[h>910]=(225,225,225); im[(sl>1.0)]=(120,125,130); im*= (s*.9+.25)[...,None]; im[A>520]=(230,120,30); im[lake|sea]=(170,100,20)
hot=np.clip(v/8,0,1); im[...,2]=np.maximum(im[...,2],hot*255*(v>1.5)); 
# crop to the zone near the road
x0,x1=int((-8100-X0)/G),int((-3300-X0)/G); z0,z1=int((-6300-Z0)/G),int((5600-Z0)/G)
c=im[z0:z1,x0:x1]; c=cv2.resize(c,None,fx=2.6,fy=2.6,interpolation=cv2.INTER_LINEAR).clip(0,255).astype(np.uint8).copy(); k=2.6
P=lambda x,zz:(int(((x-X0)/G-x0)*k),int(((zz-Z0)/G-z0)*k))
for i in range(0,len(road)-1,4): cv2.line(c,P(road[i,0],road[i,2]),P(road[min(i+4,len(road)-1),0],road[min(i+4,len(road)-1),2]),(0,0,0),2)
r=np.rot90(c).copy(); 
Hc=c.shape[1]
Q=lambda x,zz:(P(x,zz)[1],Hc-1-P(x,zz)[0])
for x in range(-8000,-3300,400): cv2.line(r,Q(x,-6300),Q(x,5600),(255,255,255),1) if x%800==0 else None; cv2.putText(r,str(x),(2,Q(x,0)[1]),0,.4,(0,255,255),1)
for zz in range(-6000,5600,400): cv2.line(r,Q(-8100,zz),Q(-3300,zz),(255,255,255),1) if zz%800==0 else None; cv2.putText(r,str(zz),(Q(0,zz)[0],12),0,.4,(0,255,255),1)
for i in range(0,len(road),125): cv2.putText(r,str(i*4),Q(road[i,0],road[i,2]),0,.42,(255,255,0),1)
cv2.imwrite('look.png',r); print(r.shape)
