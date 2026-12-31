# Draws the sled. Run from the repo root: python3 tools/draw_sled.py (needs Pillow)
from PIL import Image
OUT=(58,20,18);WD=(176,104,58);WL=(212,142,84);WS=(128,70,42);PA=(255,250,240);PS=(231,214,196);TE=(31,150,160);TS=(20,108,124);RP=(120,72,48);RUN=(92,60,56)
W,H=80,72;p={}
def layer(m):
    for(x,y)in list(m):
        for d in((1,0),(-1,0),(0,1),(0,-1)):
            q=(x+d[0],y+d[1])
            if q not in m:p[q]=OUT
    p.update(m)
def box(x0,y0,x1,y1,c):return{(x,y):c for x in range(x0,x1+1)for y in range(y0,y1+1)}
# rope, slack, from the sled nose towards her
r={}
for x in range(61,80):
    t=(x-61)/18;y=round(59-7*t+4*4*t*(1-t)*.8);r[x,y]=RP
    if (x,y)[0]%3==0:r[x,y]=WS
layer(r)
# runner, curled at the front, sitting on the ground line (y 67)
m=box(24,66,57,67,RUN)
for x,y in((58,65),(59,64),(60,63),(61,62),(61,61),(60,60),(59,60),(58,66),(59,65),(60,64),(61,63)):m[x,y]=RUN
layer(m)
for x in(29,43,54):layer(box(x,61,x+1,65,WS))
layer({**box(22,57,59,60,WD),**box(22,57,59,57,WL),**box(22,60,59,60,WS)})
for x in(34,47):
    for y in(58,59):p[x,y]=WS
# rolled reminder with a teal ribbon
n={**box(26,45,55,55,PA),**box(26,53,55,55,PS)};
for q in((26,45),(55,45),(26,55),(55,55)):n.pop(q)
layer(n)
for x,y in((28,48),(29,48),(29,49),(29,50),(28,51),(27,50),(27,49)):p[x,y]=(200,170,150)
layer({})
for y in range(45,56):
    for x in(40,41,42):p[x,y]=TS if y>52 else TE
layer({(38,42):TE,(39,42):TE,(39,43):TE,(38,43):TE,(43,42):TE,(44,42):TE,(43,43):TE,(44,43):TE,(41,43):TS,(41,42):TS,(40,43):TE,(42,43):TE})
im=Image.new("RGBA",(W,H))
for(x,y),c in p.items():
    if 0<=x<W and 0<=y<H:im.putpixel((x,y),c+(255,))
im.save("art/sled.png")
