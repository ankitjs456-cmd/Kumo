# Draws every pose as pixel art. Run from the repo root: python3 tools/draw_kumo.py (needs Pillow)
import math
from PIL import Image
OX,OY,FW,FH=8,8,80,72; C=31.5
OUT=(58,20,18);FUR=(244,92,36);SH=(205,62,28);HI=(255,128,62);RED=(214,24,44);RDK=(150,12,34)
CR=(255,238,216);CRS=(231,203,190);PINK=(240,143,160);BLK=(62,24,20);W=(255,255,255)
R=math.radians
class Cv:
    def __init__(s): s.p={}
    def layer(s,f,dx=0,dy=0):
        m={}
        for y in range(-8,64):
            for x in range(-8,72):
                c=f(x-dx,y-dy)
                if c:m[x,y]=c
        for (x,y) in list(m):
            for d in((1,0),(-1,0),(0,1),(0,-1)):
                q=(x+d[0],y+d[1])
                if q not in m:s.p[q]=OUT
        s.p.update(m)
    def im(s,flipy=None):
        im=Image.new("RGBA",(FW,FH))
        for (x,y),c in s.p.items():
            if flipy is not None:y=flipy-y
            x+=OX;y+=OY
            if 0<=x<FW and 0<=y<FH:im.putpixel((x,y),c+(255,))
        return im
def ell(x,y,cx,cy,rx,ry):return((x-cx)/rx)**2+((y-cy)/ry)**2<=1
def tri(x,y,a,b,c):
    q=lambda p,r:(x-r[0])*(p[1]-r[1])-(p[0]-r[0])*(y-r[1])
    d=[q(a,b),q(b,c),q(c,a)]
    return all(v>=0 for v in d) or all(v<=0 for v in d)
def mx(x):return x if x<C else 63-x
def tail(a,bx=C,by=48,lx=25.5,ly=38,fat=1,bend=3):
    s,c=math.sin(a),math.cos(a);P=[]
    for i in range(61):
        t=i/60;b=math.sin(t*math.pi)*bend*(1 if a>0 else -1)
        r=(1.8+4.3*math.sin(min(1,t*1.12)*math.pi*.62) if t<.86 else 5.9*math.sqrt(max(0,1-((t-.86)/.2)**2)))*fat
        P.append((bx+s*lx*t+b*c,by-c*ly*t+b*s*.4,r,t))
    def f(x,y):
        g=None
        for px,py,r,t in P:
            d=math.hypot(x-px,y-py)
            if d<=r and(g is None or d<g[0]):g=(d,t,(x-px)*c+(y-py)*s,r)
        if g:return SH if g[2]>g[3]*.35 else HI if g[1]>.55 and g[2]<-g[3]*.35 else FUR
    return f
def tails(cv,sw=0,dy=0,angs=None):
    for k in(2.5,1.5,.5):
        for s in(-1,1):
            a=s*k*R(33) if angs is None else s*R(angs[{2.5:0,1.5:1,.5:2}[k]])
            cv.layer(tail(a+R(sw)),0,dy)
def body(x,y):
    if ell(x,y,C,51,8.2,9)and y<=58:
        if ell(x,y,C,48,4.6,6.5):return CR if y<52 else CRS
        return SH if x>37 or y>56 else FUR
def leg(side,up=0):
    def f(x,y):
        X=x if side<0 else 63-x
        if 27<=X<=30 and 51<=y<=59-up:return BLK if y>=56-up else FUR
    return f
def limb(x0,y0,x1,y1,w=2.1):
    def f(x,y):
        L=math.hypot(x1-x0,y1-y0);t=max(0,min(1,((x-x0)*(x1-x0)+(y-y0)*(y1-y0))/L/L))
        if math.hypot(x-x0-t*(x1-x0),y-y0-t*(y1-y0))<=w:return BLK if t>.66 else FUR
    return f
def head(cv,dx=0,dy=0,eyes="open",slope=0,mouth="smile"):
    # slope shears the head sideways: a crisp tilt with no resampling
    sk=lambda x,y:(x-round(-(y-44)*slope),y+round((x-C)*slope*.8))
    def ears(x,y):
        x,y=sk(x,y);X=mx(x)
        if tri(X,y,(20.5,18),(19.5,33),(30,28)):return BLK if tri(X,y,(22,22),(22,31),(27,29)) else FUR
    def h(x,y):
        x,y=sk(x,y);X=mx(x)
        if not(ell(x,y,C,35.5,12.3,9.3)or tri(X,y,(17,38),(22,33),(24,42))):return
        if ell(X,y,24.5,41,6.6,5.2)or ell(x,y,C,41,4.5,5):c=CR if y<43 else CRS
        elif y<29 and X>25:c=HI
        else:c=SH if x>41 else FUR
        return face.get((x,y),c)
    face={}
    E={"open":[".XX.","XwwX","XwPR","RPPR","RRRR",".DD."],"happy":["....","....",".XX.","X..X","X..X","...."],"blink":["....","....","....","X..X",".XX.","...."]}[eyes]
    K={'w':W,'X':BLK,'P':BLK,'R':RED,'D':RDK}
    for ox in(23,37):
        for j,r in enumerate(E):
            for i,ch in enumerate(r):
                if ch!='.':face[ox+i,34+j]=K[ch]
    for x in(20,21,42,43):
        for y in(40,41):face[x,y]=PINK
    for p in((30,38),(31,38),(32,38),(33,38),(31,39),(32,39),(29,41),(30,41),(31,41),(32,41),(33,41),(34,41),(30,42),(33,42),(30,43),(33,43),(31,44),(32,44)):face[p]=BLK
    for p in((31,42),(32,42),(31,43),(32,43)):face[p]=PINK
    cv.layer(ears,dx,dy);cv.layer(h,dx,dy)
