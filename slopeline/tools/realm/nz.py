# Hash-based gradient noise, evaluated at absolute map positions so strips and tiles always join.
import numpy as np
from numba import njit, prange
@njit(inline='always')
def h2(i,j,s):
    n=(i*374761393+j*668265263+s*974634777)&0xFFFFFFFF
    n=((n^(n>>13))*1274126177)&0xFFFFFFFF
    n=((n^(n>>16))*2246822519)&0xFFFFFFFF
    return (n^(n>>13))&0xFFFFFFFF
@njit(inline='always')
def rnd(i,j,s): return h2(i,j,s)/4294967296.0
@njit(inline='always')
def grad(i,j,s,x,y):
    a=h2(i,j,s)*1.4629180792671596e-09
    return np.cos(a)*x+np.sin(a)*y
@njit(inline='always')
def gn(x,y,s):
    i=int(np.floor(x)); j=int(np.floor(y)); u=x-i; v=y-j
    fu=u*u*u*(u*(u*6-15)+10); fv=v*v*v*(v*(v*6-15)+10)
    a=grad(i,j,s,u,v); b=grad(i+1,j,s,u-1,v); c=grad(i,j+1,s,u,v-1); d=grad(i+1,j+1,s,u-1,v-1)
    return 1.5*(a+(b-a)*fu+(c-a)*fv+(a-b-c+d)*fu*fv)
@njit(inline='always')
def fbm(x,y,s,o):
    t=0.0; a=.5
    for k in range(o):
        t+=a*gn(x,y,s+k*17); x=x*2.03+11.3; y=y*2.03-7.1; a*=.5
    return t
@njit(inline='always')
def ridged(x,y,s,o):
    t=0.0; a=.5; w=1.0
    for k in range(o):
        n=1-abs(gn(x,y,s+k*13)); n=n*n*w; w=min(1.0,max(0.0,n*1.6)); t+=a*n; x=x*2.07+3.1; y=y*2.07+5.7; a*=.5
    return t
@njit(parallel=True,cache=True)
def grid(W,H,f,s,o,kind,x0=0.0,y0=0.0,st=1.0):
    r=np.empty((H,W),np.float32)
    for j in prange(H):
        for i in range(W):
            x=(x0+i*st)*f; y=(y0+j*st)*f
            r[j,i]=fbm(x,y,s,o) if kind==0 else ridged(x,y,s,o)
    return r