def sit(sw=0,eyes="open",slope=0,paw=None,hdy=0):
    cv=Cv();tails(cv,sw);cv.layer(body)
    cv.layer(leg(-1))
    if paw is None:cv.layer(leg(1))
    head(cv,0,hdy,eyes,slope)
    if paw:cv.layer(limb(36,50,*paw))
    return cv.im()
def jump(d):
    cv=Cv();dy=-4-d
    tails(cv,0,dy,(88+d,52+d,17));
    for s in(-1,1):cv.layer(limb(C+s*4,55,C+s*(6+d),60,2.1),0,dy)
    cv.layer(body,0,dy)
    head(cv,0,dy,"happy")
    for s in(-1,1):cv.layer(limb(C+s*7,49,C+s*15,41-d,2.1),0,dy)
    return cv.im()
def belly(w):
    cv=Cv();tails(cv,w*2,0,(100,82,64));cv.layer(body)
    for s in(-1,1):cv.layer(limb(C+s*4,54,C+s*(5+w*s),62,2.1))
    head(cv,0,0,"happy")
    for s in(-1,1):cv.layer(limb(C+s*7,49,C+s*(11-w*s),55,2.0))
    return cv.im(flipy=78)
def walk(i):
    cv=Cv();b=[0,-1,0,-1][i];sg=[0,1,0,-1][i]
    for k,a in enumerate((8,-14,-36,-58,-80,-100)):
        cv.layer(tail(R(a+sg*3),19,44,24,29,.82,2),0,b)
    sw=[4,0,-4,0][i];lift=[0,2,0,0][i],[0,0,0,2][i]
    def L(x0,dx,up,far):
        def f(x,y):
            if 49<=y<=59-up:
                c=x0+dx*(y-49)/10
                if abs(x-c)<=1.7:return BLK if y>=56-up else(SH if far else FUR)
        return f
    cv.layer(L(24,-sw,lift[1],1));cv.layer(L(42,sw,lift[0],1) if 0 else L(43,-sw,lift[0],1))
    def bd(x,y):
        if ell(x,y,32,45,14.5,7.6):return CRS if y>50 and 24<x<44 else SH if y>48 else HI if y<40 else FUR
    cv.layer(bd,0,b)
    cv.layer(L(20,sw,lift[0],0));cv.layer(L(39,sw,lift[1],0))
    def ear(o):
        def f(x,y):
            if tri(x,y,(40+o,14),(38+o,28),(49+o,26)):return BLK if tri(x,y,(41.5+o,18),(41+o,26),(46+o,25)) else FUR
        return f
    cv.layer(ear(7),0,b)
    cv.layer(ear(0),0,b)
    face={}
    for j,r in enumerate([".XX.","XwwX","XwPR","RPPR","RRRR",".DD."]):
        for q,ch in enumerate(r):
            if ch!='.':face[51+q,29+j]={'w':W,'X':BLK,'P':BLK,'R':RED,'D':RDK}[ch]
    for p in((62,34),(63,34),(62,35),(63,35),(57,39),(58,40),(59,40),(60,39)):face[p]=BLK
    for p in((48,36),(49,36),(48,37),(49,37)):face[p]=PINK
    def hd(x,y):
        if ell(x,y,48,32,11.5,9.3)or ell(x,y,57,36,6.8,4.6):
            c=(CR if y<39 else CRS)if ell(x,y,57,38,9,5.5)or ell(x,y,49,40,8,4) else HI if y<26 else FUR
            return face.get((x,y),c)
    cv.layer(hd,0,b)
    return cv.im()
S={"idle":[sit(),sit(0,"blink"),sit(3),sit(-3)],
"hold":[sit(0,paw=(48,49)),sit(2,paw=(48,48))],
"walk":[walk(i)for i in range(4)],
"celebrate":[jump(0),jump(3)],
"pat_wag":[sit(-6),sit(0),sit(6)],
"pat_happy":[sit(x,"happy")for x in(-6,0,6,0)],
"pat_tilt":[sit(0,"happy",.12),sit(3,"happy",.2)],
"pat_paw":[sit(0,"happy",0,p)for p in((43,53),(46,49),(45,45),(46,49))],
"pat_belly":[belly(w)for w in(-1,0,1,0)]}
rows=[]
for n,f in S.items():
    st=Image.new("RGBA",(FW*len(f),FH))
    for i,g in enumerate(f):st.paste(g,(i*FW,0))
    st.save(f"art/{n}.png");rows.append(st)
